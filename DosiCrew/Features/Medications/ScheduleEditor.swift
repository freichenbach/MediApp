import CoreData
import SwiftUI

/// Section of `MedicationEditView` that manages the recurrence rules. Most
/// medications need a single rule with two or three times a day; a second rule
/// exists for the rarer "twice daily on weekdays, once at weekends" case.
struct ScheduleEditor: View {
    @ObservedObject var medication: Medication

    @Environment(\.managedObjectContext) private var context

    var body: some View {
        Section {
            ForEach(medication.sortedRules, id: \.objectID) { rule in
                NavigationLink {
                    ScheduleRuleEditor(rule: rule)
                } label: {
                    ScheduleRuleSummary(rule: rule)
                }
            }
            .onDelete(perform: deleteRules)

            Button {
                ScheduleRule.make(in: context, medication: medication)
            } label: {
                Label("Add schedule", systemImage: "plus")
            }
        } header: {
            Text("Schedule")
        } footer: {
            if medication.sortedRules.isEmpty {
                Text("Without a schedule this medication never appears on the Today screen.")
            } else {
                Text("Doses are worked out from these rules; nothing is stored in advance.")
            }
        }
    }

    private func deleteRules(at offsets: IndexSet) {
        let rules = medication.sortedRules
        for index in offsets where rules.indices.contains(index) {
            context.delete(rules[index])
        }
    }
}

struct ScheduleRuleSummary: View {
    @ObservedObject var rule: ScheduleRule

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(timesDescription)
                .font(.body)
                .foregroundStyle(rule.minutes.isEmpty ? Color.secondary : Color.primary)
            Text(recurrenceDescription)
                .font(.caption)
                .foregroundStyle(.secondary)
        }
    }

    /// "07:00, 18:00" while every dose is the same size, "07:00 · 125 mg,
    /// 18:00 · 75 mg" once they are not. Naming the amounts only when they
    /// differ keeps the common case short and the uncommon one unmissable.
    private var timesDescription: String {
        guard !rule.minutes.isEmpty else { return String(localized: "No times set") }
        guard !rule.amounts.isEmpty else { return ScheduleSummary.times(rule.minutes) }
        return ScheduleSummary.timesWithAmounts(
            rule.minutes,
            amounts: rule.amounts,
            standard: rule.medication?.doseAmount ?? 0,
            unit: rule.medication?.doseUnit ?? ""
        )
    }

    private var recurrenceDescription: String {
        switch rule.recurrenceEnum {
        case .daily:
            return String(localized: "Every day")
        case .everyNDays:
            return String(localized: "Every \(Int(rule.intervalDays)) days")
        case .weekdays:
            let names = ScheduleSummary.weekdayNames(rule.weekdaySet)
            return names.isEmpty ? String(localized: "No weekdays selected") : names
        }
    }
}

struct ScheduleRuleEditor: View {
    @ObservedObject var rule: ScheduleRule

    @Environment(\.managedObjectContext) private var context
    @State private var newTime = Calendar.current.date(bySettingHour: 8, minute: 0, second: 0, of: Date()) ?? Date()

    /// What is in the amount fields while they are being typed in.
    ///
    /// Kept beside the rule rather than read back out of it: a field bound
    /// straight through would lose "0." the moment it parses to nothing, and
    /// the decimal point could never be typed.
    @State private var amountTexts: [Int: String] = [:]

    private let calendar = Calendar.current

    var body: some View {
        Form {
            Section {
                ForEach(rule.minutes, id: \.self) { minute in
                    HStack(spacing: 8) {
                        Image(systemName: "clock")
                            .foregroundStyle(.secondary)
                        Text(timeLabel(for: minute))
                        Spacer(minLength: 8)
                        TextField(standardAmountText, text: amountText(for: minute))
                            .keyboardType(.decimalPad)
                            .multilineTextAlignment(.trailing)
                            .frame(maxWidth: 70)
                        if !unitLabel.isEmpty {
                            Text(unitLabel)
                                .foregroundStyle(.secondary)
                        }
                        Button {
                            remove(minute)
                        } label: {
                            Image(systemName: "minus.circle.fill")
                                .foregroundStyle(.red)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(Text("Remove time"))
                    }
                }

                HStack {
                    DatePicker("Add a time", selection: $newTime, displayedComponents: .hourAndMinute)
                    Button("Add", action: addTime)
                        .buttonStyle(.bordered)
                }
            } header: {
                Text("Times of day")
            } footer: {
                Text("Each time becomes one line to tick off on the Today screen. The amount only needs filling in where it differs from the standard — 125 in the morning, 75 in the evening. Changing it applies to the doses still to come; what has already been ticked off keeps what was given.")
            }
            .onAppear(perform: loadAmounts)

            Section("Repeat") {
                Picker("Repeat", selection: Binding(
                    get: { rule.recurrenceEnum },
                    set: { rule.recurrenceEnum = $0 }
                )) {
                    ForEach(Recurrence.allCases) { option in
                        Text(option.label).tag(option)
                    }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            }

            if rule.recurrenceEnum == .everyNDays {
                Section {
                    Stepper(
                        value: Binding(
                            get: { Int(rule.intervalDays) },
                            set: { rule.intervalDays = Int16(clamping: max(1, $0)) }
                        ),
                        in: 1...30
                    ) {
                        Text("Every \(Int(rule.intervalDays)) days")
                    }
                    DatePicker(
                        "Counting from",
                        selection: Binding(
                            get: { rule.startDate ?? Date() },
                            set: { rule.startDate = calendar.startOfDay(for: $0) }
                        ),
                        displayedComponents: .date
                    )
                } footer: {
                    Text("The interval is counted from this day.")
                }
            }

            if rule.recurrenceEnum == .weekdays {
                Section("Weekdays") {
                    weekdayPicker
                }
            }
        }
        .navigationTitle("Schedule")
        .navigationBarTitleDisplayMode(.inline)
    }

    private var weekdayPicker: some View {
        let symbols = calendar.shortWeekdaySymbols
        // Respect the user's first day of week rather than always starting on Sunday.
        let order = (0..<7).map { (calendar.firstWeekday - 1 + $0) % 7 + 1 }
        return HStack(spacing: 6) {
            ForEach(order, id: \.self) { weekday in
                let selected = rule.weekdaySet.contains(weekday)
                Button {
                    toggle(weekday)
                } label: {
                    Text(symbols.indices.contains(weekday - 1) ? symbols[weekday - 1] : "?")
                        .font(.caption.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 34)
                        .background(selected ? Color.accentColor : Color.secondary.opacity(0.15))
                        .foregroundStyle(selected ? Color.white : Color.primary)
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    // MARK: Amounts

    /// The medication's standard amount, shown as the placeholder so an empty
    /// field reads as "the usual" rather than as "nothing".
    private var standardAmountText: String {
        DecimalText.text(for: rule.medication?.doseAmount ?? 0)
    }

    private var unitLabel: String {
        let unit = (rule.medication?.doseUnit ?? "").trimmingCharacters(in: .whitespaces)
        return unit.isEmpty ? "" : DoseUnit.localizedName(for: unit)
    }

    private func loadAmounts() {
        guard amountTexts.isEmpty else { return }
        amountTexts = rule.amounts.mapValues { DecimalText.text(for: $0) }
    }

    private func amountText(for minute: Int) -> Binding<String> {
        Binding(
            get: { amountTexts[minute] ?? "" },
            set: { typed in
                amountTexts[minute] = typed
                // An emptied field is not a dose of zero: it means this time
                // takes the medication's standard amount again.
                rule.setAmount(DecimalText.value(of: typed), forMinute: minute)
            }
        )
    }

    // MARK: Actions

    private func timeLabel(for minute: Int) -> String {
        let base = calendar.startOfDay(for: Date())
        guard let date = calendar.date(bySettingHour: minute / 60, minute: minute % 60, second: 0, of: base)
        else { return "\(minute / 60):\(minute % 60)" }
        return TimeText.of(date)
    }

    private func addTime() {
        let components = calendar.dateComponents([.hour, .minute], from: newTime)
        let minute = (components.hour ?? 0) * 60 + (components.minute ?? 0)
        var minutes = rule.minutes
        guard !minutes.contains(minute) else { return }
        minutes.append(minute)
        rule.minutes = minutes
    }

    private func remove(_ minute: Int) {
        rule.minutes = rule.minutes.filter { $0 != minute }
        amountTexts.removeValue(forKey: minute)
    }

    private func toggle(_ weekday: Int) {
        var weekdays = rule.weekdaySet
        if weekdays.contains(weekday) { weekdays.remove(weekday) } else { weekdays.insert(weekday) }
        rule.weekdaySet = weekdays
    }
}
