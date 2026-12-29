//
//  ActivityVisitEditor.swift
//  Nidus
//

import SwiftUI

struct ActivityVisitUndo {
    let day: String
    let changes: [ActivityVisitChange]
}

extension NidusModel {
    func changeVisits(day: String, changes: [ActivityVisitChange], undoing: Bool = false) -> Bool {
        guard let reverse = controller?.activityRecorder.editVisits(changes, day: day, undoing: undoing) else { return false }
        activityVisitUndo = undoing ? nil : ActivityVisitUndo(day: day, changes: reverse)
        activityVisitRevision &+= 1
        if day == ActivityDayLog.key(for: Date(), calendar: .current) { refreshWidgetToday(force: true) }
        return true
    }
}

struct ActivityVisitUndoBar: View {
    @ObservedObject var model: NidusModel
    @State private var unavailable = false

    var body: some View {
        if let undo = model.activityVisitUndo {
            HStack {
                Text(undo.changes.count == 1 ? "Updated one visit" : "Updated \(undo.changes.count) visits")
                    .foregroundStyle(Solanum.inkMuted)
                Spacer()
                Button("Undo") {
                    if !model.changeVisits(day: undo.day, changes: undo.changes, undoing: true) {
                        unavailable = true
                        model.activityVisitUndo = nil
                    }
                }
                .buttonStyle(.link)
                Button("Dismiss", systemImage: "xmark") { model.activityVisitUndo = nil }
                    .labelStyle(.iconOnly)
                    .buttonStyle(.plain)
            }
            .font(.solanum(.caption))
        } else if unavailable {
            Text("That time is no longer available to undo.").font(.solanum(.caption))
                .onDisappear { unavailable = false }
        }
    }
}

/// Created only on demand. A change targets one day file at a time.
struct ActivityVisitSelection: Identifiable {
    let id = UUID()
    let byDay: [String: [ActivityVisitRecord]]
    let days: [String]
    let initial: String?
    let work: TimeInterval
    let scope: String

    init(_ visits: [ActivityVisitRecord], initial: String? = nil, work: TimeInterval, scope: String) {
        byDay = Dictionary(grouping: visits, by: \.day)
        days = byDay.keys.sorted(by: >)
        self.initial = initial
        self.work = work
        self.scope = scope
    }
}

struct ActivityVisitEditor: View {
    let model: NidusModel
    let source: ActivityVisitSelection
    let categorizer: ActivityCategorizer
    @Environment(\.dismiss) private var dismiss
    @State private var day: String
    @State private var selected: Set<String>
    @State private var choice: ActivityVisitChoice?
    @State private var part: DateInterval?
    @State private var search = ""
    @State private var unavailable = false

    init(model: NidusModel, source: ActivityVisitSelection) {
        self.model = model
        self.source = source
        let categorizer = model.activityCategorizer
        self.categorizer = categorizer
        let day = source.days.first ?? ""
        _day = State(initialValue: day)
        let visits = source.byDay[day] ?? []
        let first = source.initial ?? (visits.count == 1 ? visits.first?.id : nil)
        _selected = State(initialValue: Set([first].compactMap { $0 }))
        let visit = visits.first { $0.id == first }?.stretch
        let work = visit.map { ActivityWorkReview.isWork(categorizer.category(for: $0), using: categorizer) } ?? true
        _choice = State(initialValue: work ? .personal : .work)
    }

    var body: some View {
        let visits = source.byDay[day] ?? []
        let picked = selected.isEmpty ? [] : visits.filter { selected.contains($0.id) }.map(\.stretch)
        let visible = search.isEmpty ? visits : visits.filter { record in
            let s = record.stretch
            return [s.appName, s.site, s.title].contains { $0?.localizedCaseInsensitiveContains(search) == true }
        }
        let hiddenSelection = !search.isEmpty && visible.filter { selected.contains($0.id) }.count < selected.count
        return VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Just This Visit").font(.solanum(.display))
                Spacer()
                if source.days.count > 1 {
                    Picker("Day", selection: $day) {
                        ForEach(source.days, id: \.self) { Text(verbatim: $0).tag($0) }
                    }
                    .labelsHidden().fixedSize()
                    .onChange(of: day) { _, _ in selected = []; part = nil }
                } else {
                    Text(verbatim: day).foregroundStyle(Solanum.inkMuted)
                }
            }
            Text("Select one or more visits from this day. Your rules and blocking stay the same.")
                .font(.solanum(.body)).foregroundStyle(Solanum.inkMuted).fixedSize(horizontal: false, vertical: true)
            TextField("Find an app, site or title", text: $search)
                .textFieldStyle(.roundedBorder)
            ScrollViewReader { proxy in
                List(visible) { record in
                    row(record.stretch).id(record.id)
                }
                .listStyle(.bordered)
                .onAppear {
                    if let initial = source.initial { proxy.scrollTo(initial, anchor: .center) }
                }
                .overlay {
                    if visible.isEmpty { Text("No matching visits").foregroundStyle(Solanum.inkMuted) }
                }
            }
            .frame(minHeight: 140)
            if hiddenSelection {
                Button("Show all selected visits") { search = "" }.buttonStyle(.link)
            }
            if picked.count == 1, let visit = picked.first {
                ActivityVisitRange(visit: visit, part: $part)
            }
            Picker("Count selected time as", selection: $choice) {
                Text("Work").tag(ActivityVisitChoice.work as ActivityVisitChoice?)
                Text("Personal").tag(ActivityVisitChoice.personal as ActivityVisitChoice?)
                Text("Exclude").tag(ActivityVisitChoice.excluded as ActivityVisitChoice?)
                Text("Automatic").tag(nil as ActivityVisitChoice?)
            }
            .pickerStyle(.segmented).labelsHidden()
            Text(explanation).font(.solanum(.caption)).foregroundStyle(Solanum.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
            footer(picked, hiddenSelection: hiddenSelection)
            if unavailable {
                Text("Couldn’t apply this selection. Reopen the day to review the latest recorded time.")
                    .font(.solanum(.caption)).foregroundStyle(.red)
            }
        }
        .padding(20)
        .frame(width: 536, height: 548)
        .tint(Solanum.clayText)
    }

    private func row(_ visit: FocusActivitySegment) -> some View {
        let active = selected.contains(visit.id)
        let group = categorizer.category(for: visit)
        let name = categorizer.label(of: group).name
        return Toggle(isOn: Binding(get: { active }, set: { on in
            part = nil
            if on { selected.insert(visit.id) } else { selected.remove(visit.id) }
        })) {
            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: visit.site ?? visit.appName).font(.solanum(.label)).lineLimit(1)
                    Text(verbatim: [ActivityCallout.timeRange(visit.start, visit.end), visit.title]
                        .compactMap { $0 }.joined(separator: " · "))
                        .font(.solanum(.caption)).lineLimit(1).foregroundStyle(Solanum.inkMuted)
                }
                Spacer()
                if visit.visitChoice != nil {
                    Image(systemName: "pin.fill").help("Corrected for this visit").accessibilityLabel("Corrected")
                }
                Text(verbatim: name).lineLimit(1)
                    .foregroundStyle(ActivityWorkReview.isWork(group, using: categorizer) ? Solanum.work : Solanum.inkMuted)
                Text(ActivityDuration.string(visit.seconds)).monospacedDigit().foregroundStyle(Solanum.inkMuted)
            }
            .font(.solanum(.caption))
            .padding(.vertical, 3)
        }
        .toggleStyle(.checkbox)
    }

    private var explanation: String {
        switch choice {
        case .work: return "Count as Work even if the usual rules change."
        case .personal: return "Personal counts as neutral time."
        case .excluded: return "Leave out of category totals. The visit stays on your timeline and in raw activity."
        case nil: return "Remove corrections and use the current rules for this time."
        }
    }

    private func footer(_ visits: [FocusActivitySegment], hiddenSelection: Bool) -> some View {
        let changes = visits.filter { $0.visitChoice != choice }.map { ActivityVisitChange($0, to: choice, within: part) }
        var after = source.work
        for visit in visits where visit.visitChoice != choice {
            var proposed = visit
            proposed.visitChoice = choice
            let seconds = part?.duration ?? visit.seconds
            if ActivityWorkReview.isWork(categorizer.category(for: visit), using: categorizer) { after -= seconds }
            if ActivityWorkReview.isWork(categorizer.category(for: proposed), using: categorizer) { after += seconds }
        }
        return HStack {
            VStack(alignment: .leading, spacing: 3) {
                Text("Work · \(source.scope)").foregroundStyle(Solanum.inkMuted).font(.solanum(.caption))
                Text("\(ActivityDuration.string(source.work)) → \(ActivityDuration.string(after))")
                    .font(.solanum(.label)).monospacedDigit()
            }
            Spacer()
            Button("Cancel") { dismiss() }.keyboardShortcut(.cancelAction)
            Button(changes.count > 1 ? "Apply to \(changes.count)" : "Apply") {
                if model.changeVisits(day: day, changes: changes) { dismiss() } else { unavailable = true }
            }
            .keyboardShortcut(.defaultAction)
            .disabled(changes.isEmpty || !model.tracksActivityAllDay || unavailable || hiddenSelection)
        }
    }
}

/// Drag across one sampled interval, with keyboard-accessible start and end
/// controls for a precise adjustment. The whole visit is the default.
private struct ActivityVisitRange: View {
    let visit: FocusActivitySegment
    @Binding var part: DateInterval?

    var body: some View {
        let full = DateInterval(start: visit.start, end: visit.end)
        let range = part ?? full
        return VStack(spacing: 4) {
            HStack {
                Text("Drag to select part").foregroundStyle(Solanum.inkMuted)
                Spacer()
                Text("\(ActivityDuration.string(range.duration))").monospacedDigit()
                Button("Whole visit") { part = nil }.buttonStyle(.link).disabled(part == nil)
            }
            GeometryReader { box in
                let width = max(1, box.size.width)
                let scale = width / full.duration
                Capsule().fill(Solanum.inkMuted.opacity(0.14))
                    .overlay(alignment: .leading) {
                        Capsule().fill(Solanum.work)
                            .frame(width: max(1, range.duration * scale))
                            .offset(x: range.start.timeIntervalSince(full.start) * scale)
                    }
                    .contentShape(Rectangle())
                    .gesture(DragGesture(minimumDistance: 2).onChanged { value in
                        func date(_ x: CGFloat) -> Date {
                            full.start.addingTimeInterval(min(1, max(0, x / width)) * full.duration)
                        }
                        let a = date(value.startLocation.x), b = date(value.location.x)
                        if a != b { part = DateInterval(start: min(a, b), end: max(a, b)) }
                    })
            }
            .frame(height: 10)
            HStack {
                DatePicker("Start", selection: Binding(get: { range.start }, set: {
                    if $0 < range.end { part = DateInterval(start: $0, end: range.end) }
                }), in: full.start...range.end, displayedComponents: .hourAndMinute)
                Spacer()
                DatePicker("End", selection: Binding(get: { range.end }, set: {
                    if $0 > range.start { part = DateInterval(start: range.start, end: $0) }
                }), in: range.start...full.end, displayedComponents: .hourAndMinute)
            }.controlSize(.small)
        }
        .font(.solanum(.caption))
    }
}
