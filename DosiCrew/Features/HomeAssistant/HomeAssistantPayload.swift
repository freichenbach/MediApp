import Foundation

/// What DosiCrew tells Home Assistant.
///
/// A *state*, not a stream of events: every message describes the whole day for
/// every child. A lost message is then harmless, because the next one replaces
/// it — with single events, every gap would be permanent, and the phone cannot
/// promise to deliver each one.
///
/// Deliberately a pure function over snapshots, like the rest of this app's
/// counting. Nothing here touches Core Data or the network, so what ends up in
/// the message can be tested.
enum HomeAssistantPayload {

    // MARK: - What goes over the wire

    /// Named for what Home Assistant does with it, not for what the app calls
    /// it: these strings end up in templates people write by hand, so they are
    /// fixed and must not be renamed on a whim.
    enum DoseState: String, Codable {
        case open
        case given
        case skipped
        case refused
        /// A dose given outside the plan. Counted separately from `given`,
        /// because it answers no planned time.
        case extra
    }

    struct Dose: Codable, Equatable {
        let medication: String
        /// Which medication, unambiguously.
        ///
        /// The name alone would do for a display, but not for the way back: a
        /// dose ticked off in Home Assistant has to name exactly one
        /// medication, and two children can be on the same medicine.
        let medicationId: UUID
        let at: Date
        /// Already formatted — "125 mg" — because the unit belongs with the
        /// number and a template should not have to glue them together.
        let amount: String
        let state: DoseState
        /// Who ticked it off. Absent while the dose is still open.
        let by: String?
    }

    /// A dose that is planned but not yet part of any day the app has
    /// reported state for — tomorrow morning, essentially.
    ///
    /// The reason this exists is the morning dose. The app only sends when
    /// somebody uses it, so between the last tick of the evening and the first
    /// touch of the next day nothing arrives. Home Assistant therefore stood
    /// all night on "nothing left today" and could not announce the seven
    /// o'clock dose — it did not know one was coming.
    ///
    /// The plan, unlike the state, is known in advance. Sending it ahead lets
    /// the receiving end act at the planned time without a fresh message.
    struct UpcomingDose: Codable, Equatable {
        let medication: String
        let medicationId: UUID
        let at: Date
        let amount: String
    }

    struct NextDose: Codable, Equatable {
        let medication: String
        let amount: String
        let at: Date
    }

    struct Child: Codable, Equatable {
        let name: String
        let open: Int
        let given: Int
        let skipped: Int
        let refused: Int
        /// Open and past its time, by more than the grace period the Today
        /// screen uses. Home Assistant could work this out from `next`, but a
        /// plain number is what an automation wants to compare against zero.
        let overdue: Int
        /// The next dose still to come. Absent once the day is done — which is
        /// not the same as "nothing is open", so both are reported.
        let next: NextDose?
        let today: [Dose]
        /// What is planned beyond today, far enough ahead that tomorrow's first
        /// dose is always included. Carries no state — nothing has happened to
        /// these yet.
        let upcoming: [UpcomingDose]
    }

    struct Body: Codable, Equatable {
        let sentAt: Date
        /// Who this came from, as this iPhone is named in the settings.
        ///
        /// The reason it exists is a failure we actually had: during setup,
        /// test messages overwrote the real state, and the wall display
        /// confidently said "nothing left today" while a dose was due. A
        /// timestamp alone could not reveal that — the test message carried a
        /// fresh one too. A name can: a message from nobody in particular is
        /// visibly not a message from a phone.
        let sentBy: String
        let children: [Child]
    }

    /// Everything one child contributes, in the shape the engine already uses
    /// elsewhere. Gathering it from Core Data happens in `HomeAssistantBridge`.
    struct ChildInput {
        let name: String
        let medications: [MedicationSnapshot]
        let logs: [DoseLogSnapshot]

        init(name: String, medications: [MedicationSnapshot], logs: [DoseLogSnapshot]) {
            self.name = name
            self.medications = medications
            self.logs = logs
        }
    }

    // MARK: - Building

    static func build(
        children: [ChildInput],
        sentBy: String = "",
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Body {
        Body(
            sentAt: now,
            sentBy: sentBy,
            children: children.map { child(from: $0, now: now, calendar: calendar) }
        )
    }

    private static func child(from input: ChildInput, now: Date, calendar: Calendar) -> Child {
        let plan = ScheduleEngine.dayPlan(
            medications: input.medications,
            logs: input.logs,
            on: now,
            calendar: calendar
        )

        var doses: [Dose] = []
        var open = 0, given = 0, skipped = 0, refused = 0, overdue = 0
        var next: NextDose?

        for slot in plan.slots {
            let amount = Medication.doseDescription(
                amount: slot.shownAmount,
                unit: slot.medication.doseUnit
            )
            let state: DoseState
            switch slot.status {
            case .given: state = .given; given += 1
            case .skipped: state = .skipped; skipped += 1
            case .refused: state = .refused; refused += 1
            case nil:
                state = .open
                open += 1
                if slot.isOverdue(now: now) { overdue += 1 }
                // The next one still to come, not merely the next one open: an
                // overdue dose has its own number, and an automation that wants
                // to announce "due at six" must not be handed half past five.
                if next == nil, slot.scheduledAt >= now {
                    next = NextDose(
                        medication: slot.medication.name,
                        amount: amount,
                        at: slot.scheduledAt
                    )
                }
            }

            doses.append(
                Dose(
                    medication: slot.medication.name,
                    medicationId: slot.medication.id,
                    at: slot.scheduledAt,
                    amount: amount,
                    state: state,
                    by: state == .open ? nil : slot.resolvedLog?.personName
                )
            )
        }

        for extra in plan.extras {
            doses.append(
                Dose(
                    medication: extra.medication.name,
                    medicationId: extra.medication.id,
                    at: extra.log.takenAt ?? now,
                    amount: Medication.doseDescription(
                        amount: extra.log.amountGiven > 0
                            ? extra.log.amountGiven
                            : extra.medication.doseAmount,
                        unit: extra.medication.doseUnit
                    ),
                    state: .extra,
                    by: extra.log.personName
                )
            )
        }

        return Child(
            name: input.name,
            open: open,
            given: given,
            skipped: skipped,
            refused: refused,
            overdue: overdue,
            next: next,
            today: doses.sorted { $0.at < $1.at },
            upcoming: upcomingDoses(for: input.medications, now: now, calendar: calendar)
        )
    }

    /// Everything planned after today, up to `upcomingHorizon`.
    ///
    /// Starts at the end of today rather than at `now`: everything before that
    /// is already in `today`, with its state, and listing it twice would invite
    /// the receiving end to count it twice.
    static let upcomingHorizon: TimeInterval = 36 * 60 * 60

    private static func upcomingDoses(
        for medications: [MedicationSnapshot],
        now: Date,
        calendar: Calendar
    ) -> [UpcomingDose] {
        let dayStart = calendar.startOfDay(for: now)
        guard let from = calendar.date(byAdding: .day, value: 1, to: dayStart) else { return [] }
        let until = now.addingTimeInterval(upcomingHorizon)
        guard until > from else { return [] }

        var result: [UpcomingDose] = []
        var day = from
        while day < until {
            for medication in medications {
                for planned in ScheduleEngine.plannedTimes(for: medication, on: day, calendar: calendar)
                where planned.date >= from && planned.date <= until {
                    result.append(
                        UpcomingDose(
                            medication: medication.name,
                            medicationId: medication.id,
                            at: planned.date,
                            amount: Medication.doseDescription(
                                amount: planned.amount ?? medication.doseAmount,
                                unit: medication.doseUnit
                            )
                        )
                    )
                }
            }
            guard let next = calendar.date(byAdding: .day, value: 1, to: day) else { break }
            day = next
        }
        return result.sorted { $0.at < $1.at }
    }

    // MARK: - Encoding

    /// Snake case and ISO timestamps, because that is what a Home Assistant
    /// template expects to read: `trigger.json.children[0].next.at` with a
    /// `device_class: timestamp` sensor on the other end.
    static func encoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.keyEncodingStrategy = .convertToSnakeCase
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return encoder
    }

    static func encoded(_ body: Body) throws -> Data {
        try encoder().encode(body)
    }
}
