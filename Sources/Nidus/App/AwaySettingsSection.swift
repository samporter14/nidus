//
//  AwaySettingsSection.swift
//  Nidus
//
//  Settings, in Activity: "Time away". Whether to ask "Where were you?" and
//  when, and the labels it offers: a name, a symbol and where its time counts.
//

import SwiftUI

/// What the "Ask about time away" picker says.
enum AwayChoices {
    static func askName(_ minutes: Int) -> String {
        minutes == 0 ? "Off" : "\(minutes) minutes"
    }

    /// What the line under the picker says. Off is the default, so it says
    /// where time away can still be labelled.
    static func askCaption(_ minutes: Int) -> String {
        minutes == 0
            ? "No card asks when you come back. To label time away, click an empty gap on the day in Activity."
            : "When you come back after this long, a card asks what it was. It only asks when the Mac was left inside the hours below, and never during a strict session."
    }

    /// A time of day as a date on today's calendar day, for a time picker.
    static func date(minute: Int, calendar: Calendar = .current) -> Date {
        calendar.date(byAdding: .minute, value: minute, to: calendar.startOfDay(for: Date())) ?? Date()
    }

    static func minute(of date: Date, calendar: Calendar = .current) -> Int {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
    }

    /// A label list with `label` moved by `offset` places, kept in range.
    static func moved(_ labels: [AwayLabel], id: String, by offset: Int) -> [AwayLabel] {
        guard let from = labels.firstIndex(where: { $0.id == id }) else { return labels }
        let to = min(max(0, from + offset), labels.count - 1)
        guard to != from else { return labels }
        var result = labels
        result.insert(result.remove(at: from), at: to)
        return result
    }

    /// A name as it is kept: trimmed, at most `AwayLabel.nameLimit` long.
    static func keptName(_ text: String) -> String {
        String(text.trimmingCharacters(in: .whitespacesAndNewlines).prefix(AwayLabel.nameLimit))
    }
}

struct AwaySettingsSection: View {
    @ObservedObject var model: NidusModel
    @State private var expanded: Bool
    /// A jump to this section: each new one opens it.
    var openRequest: UUID?

    /// `expanded` opens the section at once (renders).
    init(model: NidusModel, expanded: Bool = false, openRequest: UUID? = nil) {
        self.model = model
        self.openRequest = openRequest
        _expanded = State(initialValue: expanded || openRequest != nil)
    }

    var body: some View {
        section
            .onChange(of: openRequest) { _, request in if request != nil { expanded = true } }
    }

    private var section: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 14) {
                Picker("Ask about time away", selection: model.binding(\.awayAskMinutes)) {
                    ForEach(ActivityAway.thresholdChoices, id: \.self) { minutes in
                        Text(AwayChoices.askName(minutes)).tag(minutes)
                    }
                }
                Text(AwayChoices.askCaption(model.awayAskMinutes))
                    .font(.caption).foregroundStyle(.secondary)
                if model.awayAskMinutes > 0 {
                    HStack {
                        Text("Ask between")
                        Spacer()
                        timePicker("From", minute: \.startMinute)
                        Text("and").foregroundStyle(.secondary)
                        timePicker("Until", minute: \.endMinute)
                    }
                }
                Divider()
                Text("Labels").font(.callout.weight(.medium))
                ForEach(model.awayLabels) { label in
                    row(label)
                }
                HStack {
                    Button("Add label", action: add)
                        .disabled(model.awayLabels.count >= AwayLabel.maxCount)
                    Spacer()
                    Text("\(model.awayLabels.count) of \(AwayLabel.maxCount)")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Text("\"Count as\" says which category the time counts under, in Activity, targets and the widget. A time already labelled keeps its name if the label is deleted.")
                    .font(.caption).foregroundStyle(.secondary)
            }
            .padding(.top, 14)
        } label: {
            Label("Time away", systemImage: "figure.walk")
                .font(.solanum(.title, weight: .medium))
        }
        .tint(FocusPalette.clay)
    }

    private func row(_ label: AwayLabel) -> some View {
        HStack(spacing: 8) {
            NidusSymbolPicker(selection: edit(label.id, \.symbol), compact: true)
            TextField("Name", text: nameBinding(label.id))
                .labelsHidden()
                .multilineTextAlignment(.leading)
                .textFieldStyle(.roundedBorder)
                .frame(minWidth: 90)
            Picker("Count as", selection: edit(label.id, \.countAs)) {
                Text("None").tag(String?.none)
                Text(model.workGroup.name).tag(String?.some(ActivityCategorizer.workID))
                ForEach(model.categories.filter { $0.id != ActivityCategorizer.workID }) { category in
                    Text(category.name).tag(String?.some(category.id))
                }
            }
            .labelsHidden()
            .fixedSize()
            Button { move(label.id, by: -1) } label: { Image(systemName: "chevron.up") }
                .disabled(model.awayLabels.first?.id == label.id)
                .accessibilityLabel("Move \(label.name) up")
            Button { move(label.id, by: 1) } label: { Image(systemName: "chevron.down") }
                .disabled(model.awayLabels.last?.id == label.id)
                .accessibilityLabel("Move \(label.name) down")
            Button(role: .destructive) { remove(label.id) } label: { Image(systemName: "trash") }
                .accessibilityLabel("Delete \(label.name)")
        }
        .buttonStyle(.borderless)
    }

    private func timePicker(_ title: String, minute keyPath: WritableKeyPath<AwayAskingHours, Int>) -> some View {
        DatePicker(title, selection: Binding(
            get: { AwayChoices.date(minute: model.awayAskingHours[keyPath: keyPath]) },
            set: { date in
                var hours = model.awayAskingHours
                hours[keyPath: keyPath] = AwayChoices.minute(of: date)
                model.awayAskingHours = hours
            }
        ), displayedComponents: .hourAndMinute)
        .labelsHidden()
        .fixedSize()
    }

    // MARK: Editing the list

    private func edit<Value>(_ id: String, _ keyPath: WritableKeyPath<AwayLabel, Value>) -> Binding<Value> {
        Binding(
            get: { (model.awayLabels.first { $0.id == id } ?? AwayLabel(name: "", symbol: "questionmark"))[keyPath: keyPath] },
            set: { value in
                var labels = model.awayLabels
                guard let index = labels.firstIndex(where: { $0.id == id }) else { return }
                labels[index][keyPath: keyPath] = value
                model.awayLabels = labels
            }
        )
    }

    /// The name as typed; kept short, and not left empty once done.
    private func nameBinding(_ id: String) -> Binding<String> {
        Binding(
            get: { model.awayLabels.first { $0.id == id }?.name ?? "" },
            set: { text in
                var labels = model.awayLabels
                guard let index = labels.firstIndex(where: { $0.id == id }) else { return }
                labels[index].name = String(text.prefix(AwayLabel.nameLimit))
                model.awayLabels = labels
            }
        )
    }

    private func add() {
        var labels = model.awayLabels
        guard labels.count < AwayLabel.maxCount else { return }
        labels.append(AwayLabel(name: "New label", symbol: "tag"))
        model.awayLabels = labels
    }

    private func move(_ id: String, by offset: Int) {
        model.awayLabels = AwayChoices.moved(model.awayLabels, id: id, by: offset)
    }

    private func remove(_ id: String) {
        model.awayLabels = model.awayLabels.filter { $0.id != id }
    }
}
