//
//  FocusHistory.swift
//  Nidus
//
//  The record of finished sessions, and the stats worked out from it. It is
//  a JSON file in Nidus's folder and never leaves the Mac; the
//  settings page says so and can clear it.
//
//  Shared by the app and its tests.
//

import Foundation

/// One finished session.
struct SessionEntry: Codable, Equatable, Sendable, Identifiable {
    var id = UUID()
    var start: Date
    var end: Date
    /// Time focused, pauses excluded.
    var focused: TimeInterval
    /// The length planned, extensions included; nil when open-ended.
    var planned: TimeInterval?
    var outcome: SessionEndReason
    var goal: String
    /// App (bundle identifier) or site (domain) to times blocked.
    var blocks: [String: Int]
    /// App to times quit.
    var quits: [String: Int]
    /// App to seconds frontmost while the session ran.
    var foreground: [String: TimeInterval]
    /// The Activity breakdown, when Activity was on; nil for legacy or untracked sessions.
    var activity: [FocusActivity]?
    /// Ordered observed intervals; nil for older or untracked sessions.
    var activitySegments: [FocusActivitySegment]?
    /// The oldest observations were dropped to keep the local file bounded.
    var activityTimelineTruncated: Bool?
    /// Display names for every key above.
    var names: [String: String]
    /// Whether the goal was finished, as answered on the wrap-up card. nil
    /// when there was no goal or no answer. Older files have none.
    var finished: Bool?

    // 0.4. Older entries have none of these and stay valid without them.

    /// The project it counted toward, and the project's name then: a project
    /// renamed or deleted since still reads as it did.
    var projectID: UUID?
    var projectName: String?
    /// The saved setup it came from.
    var setupID: UUID?
    /// Its place in a sequence run, when it was a work block of one.
    var sequenceStep: SequenceStepRef?

    /// App or site to times snoozed. Older entries have none: empty.
    var snoozeCounts: [String: Int] = [:]

    /// The entry for a session that just ended, or nil for one too short to
    /// count (started by mistake and ended at once).
    init?(ended state: SessionState, outcome: SessionEndReason) {
        let focused = state.focusedTime ?? 0
        guard focused >= SessionEntry.minimumFocus else { return nil }
        start = state.startedAt
        end = state.endedAt ?? state.startedAt.addingTimeInterval(focused)
        self.focused = focused
        planned = state.plan.duration == nil ? nil : state.budget
        self.outcome = outcome
        goal = state.plan.goal
        blocks = state.blocks
        quits = state.quitCounts
        foreground = state.foreground
        activity = state.activity
        activitySegments = state.activitySegments
        activityTimelineTruncated = state.activityTimelineTruncated
        names = state.names
        projectID = state.plan.projectID
        projectName = state.plan.projectName
        setupID = state.plan.setupID
        sequenceStep = state.plan.sequenceStep
        snoozeCounts = state.snoozeCounts
    }

    init(start: Date, end: Date, focused: TimeInterval, planned: TimeInterval?, outcome: SessionEndReason, goal: String = "",
         blocks: [String: Int] = [:], quits: [String: Int] = [:], foreground: [String: TimeInterval] = [:],
         names: [String: String] = [:], finished: Bool? = nil, projectID: UUID? = nil, projectName: String? = nil,
         activity: [FocusActivity]? = nil, activitySegments: [FocusActivitySegment]? = nil,
         activityTimelineTruncated: Bool? = nil, snoozeCounts: [String: Int] = [:]) {
        self.snoozeCounts = snoozeCounts
        self.projectID = projectID
        self.projectName = projectName
        self.finished = finished
        self.start = start
        self.end = end
        self.focused = focused
        self.planned = planned
        self.outcome = outcome
        self.goal = goal
        self.blocks = blocks
        self.quits = quits
        self.foreground = foreground
        self.activity = activity
        self.activitySegments = activitySegments
        self.activityTimelineTruncated = activityTimelineTruncated
        self.names = names
    }

    /// Nil means the session predates ordered observations. Counts cover only
    /// retained observed intervals when the bounded timeline was truncated.
    var activitySwitchCount: Int? { activitySegments.map(ActivityTimeline.switchCount) }
    var longestObservedStretch: TimeInterval? { activitySegments.map(ActivityTimeline.longestStretch) }

    static let minimumFocus: TimeInterval = 60
}

extension SessionEntry {
    /// This session as the views show it, without the apps.
    func hiding(_ apps: Set<String>) -> SessionEntry {
        guard !apps.isEmpty else { return self }
        var entry = self
        entry.activity = activity?.filter { !apps.contains($0.appID) }
        entry.activitySegments = activitySegments?.filter { !apps.contains($0.appID) }
        entry.foreground = foreground.filter { !apps.contains($0.key) }
        // An excluded app's name stays only where a block, quit or snooze
        // still names it: those are about blocking, not Activity.
        for app in apps where blocks[app] == nil && quits[app] == nil && snoozeCounts[app] == nil {
            entry.names.removeValue(forKey: app)
        }
        return entry
    }
}

extension SessionEntry {
    enum CodingKeys: String, CodingKey {
        case id, start, end, focused, planned, outcome, goal, blocks, quits, foreground, activity, activitySegments, activityTimelineTruncated, names, finished
        case projectID, projectName, setupID, sequenceStep, snoozeCounts
    }

    /// 0.3's fields as before; 0.4's each on its own, so one written wrongly
    /// is dropped and the entry, and the history around it, is kept.
    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(UUID.self, forKey: .id)
        start = try c.decode(Date.self, forKey: .start)
        end = try c.decode(Date.self, forKey: .end)
        focused = try c.decode(TimeInterval.self, forKey: .focused)
        planned = try c.decodeIfPresent(TimeInterval.self, forKey: .planned)
        outcome = try c.decode(SessionEndReason.self, forKey: .outcome)
        goal = try c.decode(String.self, forKey: .goal)
        blocks = try c.decode([String: Int].self, forKey: .blocks)
        quits = try c.decode([String: Int].self, forKey: .quits)
        foreground = try c.decode([String: TimeInterval].self, forKey: .foreground)
        activity = c.decodeTolerant([FocusActivity].self, forKey: .activity)
        activitySegments = c.decodeTolerant([FocusActivitySegment].self, forKey: .activitySegments)
        activityTimelineTruncated = c.decodeTolerant(Bool.self, forKey: .activityTimelineTruncated)
        names = try c.decode([String: String].self, forKey: .names)
        finished = try c.decodeIfPresent(Bool.self, forKey: .finished)
        projectID = c.decodeTolerant(UUID.self, forKey: .projectID)
        projectName = c.decodeTolerant(String.self, forKey: .projectName)
        setupID = c.decodeTolerant(UUID.self, forKey: .setupID)
        sequenceStep = c.decodeTolerant(SequenceStepRef.self, forKey: .sequenceStep)
        snoozeCounts = c.decodeTolerant([String: Int].self, forKey: .snoozeCounts) ?? [:]
    }
}

/// How the snooze counts read on the finish card and in the recap.
enum SnoozeSummary {
    /// "Snoozed reddit.com 4 times" or "Snoozed reddit.com 4 times, Slack 1 time":
    /// the top `limit` items, most first (ties by name). nil when nothing was
    /// snoozed.
    static func text(counts: [String: Int], names: [String: String] = [:], limit: Int = 2) -> String? {
        let top = counts.filter { $0.value > 0 }
            .map { (name: names[$0.key] ?? $0.key, count: $0.value) }
            .sorted { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }
            .prefix(limit)
        guard !top.isEmpty else { return nil }
        let items = top.map { "\($0.name) \($0.count) \($0.count == 1 ? "time" : "times")" }
        return "Snoozed " + items.joined(separator: ", ")
    }
}

/// The history file. Kept to the most recent `limit` sessions.
@MainActor
final class FocusHistory {
    struct File: Codable {
        var version = 1
        var sessions: [SessionEntry]

        init(version: Int = 1, sessions: [SessionEntry]) {
            self.version = version
            self.sessions = sessions
        }

        /// Entry by entry: one that doesn't decode is dropped, not the file.
        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            version = (try? c.decodeIfPresent(Int.self, forKey: .version)) ?? 1
            sessions = try c.decode(LossyArray<SessionEntry>.self, forKey: .sessions).elements
        }

        enum CodingKeys: String, CodingKey { case version, sessions }
    }

    nonisolated static let limit = 5000

    let url: URL
    private(set) var sessions: [SessionEntry] = []
    private let writer: HistoryFileWriter
    /// The file is there but could not be read (permissions, a sync client
    /// holding it, a disk error). Nothing is written over it until a read
    /// succeeds: saving would replace every session with this launch's.
    private(set) var awaitingRead = false

    init(url: URL, fallbackDirectory: URL? = nil) {
        self.url = url
        pendingDirectories = [url.deletingLastPathComponent()] + (fallbackDirectory.map { [$0] } ?? [])
        writer = HistoryFileWriter(url: url)
        load()
    }

    /// Caches/local.sam.nidus: somewhere to keep sessions when the folder
    /// beside the history can't be opened.
    nonisolated static var defaultFallbackDirectory: URL? {
        FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first?
            .appendingPathComponent("local.sam.nidus", isDirectory: true)
    }

    /// Reads the file. Only a file confirmed missing is an empty history. A
    /// file (or its folder) that can't be read: wait (see `awaitingRead`).
    /// A file that isn't one Nidus can read: put aside, intact, so starting
    /// empty writes over nothing. Sessions kept aside at a quit while the
    /// file couldn't be read (`pendingURLs`) are joined in by session ID.
    private func load() {
        let data: Data
        do { data = try Data(contentsOf: url) }
        catch {
            awaitingRead = !Self.isMissing(error)
            if !awaitingRead { adoptPending() }
            return
        }
        awaitingRead = false
        if let file = try? JSONDecoder().decode(File.self, from: data) {
            // Sessions recorded while the file couldn't be read come after
            // the ones it held.
            sessions = Self.merged(file.sessions, sessions)
        } else {
            Self.setAside(url)
        }
        adoptPending()
    }

    /// Whether a read failed because the file is not there: not a folder
    /// Nidus can't open, a permission, or a disk error. Those leave the
    /// history waiting, so nothing is written over what may still be there.
    nonisolated static func isMissing(_ error: Error) -> Bool {
        if let cocoa = error as? CocoaError, cocoa.code == .fileReadNoSuchFile || cocoa.code == .fileNoSuchFile {
            // A missing file reads as ENOENT; a folder Nidus may not open
            // reads as no permission, never as no such file.
            if let posix = cocoa.userInfo[NSUnderlyingErrorKey] as? POSIXError { return posix.code == .ENOENT }
            if let underlying = cocoa.userInfo[NSUnderlyingErrorKey] as? NSError, underlying.domain == NSPOSIXErrorDomain {
                return underlying.code == Int(ENOENT)
            }
            return true
        }
        if let posix = error as? POSIXError { return posix.code == .ENOENT }
        return false
    }

    /// `kept` then whatever of `added` it doesn't hold, by session ID, kept
    /// to the limit.
    nonisolated static func merged(_ kept: [SessionEntry], _ added: [SessionEntry]) -> [SessionEntry] {
        let known = Set(kept.map(\.id))
        var all = kept + added.filter { !known.contains($0.id) }
        if all.count > limit { all.removeFirst(all.count - limit) }
        return all
    }

    // MARK: Sessions kept aside

    /// Where sessions go when Nidus quits while the history file can't be
    /// read: beside the file, and failing that in Caches (a folder Nidus
    /// can't open beside the file is the usual reason it can't be read).
    let pendingDirectories: [URL]

    /// `history.pending-<time>.json` files waiting to be joined in.
    private func pendingURLs() -> [URL] {
        let prefix = url.deletingPathExtension().lastPathComponent + ".pending-"
        return pendingDirectories.flatMap { directory -> [URL] in
            let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
            return names.filter { $0.hasPrefix(prefix) && $0.hasSuffix(".json") }.sorted()
                .map { directory.appendingPathComponent($0) }
        }
    }

    /// Joins in sessions kept aside at an earlier quit, then saves, and
    /// removes the files kept aside once that save has landed.
    private func adoptPending() {
        let files = pendingURLs()
        guard !files.isEmpty else { return }
        var adopted: [SessionEntry] = []
        var readable: [URL] = []
        for file in files {
            guard let data = try? Data(contentsOf: file),
                  let decoded = try? JSONDecoder().decode(File.self, from: data) else { continue }
            adopted += decoded.sessions
            readable.append(file)
        }
        let known = Set(sessions.map(\.id))
        let added = adopted.filter { !known.contains($0.id) }.sorted { $0.end < $1.end }
        sessions = Self.merged(sessions, added)
        writer.enqueue(.write(sessions, thenRemove: readable))
    }

    /// Something was recorded while the file couldn't be read and is held
    /// only in memory.
    private(set) var unsavedWhileAwaiting = false

    /// As Nidus quits: one more try at the file, and if it still can't be
    /// read, the sessions held in memory go to a file of their own beside it
    /// (or in Caches), never over it. The next launch that can read the file
    /// joins them in by session ID. Returns where they were kept, if anywhere.
    @discardableResult
    func preserveUnsaved(now: Date = Date()) -> URL? {
        // The file was read, but the last write to it failed (a full disk, a
        // folder made read-only since launch): what is held only here would
        // be lost at quit, so it is kept aside the same way.
        let writeFailed = !awaitingRead && writer.lastWriteFailed && !sessions.isEmpty
        guard (awaitingRead && unsavedWhileAwaiting) || writeFailed else { return nil }
        if !writeFailed {
            load()
            if !awaitingRead {
                unsavedWhileAwaiting = false
                writer.enqueue(.write(sessions))
                return nil
            }
        }
        guard let data = try? Self.encode(sessions) else { return nil }
        let name = url.deletingPathExtension().lastPathComponent + ".pending-\(Int(now.timeIntervalSince1970)).json"
        for directory in pendingDirectories {
            let file = directory.appendingPathComponent(name)
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try data.write(to: file, options: .atomic)
                return file
            } catch { continue }
        }
        return nil
    }

    deinit { writer.flush() }

    /// Renames an unreadable file to `history.unreadable-<time>.json` beside it.
    nonisolated static func setAside(_ url: URL, now: Date = Date()) {
        let stamp = Int(now.timeIntervalSince1970)
        let aside = url.deletingLastPathComponent()
            .appendingPathComponent(url.deletingPathExtension().lastPathComponent + ".unreadable-\(stamp)." + url.pathExtension)
        try? FileManager.default.moveItem(at: url, to: aside)
    }

    func append(_ entry: SessionEntry) {
        sessions.append(entry)
        if sessions.count > Self.limit { sessions.removeFirst(sessions.count - Self.limit) }
        save()
    }

    /// Takes one entry out: an early end that was taken back, so the session
    /// is recorded once, when it really ends. False when there is no such entry.
    @discardableResult
    func remove(_ id: SessionEntry.ID) -> Bool {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return false }
        sessions.remove(at: index)
        save()
        return true
    }

    /// Takes document and conversation names out of every finished session,
    /// keeping the time, apps, sites and timeline boundaries. Returns how many
    /// sessions had names. Nothing is written when none did.
    @discardableResult
    func removeActivityTitles() -> Int {
        var changed = 0
        for index in sessions.indices
        where ActivityRedaction.hasTitles(sessions[index].activity, sessions[index].activitySegments) {
            sessions[index].activity = sessions[index].activity.map(ActivityRedaction.withoutTitles)
            sessions[index].activitySegments = sessions[index].activitySegments.map(ActivityRedaction.withoutTitles)
            changed += 1
        }
        if changed > 0 { save() }
        return changed
    }

    /// Whether any finished session still holds a name.
    var hasActivityTitles: Bool {
        sessions.contains { ActivityRedaction.hasTitles($0.activity, $0.activitySegments) }
    }

    /// Records the answer to "did you finish?" for one session.
    @discardableResult
    func setFinished(_ id: SessionEntry.ID, _ finished: Bool) -> Bool {
        guard let index = sessions.firstIndex(where: { $0.id == id }) else { return false }
        sessions[index].finished = finished
        save()
        return true
    }

    /// Removes every session, the file, and the copies Nidus set aside
    /// beside it (unreadable files, sessions kept aside at a quit). Returns
    /// the files that could not be removed.
    @discardableResult
    func clear() -> [URL] {
        sessions.removeAll()
        awaitingRead = false
        unsavedWhileAwaiting = false
        writer.enqueue(.remove)
        return removeSetAsideCopies()
    }

    /// `history.unreadable-*.json` and `history.pending-*.json`, beside the
    /// file and in Caches. The files that are still there afterwards.
    private func removeSetAsideCopies() -> [URL] {
        let base = url.deletingPathExtension().lastPathComponent
        var left: [URL] = []
        for directory in pendingDirectories {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
            for name in names where name.hasSuffix(".json")
                && (name.hasPrefix(base + ".unreadable-") || name.hasPrefix(base + ".pending-")) {
                let file = directory.appendingPathComponent(name)
                do { try FileManager.default.removeItem(at: file) }
                catch CocoaError.fileNoSuchFile {}
                catch { left.append(file) }
            }
        }
        return left
    }

    private func save() {
        if awaitingRead {
            // Try the read again first; while it still fails, the new
            // sessions stay in memory, the file is left alone, and the
            // save counts as failed so it is shown and tried again.
            load()
            guard !awaitingRead else {
                unsavedWhileAwaiting = true
                outcomeHandler?(false)
                return
            }
        }
        unsavedWhileAwaiting = false
        writer.enqueue(.write(sessions))
    }

    /// The latest write of the history file failed, or sessions are waiting
    /// in memory for a file that couldn't be read.
    var saveFailed: Bool { writer.lastWriteFailed || (awaitingRead && unsavedWhileAwaiting) }

    private var outcomeHandler: (@MainActor (Bool) -> Void)?

    /// Told on the main actor after each write: whether it landed. Also told
    /// false, at once, when a save waits for a file that can't be read.
    func onSaveOutcome(_ handler: @escaping @MainActor (Bool) -> Void) {
        outcomeHandler = handler
        writer.onOutcome = { landed in
            DispatchQueue.main.async { MainActor.assumeIsolated { handler(landed) } }
        }
    }

    /// Writes the history as it is now, after a write that failed. Nothing
    /// older is queued, so a clear is never undone.
    func retrySave() {
        // Never a remove while the file is waiting to be read.
        if sessions.isEmpty, !awaitingRead { writer.enqueue(.remove) } else { save() }
    }

    /// Drain accepted edits before quitting, or before a caller needs to
    /// inspect the file itself. Session completion never waits for this.
    func flush() { writer.flush() }

    /// The file's bytes. Saving and exporting both come through here, so what
    /// "Export as JSON" writes is always what the file itself holds, and
    /// stays readable by Bench and Agent Day. `pretty` only adds line breaks
    /// and sorts the keys, for a file a person may open.
    nonisolated static func encode(_ sessions: [SessionEntry], pretty: Bool = false) throws -> Data {
        let encoder = JSONEncoder()
        if pretty { encoder.outputFormatting = [.prettyPrinted, .sortedKeys] }
        return try encoder.encode(File(sessions: sessions))
    }
}

// MARK: - Export

/// The history as files other tools can open. Pure, so the tests can pin the
/// time zone and feed it awkward goals.
enum HistoryExport {
    enum Format: CaseIterable, Sendable {
        case csv, json

        var fileExtension: String { self == .csv ? "csv" : "json" }
    }

    /// `project` is last, as 0.4 added it: the columns before it are as they
    /// were, so a sheet built on them still reads.
    static let csvColumns = ["start", "end", "planned_minutes", "focused_minutes", "completed",
                             "goal", "finished", "blocked_count", "most_blocked", "project"]

    /// One row per session, oldest first as stored, under a header row.
    /// Times carry their offset (`2026-09-28T09:15:00-07:00`) so a session
    /// means the same moment wherever the file is opened. Rows end in CRLF,
    /// as RFC 4180 has it, which also keeps a newline inside a quoted goal
    /// unambiguous.
    ///
    /// `completed` is yes only when the countdown reached zero, the same
    /// sessions the Stats page counts as completed: one that ran out while
    /// Nidus was not running is no.
    static func csv(_ sessions: [SessionEntry], timeZone: TimeZone = .current) -> String {
        let stamp = DateFormatter()
        stamp.locale = Locale(identifier: "en_US_POSIX")
        stamp.calendar = Calendar(identifier: .gregorian)
        stamp.timeZone = timeZone
        // xxx writes +hh:mm, never Z, so the offset is always visible.
        stamp.dateFormat = "yyyy-MM-dd'T'HH:mm:ssxxx"

        var lines = [csvColumns.map(field).joined(separator: ",")]
        for s in sessions {
            let cells = [
                stamp.string(from: s.start),
                stamp.string(from: s.end),
                s.planned.map(minutes) ?? "",
                minutes(s.focused),
                s.outcome == .completed ? "yes" : "no",
                s.goal,
                s.finished.map { $0 ? "yes" : "no" } ?? "",
                String(s.blocks.values.reduce(0, +)),
                mostBlocked(in: s),
                // The name the session recorded: a project renamed or deleted
                // since still reads as it did.
                s.projectName ?? "",
            ]
            lines.append(cells.map(field).joined(separator: ","))
        }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    /// The entries as the history file stores them, so what is exported can
    /// be read back by Nidus itself. Dates are the file's own, seconds since
    /// 2001; the CSV is the one with readable times.
    static func json(_ sessions: [SessionEntry]) throws -> Data {
        try FocusHistory.encode(sessions, pretty: true)
    }

    /// A field as RFC 4180 writes it: in quotes when it holds a comma, a
    /// quote or a line break, with quotes doubled. Scalars, not characters:
    /// Swift reads CR LF as one character that equals neither.
    static func field(_ value: String) -> String {
        // A goal can come from a link (`goal==1+1`): a spreadsheet must show
        // it as text, never run it as a formula.
        let value = ActivityExport.neutralized(value)
        let needsQuotes = value.unicodeScalars.contains { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }
        guard needsQuotes else { return value }
        return "\"" + value.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    /// "25", "24.5": one decimal at most, with no locale's separator.
    static func minutes(_ seconds: TimeInterval) -> String {
        let value = (seconds / 60 * 10).rounded() / 10
        return value == value.rounded() ? String(Int(value)) : String(value)
    }

    /// The most-blocked item's display name; the first alphabetically when
    /// two tie, since a dictionary has no order of its own. Empty when
    /// nothing was blocked.
    static func mostBlocked(in entry: SessionEntry) -> String {
        entry.blocks
            .filter { $0.value > 0 }
            .map { (name: entry.names[$0.key] ?? $0.key, count: $0.value) }
            .min { $0.count != $1.count ? $0.count > $1.count : $0.name < $1.name }?
            .name ?? ""
    }
}

/// Everything the Stats page shows, worked out from the sessions. Pure, so
/// the tests can pin the calendar and the day.
struct FocusStats: Equatable, Sendable {
    struct Tally: Equatable, Sendable {
        var key: String
        var name: String
        var value: Double
    }

    /// One square of the graph: a day and how long was focused on it.
    struct Day: Equatable, Sendable, Identifiable {
        var date: Date
        var focused: TimeInterval
        /// Days after today are drawn empty, not as zero.
        var isFuture: Bool
        var id: Date { date }
    }

    var sessionCount = 0
    var completedCount = 0
    var totalFocused: TimeInterval = 0
    var currentStreak = 0
    var longestStreak = 0
    var longestSession: SessionEntry?
    var mostBlocked: Tally?
    var mostQuit: Tally?
    /// The apps most in front while focusing, most first.
    var topApps: [Tally] = []
    /// Weeks of days, oldest week first; each week starts on the calendar's
    /// first weekday, so every column of the graph is one week.
    var weeks: [[Day]] = []
    var focusedThisWeek: TimeInterval = 0
    /// Sessions whose goal got an answer, and how many of those were finished.
    var goalsAnswered = 0
    var goalsFinished = 0

    var isEmpty: Bool { sessionCount == 0 }

    init() {}

    /// The streak a just-recorded session carried on, when it was the day's
    /// first and the streak is two days or more, so "day 12 in a row" is said
    /// once a day. `entry` must already be in `sessions`.
    static func streakMilestone(for entry: SessionEntry, in sessions: [SessionEntry],
                                calendar: Calendar = .current) -> Int? {
        let day = calendar.startOfDay(for: entry.start)
        let sameDay = sessions.filter { calendar.startOfDay(for: $0.start) == day }
        guard sameDay.count == 1, sameDay[0].id == entry.id else { return nil }
        let streak = FocusStats(sessions: sessions, now: entry.end, calendar: calendar, weeks: 1).currentStreak
        return streak >= 2 ? streak : nil
    }

    init(sessions: [SessionEntry], now: Date = Date(), calendar: Calendar = .current, weeks weekCount: Int = 26) {
        sessionCount = sessions.count
        completedCount = sessions.filter { $0.outcome == .completed }.count
        totalFocused = sessions.reduce(0) { $0 + $1.focused }
        longestSession = sessions.max { $0.focused < $1.focused }
        goalsAnswered = sessions.filter { $0.finished != nil }.count
        goalsFinished = sessions.filter { $0.finished == true }.count

        var byDay: [Date: TimeInterval] = [:]
        for s in sessions { byDay[calendar.startOfDay(for: s.start), default: 0] += s.focused }

        // Streaks: consecutive days with any focus. Today not yet focused
        // does not break a streak that ran to yesterday.
        let today = calendar.startOfDay(for: now)
        let focusedDays = Set(byDay.filter { $0.value > 0 }.keys)
        var day = focusedDays.contains(today) ? today : calendar.date(byAdding: .day, value: -1, to: today)!
        while focusedDays.contains(day) {
            currentStreak += 1
            day = calendar.date(byAdding: .day, value: -1, to: day)!
        }
        var run = 0
        var previous: Date?
        for d in focusedDays.sorted() {
            if let p = previous, calendar.date(byAdding: .day, value: 1, to: p) == d { run += 1 } else { run = 1 }
            longestStreak = max(longestStreak, run)
            previous = d
        }

        func top(_ pick: (SessionEntry) -> [String: Double]) -> [Tally] {
            var sums: [String: Double] = [:]
            var names: [String: String] = [:]
            for s in sessions {
                for (k, v) in pick(s) {
                    sums[k, default: 0] += v
                    if let n = s.names[k] { names[k] = n }
                }
            }
            return sums.map { Tally(key: $0.key, name: names[$0.key] ?? $0.key, value: $0.value) }
                .sorted { $0.value != $1.value ? $0.value > $1.value : $0.name < $1.name }
        }
        mostBlocked = top { $0.blocks.mapValues(Double.init) }.first
        mostQuit = top { $0.quits.mapValues(Double.init) }.first
        topApps = Array(top { $0.foreground }.prefix(3))

        // The graph: `weekCount` columns ending with the week that holds today.
        let weekStart = calendar.dateInterval(of: .weekOfYear, for: today)?.start ?? today
        let first = calendar.date(byAdding: .weekOfYear, value: -(weekCount - 1), to: weekStart)!
        weeks = (0..<weekCount).map { w in
            (0..<7).map { d in
                let date = calendar.date(byAdding: .day, value: w * 7 + d, to: first)!
                return Day(date: date, focused: byDay[date] ?? 0, isFuture: date > today)
            }
        }
        focusedThisWeek = weeks.last?.reduce(0) { $0 + $1.focused } ?? 0
    }

    /// The graph's shade for a day, 0 (none) to 4, on fixed thresholds so a
    /// square means the same thing from month to month.
    static func level(for focused: TimeInterval) -> Int {
        switch focused {
        case ..<60: return 0
        case ..<(25 * 60): return 1
        case ..<(60 * 60): return 2
        case ..<(2 * 60 * 60): return 3
        default: return 4
        }
    }
}
