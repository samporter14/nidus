//
//  ActivityWorkReviewPage.swift
//  Nidus
//
//  Review Work: a page inside the Activity window that lists what counted as
//  Work over a range of days, each with its minutes and the rule that put it
//  there (your choice, an apps list, a website rule, a Work category, a label
//  for time away), and every saved Count as choice across all dates, whether
//  or not it has time in the range.
//
//  A change is previewed first: the new Work total for the range and what the
//  change covers (every past and future visit the subject matches). It is a
//  Count as choice like any other, so it changes Activity and never what a
//  session blocks, and the last one can be undone.
//
//  Adapted from the November 2026 review commit (146009f, never merged) and
//  the 0.8.2 outside review's plan. A one-visit exception isn't offered: the
//  categorizer reads apps and pages, not times, and every Activity view would
//  have to learn to ask it about a moment.
//

import SwiftUI

/// The last Count as change, so it can be put back.
struct CountAsUndo: Equatable {
    var subject: ActivityOverrides.Subject
    /// The choice before the change; nil when there was none.
    var previous: ActivityOverrides.Entry?
    var name: String
    /// Where it counts after the change; nil when the choice was removed.
    var group: ActivityGroup?
}

extension NidusModel {
    /// Opens in the Activity window.
    nonisolated static let workReviewPageID = "activity:work-review"

    var workReviewTitle: String { "Review \(workGroup.name)" }

    func openWorkReview() {
        host?.workspace.openSettingsPage(Self.workReviewPageID, title: workReviewTitle)
    }

    /// The name a group goes by in the review's menus and lines.
    func activityGroupName(_ group: ActivityGroup?) -> String {
        switch group {
        case .work?: return workGroup.name
        case .uncategorized?: return ActivityCategorizer.uncategorizedName
        case .category(let id)?:
            if id == ActivityCategorizer.workID { return workGroup.name }
            return categories.first { $0.id == id }?.name ?? "A removed category"
        case nil: return "its automatic rules"
        }
    }

    /// Moves one subject's Count as to `group`, or removes the choice when
    /// `group` is nil. A category that is gone changes nothing.
    func changeCountAs(_ subject: ActivityOverrides.Subject, name: String, to group: ActivityGroup?) {
        if case .category(let id)? = group, id != ActivityCategorizer.workID,
           !categories.contains(where: { $0.id == id }) { return }
        var overrides = activityOverrides
        let previous = overrides[subject]
        if let group { overrides.set(group, subject: subject, name: previous?.name ?? name) } else { overrides.remove(subject) }
        guard overrides != activityOverrides else { return }
        activityOverrides = overrides
        countAsUndo = CountAsUndo(subject: subject, previous: previous, name: previous?.name ?? name, group: group)
    }

    /// Puts the last change back as it was, then forgets it.
    func undoCountAs() {
        guard let undo = countAsUndo else { return }
        var overrides = activityOverrides
        overrides[undo.subject] = undo.previous
        activityOverrides = overrides
        countAsUndo = nil
    }

    /// One line for the Undo bar.
    func countAsUndoText(_ undo: CountAsUndo) -> String {
        guard let group = undo.group else { return "\(undo.name) follows its automatic rules again." }
        return "\(undo.name) now counts as \(activityGroupName(group))."
    }
}

/// "Moved X to Y. Undo", shown after any Count as change until the next one.
struct CountAsUndoBar: View {
    @ObservedObject var model: NidusModel

    var body: some View {
        if let undo = model.countAsUndo {
            HStack(spacing: 8) {
                Image(systemName: "arrow.uturn.backward.circle")
                    .foregroundStyle(Solanum.clayText)
                    .accessibilityHidden(true)
                Text(verbatim: model.countAsUndoText(undo))
                    .font(.solanum(.label, weight: .regular))
                    .foregroundStyle(Solanum.ink)
                    .lineLimit(2)
                Spacer(minLength: 8)
                Button("Undo", action: model.undoCountAs)
                    .controlSize(.small)
                Button { model.countAsUndo = nil } label: { Image(systemName: "xmark") }
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .accessibilityLabel("Dismiss")
            }
            .padding(.vertical, 3)
            .accessibilityElement(children: .contain)
        }
    }
}

struct ActivityWorkReviewPage: View {
    @ObservedObject var model: NidusModel
    var calendar: Calendar = .current

    enum Range: String, CaseIterable, Identifiable {
        case today, week, month
        var id: String { rawValue }
        var title: String {
            switch self {
            case .today: return "Today"
            case .week: return "Last 7 days"
            case .month: return "Last 30 days"
            }
        }
        var days: Int {
            switch self {
            case .today: return 1
            case .week: return 7
            case .month: return 30
            }
        }
        var phrase: String {
            switch self {
            case .today: return "today"
            case .week: return "in the last 7 days"
            case .month: return "in the last 30 days"
            }
        }
    }

    enum SavedOrder: String, CaseIterable, Identifiable {
        case name, recent
        var id: String { rawValue }
        var title: String { self == .name ? "A to Z" : "Recently changed" }
    }

    /// A change waiting for Apply, with what it would do.
    struct Pending: Equatable {
        var subject: ActivityOverrides.Subject
        var name: String
        var group: ActivityGroup?
        var preview: ActivityWorkReview.Preview
    }

    static let shownRows = 12

    @State private var range: Range = .week
    @State private var query = ""
    @State private var savedOrder: SavedOrder = .name
    @State private var items: [ActivityWorkReview.Item] = []
    @State private var rows: [ActivityWorkReview.Row] = []
    @State private var visitSelection: ActivityVisitSelection?
    private var total: TimeInterval { rows.reduce(0) { $0 + $1.seconds } }
    @State private var loaded = false
    @State private var showAll = false
    @State private var pending: Pending?

    private struct LoadKey: Equatable {
        var range: Range
        var dayVersion: Int
        var excluded: Set<String>
        var overrides: ActivityOverrides
        var work: FocusCategory
        var categories: [FocusCategory]
        var labels: [AwayLabel]
    }

    private var loadKey: LoadKey {
        LoadKey(range: range, dayVersion: model.controller?.activityDayVersion ?? 0, excluded: model.activityExcludedApps,
                overrides: model.activityOverrides, work: model.workGroup, categories: model.categories, labels: model.awayLabels)
    }

    var body: some View {
        let categorizer = model.activityCategorizer
        let shown = filtered(rows)
        return NidusSettingsPage {
            NidusSettingsSection {
                VStack(alignment: .leading, spacing: 5) {
                    Text(verbatim: model.workReviewTitle)
                        .font(.solanum(.display))
                        .foregroundStyle(Solanum.ink)
                    Text("Choose Visits to correct individual entries or Change rule for past and future visits. Neither affects blocking.")
                        .font(.solanum(.body))
                        .foregroundStyle(Solanum.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 4)
            } content: {
                EmptyView()
            }
            NidusSettingsCard {
                Picker("Days", selection: $range) {
                    ForEach(Range.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("Days to review")
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Solanum.inkFaint)
                    TextField("Search", text: $query, prompt: Text("Search apps, websites and projects"))
                        .textFieldStyle(.plain)
                        .accessibilityLabel("Search what counts as \(model.workGroup.name)")
                }
                Text(loaded ? "\(model.workGroup.name): \(ActivityDuration.string(total)) \(range.phrase)."
                            : "Reading \(range.phrase)\u{2026}")
                    .font(.solanum(.label))
                    .foregroundStyle(Solanum.ink)
                CountAsUndoBar(model: model)
                ActivityVisitUndoBar(model: model)
            }
            if let pending { confirmation(pending) }
            NidusSettingsSection {
                settingsSectionHeader("What counted", detail: "Longest first. Each line names the rule that decided.")
            } content: {
                NidusSettingsCard {
                    if loaded && shown.isEmpty {
                        Text(query.isEmpty ? "Nothing counted as \(model.workGroup.name) \(range.phrase)."
                                           : "Nothing here matches your search.")
                            .font(.solanum(.label, weight: .regular))
                            .foregroundStyle(Solanum.inkMuted)
                    }
                    ForEach(showAll ? shown : Array(shown.prefix(Self.shownRows))) { row in
                        reviewRow(row, categorizer: categorizer)
                    }
                    if shown.count > Self.shownRows {
                        Button(showAll ? "Show fewer" : "Show all \(shown.count)") { showAll.toggle() }
                            .buttonStyle(.plain)
                            .font(.solanum(.caption, weight: .medium))
                            .foregroundStyle(Solanum.clayText)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                    }
                }
            }
            savedChoices
            NidusSettingsCard {
                NidusControlRow(title: "\(model.workGroup.name) apps and websites",
                                infoTip: "The lists that count automatically. They also set what a Work session allows.") {
                    Button("Open settings") { model.openActivityGroupPage(ActivityCategorizer.workID) }
                }
            }
        }
        .sheet(item: $visitSelection) { ActivityVisitEditor(model: model, source: $0) }
        .onChange(of: model.activityExcludedApps) { _, _ in visitSelection = nil }
        .onChange(of: model.activityNamesEnabled) { _, _ in visitSelection = nil }
        .onChange(of: model.controller?.historyClears) { _, _ in visitSelection = nil }
        .task(id: loadKey) { await load(loadKey) }
        .onChange(of: model.activityOverrides) { _, _ in pending = nil }
        .onDisappear {
            items = []
            rows = []
            loaded = false
            pending = nil
        }
    }

    // MARK: Rows

    private func filtered(_ rows: [ActivityWorkReview.Row]) -> [ActivityWorkReview.Row] {
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        guard !words.isEmpty else { return rows }
        return rows.filter { row in
            let text = row.name + " " + (row.subject?.key ?? "") + " " + row.sample.appName
            return words.allSatisfy { text.range(of: $0, options: [.caseInsensitive, .diacriticInsensitive]) != nil }
        }
    }

    private func symbol(_ row: ActivityWorkReview.Row) -> String {
        switch row.subject {
        case .app?: return "app"
        case .site?, .domain?: return "globe"
        case .page?: return "safari"
        case .project?: return "chevron.left.forwardslash.chevron.right"
        case nil: return row.source == .visit ? "pin" : "figure.walk"
        }
    }

    private func reviewRow(_ row: ActivityWorkReview.Row, categorizer: ActivityCategorizer) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: symbol(row))
                .font(.solanum(.caption))
                .foregroundStyle(Solanum.inkFaint)
                .frame(width: 16)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(verbatim: row.name)
                        .font(.solanum(.label))
                        .foregroundStyle(Solanum.ink)
                        .lineLimit(1)
                        .truncationMode(.middle)
                    Text(verbatim: row.source.title)
                        .font(.solanum(.caption, weight: .medium))
                        .foregroundStyle(row.source == .choice ? Solanum.clayText : Solanum.inkMuted)
                }
                Text(verbatim: ActivityWorkReview.reason(row, using: categorizer))
                    .font(.solanum(.caption))
                    .foregroundStyle(Solanum.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Text(ActivityDuration.string(row.seconds))
                .font(.solanum(.caption, weight: .medium, design: .rounded))
                .foregroundStyle(Solanum.inkMuted)
                .monospacedDigit()
            if !row.recorded.isEmpty && model.tracksActivityAllDay {
                Button("Visits…") {
                    pending = nil
                    visitSelection = ActivityVisitSelection(row.recorded, work: total, scope: range.title)
                }
                .controlSize(.small)
                .help("Change selected visits without changing the rule.")
            }
            if let subject = row.subject {
                moveMenu(subject, name: row.name, current: row.group, isChoice: row.source == .choice)
            } else if row.source == .awayLabel {
                Button("Time away settings") { model.openSettings(.activity) }
                    .font(.solanum(.caption))
                    .buttonStyle(.link)
                    .help("Change how a label counts under Time away in Activity settings.")
            }
        }
        .padding(.vertical, 3)
        .accessibilityElement(children: .contain)
    }

    /// Where a subject could count instead. Picking one asks for Apply first.
    private func moveMenu(_ subject: ActivityOverrides.Subject, name: String, current: String?,
                          isChoice: Bool) -> some View {
        Menu("Change rule") {
            if current != ActivityCategorizer.workID {
                Button(model.workGroup.name) { propose(subject, name: name, to: .work) }
            }
            ForEach(model.categories.filter { $0.id != current }) { category in
                Button(category.name) { propose(subject, name: name, to: .category(category.id)) }
            }
            Divider()
            Button(ActivityCategorizer.uncategorizedName) { propose(subject, name: name, to: .uncategorized) }
            if isChoice {
                Button("Use the automatic rules") { propose(subject, name: name, to: nil) }
            }
        }
        .menuIndicator(.visible)
        .fixedSize()
        .controlSize(.small)
        .accessibilityLabel("Change where \(name) counts")
    }

    private func propose(_ subject: ActivityOverrides.Subject, name: String, to group: ActivityGroup?) {
        let preview = ActivityWorkReview.preview(items, subject: subject, name: name, to: group,
                                                 overrides: model.activityOverrides, using: model.activityCategorizer)
        pending = Pending(subject: subject, name: name, group: group, preview: preview)
    }

    private func confirmation(_ pending: Pending) -> some View {
        let change = pending.preview.change
        let sign = change < 0 ? "\u{2212}" : "+"
        return NidusSettingsCard {
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: pending.group == nil
                     ? "Let the automatic rules decide \(pending.name)?"
                     : "Count \(pending.name) as \(model.activityGroupName(pending.group))?")
                    .font(.solanum(.label, weight: .medium))
                    .foregroundStyle(Solanum.ink)
                Text(verbatim: "\(model.workGroup.name) \(range.phrase): \(ActivityDuration.string(pending.preview.before)) \u{2192} \(ActivityDuration.string(pending.preview.after))"
                     + (abs(change) >= 1 ? " (\(sign)\(ActivityDuration.string(abs(change))))" : " (no change)"))
                    .font(.solanum(.label, weight: .regular))
                    .foregroundStyle(Solanum.ink)
                    .monospacedDigit()
                Text(verbatim: ActivityWorkReview.scope(of: pending.subject, name: pending.name))
                    .font(.solanum(.caption))
                    .foregroundStyle(Solanum.inkMuted)
                    .fixedSize(horizontal: false, vertical: true)
                HStack {
                    Spacer()
                    Button("Cancel") { self.pending = nil }
                        .keyboardShortcut(.cancelAction)
                    Button("Apply") {
                        model.changeCountAs(pending.subject, name: pending.name, to: pending.group)
                        self.pending = nil
                    }
                    .keyboardShortcut(.defaultAction)
                }
                .controlSize(.small)
            }
            .padding(.vertical, 4)
        }
    }

    // MARK: Saved choices

    private var savedChoices: some View {
        let all = model.activityOverrides.items(matching: query)
        let ordered: [(subject: ActivityOverrides.Subject, entry: ActivityOverrides.Entry)]
        switch savedOrder {
        case .name: ordered = all
        case .recent:
            ordered = all.sorted { ($0.entry.savedAt ?? .distantPast) > ($1.entry.savedAt ?? .distantPast) }
        }
        return NidusSettingsSection {
            settingsSectionHeader("Saved choices",
                                  detail: "Every Count as choice, on any date, with time in this range or not.")
        } content: {
            NidusSettingsCard {
                Picker("Order", selection: $savedOrder) {
                    ForEach(SavedOrder.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("Order saved choices")
                if ordered.isEmpty {
                    Text(query.isEmpty ? "No saved choices. Use Count as on a row in Activity, or Sort uncategorized."
                                       : "No saved choice matches your search.")
                        .font(.solanum(.label, weight: .regular))
                        .foregroundStyle(Solanum.inkMuted)
                }
                ForEach(ordered, id: \.subject) { item in
                    savedRow(item.subject, entry: item.entry)
                }
            }
        }
    }

    private func savedRow(_ subject: ActivityOverrides.Subject, entry: ActivityOverrides.Entry) -> some View {
        let name = ActivityOverridesPage.subjectName((subject: subject, entry: entry))
        let when = entry.savedAt.map { "Chosen \($0.formatted(.dateTime.month(.abbreviated).day()))" }
            ?? "Chosen before 0.8.5"
        return HStack(alignment: .firstTextBaseline, spacing: 9) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: name)
                    .font(.solanum(.label))
                    .foregroundStyle(Solanum.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Text(verbatim: "\(model.activityGroupName(entry.group)) \u{00B7} \(when)")
                    .font(.solanum(.caption))
                    .foregroundStyle(Solanum.inkMuted)
            }
            Spacer(minLength: 8)
            Menu(model.activityGroupName(entry.group)) {
                Button(model.workGroup.name) { model.changeCountAs(subject, name: entry.name, to: .work) }
                ForEach(model.categories) { category in
                    Button(category.name) { model.changeCountAs(subject, name: entry.name, to: .category(category.id)) }
                }
                Button(ActivityCategorizer.uncategorizedName) {
                    model.changeCountAs(subject, name: entry.name, to: .uncategorized)
                }
                Divider()
                Button("Use the automatic rules") { model.changeCountAs(subject, name: entry.name, to: nil) }
            }
            .menuIndicator(.visible)
            .fixedSize()
            .controlSize(.small)
            .accessibilityLabel("Change where \(entry.name) counts, now \(model.activityGroupName(entry.group))")
        }
        .padding(.vertical, 2)
    }

    // MARK: Loading

    /// The range's days, as Activity counts categories from them: each second
    /// once, from a stretch or, where a day's stretches were cut short, from
    /// its totals. Today's time not yet saved is included.
    private func load(_ key: LoadKey) async {
        let recorder = model.controller?.activityRecorder
        let now = Date()
        let calendar = calendar
        var keys: [String] = []
        for back in 0..<key.range.days {
            if let day = calendar.date(byAdding: .day, value: -back, to: now) {
                keys.append(ActivityDayLog.key(for: day, calendar: calendar))
            }
        }
        guard let store = recorder?.store, var logs = await store.loadUnlessCancelled(days: keys) else {
            if recorder == nil { loaded = true }
            return
        }
        if let recorder, recorder.isRecording {
            let today = recorder.today()
            logs.removeAll { $0.day == today.day }
            logs.append(today)
        }
        let excluded = key.excluded
        let categorizer = model.activityCategorizer
        // Group once per change off the main thread. Timer ticks and search
        // reuse the result. Keep the day file's key even after travel.
        let built = await Task.detached(priority: .userInitiated) { [logs] in
            var items: [ActivityWorkReview.Item] = []
            for log in logs {
                let day = log.hiding(excluded)
                let inputs = day.categoryInputs
                items += inputs.stretches.map { ActivityWorkReview.Item($0, day: day.day) }
                items += inputs.rows.map { ActivityWorkReview.Item($0) }
                for entry in day.awayEntries where categorizer.counts(awayLabel: entry.labelID) {
                    items.append(ActivityWorkReview.Item(ActivityAway.stretch(for: entry), day: day.day))
                }
            }
            return (items, ActivityWorkReview.rows(items, using: categorizer))
        }.value
        guard !Task.isCancelled else { return }
        items = built.0
        rows = built.1
        loaded = true
    }
}
