import CoreData
import XCTest
@testable import DosiCrew

/// The scheduling rules are the part of the app that must not be wrong, and the
/// part that needs neither iCloud nor a device to verify.
final class ScheduleEngineTests: XCTestCase {

    /// Fixed calendar so results do not depend on where the test runs.
    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    // MARK: - Minute encoding

    func testMinutesRoundTripSortedAndDeduplicated() {
        let encoded = ScheduleEngine.encodeMinutes([1200, 480, 480])
        XCTAssertEqual(encoded, "480,1200")
        XCTAssertEqual(ScheduleEngine.parseMinutes(encoded), [480, 1200])
    }

    func testMinuteParsingIgnoresGarbageInsteadOfInventingMidnight() {
        XCTAssertEqual(ScheduleEngine.parseMinutes("480,oops,1200"), [480, 1200])
        XCTAssertEqual(ScheduleEngine.parseMinutes(""), [])
        XCTAssertEqual(ScheduleEngine.parseMinutes(nil), [])
    }

    func testMinutesAreClampedToADay() {
        XCTAssertEqual(ScheduleEngine.normalizedMinutes([-30, 5000]), [0, 1439])
    }

    // MARK: - Daily

    func testDailyRuleFiresAtEveryConfiguredTime() {
        let medication = makeMedication(rules: [ScheduleRuleSnapshot(minutesOfDay: [8 * 60, 20 * 60])])
        let times = ScheduleEngine.slotTimes(for: medication, on: date(2026, 3, 10), calendar: calendar)
        XCTAssertEqual(times, [date(2026, 3, 10, 8), date(2026, 3, 10, 20)])
    }

    func testRuleWithoutTimesProducesNoSlots() {
        let medication = makeMedication(rules: [ScheduleRuleSnapshot(minutesOfDay: [])])
        XCTAssertTrue(ScheduleEngine.slotTimes(for: medication, on: date(2026, 3, 10), calendar: calendar).isEmpty)
    }

    // MARK: - Windows

    func testMedicationWindowExcludesDaysBeforeStartAndAfterEnd() {
        let medication = makeMedication(
            startDate: date(2026, 3, 10),
            endDate: date(2026, 3, 12),
            rules: [ScheduleRuleSnapshot(minutesOfDay: [9 * 60])]
        )
        XCTAssertTrue(ScheduleEngine.slotTimes(for: medication, on: date(2026, 3, 9), calendar: calendar).isEmpty)
        XCTAssertEqual(ScheduleEngine.slotTimes(for: medication, on: date(2026, 3, 10), calendar: calendar).count, 1)
        XCTAssertEqual(ScheduleEngine.slotTimes(for: medication, on: date(2026, 3, 12), calendar: calendar).count, 1)
        XCTAssertTrue(ScheduleEngine.slotTimes(for: medication, on: date(2026, 3, 13), calendar: calendar).isEmpty)
    }

    func testStartAndEndDatesAreInclusiveRegardlessOfTimeOfDay() {
        let medication = makeMedication(
            startDate: date(2026, 3, 10, 23, 45),
            endDate: date(2026, 3, 10, 0, 5),
            rules: [ScheduleRuleSnapshot(minutesOfDay: [9 * 60])]
        )
        XCTAssertEqual(ScheduleEngine.slotTimes(for: medication, on: date(2026, 3, 10), calendar: calendar).count, 1)
    }

    func testArchivedMedicationNeverProducesSlots() {
        let medication = makeMedication(isArchived: true, rules: [ScheduleRuleSnapshot(minutesOfDay: [9 * 60])])
        XCTAssertTrue(ScheduleEngine.slotTimes(for: medication, on: date(2026, 3, 10), calendar: calendar).isEmpty)
    }

    // MARK: - Every N days

    func testEveryThreeDaysFiresOnlyOnMultiplesOfTheAnchor() {
        let rule = ScheduleRuleSnapshot(
            minutesOfDay: [9 * 60],
            recurrence: .everyNDays,
            intervalDays: 3,
            startDate: date(2026, 3, 10)
        )
        let medication = makeMedication(rules: [rule])
        let firing = (10...16).filter {
            !ScheduleEngine.slotTimes(for: medication, on: date(2026, 3, $0), calendar: calendar).isEmpty
        }
        XCTAssertEqual(firing, [10, 13, 16])
    }

    func testEveryNDaysDoesNotFireBeforeItsAnchor() {
        let rule = ScheduleRuleSnapshot(
            minutesOfDay: [9 * 60],
            recurrence: .everyNDays,
            intervalDays: 2,
            startDate: date(2026, 3, 10)
        )
        XCTAssertFalse(ScheduleEngine.rule(rule, occursOn: date(2026, 3, 8), calendar: calendar))
    }

    func testEveryNDaysWithoutAnchorFallsBackToDailyRatherThanDisappearing() {
        let rule = ScheduleRuleSnapshot(minutesOfDay: [9 * 60], recurrence: .everyNDays, intervalDays: 3)
        XCTAssertTrue(ScheduleEngine.rule(rule, occursOn: date(2026, 3, 11), calendar: calendar))
    }

    // MARK: - Weekdays

    func testWeekdayMaskRoundTrip() {
        let weekdays: Set<Int> = [2, 4, 6] // Monday, Wednesday, Friday
        let mask = ScheduleEngine.weekdayMask(for: weekdays)
        XCTAssertEqual(ScheduleEngine.weekdays(in: mask), weekdays)
    }

    func testWeekdayRuleFiresOnlyOnSelectedDays() {
        // 2026-03-09 is a Monday.
        let rule = ScheduleRuleSnapshot(
            minutesOfDay: [9 * 60],
            recurrence: .weekdays,
            weekdayMask: ScheduleEngine.weekdayMask(for: [2, 5]) // Monday + Thursday
        )
        let medication = makeMedication(rules: [rule])
        let firing = (9...15).filter {
            !ScheduleEngine.slotTimes(for: medication, on: date(2026, 3, $0), calendar: calendar).isEmpty
        }
        XCTAssertEqual(firing, [9, 12])
    }

    // MARK: - Multiple rules

    func testOverlappingRulesDoNotProduceDuplicateSlots() {
        let medication = makeMedication(rules: [
            ScheduleRuleSnapshot(minutesOfDay: [8 * 60, 20 * 60]),
            ScheduleRuleSnapshot(minutesOfDay: [8 * 60, 12 * 60])
        ])
        let times = ScheduleEngine.slotTimes(for: medication, on: date(2026, 3, 10), calendar: calendar)
        XCTAssertEqual(times, [date(2026, 3, 10, 8), date(2026, 3, 10, 12), date(2026, 3, 10, 20)])
    }

    // MARK: - Daylight saving

    func testSlotSurvivesTheSpringForwardGap() {
        // Europe/Berlin skips 02:00–03:00 on 2026-03-29. A 02:30 dose must still
        // yield exactly one slot on that day rather than vanishing.
        let medication = makeMedication(rules: [ScheduleRuleSnapshot(minutesOfDay: [2 * 60 + 30])])
        let times = ScheduleEngine.slotTimes(for: medication, on: date(2026, 3, 29), calendar: calendar)
        XCTAssertEqual(times.count, 1)
        let components = calendar.dateComponents([.year, .month, .day], from: times[0])
        XCTAssertEqual(components.day, 29)
        XCTAssertEqual(components.month, 3)
    }

    func testEveningSlotIsUnaffectedByTheDaylightSavingChange() {
        let medication = makeMedication(rules: [ScheduleRuleSnapshot(minutesOfDay: [20 * 60])])
        let times = ScheduleEngine.slotTimes(for: medication, on: date(2026, 3, 29), calendar: calendar)
        XCTAssertEqual(calendar.dateComponents([.hour], from: times[0]).hour, 20)
    }

    // MARK: - Upcoming slots

    func testUpcomingSlotsAreOrderedAndStartAfterTheGivenMoment() {
        let medication = makeMedication(rules: [ScheduleRuleSnapshot(minutesOfDay: [8 * 60, 20 * 60])])
        let slots = ScheduleEngine.upcomingSlots(
            medications: [medication],
            after: date(2026, 3, 10, 9),
            withinDays: 2,
            limit: 10,
            calendar: calendar
        )
        XCTAssertEqual(
            slots.map(\.scheduledAt),
            [
                date(2026, 3, 10, 20),
                date(2026, 3, 11, 8), date(2026, 3, 11, 20),
                date(2026, 3, 12, 8), date(2026, 3, 12, 20)
            ]
        )
    }

    func testUpcomingSlotsRespectTheLimit() {
        let medication = makeMedication(rules: [ScheduleRuleSnapshot(minutesOfDay: [6 * 60, 12 * 60, 18 * 60])])
        let slots = ScheduleEngine.upcomingSlots(
            medications: [medication],
            after: date(2026, 3, 10),
            withinDays: 5,
            limit: 4,
            calendar: calendar
        )
        XCTAssertEqual(slots.count, 4)
    }

    func testUpcomingSlotsExcludeTheExactCurrentMoment() {
        let medication = makeMedication(rules: [ScheduleRuleSnapshot(minutesOfDay: [8 * 60])])
        let slots = ScheduleEngine.upcomingSlots(
            medications: [medication],
            after: date(2026, 3, 10, 8),
            withinDays: 0,
            limit: 10,
            calendar: calendar
        )
        XCTAssertTrue(slots.isEmpty)
    }

    // MARK: - Helpers

    private func makeMedication(
        id: UUID = UUID(),
        name: String = "Test",
        startDate: Date? = nil,
        endDate: Date? = nil,
        isArchived: Bool = false,
        rules: [ScheduleRuleSnapshot]
    ) -> MedicationSnapshot {
        MedicationSnapshot(
            id: id,
            name: name,
            startDate: startDate,
            endDate: endDate,
            isArchived: isArchived,
            rules: rules
        )
    }
}

/// The child's colour has to be the same on every device and every launch —
/// otherwise the one visual cue that separates two children stops being a cue.
final class ChildColorTests: XCTestCase {

    func testSiblingsNeverShareAColour() {
        var taken: [String?] = []
        for _ in 0..<ChildColor.allCases.count {
            taken.append(ChildColor.unused(among: taken).rawValue)
        }
        XCTAssertEqual(Set(taken.compactMap { $0 }).count, ChildColor.allCases.count,
                       "Two children were given the same colour")
    }

    func testAColourAlreadyTakenIsSkippedRegardlessOfCase() {
        let first = ChildColor.allCases[0]
        let picked = ChildColor.unused(among: [first.rawValue.lowercased()])
        XCTAssertNotEqual(picked, first, "A lowercase hex must still count as taken")
    }

    func testAChildWithNoColourYetIsToleratedAndStillSkipped() {
        let first = ChildColor.allCases[0]
        let picked = ChildColor.unused(among: [nil, first.rawValue, nil])
        XCTAssertNotEqual(picked, first)
    }

    /// Beyond the palette the colours repeat rather than the call failing —
    /// by then the names are doing the work anyway.
    func testMoreChildrenThanColoursStillGetOne() {
        let taken = ChildColor.allCases.map { Optional($0.rawValue) }
        XCTAssertTrue(ChildColor.allCases.contains(ChildColor.unused(among: taken)))
    }

    /// The fallback for records saved before colours were assigned.
    func testDerivedColourIsStableAcrossCalls() {
        let id = UUID(uuidString: "6E9F1B2A-0C4D-4E5F-8A9B-0C1D2E3F4A5B")!
        let first = ChildColor.index(derivedFrom: id)
        for _ in 0..<100 {
            XCTAssertEqual(ChildColor.index(derivedFrom: id), first, "The colour must not vary between calls")
        }
        XCTAssertTrue((0..<ChildColor.allCases.count).contains(first))
    }

    /// The whole point of the palette: none of the three status colours, so a
    /// child's name can never be mistaken for a warning.
    func testPaletteAvoidsTheStatusColours() {
        let statusColours = Set([MedColor.green, MedColor.orange, MedColor.red].map(\.rawValue))
        for option in ChildColor.allCases {
            XCTAssertFalse(statusColours.contains(option.rawValue), "\(option) collides with a dose status colour")
        }
    }
}

/// The dose field goes through text, so the parsing is worth pinning down: a
/// dose read wrong by a factor of ten is the kind of failure this app exists to
/// prevent, not to cause.
final class DecimalTextTests: XCTestCase {

    func testEmptyFieldMeansNoAmount() {
        XCTAssertEqual(DecimalText.value(of: ""), 0)
        XCTAssertEqual(DecimalText.value(of: "   "), 0)
    }

    func testNoAmountShowsAnEmptyFieldRatherThanAZero() {
        XCTAssertEqual(DecimalText.text(for: 0), "")
    }

    func testBothDecimalSeparatorsMeanTheSameThing() {
        XCTAssertEqual(DecimalText.value(of: "2.5"), 2.5, accuracy: 0.0001)
        XCTAssertEqual(DecimalText.value(of: "2,5"), 2.5, accuracy: 0.0001)
    }

    /// The reason this does not use NumberFormatter: in an English locale it
    /// reads "5,5" as a grouping separator and answers 55.
    func testACommaIsNeverAThousandsSeparator() {
        XCTAssertEqual(DecimalText.value(of: "5,5"), 5.5, accuracy: 0.0001)
        XCTAssertNotEqual(DecimalText.value(of: "5,5"), 55)
    }

    func testNonsenseIsNotAnAmount() {
        XCTAssertEqual(DecimalText.value(of: "1,2,3"), 0)
        XCTAssertEqual(DecimalText.value(of: "abc"), 0)
        XCTAssertEqual(DecimalText.value(of: "-5"), 0, "A negative dose is not a dose")
    }

    func testWhatIsShownCanBeTypedBackIn() {
        for amount in [0.5, 1, 2.5, 7, 12.75, 1000] as [Double] {
            let shown = DecimalText.text(for: amount)
            XCTAssertEqual(DecimalText.value(of: shown), amount, accuracy: 0.0001,
                           "\(amount) rendered as \"\(shown)\" and did not survive the round trip")
        }
    }
}

/// A new medication starts with a schedule that has no times, so the first time
/// added is the first time there is — nothing has to be deleted first.
final class NewScheduleTests: XCTestCase {

    func testAFreshRuleHasNoTimes() {
        let controller = PersistenceController(inMemory: true)
        let context = controller.viewContext
        let patient = Patient.makeDefault(in: context)
        let medication = Medication.make(in: context, patient: patient)
        let rule = ScheduleRule.make(in: context, medication: medication)
        XCTAssertTrue(rule.minutes.isEmpty, "A guessed time has to be deleted before the real one helps")
    }
}

/// The store descriptions have to be addable to a coordinator. Sounds obvious;
/// it was not.
///
/// Both CloudKit stores refused to open on a real device because they named a
/// configuration — "Default" — that `DosiCrew.xcdatamodel` does not declare.
/// The app then fell back to a local store and quietly stopped syncing, and the
/// schema bootstrap answered with a follow-on error three steps downstream.
/// Nothing in the unit tests noticed, because nothing ever tried to add these
/// descriptions to anything.
final class StoreDescriptionTests: XCTestCase {

    /// Adds each description in memory and without CloudKit. That strips away
    /// everything a test machine cannot have — an iCloud account, entitlements,
    /// a container — and keeps the one step that failed: resolving the
    /// configuration name against the model.
    ///
    /// Each store keeps its own URL. In memory the file is never opened, but
    /// the coordinator still refuses two stores at the same address with
    /// "Can't add the same store twice" — which says nothing about the
    /// descriptions and everything about the test.
    func testEveryStoreDescriptionCanActuallyBeAdded() throws {
        let model = PersistenceController(inMemory: true).container.managedObjectModel
        let coordinator = NSPersistentStoreCoordinator(managedObjectModel: model)

        for description in PersistenceController.cloudKitStoreDescriptions() {
            let url = try XCTUnwrap(description.url, "A store description without a URL")
            XCTAssertNoThrow(
                try coordinator.addPersistentStore(
                    type: .inMemory,
                    configuration: description.configuration,
                    at: url
                ),
                "Cannot open \(url.lastPathComponent) with configuration "
                    + "\(description.configuration ?? "<default>")"
            )
        }

        XCTAssertEqual(coordinator.persistentStores.count, 2,
                       "Both the private and the shared store have to open")
    }

    /// Guards the other direction: if someone does name a configuration later,
    /// the model has to declare it.
    func testAnyNamedConfigurationExistsInTheModel() {
        let model = PersistenceController(inMemory: true).container.managedObjectModel
        for description in PersistenceController.cloudKitStoreDescriptions() {
            guard let name = description.configuration else { continue }
            XCTAssertTrue(model.configurations.contains(name),
                          "The model declares no configuration named \(name)")
        }
    }
}

/// Which store a newly inserted object joins.
///
/// Irrelevant while only one store ever opened — Core Data has nothing to
/// choose between. From the moment both the private and the shared store load,
/// an unassigned insert is fatal: Core Data answers with an Objective-C
/// exception that Swift cannot catch.
final class StoreAssignmentTests: XCTestCase {

    private func controller() -> PersistenceController { PersistenceController(inMemory: true) }

    func testAMedicationFollowsItsChild() throws {
        let controller = controller()
        let context = controller.viewContext
        let patient = Patient.makeDefault(in: context)
        XCTAssertTrue(controller.save(context))

        let medication = Medication.make(in: context, patient: patient)
        XCTAssertNotNil(PersistenceController.store(for: medication),
                        "A medication has to land in the same store as its child")
        XCTAssertEqual(PersistenceController.store(for: medication), patient.objectID.persistentStore)
    }

    /// The case that would break sharing silently: a dose recorded for a child
    /// somebody shared *with* this person belongs in the shared store, not in
    /// the private one, or the owner never sees it.
    func testADoseFollowsItsMedication() throws {
        let controller = controller()
        let context = controller.viewContext
        let patient = Patient.makeDefault(in: context)
        let medication = Medication.make(in: context, patient: patient)
        XCTAssertTrue(controller.save(context))

        let log = DoseLog.make(
            in: context,
            medication: medication,
            scheduledAt: Date(),
            status: .given,
            personName: "Papa"
        )
        XCTAssertEqual(PersistenceController.store(for: log), medication.objectID.persistentStore)
    }

    /// A new child has nothing to follow, so the caller falls back to the
    /// private store — the only database this person may create in.
    func testANewChildHasNoAnchor() {
        let context = controller().viewContext
        XCTAssertNil(PersistenceController.store(for: Patient.makeDefault(in: context)))
    }

    /// Child and medication created in one breath: the parent is not in a store
    /// yet, so it cannot answer for the child either.
    func testAnUnsavedParentIsNotAnAnchorYet() {
        let context = controller().viewContext
        let patient = Patient.makeDefault(in: context)
        let medication = Medication.make(in: context, patient: patient)
        XCTAssertTrue(patient.objectID.isTemporaryID)
        XCTAssertNil(PersistenceController.store(for: medication))
    }
}

// MARK: - Info.plist

/// Sharing needs two keys in the Info.plist, and losing either breaks the app's
/// whole purpose in a way no other test would notice.
///
/// Build 16 shipped without `CKSharingSupported`. Everything compiled, the
/// invitation was created and sent, and the person who tapped it got told they
/// needed "a newer version of DosiCrew, which is not on the App Store" — a
/// sentence that sends everyone looking at versions and TestFlight rather than
/// at a missing key. The app was simply not registered as something that can
/// open a CloudKit share.
///
/// The tests are hosted by the app, so `Bundle.main` is the built app itself:
/// this asks the artefact, not the source.
final class SharingInfoPlistTests: XCTestCase {

    func testDeclaresCloudKitSharingSupport() {
        let value = Bundle.main.object(forInfoDictionaryKey: "CKSharingSupported")
        XCTAssertEqual(
            value as? Bool, true,
            "CKSharingSupported must be true, or iOS will not offer this app when somebody taps an invitation."
        )
    }

    func testHandlesTheShareActivityType() {
        let types = Bundle.main.object(forInfoDictionaryKey: "NSUserActivityTypes") as? [String]
        XCTAssertEqual(
            types?.contains("com.apple.coredata.cloudkit.zone.share"), true,
            "Without this activity type the invitation never reaches the scene delegate, so acceptShare is never called."
        )
    }

    /// The container the entitlements name and the one the code opens have to
    /// be the same string. They are declared in different files, so nothing
    /// else would catch them drifting apart.
    func testContainerIdentifierMatchesTheEntitlements() {
        XCTAssertEqual(
            PersistenceController.cloudKitContainerIdentifier,
            "iCloud.es.reichenbach.DosiCrew"
        )
    }
}

// MARK: - Report for the doctor

/// The counting behind the report. A doctor may change a prescription over
/// these numbers, so getting them right matters more than anything else in this
/// file — and the distinction that matters most is between a dose somebody
/// deliberately skipped and one nobody wrote down.
final class DoseReportTests: XCTestCase {

    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        calendar.locale = Locale(identifier: "en_US_POSIX")
        return calendar
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    /// Twice a day, eight and eight.
    private func medication(id: UUID = UUID(), name: String = "Amoxicillin") -> MedicationSnapshot {
        MedicationSnapshot(
            id: id,
            name: name,
            doseAmount: 5,
            doseUnit: "ml",
            rules: [ScheduleRuleSnapshot(minutesOfDay: [8 * 60, 20 * 60])]
        )
    }

    private func build(
        medications: [MedicationSnapshot],
        logs: [DoseLogSnapshot],
        events: [DoseReport.EventEntry] = [],
        from: Date,
        to: Date,
        now: Date
    ) -> DoseReport.Report {
        DoseReport.build(
            patientName: "Mia",
            patientBirthDate: nil,
            patientWeightKg: 0,
            medications: medications,
            logs: logs,
            events: events,
            from: from,
            to: to,
            now: now,
            calendar: calendar
        )
    }

    // MARK: What each outcome counts as

    func testADoseGivenNearItsTimeCountsAsOnTime() {
        let med = medication()
        let report = build(
            medications: [med],
            logs: [
                DoseLogSnapshot(
                    medicationID: med.id,
                    scheduledAt: date(2026, 3, 10, 8),
                    takenAt: date(2026, 3, 10, 8, 20)
                )
            ],
            from: date(2026, 3, 10),
            to: date(2026, 3, 10),
            now: date(2026, 3, 11)
        )
        XCTAssertEqual(report.given, 1)
        XCTAssertEqual(report.late, 0)
    }

    func testADoseGivenMoreThanAnHourLateIsCountedLateButStillGiven() {
        let med = medication()
        let report = build(
            medications: [med],
            logs: [
                DoseLogSnapshot(
                    medicationID: med.id,
                    scheduledAt: date(2026, 3, 10, 8),
                    takenAt: date(2026, 3, 10, 9, 30)
                )
            ],
            from: date(2026, 3, 10),
            to: date(2026, 3, 10),
            now: date(2026, 3, 11)
        )
        XCTAssertEqual(report.late, 1)
        XCTAssertEqual(report.given, 0, "A late dose must not be counted twice")
        // Both halves of "it did go in" are what a doctor reads.
        XCTAssertEqual(report.tallies.first?.recordedShare, 1.0)
    }

    func testAnEarlyDoseIsNotCalledLate() {
        let med = medication()
        let report = build(
            medications: [med],
            logs: [
                DoseLogSnapshot(
                    medicationID: med.id,
                    scheduledAt: date(2026, 3, 10, 8),
                    takenAt: date(2026, 3, 10, 6)
                )
            ],
            from: date(2026, 3, 10),
            to: date(2026, 3, 10),
            now: date(2026, 3, 11)
        )
        XCTAssertEqual(report.given, 1)
        XCTAssertEqual(report.late, 0)
        XCTAssertEqual(report.days.first?.entries.first?.deviationMinutes, -120)
    }

    /// The distinction the whole report hangs on.
    func testAnUntickedDoseIsNotRecordedRatherThanSkipped() {
        let med = medication()
        let report = build(
            medications: [med],
            logs: [],
            from: date(2026, 3, 10),
            to: date(2026, 3, 10),
            now: date(2026, 3, 11)
        )
        XCTAssertEqual(report.notRecorded, 2)
        XCTAssertEqual(report.skipped, 0, "Nobody said they skipped it — nobody said anything")
        XCTAssertEqual(report.refused, 0)
    }

    func testDeliberateSkipAndRefusalAreKeptApart() {
        let med = medication()
        let report = build(
            medications: [med],
            logs: [
                DoseLogSnapshot(
                    medicationID: med.id,
                    scheduledAt: date(2026, 3, 10, 8),
                    takenAt: date(2026, 3, 10, 8),
                    status: .skipped
                ),
                DoseLogSnapshot(
                    medicationID: med.id,
                    scheduledAt: date(2026, 3, 10, 20),
                    takenAt: date(2026, 3, 10, 20),
                    status: .refused
                )
            ],
            from: date(2026, 3, 10),
            to: date(2026, 3, 10),
            now: date(2026, 3, 11)
        )
        XCTAssertEqual(report.skipped, 1)
        XCTAssertEqual(report.refused, 1)
        XCTAssertEqual(report.notRecorded, 0)
        XCTAssertEqual(report.recordedShareIsZero, true)
    }

    // MARK: The future is not a gap

    func testDosesStillToComeAreNotCountedAsMissing() {
        let med = medication()
        // Midday: the eight o'clock dose has passed, the evening one has not.
        let report = build(
            medications: [med],
            logs: [],
            from: date(2026, 3, 10),
            to: date(2026, 3, 10),
            now: date(2026, 3, 10, 12)
        )
        XCTAssertEqual(report.planned, 1, "Only the morning dose had fallen due")
        XCTAssertEqual(report.notRecorded, 1)
    }

    func testADoseDueMinutesAgoIsStillWithinItsGracePeriod() {
        let med = medication()
        let report = build(
            medications: [med],
            logs: [],
            from: date(2026, 3, 10),
            to: date(2026, 3, 10),
            now: date(2026, 3, 10, 8, 10)
        )
        XCTAssertEqual(report.planned, 0, "Ten minutes late is not yet a missing dose")
    }

    // MARK: Doses outside the plan

    func testAnExtraDoseIsListedSeparatelyAndNotAsAPlannedOne() {
        let med = medication()
        let report = build(
            medications: [med],
            logs: [
                DoseLogSnapshot(
                    medicationID: med.id,
                    scheduledAt: nil,
                    takenAt: date(2026, 3, 10, 2),
                    personName: "Frank"
                )
            ],
            from: date(2026, 3, 10),
            to: date(2026, 3, 10),
            now: date(2026, 3, 11)
        )
        XCTAssertEqual(report.extras, 1)
        XCTAssertEqual(report.given, 0)
        XCTAssertEqual(report.notRecorded, 2, "Both planned doses are still unanswered")
        XCTAssertEqual(report.days.first?.extras.first?.personName, "Frank")
    }

    /// Two people giving the same dose is the failure the app exists to catch,
    /// so it must not be quietly folded into one line. Writing this test is what
    /// found that it was: the slot counted as one dose given and the second
    /// syringe vanished from the report entirely.
    func testADoubleDoseIsReportedAsGivenTwice() {
        let med = medication()
        let logs = [
            DoseLogSnapshot(
                medicationID: med.id,
                scheduledAt: date(2026, 3, 10, 8),
                takenAt: date(2026, 3, 10, 8, 5),
                personName: "Frank"
            ),
            DoseLogSnapshot(
                medicationID: med.id,
                scheduledAt: date(2026, 3, 10, 8),
                takenAt: date(2026, 3, 10, 8, 25),
                personName: "Ana"
            )
        ]
        let report = build(
            medications: [med],
            logs: logs,
            from: date(2026, 3, 10),
            to: date(2026, 3, 10),
            now: date(2026, 3, 11)
        )
        XCTAssertEqual(report.given, 1, "The slot itself was answered once")
        XCTAssertEqual(report.duplicates, 1, "The child had this dose twice, and the report must say so")
        XCTAssertEqual(report.days.first?.entries.first?.personName, "Frank",
                       "The first person to tick it off is the one on the line")
        XCTAssertEqual(report.days.first?.entries.first?.duplicates.first?.personName, "Ana")
    }

    /// A skip recorded next to a dose is somebody correcting themselves, not a
    /// second syringe. Counting it as a double dose would raise an alarm in a
    /// consulting room over nothing.
    func testACorrectionIsNotADoubleDose() {
        let med = medication()
        let logs = [
            DoseLogSnapshot(
                medicationID: med.id,
                scheduledAt: date(2026, 3, 10, 8),
                takenAt: date(2026, 3, 10, 8, 5),
                status: .skipped
            ),
            DoseLogSnapshot(
                medicationID: med.id,
                scheduledAt: date(2026, 3, 10, 8),
                takenAt: date(2026, 3, 10, 8, 10),
                status: .given
            )
        ]
        let report = build(
            medications: [med],
            logs: logs,
            from: date(2026, 3, 10),
            to: date(2026, 3, 10),
            now: date(2026, 3, 11)
        )
        XCTAssertEqual(report.given, 1)
        XCTAssertEqual(report.duplicates, 0)
    }

    // MARK: Periods and shape

    func testEveryDayOfThePeriodAppearsEvenWhenNothingHappened() {
        let med = medication()
        let report = build(
            medications: [med],
            logs: [],
            from: date(2026, 3, 8),
            to: date(2026, 3, 10),
            now: date(2026, 3, 11)
        )
        XCTAssertEqual(report.days.count, 3)
        XCTAssertEqual(report.planned, 6)
    }

    func testAMedicationWithNothingDueIsLeftOutOfTheTable() {
        let dosed = medication(name: "Amoxicillin")
        let unused = MedicationSnapshot(id: UUID(), name: "Vitamin D", rules: [])
        let report = build(
            medications: [dosed, unused],
            logs: [],
            from: date(2026, 3, 10),
            to: date(2026, 3, 10),
            now: date(2026, 3, 11)
        )
        XCTAssertEqual(report.tallies.map(\.name), ["Amoxicillin"])
    }

    func testAnEmptyPeriodIsReportedAsEmptyRatherThanAsPerfectAdherence() {
        let report = build(
            medications: [],
            logs: [],
            from: date(2026, 3, 10),
            to: date(2026, 3, 10),
            now: date(2026, 3, 11)
        )
        XCTAssertTrue(report.isEmpty)
        XCTAssertEqual(report.planned, 0)
        XCTAssertNil(report.tallies.first?.recordedShare)
    }

    // MARK: The PDF

    func testThePDFIsProducedAndLooksLikeAPDF() throws {
        let med = medication()
        let report = build(
            medications: [med],
            logs: [
                DoseLogSnapshot(
                    medicationID: med.id,
                    scheduledAt: date(2026, 3, 10, 8),
                    takenAt: date(2026, 3, 10, 8, 5),
                    personName: "Frank",
                    note: "with breakfast"
                )
            ],
            from: date(2026, 3, 10),
            to: date(2026, 3, 10),
            now: date(2026, 3, 11)
        )
        let data = ReportPDF.data(for: report)
        XCTAssertGreaterThan(data.count, 1000, "An empty PDF would still have a header")
        XCTAssertEqual(data.prefix(4), Data("%PDF".utf8))
    }

    func testTheFilenameCarriesTheChildAndThePeriod() {
        let report = build(
            medications: [],
            logs: [],
            from: date(2026, 3, 8),
            to: date(2026, 3, 10),
            now: date(2026, 3, 11)
        )
        // The same zone the dates were built in. Without this the test asks
        // one calendar for a day and another for its name, which is the very
        // thing the function now pins down.
        let name = ReportPDF.filename(for: report, timeZone: calendar.timeZone)
        XCTAssertTrue(name.contains("Mia"), name)
        XCTAssertTrue(name.contains("2026-03-08"), name)
        XCTAssertTrue(name.hasSuffix(".pdf"), name)
    }
}

private extension DoseReport.Report {
    /// Reads better in the assertion than the double comparison it stands for.
    var recordedShareIsZero: Bool { tallies.first?.recordedShare == 0 }
}

// MARK: - Midnight

/// The Today screen keeps the day it was opened on. Left alone, an app opened
/// yesterday evening and picked up over breakfast still shows yesterday — and
/// somebody would tick off the previous day's doses believing they were today's.
/// That is the app handing over the exact mistake it exists to prevent, so the
/// rule that decides when the view follows midnight is worth pinning down.
final class MidnightRolloverTests: XCTestCase {

    private var calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }()

    private func day(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day))!
    }

    private func rolled(selected: Date, lastKnownToday: Date, now: Date) -> Date {
        TodayView.dayAfterMidnight(
            selected: selected,
            lastKnownToday: lastKnownToday,
            now: now,
            calendar: calendar
        )
    }

    func testSomebodyLookingAtTodayIsCarriedOverMidnight() {
        let yesterday = day(2026, 3, 10)
        XCTAssertEqual(
            rolled(selected: yesterday, lastKnownToday: yesterday, now: day(2026, 3, 11)),
            day(2026, 3, 11)
        )
    }

    func testSomebodyWhoPagedBackOnPurposeIsLeftWhereTheyWere() {
        XCTAssertEqual(
            rolled(selected: day(2026, 3, 5), lastKnownToday: day(2026, 3, 10), now: day(2026, 3, 11)),
            day(2026, 3, 5),
            "Paging back to Tuesday and switching apps must not silently jump the view forward"
        )
    }

    func testNothingMovesWhenTheDayHasNotChanged() {
        let today = day(2026, 3, 10)
        XCTAssertEqual(rolled(selected: today, lastKnownToday: today, now: today), today)
        XCTAssertEqual(
            rolled(selected: day(2026, 3, 5), lastKnownToday: today, now: today),
            day(2026, 3, 5)
        )
    }
}

// MARK: - Blood pressure and blood sugar

/// Two units that differ by a factor of eighteen, in a household where one
/// person may read one and another the other. A conversion that is off is not a
/// cosmetic bug — it is a wrong number in a record a doctor reads.
final class MeasurementTests: XCTestCase {

    // MARK: Blood sugar

    func testTheConversionMatchesTheFiguresPeopleKnow() {
        let mg = BloodSugarUnit.mgPerDeciliter
        // The landmarks anybody who measures knows by heart.
        XCTAssertEqual(mg.convert(90, to: .mmolPerLiter), 5.0, accuracy: 0.02)
        XCTAssertEqual(mg.convert(180, to: .mmolPerLiter), 10.0, accuracy: 0.02)
        XCTAssertEqual(BloodSugarUnit.mmolPerLiter.convert(5.5, to: .mgPerDeciliter), 99.1, accuracy: 0.1)
    }

    func testConvertingThereAndBackChangesNothing() {
        for value in [42.0, 90.0, 126.0, 300.0] {
            let there = BloodSugarUnit.mgPerDeciliter.convert(value, to: .mmolPerLiter)
            let back = BloodSugarUnit.mmolPerLiter.convert(there, to: .mgPerDeciliter)
            XCTAssertEqual(back, value, accuracy: 0.001, "\(value) did not survive the round trip")
        }
    }

    func testConvertingToItsOwnUnitLeavesTheValueAlone() {
        XCTAssertEqual(BloodSugarUnit.mgPerDeciliter.convert(110, to: .mgPerDeciliter), 110)
    }

    /// mg/dL comes off a meter whole, mmol/L is spoken to one decimal. Showing
    /// "6.10555 mmol/l" would look like precision nobody measured.
    func testEachUnitIsShownToTheDecimalsItIsReadTo() {
        XCTAssertEqual(BloodSugarUnit.mgPerDeciliter.format(110), "110 mg/dl")
        XCTAssertEqual(BloodSugarUnit.mmolPerLiter.format(6.1055), "6.1 mmol/l")
    }

    func testBothUnitsAreShownSoNobodyHasToConvertInTheirHead() {
        let text = BloodSugarUnit.mgPerDeciliter.descriptionWithConversion(110)
        XCTAssertTrue(text.hasPrefix("110 mg/dl"), "The figure that was read comes first: \(text)")
        XCTAssertTrue(text.contains("6.1 mmol/l"), text)
    }

    func testAStoredUnitIsRecognisedAgainWhateverTheSpacingOrCase() {
        XCTAssertEqual(BloodSugarUnit.from(unitString: "mg/dl"), .mgPerDeciliter)
        XCTAssertEqual(BloodSugarUnit.from(unitString: " MMOL/L "), .mmolPerLiter)
        XCTAssertNil(BloodSugarUnit.from(unitString: "°C"))
        XCTAssertNil(BloodSugarUnit.from(unitString: nil))
    }

    // MARK: Blood pressure

    func testBloodPressureReadsAsPeopleSayIt() {
        XCTAssertEqual(BloodPressure.description(systolic: 120, diastolic: 80), "120/80")
    }

    func testBloodPressureIsShownWhole() {
        // A cuff reading 118.6 does not exist; the decimal would be noise.
        XCTAssertEqual(BloodPressure.description(systolic: 118.6, diastolic: 79.4), "119/79")
    }

    /// The only mistake worth flagging. Everything else that looks unusual may
    /// be exactly what has to reach the doctor.
    func testTheNumbersTheWrongWayRoundAreFlagged() {
        XCTAssertTrue(BloodPressure.isReversed(systolic: 80, diastolic: 120))
        XCTAssertTrue(BloodPressure.isReversed(systolic: 90, diastolic: 90))
        XCTAssertFalse(BloodPressure.isReversed(systolic: 120, diastolic: 80))
    }

    func testAHalfFilledPairIsNotYetAMistake() {
        // Somebody is still typing. Shouting at them mid-entry teaches them to
        // ignore the warning.
        XCTAssertFalse(BloodPressure.isReversed(systolic: 0, diastolic: 80))
        XCTAssertFalse(BloodPressure.isReversed(systolic: 120, diastolic: 0))
    }

    /// A low pressure in a small child is exactly what must reach the doctor,
    /// so the range warns and never refuses.
    func testAChildsLowPressureIsStillInsideThePlausibleRange() {
        XCTAssertTrue(BloodPressure.plausibleSystolic.contains(75))
        XCTAssertTrue(BloodPressure.plausibleDiastolic.contains(40))
    }

    // MARK: Shapes

    func testEachCategoryAsksForTheRightKindOfNumber() {
        XCTAssertEqual(EventCategory.bloodPressure.measurementShape, .bloodPressure)
        XCTAssertEqual(EventCategory.bloodSugar.measurementShape, .bloodSugar)
        XCTAssertEqual(EventCategory.fever.measurementShape, .single(defaultUnit: "°C"))
        XCTAssertEqual(EventCategory.note.measurementShape, .single(defaultUnit: nil))
    }

    func testTheNewCategoriesKeepTheirStoredNumbers() {
        // Raw values are what sits in the database and travels through iCloud.
        // Renumbering them would silently turn every stored fever into
        // something else.
        XCTAssertEqual(EventCategory.fever.rawValue, 0)
        XCTAssertEqual(EventCategory.note.rawValue, 4)
        XCTAssertEqual(EventCategory.bloodPressure.rawValue, 5)
        XCTAssertEqual(EventCategory.bloodSugar.rawValue, 6)
    }

    func testAnUnknownCategoryFallsBackToANoteRatherThanCrashing() {
        // An older build reading an event written by a newer one.
        XCTAssertNil(EventCategory(rawValue: 99))
    }
}

// MARK: - Seizures

/// A seizure diary is read by a neurologist, and the two things they look for
/// are which kind and how long. Both have to survive storage, iCloud and a
/// future version of the app unchanged.
final class SeizureTests: XCTestCase {

    /// The codes sit in the database and travel through iCloud. Changing one
    /// would silently turn every recorded atypical absence into something else,
    /// and nothing would fail loudly enough to notice.
    func testTheStoredCodesNeverChange() {
        XCTAssertEqual(SeizureType.atypicalAbsence.rawValue, "atypical-absence")
        XCTAssertEqual(SeizureType.tonicClonic.rawValue, "tonic-clonic")
        XCTAssertEqual(SeizureType.focalImpairedAwareness.rawValue, "focal-impaired-awareness")
        XCTAssertEqual(SeizureType.tonic.rawValue, "tonic")
        XCTAssertEqual(SeizureType.unknown.rawValue, "unknown")
    }

    func testEveryKindAppearsInExactlyOneGroup() {
        let grouped = SeizureType.Group.allCases.flatMap(\.types)
        XCTAssertEqual(
            Set(grouped), Set(SeizureType.allCases),
            "A kind missing from every group would be invisible in the picker"
        )
        XCTAssertEqual(grouped.count, SeizureType.allCases.count, "A kind is listed twice")
    }

    func testACodeIsRecognisedAgainAfterStorage() {
        XCTAssertEqual(SeizureType.from(code: "atypical-absence"), .atypicalAbsence)
        XCTAssertEqual(SeizureType.from(code: " tonic-clonic "), .tonicClonic)
        XCTAssertNil(SeizureType.from(code: nil))
        // An entry written by a future version with a kind this build does not
        // know. Better an event without a kind than a crash.
        XCTAssertNil(SeizureType.from(code: "gelastic"))
    }

    // MARK: Duration

    func testShortSeizuresReadInSeconds() {
        XCTAssertEqual(SeizureDuration.description(seconds: 8), "8 s")
        XCTAssertEqual(SeizureDuration.description(seconds: 45), "45 s")
    }

    /// Nobody says "one hundred and thirty-five seconds".
    func testLongerSeizuresReadInMinutes() {
        XCTAssertEqual(SeizureDuration.description(seconds: 60), "1:00 min")
        XCTAssertEqual(SeizureDuration.description(seconds: 135), "2:15 min")
        XCTAssertEqual(SeizureDuration.description(seconds: 605), "10:05 min")
    }

    func testASeizureAsksForAKindAndADuration() {
        XCTAssertEqual(EventCategory.seizure.measurementShape, .seizure)
        XCTAssertEqual(EventCategory.seizure.rawValue, 7)
        XCTAssertTrue(EventCategory.seizure.startsWithMeasurement)
    }
}

// MARK: - Oxygen saturation

/// One number, one unit, and one bound. The interesting decision is what is
/// *not* checked: a saturation of 82 is not a typo to argue with, it is the
/// reason somebody reached for the app.
final class OxygenSaturationTests: XCTestCase {

    func testOnlyAPhysicallyImpossibleReadingIsFlagged() {
        XCTAssertTrue(OxygenSaturation.isImpossible(percent: 101))
        XCTAssertTrue(OxygenSaturation.isImpossible(percent: 981))
        XCTAssertFalse(OxygenSaturation.isImpossible(percent: 100))
        XCTAssertFalse(OxygenSaturation.isImpossible(percent: 98))
    }

    func testALowSaturationIsAcceptedWithoutArgument() {
        // The value a parent is writing down at three in the morning. An app
        // that questioned it would teach them to type something else.
        XCTAssertFalse(OxygenSaturation.isImpossible(percent: 82))
        XCTAssertFalse(OxygenSaturation.isImpossible(percent: 70))
    }

    /// Pulse oximeters read whole numbers; a decimal would claim a precision
    /// the device does not have.
    func testItReadsAsAWholePercentage() {
        XCTAssertEqual(OxygenSaturation.description(percent: 98), "98 %")
        XCTAssertEqual(OxygenSaturation.description(percent: 97.6), "98 %")
    }

    func testTheUnitIsFixedRatherThanTypedByHand() {
        XCTAssertEqual(EventCategory.oxygenSaturation.measurementShape, .fixedUnit("%"))
        XCTAssertEqual(EventCategory.oxygenSaturation.rawValue, 8)
        XCTAssertTrue(EventCategory.oxygenSaturation.startsWithMeasurement)
    }

    /// Every category has to answer this, or the editor has no fields to show.
    func testEveryCategoryHasAShape() {
        for category in EventCategory.allCases {
            switch category.measurementShape {
            case .single, .fixedUnit, .bloodPressure, .bloodSugar, .seizure, .noValue:
                continue
            }
        }
    }
}

// MARK: - Held invitations

/// An invitation that could not be taken on the first attempt is kept and
/// retried on later launches, because the alternative is asking somebody to
/// find a link in a chat weeks later. Nobody finds it.
///
/// Only the shelf-life rule is checked here: `CKShare.Metadata` cannot be built
/// outside CloudKit, so the archiving itself has no seam a unit test can reach.
final class HeldInvitationTests: XCTestCase {

    func testAFreshInvitationIsRetried() {
        let now = Date()
        XCTAssertTrue(
            PersistenceController.isInvitationWorthRetrying(
                firstSeen: now.addingTimeInterval(-60), now: now
            )
        )
    }

    func testAnInvitationIsStillRetriedAfterWeeks() {
        // The case this exists for: the app could not take it, and the phone
        // was not opened again for a fortnight.
        let now = Date()
        XCTAssertTrue(
            PersistenceController.isInvitationWorthRetrying(
                firstSeen: now.addingTimeInterval(-14 * 24 * 60 * 60), now: now
            )
        )
    }

    /// Retrying forever would keep an error on screen for something nobody can
    /// fix from that side; the owner can send the link again instead.
    func testAnInvitationThatHasFailedForAMonthIsGivenUpOn() {
        let now = Date()
        let old = now.addingTimeInterval(-PersistenceController.invitationShelfLife - 1)
        XCTAssertFalse(
            PersistenceController.isInvitationWorthRetrying(firstSeen: old, now: now)
        )
    }

    func testTheBoundaryItselfStillCounts() {
        let now = Date()
        let exactly = now.addingTimeInterval(-PersistenceController.invitationShelfLife + 1)
        XCTAssertTrue(
            PersistenceController.isInvitationWorthRetrying(firstSeen: exactly, now: now)
        )
    }
}

// MARK: - Reading medications by fetch rather than through the relationship

/// From the device: a medication named minutes earlier still read "Unnamed
/// medication" in the extra-dose menu, and the real name appeared only later,
/// when something unrelated redrew the screen.
///
/// The cause was not the name and not iCloud. The menu read
/// `patient.activeMedications`, and the screen's fetch request was over
/// `Patient` — which is republished when a patient changes, not when one of
/// its medications does. The screens fetch medications now, so these tests
/// hold the two properties that swap depends on: the same order within a
/// child, and the same membership.
final class MedicationFetchTests: XCTestCase {

    private func fetch(_ context: NSManagedObjectContext) throws -> [Medication] {
        let request = NSFetchRequest<Medication>(entityName: "Medication")
        request.sortDescriptors = Medication.displayOrder
        return try context.fetch(request)
    }

    func testTheFetchedOrderMatchesTheRelationshipOrder() throws {
        let context = PersistenceController(inMemory: true).viewContext
        let child = Patient.makeDefault(in: context)

        // Deliberately out of order, and two of them sharing a sortOrder so
        // the name has to break the tie.
        let names = ["Paracetamol", "Lamotrigin", "Dupixent"]
        for (index, name) in names.enumerated() {
            let medication = Medication.make(in: context, patient: child)
            medication.name = name
            medication.sortOrder = index == 2 ? 0 : 1
        }

        let fetched = try fetch(context)
        XCTAssertEqual(
            fetched.map(\.displayName),
            child.activeMedications.map(\.displayName),
            "A fetch has to hand the screens the same order the relationship did"
        )
    }

    func testActiveLeavesOutTheOtherChildAndTheArchived() throws {
        let context = PersistenceController(inMemory: true).viewContext
        let mine = Patient.makeDefault(in: context)
        let sibling = Patient.makeDefault(in: context)

        let current = Medication.make(in: context, patient: mine)
        current.name = "Paracetamol"

        let stopped = Medication.make(in: context, patient: mine)
        stopped.name = "Amoxicillin"
        stopped.isArchived = true

        let theirs = Medication.make(in: context, patient: sibling)
        theirs.name = "Dupixent"

        let fetched = try fetch(context)
        XCTAssertEqual(fetched.active(for: mine).map(\.displayName), ["Paracetamol"])
        XCTAssertEqual(fetched.active(for: sibling).map(\.displayName), ["Dupixent"])
    }

    /// The menu is offered only while something can be given, and that test
    /// now runs over the fetched list rather than over the children.
    func testNothingIsOfferedWhenEverythingIsArchived() throws {
        let context = PersistenceController(inMemory: true).viewContext
        let child = Patient.makeDefault(in: context)
        let medication = Medication.make(in: context, patient: child)
        medication.name = "Paracetamol"

        XCTAssertFalse(try fetch(context).allSatisfy(\.isArchived))
        medication.isArchived = true
        XCTAssertTrue(try fetch(context).allSatisfy(\.isArchived))
    }
}

// MARK: - A different amount at a different time of day

/// From the plan: 125 mg in the morning, 75 in the evening — and the rule that
/// goes with it, which is the part that must not be wrong: changing an amount
/// may move the doses still to come and must never rewrite one already given.
final class PerTimeAmountTests: XCTestCase {

    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }()

    private func date(_ year: Int, _ month: Int, _ day: Int, _ hour: Int = 0, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: hour, minute: minute))!
    }

    private let morning = 7 * 60
    private let evening = 18 * 60

    /// 125 in the morning, 75 in the evening, standard 100.
    private func lamotrigin(id: UUID = UUID()) -> MedicationSnapshot {
        MedicationSnapshot(
            id: id,
            name: "Lamotrigin",
            doseAmount: 100,
            doseUnit: "mg",
            rules: [
                ScheduleRuleSnapshot(
                    minutesOfDay: [morning, evening],
                    amounts: [morning: 125, evening: 75]
                )
            ]
        )
    }

    // MARK: Storage

    func testTheStoredFormSurvivesTheRoundTrip() {
        let encoded = ScheduleEngine.encodeAmounts([evening: 75, morning: 125])
        XCTAssertEqual(encoded, "420=125.0,1080=75.0")
        XCTAssertEqual(ScheduleEngine.parseAmounts(encoded), [morning: 125, evening: 75])
    }

    /// A dose of nothing is not a safer reading than "no entry": both mean the
    /// standard amount applies, and only one of them can be told apart from a
    /// real 0 that somebody typed by accident.
    func testUnreadableOrEmptyEntriesAreDroppedRatherThanReadAsZero() {
        XCTAssertEqual(ScheduleEngine.parseAmounts("420=,1080=75"), [evening: 75])
        XCTAssertEqual(ScheduleEngine.parseAmounts("420=0,1080=75"), [evening: 75])
        XCTAssertEqual(ScheduleEngine.parseAmounts("nonsense"), [:])
        XCTAssertEqual(ScheduleEngine.parseAmounts(nil), [:])
        XCTAssertEqual(ScheduleEngine.encodeAmounts([:]), "")
    }

    /// The reason the amounts are keyed by minute instead of listed beside the
    /// times: the times are sorted on their way in, so a list would hand the
    /// evening's amount to the morning the first time an earlier time is added.
    func testAddingAnEarlierTimeLeavesEveryAmountWhereItWas() {
        var rule = ScheduleRuleSnapshot(
            minutesOfDay: [morning, evening],
            amounts: [morning: 125, evening: 75]
        )
        rule = ScheduleRuleSnapshot(
            minutesOfDay: [evening, 6 * 60, morning],
            amounts: rule.amounts
        )
        XCTAssertEqual(rule.minutesOfDay, [6 * 60, morning, evening])
        XCTAssertEqual(rule.amounts[morning], 125)
        XCTAssertEqual(rule.amounts[evening], 75)
        XCTAssertNil(rule.amounts[6 * 60], "A new time has no amount of its own yet")
    }

    // MARK: The plan

    func testEachTimeCarriesItsOwnAmount() {
        let plan = ScheduleEngine.dayPlan(
            medications: [lamotrigin()],
            logs: [],
            on: date(2026, 12, 5),
            calendar: calendar
        )
        XCTAssertEqual(plan.slots.map(\.plannedAmount), [125, 75])
    }

    func testATimeWithoutOneFallsBackToTheStandardAmount() {
        let medication = MedicationSnapshot(
            id: UUID(),
            name: "Lamotrigin",
            doseAmount: 100,
            doseUnit: "mg",
            rules: [ScheduleRuleSnapshot(minutesOfDay: [morning, evening], amounts: [evening: 75])]
        )
        let plan = ScheduleEngine.dayPlan(
            medications: [medication],
            logs: [],
            on: date(2026, 12, 5),
            calendar: calendar
        )
        XCTAssertEqual(plan.slots.map(\.plannedAmount), [100, 75])
    }

    /// Everything that was there before this feature: no amounts stated, every
    /// dose the same size.
    func testAMedicationWithoutPerTimeAmountsIsUnchanged() {
        let medication = MedicationSnapshot(
            id: UUID(),
            name: "Amoxicillin",
            doseAmount: 5,
            doseUnit: "ml",
            rules: [ScheduleRuleSnapshot(minutesOfDay: [morning, evening])]
        )
        let plan = ScheduleEngine.dayPlan(
            medications: [medication],
            logs: [],
            on: date(2026, 12, 5),
            calendar: calendar
        )
        XCTAssertEqual(plan.slots.map(\.plannedAmount), [5, 5])
    }

    func testTheAmountOfOneMomentCanBeAskedForDirectly() {
        let medication = lamotrigin()
        XCTAssertEqual(
            ScheduleEngine.plannedAmount(for: medication, at: date(2026, 12, 5, 18, 0), calendar: calendar),
            75
        )
        XCTAssertEqual(
            ScheduleEngine.plannedAmount(for: medication, at: date(2026, 12, 5, 7, 0), calendar: calendar),
            125
        )
        XCTAssertEqual(
            ScheduleEngine.plannedAmount(for: medication, at: date(2026, 12, 5, 13, 0), calendar: calendar),
            100,
            "A moment that is not a planned time answers with the standard amount"
        )
    }

    // MARK: What a change may and may not touch

    func testADoseAlreadyGivenKeepsWhatWasGiven() {
        let medication = lamotrigin()
        let given = DoseLogSnapshot(
            id: UUID(),
            medicationID: medication.id,
            scheduledAt: date(2026, 12, 5, 7, 0),
            takenAt: date(2026, 12, 5, 7, 5),
            status: .given,
            amountGiven: 125
        )

        // The plan is changed afterwards: the morning is 50 from now on.
        var changed = medication
        changed.rules = [
            ScheduleRuleSnapshot(minutesOfDay: [morning, evening], amounts: [morning: 50, evening: 75])
        ]

        let plan = ScheduleEngine.dayPlan(
            medications: [changed],
            logs: [given],
            on: date(2026, 12, 5),
            calendar: calendar
        )
        let slots = plan.slots
        XCTAssertEqual(slots.count, 2)
        XCTAssertEqual(slots[0].plannedAmount, 50, "The plan itself does say 50 now")
        XCTAssertEqual(slots[0].shownAmount, 125, "But 125 went into the child, and that is what the row says")
        XCTAssertEqual(slots[1].shownAmount, 75, "The evening dose is still open, so it follows the plan")
    }

    /// A skip is not a dose, so there is no amount to protect — the row goes on
    /// showing what is planned.
    func testASkippedDoseStillShowsThePlannedAmount() {
        let medication = lamotrigin()
        let skipped = DoseLogSnapshot(
            id: UUID(),
            medicationID: medication.id,
            scheduledAt: date(2026, 12, 5, 7, 0),
            takenAt: date(2026, 12, 5, 7, 5),
            status: .skipped,
            amountGiven: 0
        )
        let plan = ScheduleEngine.dayPlan(
            medications: [medication],
            logs: [skipped],
            on: date(2026, 12, 5),
            calendar: calendar
        )
        XCTAssertEqual(plan.slots[0].shownAmount, 125)
    }
}

// MARK: - Freezing the amount at the moment of the dose

/// The other half of the same rule, on the Core Data side: what is written into
/// the log when somebody ticks a dose off.
final class RecordedAmountTests: XCTestCase {

    func testRecordingADoseFreezesTheAmountOfThatVeryTime() throws {
        let controller = PersistenceController(inMemory: true)
        let context = controller.viewContext
        let patient = Patient.makeDefault(in: context)

        let medication = Medication.make(in: context, patient: patient)
        medication.name = "Lamotrigin"
        medication.doseAmount = 100
        medication.doseUnit = "mg"

        let rule = ScheduleRule.make(in: context, medication: medication)
        rule.minutes = [7 * 60, 18 * 60]
        rule.setAmount(125, forMinute: 7 * 60)
        rule.setAmount(75, forMinute: 18 * 60)

        let calendar = Calendar.current
        let today = calendar.startOfDay(for: Date())
        let eveningDose = calendar.date(byAdding: .minute, value: 18 * 60, to: today)!

        let log = DoseLog.make(
            in: context,
            medication: medication,
            scheduledAt: eveningDose,
            status: .given,
            personName: "Papa"
        )
        XCTAssertEqual(log.amountGiven, 75, "The evening dose is 75, not the medication's standard 100")

        // Raised afterwards — the dose that is already in the child must not move.
        rule.setAmount(90, forMinute: 18 * 60)
        XCTAssertEqual(log.amountGiven, 75)
    }

    func testAnExtraDoseWithNoPlannedTimeTakesTheStandardAmount() throws {
        let controller = PersistenceController(inMemory: true)
        let context = controller.viewContext
        let patient = Patient.makeDefault(in: context)
        let medication = Medication.make(in: context, patient: patient)
        medication.doseAmount = 100
        let rule = ScheduleRule.make(in: context, medication: medication)
        rule.minutes = [7 * 60]
        rule.setAmount(125, forMinute: 7 * 60)

        let log = DoseLog.make(
            in: context,
            medication: medication,
            scheduledAt: nil,
            status: .given,
            personName: "Mama"
        )
        XCTAssertEqual(log.amountGiven, 100)
    }

    func testRemovingATimeTakesItsAmountWithIt() throws {
        let controller = PersistenceController(inMemory: true)
        let context = controller.viewContext
        let patient = Patient.makeDefault(in: context)
        let medication = Medication.make(in: context, patient: patient)
        let rule = ScheduleRule.make(in: context, medication: medication)
        rule.minutes = [7 * 60, 18 * 60]
        rule.setAmount(125, forMinute: 7 * 60)
        rule.setAmount(75, forMinute: 18 * 60)

        rule.minutes = [18 * 60]
        XCTAssertEqual(rule.amounts, [18 * 60: 75], "A time that is gone must not leave its amount behind")

        // Re-added later, it starts out on the standard amount rather than on
        // whatever was once typed for that minute.
        rule.minutes = [7 * 60, 18 * 60]
        XCTAssertNil(rule.amount(forMinute: 7 * 60))
    }

    func testClearingTheFieldReturnsTheTimeToTheStandardAmount() throws {
        let controller = PersistenceController(inMemory: true)
        let context = controller.viewContext
        let patient = Patient.makeDefault(in: context)
        let medication = Medication.make(in: context, patient: patient)
        let rule = ScheduleRule.make(in: context, medication: medication)
        rule.minutes = [7 * 60]
        rule.setAmount(125, forMinute: 7 * 60)
        XCTAssertEqual(rule.amountsOfDay, "420=125.0")

        rule.setAmount(0, forMinute: 7 * 60)
        XCTAssertNil(rule.amountsOfDay, "No entry at all, so nothing syncs a zero to the other iPhone")
    }
}

// MARK: - Was Home Assistant zu sehen bekommt

/// The message is a state, not a stream of events: every send describes the
/// whole day. These tests hold what that state says, because the numbers end up
/// in automations somebody writes by hand and then stops checking.
final class HomeAssistantPayloadTests: XCTestCase {

    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }()

    private func date(_ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: 8, hour: hour, minute: minute))!
    }

    private let medicationID = UUID()

    /// Twice a day, 125 in the morning and 75 in the evening.
    private func lamotrigin() -> MedicationSnapshot {
        MedicationSnapshot(
            id: medicationID,
            name: "Lamotrigin",
            doseAmount: 100,
            doseUnit: "mg",
            rules: [
                ScheduleRuleSnapshot(
                    minutesOfDay: [7 * 60, 18 * 60],
                    amounts: [7 * 60: 125, 18 * 60: 75]
                )
            ]
        )
    }

    private func build(logs: [DoseLogSnapshot], now: Date) -> HomeAssistantPayload.Child {
        HomeAssistantPayload.build(
            children: [
                HomeAssistantPayload.ChildInput(
                    name: "Tanok",
                    medications: [lamotrigin()],
                    logs: logs
                )
            ],
            now: now,
            calendar: calendar
        ).children[0]
    }

    func testTheMorningIsGivenAndTheEveningIsStillOpen() {
        let given = DoseLogSnapshot(
            medicationID: medicationID,
            scheduledAt: date(7),
            takenAt: date(7, 5),
            status: .given,
            amountGiven: 125,
            personName: "Frank"
        )
        let child = build(logs: [given], now: date(12))

        XCTAssertEqual(child.name, "Tanok")
        XCTAssertEqual(child.given, 1)
        XCTAssertEqual(child.open, 1)
        XCTAssertEqual(child.overdue, 0)
        XCTAssertEqual(child.today.count, 2)
        XCTAssertEqual(child.today[0].state, .given)
        XCTAssertEqual(child.today[0].by, "Frank")
        XCTAssertEqual(child.today[1].state, .open)
        XCTAssertNil(child.today[1].by, "Nobody has ticked the evening off yet")
    }

    /// The amounts differ by time, and an automation that announces the wrong
    /// one is worse than one that stays quiet.
    func testEachDoseCarriesItsOwnAmount() {
        let child = build(logs: [], now: date(6))
        XCTAssertEqual(child.today.map(\.amount), ["125 mg", "75 mg"])
        XCTAssertEqual(child.next?.amount, "125 mg")
    }

    func testTheNextDoseIsTheNextOneStillToCome() {
        // Half past eight: the morning dose is open and overdue, the evening is
        // still ahead.
        let child = build(logs: [], now: date(8, 30))
        XCTAssertEqual(child.open, 2)
        XCTAssertEqual(child.overdue, 1, "The morning is past its time")
        XCTAssertEqual(child.next?.at, date(18), "Overdue has its own number; next means next")
        XCTAssertEqual(child.next?.medication, "Lamotrigin")
    }

    func testAfterTheLastDoseThereIsNoNextOne() {
        let both = [
            DoseLogSnapshot(medicationID: medicationID, scheduledAt: date(7), takenAt: date(7), status: .given, amountGiven: 125),
            DoseLogSnapshot(medicationID: medicationID, scheduledAt: date(18), takenAt: date(18), status: .given, amountGiven: 75)
        ]
        let child = build(logs: both, now: date(20))
        XCTAssertEqual(child.given, 2)
        XCTAssertEqual(child.open, 0)
        XCTAssertNil(child.next)
    }

    func testASkippedDoseIsNotCountedAsGivenAndNotAsOpen() {
        let skipped = DoseLogSnapshot(
            medicationID: medicationID,
            scheduledAt: date(7),
            takenAt: date(7, 10),
            status: .skipped
        )
        let child = build(logs: [skipped], now: date(12))
        XCTAssertEqual(child.skipped, 1)
        XCTAssertEqual(child.given, 0)
        XCTAssertEqual(child.open, 1)
    }

    /// An unplanned dose is reported, because it went into the child — but it
    /// answers no planned time, so it must not inflate "given".
    func testAnExtraDoseIsReportedSeparately() {
        let extra = DoseLogSnapshot(
            medicationID: medicationID,
            scheduledAt: nil,
            takenAt: date(22, 34),
            status: .given,
            amountGiven: 100,
            personName: "Frank"
        )
        let child = build(logs: [extra], now: date(23))
        XCTAssertEqual(child.given, 0)
        XCTAssertEqual(child.today.last?.state, .extra)
        XCTAssertEqual(child.today.last?.by, "Frank")
    }

    func testTheDosesOfTheDayComeInOrder() {
        let extra = DoseLogSnapshot(
            medicationID: medicationID,
            scheduledAt: nil,
            takenAt: date(12),
            status: .given,
            amountGiven: 100
        )
        let child = build(logs: [extra], now: date(23))
        XCTAssertEqual(child.today.map(\.at), [date(7), date(12), date(18)])
    }

    // MARK: Encoding

    /// Snake case and ISO timestamps: that is what a Home Assistant template
    /// reads, and renaming a key later silently breaks somebody's automation.
    func testTheKeysAreTheOnesTemplatesWillUse() throws {
        let body = HomeAssistantPayload.build(
            children: [
                HomeAssistantPayload.ChildInput(name: "Tanok", medications: [lamotrigin()], logs: [])
            ],
            now: date(6),
            calendar: calendar
        )
        let json = String(data: try HomeAssistantPayload.encoded(body), encoding: .utf8) ?? ""

        XCTAssertTrue(json.contains("\"sent_at\""))
        XCTAssertTrue(json.contains("\"sent_by\""))
        XCTAssertTrue(json.contains("\"children\""))
        XCTAssertTrue(json.contains("\"overdue\""))
        XCTAssertTrue(json.contains("\"next\""))
        XCTAssertTrue(json.contains("\"2026-12-08T"), "Timestamps go out as ISO 8601")
        XCTAssertFalse(json.contains("sentAt"), "Camel case would reach the templates unchanged")
    }
}

// MARK: - Die Adresse des Webhooks

final class HomeAssistantAddressTests: XCTestCase {

    /// Plain HTTP would put a child's medication plan on the wire in the clear.
    /// Home Assistant behind a reverse proxy has a real certificate, so there is
    /// nothing to give up by insisting.
    func testOnlyHttpsIsAccepted() {
        XCTAssertNotNil(HomeAssistantSettings.url(from: "https://ha.example.org/api/webhook/abc123"))
        XCTAssertNil(HomeAssistantSettings.url(from: "http://ha.example.org/api/webhook/abc123"))
        XCTAssertNil(HomeAssistantSettings.url(from: "ha.example.org/api/webhook/abc123"))
        XCTAssertNil(HomeAssistantSettings.url(from: ""))
        XCTAssertNil(HomeAssistantSettings.url(from: "   "))
    }

    func testSurroundingSpaceIsForgiven() {
        // Pasted addresses arrive with a trailing newline more often than not.
        XCTAssertNotNil(
            HomeAssistantSettings.url(from: "  https://ha.example.org/api/webhook/abc123\n")
        )
    }
}

// MARK: - Der Weg zurück aus Home Assistant

/// Home Assistant cannot write into the app — iOS does not let an app listen
/// while it is closed. It parks what was ticked off, and the app collects it.
/// These tests hold the two decisions in that path which are easy to get wrong
/// and impossible to notice when they are.
final class HomeAssistantCommandTests: XCTestCase {

    private func json(_ text: String) -> Data { text.data(using: .utf8)! }

    func testAQueuedDoseIsReadWithItsMedicationAndTime() throws {
        let commands = try HomeAssistantCommands.decode(json("""
        {"commands": [
          {"id": "c-1",
           "medication_id": "3F2504E0-4F89-41D3-9A0C-0305E82C3301",
           "scheduled_at": "2026-12-09T16:00:00Z",
           "given_at": "2026-12-09T16:04:00Z",
           "by": "Wanddisplay"}
        ]}
        """))

        XCTAssertEqual(commands.count, 1)
        let command = try XCTUnwrap(commands.first)
        XCTAssertEqual(command.id, "c-1")
        XCTAssertEqual(command.medicationId, UUID(uuidString: "3F2504E0-4F89-41D3-9A0C-0305E82C3301"))
        XCTAssertEqual(command.by, "Wanddisplay")
        XCTAssertEqual(
            command.scheduledAt,
            ISO8601DateFormatter().date(from: "2026-12-09T16:00:00Z")
        )
    }

    /// Both fields may be missing, and the app has to cope: Home Assistant does
    /// not always know who tapped, and an item completed without a timestamp is
    /// still a dose that went in.
    func testWhoAndWhenMayBeAbsent() throws {
        let commands = try HomeAssistantCommands.decode(json("""
        {"commands": [
          {"id": "c-2",
           "medication_id": "3F2504E0-4F89-41D3-9A0C-0305E82C3301",
           "scheduled_at": "2026-12-09T16:00:00Z"}
        ]}
        """))
        XCTAssertNil(commands.first?.givenAt)
        XCTAssertNil(commands.first?.by)
    }

    func testAnEmptyQueueIsNotAnError() throws {
        XCTAssertEqual(try HomeAssistantCommands.decode(json(#"{"commands": []}"#)).count, 0)
    }

    // MARK: Which outcomes end a command's life

    /// The distinction the whole queue turns on. `unavailable` means no store
    /// was open: nothing was written and nothing was lost, so the command has
    /// to survive. Everything else is final — including the two failures,
    /// because a slot that already has a dose is done, and a medication this
    /// phone does not know will not appear by waiting. Acknowledging too
    /// eagerly loses a dose; too reluctantly retries forever.
    func testOnlyAnUnavailableStoreKeepsACommandAlive() {
        XCTAssertTrue(HomeAssistantCommands.shouldAcknowledge(.recorded))
        XCTAssertTrue(HomeAssistantCommands.shouldAcknowledge(.alreadyGiven))
        XCTAssertTrue(HomeAssistantCommands.shouldAcknowledge(.unknownMedication))
        XCTAssertFalse(HomeAssistantCommands.shouldAcknowledge(.unavailable))
    }

    // MARK: Nicht weiterfragen, wenn abgewiesen

    /// From the firewall side: Home Assistant counts every rejected request as
    /// a failed login and bans the source address after a handful. Behind a
    /// reverse proxy that address is the firewall itself — one wrong token in
    /// the app would lock out the whole household, the other parent included.
    /// The app asks after every save, so it would get there in seconds.
    func testARejectedTokenStopsTheAsking() {
        XCTAssertTrue(HomeAssistantCommands.isRefusal(statusCode: 401))
        XCTAssertTrue(HomeAssistantCommands.isRefusal(statusCode: 403))
    }

    /// Everything else is a passing failure and must *not* switch collecting
    /// off: Home Assistant restarting, the firewall rebooting, no network. The
    /// next attempt is the right answer to those.
    func testAPassingFailureIsWorthAnotherTry() {
        for code in [404, 405, 500, 502, 503, 504, 200] {
            XCTAssertFalse(
                HomeAssistantCommands.isRefusal(statusCode: code),
                "\(code) is not a refusal of the token"
            )
        }
    }

    // MARK: The address of the way back

    func testCollectingNeedsAnHttpsAddress() {
        XCTAssertNotNil(HomeAssistantSettings.baseURL(from: "https://ha.example.org"))
        XCTAssertNotNil(HomeAssistantSettings.baseURL(from: "  https://ha.example.org/ \n"))
        XCTAssertNil(HomeAssistantSettings.baseURL(from: "http://ha.example.org"))
        XCTAssertNil(HomeAssistantSettings.baseURL(from: "ha.example.org"))
        XCTAssertNil(HomeAssistantSettings.baseURL(from: ""))
    }

    /// The address is copied out of the browser, and the browser is showing a
    /// dashboard. Keeping that path would build
    /// `…/lovelace/0/api/dosicrew/commands`, and Home Assistant would answer
    /// 404 — which looks exactly like a missing integration and sends somebody
    /// hunting in the wrong system.
    func testWhateverPathWasPastedIsDropped() {
        XCTAssertEqual(
            HomeAssistantSettings.baseURL(from: "https://ha.example.org/lovelace/0")?.absoluteString,
            "https://ha.example.org"
        )
        XCTAssertEqual(
            HomeAssistantSettings.baseURL(from: "https://ha.example.org/")?.absoluteString,
            "https://ha.example.org"
        )
    }

    /// A port that is not 443 belongs to the address and has to survive — the
    /// usual Home Assistant lives on 8123.
    func testAPortIsKept() {
        XCTAssertEqual(
            HomeAssistantSettings.baseURL(from: "https://ha.example.org:8123/lovelace")?.absoluteString,
            "https://ha.example.org:8123"
        )
    }
}

// MARK: - Die Nachricht nennt das Medikament eindeutig

/// The name alone was enough while the messages only went one way. For the way
/// back it is not: two children can be on the same medicine, and a dose ticked
/// off has to name exactly one of them.
final class HomeAssistantIdentityTests: XCTestCase {

    func testEveryDoseCarriesItsMedicationIdentifier() throws {
        let id = UUID()
        let medication = MedicationSnapshot(
            id: id,
            name: "Lamotrigin",
            doseAmount: 100,
            doseUnit: "mg",
            rules: [ScheduleRuleSnapshot(minutesOfDay: [7 * 60])]
        )
        let body = HomeAssistantPayload.build(
            children: [HomeAssistantPayload.ChildInput(name: "Tanok", medications: [medication], logs: [])]
        )
        XCTAssertEqual(body.children.first?.today.first?.medicationId, id)

        let json = String(data: try HomeAssistantPayload.encoded(body), encoding: .utf8) ?? ""
        XCTAssertTrue(json.contains("\"medication_id\""), "Snake case, like every other key")
    }
}

// MARK: - Woher eine Nachricht kam

/// A timestamp says when something arrived, never whether it was real. During
/// setup, test messages overwrote the live state and the wall display said
/// "nothing left today" while a dose was due — with a perfectly fresh
/// timestamp. The name of the sending phone is what tells the two apart.
final class HomeAssistantOriginTests: XCTestCase {

    private func body(sentBy: String) -> HomeAssistantPayload.Body {
        HomeAssistantPayload.build(
            children: [HomeAssistantPayload.ChildInput(name: "Tanok", medications: [], logs: [])],
            sentBy: sentBy
        )
    }

    func testTheMessageNamesThePhoneItCameFrom() throws {
        XCTAssertEqual(body(sentBy: "Frank").sentBy, "Frank")
        let json = String(data: try HomeAssistantPayload.encoded(body(sentBy: "Frank")), encoding: .utf8) ?? ""
        XCTAssertTrue(json.contains("\"sent_by\":\"Frank\""))
    }

    /// Nobody has to have filled the name in, and a missing name must not stop
    /// the message — it only means the receiving end cannot vouch for it.
    func testAnUnnamedPhoneStillSends() throws {
        XCTAssertEqual(body(sentBy: "").sentBy, "")
        XCTAssertNoThrow(try HomeAssistantPayload.encoded(body(sentBy: "")))
    }
}

// MARK: - Was morgen früh ansteht

/// From the first real morning: at seven o'clock nothing was announced and the
/// wall display said nothing was due — correctly, by its own lights. The app
/// had last sent at half past nine the evening before, when everything was
/// done, and nothing arrives between that and the first touch of the next day.
/// Home Assistant could not announce a dose it had never heard of.
///
/// The state is only known when somebody uses the app. The *plan* is known in
/// advance, so it is sent in advance.
final class UpcomingDoseTests: XCTestCase {

    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Europe/Berlin")!
        return calendar
    }()

    private func date(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute))!
    }

    private func child(now: Date) -> HomeAssistantPayload.Child {
        let medication = MedicationSnapshot(
            id: UUID(),
            name: "Lamotrigin",
            doseAmount: 100,
            doseUnit: "mg",
            rules: [
                ScheduleRuleSnapshot(
                    minutesOfDay: [7 * 60, 17 * 60],
                    amounts: [7 * 60: 125, 17 * 60: 100]
                )
            ]
        )
        return HomeAssistantPayload.build(
            children: [HomeAssistantPayload.ChildInput(name: "Tanok", medications: [medication], logs: [])],
            now: now,
            calendar: calendar
        ).children[0]
    }

    /// The whole point: late in the evening, with today finished, the message
    /// still says that something is coming at seven.
    func testTheEveningMessageAlreadyKnowsAboutTomorrowMorning() {
        let upcoming = child(now: date(10, 21, 33)).upcoming
        XCTAssertEqual(upcoming.first?.at, date(11, 7, 0))
        XCTAssertEqual(upcoming.first?.medication, "Lamotrigin")
        XCTAssertEqual(upcoming.first?.amount, "125 mg", "The morning amount, not the standard one")
    }

    /// Today's doses carry state and live in `today`. Listing them again here
    /// would invite the receiving end to count them twice.
    func testTodayIsNotRepeatedInUpcoming() {
        let child = self.child(now: date(10, 7, 1))
        XCTAssertEqual(child.today.count, 2, "Both of today's doses are in today")
        XCTAssertTrue(
            child.upcoming.allSatisfy { $0.at >= self.date(11, 0, 0) },
            "Nothing from today appears in upcoming"
        )
    }

    /// Bounded, so a medication with four daily times does not send a week of
    /// plan with every message.
    func testTheHorizonIsBounded() {
        let upcoming = child(now: date(10, 21, 33)).upcoming
        let limit = date(10, 21, 33).addingTimeInterval(HomeAssistantPayload.upcomingHorizon)
        XCTAssertTrue(upcoming.allSatisfy { $0.at <= limit })
        XCTAssertFalse(upcoming.isEmpty)
    }

    func testTheKeyIsSnakeCaseLikeTheRest() throws {
        let body = HomeAssistantPayload.build(
            children: [
                HomeAssistantPayload.ChildInput(
                    name: "Tanok",
                    medications: [
                        MedicationSnapshot(
                            id: UUID(), name: "Lamotrigin", doseAmount: 100, doseUnit: "mg",
                            rules: [ScheduleRuleSnapshot(minutesOfDay: [7 * 60])]
                        )
                    ],
                    logs: []
                )
            ],
            now: date(10, 21, 33),
            calendar: calendar
        )
        let json = String(data: try HomeAssistantPayload.encoded(body), encoding: .utf8) ?? ""
        XCTAssertTrue(json.contains("\"upcoming\""))
        XCTAssertTrue(json.contains("\"medication_id\""))
    }
}
