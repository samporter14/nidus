//
//  ActivitySearchPage.swift
//  Nidus
//
//  Search over the days of activity kept on this Mac ("which paper was I
//  reading on Tuesday?"), and the daily lab log export. The matching is
//  ActivitySearch and the Markdown is ActivityLabLog, both in Core; this file
//  loads the days, runs them off the main actor and shows the hits.
//
//  The days are read when the page needs them and kept only while it is
//  open: they go when it closes. A new keystroke cancels the search before
//  it, and waits a moment so typing a word doesn't read the files for each
//  letter.
//

import AppKit
import SwiftUI
import UniformTypeIdentifiers

extension NidusModel {
    /// Search in the Activity window.
    nonisolated static let activitySearchPageID = "activity:search"
    /// One day in the Activity window: "activity:day:2026-12-08".
    nonisolated static let activityDayPagePrefix = "activity:day:"

    nonisolated static func activityDayPageID(_ day: String) -> String { activityDayPagePrefix + day }

    /// The day key in a day page's id; nil for any other page or a key that
    /// isn't a day.
    nonisolated static func activityDay(fromPageID id: String) -> String? {
        guard id.hasPrefix(activityDayPagePrefix) else { return nil }
        let key = String(id.dropFirst(activityDayPagePrefix.count))
        return ActivityDayStore.isDayKey(key) ? key : nil
    }

    func openActivitySearch() {
        host?.workspace.openSettingsPage(Self.activitySearchPageID, title: "Search activity")
    }

    /// Activity open on one day, over the page that asked.
    func openActivityDay(_ day: String) {
        host?.workspace.openSettingsPage(Self.activityDayPageID(day), title: "Activity")
    }

    /// Writes the day containing `day` as a Markdown lab log, through a save
    /// panel. Today's time not yet saved is included, as the CSV export does.
    func exportLabLog(day: Date = Date()) {
        // The user may switch between Activity and Settings while the log is built.
        let owner = NSApp?.keyWindow as? SettingsWindow
        let sessions = activitySessions
        let excluded = activityExcludedApps
        let recorder = controller?.activityRecorder
        let categorizer = activityCategorizer
        let calendar = Calendar.current
        let key = ActivityDayLog.key(for: day, calendar: calendar)
        let version = FocusAboutPage.bundleVersion ?? "(development build)"
        Task { @MainActor in
            var logs = await recorder?.store.load(days: [key]) ?? []
            if let recorder, recorder.isRecording {
                let today = recorder.today()
                if today.day == key {
                    logs.removeAll { $0.day == key }
                    logs.append(today)
                }
            }
            let loaded = logs
            let now = Date()
            let text = await Task.detached(priority: .userInitiated) {
                ActivityLabLog.markdown(day: day, logs: loaded, sessions: sessions, categorizer: categorizer,
                                        excluded: excluded, calendar: calendar, now: now, appVersion: version)
            }.value
            saveLabLog(Data(text.utf8), name: ActivityLabLog.fileName(for: day, calendar: calendar), owner: owner)
        }
    }

    /// Put the sheet on the originating window and write the file off the main actor.
    private func saveLabLog(_ data: Data, name: String, owner: NSWindow?) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "md") ?? .plainText]
        panel.nameFieldStringValue = name
        panel.message = "The day's sessions, categories, documents and time away, as Markdown."
        let write: @MainActor (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                let failure = await Task.detached(priority: .userInitiated) { () -> Error? in
                    do { try data.write(to: url, options: .atomic); return nil } catch { return error }
                }.value
                if let failure { NSAlert(error: failure).runModal() }
            }
        }
        if let window = owner, window.isVisible {
            panel.beginSheetModal(for: window, completionHandler: write)
        } else { write(panel.runModal()) }
    }
}

struct ActivitySearchPage: View {
    @ObservedObject var model: NidusModel
    var calendar: Calendar = .current
    /// How long typing must pause before the files are read.
    static let debounce: Duration = .milliseconds(250)

    @State private var text = ""
    @State private var range: ActivitySearch.DayRange = .all
    @State private var result = ActivitySearch.Result.empty
    @State private var searching = false
    /// The query the shown result answers, so "No matches" never shows for
    /// one still being looked up.
    @State private var answered: Request?
    /// The days read for this page, kept while it is open so each keystroke
    /// doesn't read them again. Cleared when the page goes.
    @State private var cache: (key: LoadKey, logs: [ActivityDayLog])?
    @Environment(ActivityNavigation.self) private var navigation: ActivityNavigation?
    @FocusState private var fieldFocused: Bool

    private struct LoadKey: Equatable {
        var range: ActivitySearch.DayRange
        var dayVersion: Int
        var day: String
    }

    private struct Request: Equatable {
        var text: String
        var range: ActivitySearch.DayRange
        var dayVersion: Int
        var historyVersion: Int
        var excluded: Set<String>
    }

    private var request: Request {
        Request(text: text, range: range, dayVersion: model.controller?.activityDayVersion ?? 0,
                historyVersion: model.controller?.historyVersion ?? 0, excluded: model.activityExcludedApps)
    }

    var body: some View {
        NidusSettingsPage {
            NidusSettingsSection {
                VStack(alignment: .leading, spacing: 5) {
                    Text("Search activity")
                        .font(.solanum(.display))
                        .foregroundStyle(Solanum.ink)
                    Text("Find a page, document, project, session goal or labelled time away in the days kept on this Mac. Nothing leaves it.")
                        .font(.solanum(.body))
                        .foregroundStyle(Solanum.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.top, 4)
            } content: {
                EmptyView()
            }
            NidusSettingsCard {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(Solanum.inkFaint)
                    TextField("Search", text: $text, prompt: Text("Words from a title, site, app or goal"))
                        .textFieldStyle(.plain)
                        .focused($fieldFocused)
                        .accessibilityLabel("Search activity")
                    if !text.isEmpty {
                        Button { text = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain)
                            .foregroundStyle(Solanum.inkFaint)
                            .accessibilityLabel("Clear search")
                    }
                }
                .padding(.vertical, 2)
                Picker("Days", selection: $range) {
                    ForEach(ActivitySearch.DayRange.allCases) { Text($0.title).tag($0) }
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .accessibilityLabel("Days to search")
                HStack {
                    Text(status)
                        .font(.solanum(.caption))
                        .foregroundStyle(Solanum.inkMuted)
                    Spacer()
                    Button("Export today\u{2019}s lab log\u{2026}") { model.exportLabLog() }
                        .help("Today's sessions, categories, documents and time away, as a Markdown file.")
                }
                if !model.activityNamesEnabled || !result.titlesRecorded {
                    Label("Page and window names aren\u{2019}t recorded (Keep page and window names is off under Tracking), so search looks at apps, websites, time away, highlights and session goals.",
                          systemImage: "eye.slash")
                        .font(.solanum(.caption))
                        .foregroundStyle(Solanum.inkMuted)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if !result.hits.isEmpty {
                NidusSettingsCard {
                    ForEach(result.hits) { hit in
                        ActivitySearchRow(hit: hit,
                                          showDay: { model.openActivityDay(hit.day) },
                                          exportDay: { model.exportLabLog(day: hit.start) })
                    }
                }
            }
        }
        .onAppear { fieldFocused = true }
        .onChange(of: navigation?.searchRequest) { _, _ in fieldFocused = true }
        .task(id: request) { await run(request) }
        .onDisappear {
            // Nothing searches once the page is gone, so the days read go too.
            cache = nil
            result = .empty
            answered = nil
        }
    }

    private var status: String {
        let words = ActivitySearch.Query(text)
        if words.isEmpty { return "Every word you type must match. Case and accents don\u{2019}t matter." }
        if searching || answered?.text != text || answered?.range != range { return "Searching\u{2026}" }
        switch result.total {
        case 0: return "No matches."
        case 1: return "1 match."
        default:
            return result.capped ? "Showing the newest \(result.hits.count) of \(result.total) matches."
                                 : "\(result.total) matches."
        }
    }

    private func run(_ request: Request) async {
        let query = ActivitySearch.Query(request.text)
        guard !query.isEmpty else {
            result = .empty
            answered = request
            return
        }
        // A new keystroke cancels this task before the pause is over.
        do { try await Task.sleep(for: Self.debounce) } catch { return }
        searching = true
        defer { if !Task.isCancelled { searching = false } }
        let now = Date()
        let calendar = calendar
        guard let logs = await days(for: request, now: now) else { return }
        let sessions = model.activitySessions
        let range = request.range
        let excluded = request.excluded
        let found = await Task.detached(priority: .userInitiated) {
            ActivitySearch.search(query, logs: logs, sessions: sessions, excluded: excluded, range: range,
                                  now: now, calendar: calendar)
        }.value
        guard !Task.isCancelled else { return }
        result = found
        answered = request
    }

    /// The range's days from their files, read once while the page is open,
    /// with today's time not yet saved. nil when the search was superseded.
    private func days(for request: Request, now: Date) async -> [ActivityDayLog]? {
        let recorder = model.controller?.activityRecorder
        let key = LoadKey(range: request.range, dayVersion: request.dayVersion,
                          day: ActivityDayLog.key(for: now, calendar: calendar))
        var logs: [ActivityDayLog]
        if let cache, cache.key == key {
            logs = cache.logs
        } else {
            guard let store = recorder?.store else { return [] }
            if let keys = request.range.dayKeys(now: now, calendar: calendar) {
                guard let loaded = await store.loadUnlessCancelled(days: keys) else { return nil }
                logs = loaded
            } else {
                logs = await store.loadAll()
                if Task.isCancelled { return nil }
            }
            cache = (key, logs)
        }
        if let recorder, recorder.isRecording {
            let today = recorder.today()
            logs.removeAll { $0.day == today.day }
            logs.append(today)
        }
        return logs
    }
}

/// One hit: what it was, when, for how long and where. A hit with an address
/// opens it again, as a row in Activity's lists does.
private struct ActivitySearchRow: View {
    let hit: ActivitySearch.Hit
    let showDay: () -> Void
    let exportDay: () -> Void
    @State private var hovering = false

    private var reopen: ActivityReopen? {
        guard let kept = ActivityProbe.keptURL(hit.url), let url = URL(string: kept) else { return nil }
        return .page(url)
    }

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            if let reopen {
                Button { reopen.perform() } label: { content.contentShape(Rectangle()) }
                    .buttonStyle(.plain)
                    .onHover { hovering = $0 }
                    .help("Open again")
                    .accessibilityHint("Opens the page")
            } else {
                content
            }
            Button("Show this day", action: showDay)
                .buttonStyle(.borderless)
                .font(.solanum(.caption))
                .help("Open Activity on this day")
        }
        .contextMenu {
            if let reopen { Button("Open Again") { reopen.perform() } }
            Button("Show This Day", action: showDay)
            Button("Export Lab Log for This Day\u{2026}", action: exportDay)
        }
    }

    private var symbol: String {
        switch hit.kind {
        case .activity: return hit.url == nil ? "macwindow" : "globe"
        case .session: return "scope"
        case .away: return "figure.walk"
        case .highlight: return "quote.opening"
        }
    }

    private var name: String {
        if let title = hit.title, !title.isEmpty { return title }
        if hit.kind == .session { return "Focus session" }
        return hit.site ?? hit.appName
    }

    private var details: String {
        let day = hit.start.formatted(.dateTime.weekday(.abbreviated).month(.abbreviated).day())
        var parts = [day]
        if hit.kind != .highlight {
            parts.append(hit.start.formatted(date: .omitted, time: .shortened) + "\u{2013}"
                         + hit.end.formatted(date: .omitted, time: .shortened))
            parts.append(ActivityDuration.string(hit.seconds) + (hit.kind == .session ? " focused" : ""))
        }
        switch hit.kind {
        case .activity:
            parts.append(hit.appName)
            if let site = hit.site, site != name { parts.append(site) }
        case .session:
            if let project = hit.project, !project.isEmpty { parts.append(project) }
        case .away: parts.append("Time away")
        case .highlight: parts.append("Highlight")
        }
        return parts.joined(separator: " \u{00B7} ")
    }

    private var content: some View {
        HStack(alignment: .firstTextBaseline, spacing: 9) {
            Image(systemName: symbol)
                .font(.solanum(.caption))
                .foregroundStyle(Solanum.inkFaint)
                .frame(width: 16)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: name)
                    .font(.solanum(.label))
                    .foregroundStyle(Solanum.ink)
                    .underline(hovering && reopen != nil)
                    .lineLimit(2)
                    .truncationMode(.middle)
                Text(verbatim: details)
                    .font(.solanum(.caption))
                    .foregroundStyle(Solanum.inkMuted)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }
}
