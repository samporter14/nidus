//
//  ActivityRecorder.swift
//  Nidus
//
//  All-day activity: what was in front, stretch by stretch, whether or not a
//  focus session is on. It answers events (an app comes forward, the screen
//  locks, the Mac sleeps) and otherwise sets one timer for the next moment
//  anything could change, so an unchanging afternoon costs almost nothing.
//  The only regular work is the tab or window-title read, at most every four
//  seconds while someone is typing or clicking, and only every twenty while
//  they are not (and not at all while nothing has been touched since the
//  last read).
//
//  A stretch ends when the app, site or title changes, or at idle, lock,
//  sleep, a pause or midnight. Time after the last input is not credited,
//  except during a running focus session, where reading in silence counts.
//
//  Everything from the Mac comes through `ActivityRecorderHost`, so the tests
//  run on a fake clock and fake front apps.
//

import AppKit
import CoreGraphics
import os

struct ActivityFrontApp: Equatable, Sendable {
    var id: String
    var name: String
    var pid: pid_t
    /// Has a Dock presence. Menu bar agents and panels don't count as work.
    var isRegular = true

    /// The prefix of an id made from an executable's name, for an app with no
    /// bundle identifier (a Python GUI window, a bare binary).
    static let executablePrefix = "exec:"

    /// How an app is recorded: by its bundle identifier, else by its
    /// executable's name (`exec:python3.12`), named as the system names it.
    /// nil when there is neither.
    static func identity(bundleID: String?, executable: URL?, localizedName: String?) -> (id: String, name: String)? {
        if let bundleID, !bundleID.isEmpty { return (bundleID, localizedName ?? bundleID) }
        guard let file = executable?.lastPathComponent, !file.isEmpty else { return nil }
        let id = executablePrefix + file
        return (id, localizedName.flatMap { $0.isEmpty ? nil : $0 } ?? file)
    }
}

@MainActor
protocol ActivityRecorderHost: AnyObject {
    func frontApp() -> ActivityFrontApp?
    func secondsSinceInput() -> TimeInterval
    /// Reads the tab or window title off the main actor and comes back on it.
    func probe(_ app: ActivityFrontApp, titles: Bool, completion: @escaping @MainActor (ActivityDetail?) -> Void)
    /// Replaces the one pending wake-up. nil cancels it.
    func arm(after seconds: TimeInterval?, fire: @escaping @MainActor () -> Void)
}

struct ActivityRecorderSettings: Equatable, Sendable {
    /// History, Activity and Track all day are all on, and this isn't a demo.
    var enabled = false
    var titles = false
    var excluded: Set<String> = []
    var idleCutoff: TimeInterval = ActivityRecorder.defaultIdleCutoff
    /// 0 keeps every day.
    var retentionDays = ActivityRecorder.defaultRetentionDays
    var pausedUntil: Date?
}

@MainActor
final class ActivityRecorder {
    nonisolated static let defaultIdleCutoff: TimeInterval = 5 * 60
    nonisolated static let defaultRetentionDays = 90
    /// Between reads of the front tab or title.
    nonisolated static let probeInterval: TimeInterval = 4
    /// The least between two reads started by app switches. Switching to an
    /// app reads it at once; flicking through apps must not send an event at
    /// each one, so a read that comes too soon waits out this spacing.
    /// A change of tab inside a browser has no notification, so it is still
    /// only noticed by the `probeInterval` read.
    nonisolated static let switchProbeSpacing: TimeInterval = 1
    /// While nobody has touched anything, the read is not repeated, and the
    /// recorder only looks every this often for input to start it again.
    nonisolated static let quietProbeInterval: TimeInterval = 20
    /// How soon a return from idle is noticed. There is no event for it
    /// without watching every input, which this will not do. Only the noticing
    /// is late: a stretch is back-dated to the last input, not to the poll.
    /// An app switch or a wake from sleep still reconciles at once.
    nonisolated static let idlePollInterval: TimeInterval = 30
    /// A crash loses at most this much.
    nonisolated static let saveInterval: TimeInterval = 120
    /// Passing through an app on the way to another isn't time in it.
    nonisolated static let shortestStretch: TimeInterval = 1
    /// A detail older than this no longer describes the front window.
    nonisolated static let detailLifetime: TimeInterval = 5
    /// Not worked in, though they can be frontmost.
    nonisolated static let notWork: Set<String> = ["com.apple.loginwindow", "com.apple.ScreenSaver.Engine"]

    private struct OpenStretch {
        var segment: FocusActivitySegment
        var pid: pid_t
        /// Still waiting for the first read of the tab or title.
        var awaitingFirstRead: Bool

        /// A browser's first read may yet say this is a private window, so
        /// until then none of it may be kept.
    }

    private let host: any ActivityRecorderHost
    private let clock: () -> Date
    /// Time since boot, which setting the date can't move (and which stops
    /// in sleep). nil: no check, and only the system's notice is trusted.
    private let uptime: (() -> TimeInterval)?
    private var lastSeenUptime: TimeInterval?
    /// Slept since `lastSeen`: uptime stood still, so it can't be compared.
    private var sleptSinceSeen = false
    /// Its time zone follows the Mac's (timeZoneDidChange).
    private var calendar: Calendar
    let store: ActivityDayStore
    /// A save landed; a page showing the day can refresh.
    var onSave: () -> Void = {}
    /// How often each earlier day was changed by hand this run (time away
    /// labelled, relabelled or removed, a highlight). A cache of finished
    /// days (ActivityDigestCache) reads a day again when its count moves.
    private(set) var pastDayEdits: [String: Int] = [:]
    /// Someone came back after time away: from where credit stopped at idle,
    /// lock or sleep, to where the new stretch starts. Sent once per gap,
    /// when the first stretch after it opens. Whether to ask about it is the
    /// caller's to decide (ActivityAway.shouldAsk).
    var onReturn: (DateInterval) -> Void = { _ in }
    /// Whether today's record is failing to reach the disk changed.
    var onSaveTrouble: (Bool) -> Void = { _ in }
    /// Today's record isn't on disk: the last write of it failed, or its file
    /// could not be read. What's in memory stays unsaved and is tried again.
    private(set) var savesFailing = false {
        didSet { if savesFailing != oldValue { onSaveTrouble(saveTrouble) } }
    }
    /// The last clear, removal of names or prune could not finish, so some
    /// day files may still hold what it should have taken away. Nothing in
    /// memory can be written again to fix it, so it is shown as save trouble
    /// until a later one finishes.
    private(set) var cleanupFailing = false {
        didSet { if cleanupFailing != oldValue { onSaveTrouble(saveTrouble) } }
    }
    /// Anything about the day files that Settings should warn about.
    var saveTrouble: Bool { savesFailing || cleanupFailing }
    /// Today's file was there but could not be read. Until it can be, it is
    /// not written over; once it can, this run's time is added to it.
    private var todayUnreadable = false

    /// A past day whose time is not yet safely in its file: a write that
    /// failed, or a file that can't be read yet. Kept in memory, and tried
    /// again, until a write of it lands.
    private struct RetainedDay {
        var log: ActivityDayLog
        /// `log` is the whole day, so writing it replaces the file. Otherwise
        /// it is only time from this run, to be joined to a file that could
        /// not be read.
        var whole: Bool
        /// The newest write of `log` has not been heard from. Older writes
        /// of the day may still be out, and are not told apart by their word.
        var inFlight = false
        /// What that newest write is of.
        var sent: ActivityDayLog?
    }

    /// Past days waiting to reach their files. At most `maxRetainedPastDays`;
    /// the oldest is let go beyond that, and each day is bounded by
    /// `ActivityDayLog.stretchLimit`.
    private var retained: [String: RetainedDay] = [:]
    private var lastPastTry: Date?
    /// Counts writes of today handed to the store.
    private var writesEnqueued = 0
    private var lastWritten: ActivityDayLog?
    nonisolated static let maxRetainedPastDays = 7
    private static let logger = Logger(subsystem: "local.sam.nidus", category: "activity")
    var retainedPastDays: [String] { retained.keys.sorted() }

    private(set) var settings = ActivityRecorderSettings()
    private var isStarted = false
    private var isLocked = false
    private var isAsleep = false
    private var focusRunning = false
    /// While set, idle time before this is not cut: a session just stopped
    /// counting silence as work, and everything up to here was session time.
    private var idleFloor: Date?
    private(set) var isIdle = false
    /// Where credit stopped when the person went: set when a stretch closes
    /// for idle, lock or sleep, kept at the earliest across a chain of them,
    /// and cleared by a pause, tracking off, a clock change or a stop.
    private var awayStart: Date?

    private var log: ActivityDayLog
    private var open: OpenStretch?
    /// Bumped at every gap, so stretches either side of it never read as one.
    private var continuity = 0
    private var lastSavedAt: Date?
    private var hasUnsaved = false
    private var lastSeen: Date
    /// Only this run's observations may be retracted when idle is confirmed.
    private var dayContinuityFloor = 0
    /// Days crossed since the last input; normally at most yesterday. No
    /// history scan is needed when an idle spell straddles midnight.
    private var recentDays: [String: (floor: Int, end: Date)] = [:]
    private var hasSavedSnapshot = false
    private var savedOpenID: String?

    private var probeInFlight = false
    private var generation = 0
    private var lastProbeAt: Date?
    /// When a read was last started. Unlike `lastProbeAt` it survives
    /// `invalidateReads`, which is what lets a rapid switch be debounced.
    private var lastProbeStartedAt: Date?
    /// When the last read was either made or judged unnecessary. Only this
    /// moves while quiet, so the wake spacing doesn't depend on a read.
    private var lastProbeCheck: Date?
    private var failedProbes = 0
    private var lastDetail: (detail: ActivityDetail, id: String, pid: pid_t, at: Date)?
    private var lastPruneDay: String?

    init(store: ActivityDayStore, host: any ActivityRecorderHost, now: @escaping () -> Date = Date.init,
         calendar: Calendar = .current, uptime: (() -> TimeInterval)? = nil) {
        self.store = store
        self.host = host
        clock = now
        self.uptime = uptime
        self.calendar = calendar
        let today = now()
        log = ActivityDayLog(day: ActivityDayLog.key(for: today, calendar: calendar))
        lastSeen = today
        store.onOutcome = { [weak self] outcome in
            DispatchQueue.main.async {
                MainActor.assumeIsolated { self?.writeFinished(outcome) }
            }
        }
    }

    /// A write's result. One that failed leaves today unsaved, so the next
    /// periodic save writes the latest state again; nothing older is queued,
    /// so a clear in between is never undone.
    private func writeFinished(_ outcome: ActivityDayStore.Outcome) {
        // A clear, a removal of names or a prune: no day of its own, and
        // nothing to try again from here, but a failure must not go unsaid.
        guard let day = outcome.day else {
            cleanupFailing = !outcome.succeeded
            return
        }
        if day != log.day { pastWriteFinished(outcome); return }
        if outcome.succeeded {
            if !todayUnreadable { savesFailing = false }
        } else {
            savesFailing = true
            if hasSavedSnapshot { hasUnsaved = true }
        }
    }

    // MARK: Reading

    /// On, and not paused: time is being counted when someone is here.
    var isRecording: Bool { isStarted && settings.enabled && !isPaused(at: clock()) }

    func isPaused(at date: Date) -> Bool { settings.pausedUntil.map { $0 > date } ?? false }

    /// Today so far, the open stretch included up to now.
    func today() -> ActivityDayLog {
        let t = clock()
        var snapshot = log
        let end = creditedEnd(at: t)
        if end < t, !isIdle { snapshot.trim(after: end, continuityAtLeast: dayContinuityFloor) }
        if let open, let segment = closing(open, at: end) {
            snapshot.add(segment)
        }
        return snapshot
    }

    /// The latest read, for a running session to share rather than ask again.
    func detail(forApp id: String, pid: pid_t) -> ActivityDetail? {
        guard let lastDetail, lastDetail.id == id, lastDetail.pid == pid,
              (0..<Self.detailLifetime).contains(clock().timeIntervalSince(lastDetail.at)) else { return nil }
        return lastDetail.detail
    }

    /// What the stretch open now says about this app's window: the last read
    /// the recorder took, kept until a read says otherwise. A running session
    /// falls back on it once `detail(forApp:pid:)` has gone stale, since with
    /// nobody typing the recorder reads only every `quietProbeInterval`, far
    /// longer than a read stays fresh, and a session's record of silent
    /// reading would otherwise lose its site and title. nil for another app
    /// or process, a stretch still waiting for its first read, or one with
    /// nothing to say.
    func openStretchDetail(forApp id: String, pid: pid_t) -> ActivityDetail? {
        guard let open, open.segment.appID == id, open.pid == pid, !open.awaitingFirstRead,
              open.segment.site != nil || open.segment.title != nil else { return nil }
        return ActivityDetail(site: open.segment.site, title: open.segment.title)
    }

    // MARK: Lifecycle

    func start() {
        guard !isStarted else { return }
        isStarted = true
        markSeen(clock())
        idleFloor = lastSeen
        isIdle = false
        recentDays.removeAll()
        lastSavedAt = nil
        loadToday()
        prune()
        reconcile()
    }

    func stop() {
        guard isStarted else { return }
        let t = clock()
        correctIdle(at: t)
        roll(to: t)
        closeOpen(at: creditedEnd(at: t), at: t)
        save(at: t)
        awayStart = nil
        isStarted = false
        invalidateReads()
        host.arm(after: nil) {}
        store.flush()
    }

    func apply(_ new: ActivityRecorderSettings) {
        let old = settings
        guard old != new else { return }
        settings = new
        guard isStarted else { return }
        if old.retentionDays != new.retentionDays { lastPruneDay = nil; prune() }
        let added = new.excluded.subtracting(old.excluded)
        if !added.isEmpty {
            // Saved time stays, hidden by the views, and comes back if the
            // app is let in again.
            invalidateReads()
            if let open, added.contains(open.segment.appID) {
                let t = clock()
                closeOpen(at: creditedEnd(at: t), at: t)
            }
            onSave()
        }
        if old.titles != new.titles {
            invalidateReads()
            if !new.titles { open?.segment.title = nil; open?.segment.url = nil }
        }
        if old.enabled != new.enabled {
            invalidateReads()
            if new.enabled {
                idleFloor = clock()
                recentDays.removeAll()
                loadToday()
            } else {
                // Off means off now: the stretch in progress goes, and what
                // was already kept is written without it.
                if savedOpenID != nil { hasUnsaved = true }
                open = nil
                isIdle = false
                awayStart = nil
                gap()
                if hasUnsaved { save(at: clock()) }
                idleFloor = clock()
                recentDays.removeAll()
            }
        }
        reconcile()
    }

    /// Clear history: every day file goes, and nothing in progress survives
    /// to bring any of it back.
    func clear() {
        log = ActivityDayLog(day: log.day)
        open = nil
        hasUnsaved = false
        hasSavedSnapshot = false
        todayUnreadable = false
        savesFailing = false
        savedOpenID = nil
        retained.removeAll()
        recentDays.removeAll()
        idleFloor = clock()
        invalidateReads()
        gap()
        store.enqueue(.clear)
        onSave()
        reconcile()
    }

    /// Remove saved names: out of every day file and out of today in memory.
    func removeTitles() {
        dayContinuityFloor = redact(&log, preservingFloor: dayContinuityFloor)
        // Redaction inserts continuity boundaries to preserve former title
        // switches. Keep the current run above those rebased loaded rows.
        continuity = max(continuity, (log.stretches.map(\.continuity).max() ?? -1) + 1)
        open?.segment.continuity = continuity
        open?.segment.title = nil
        open?.segment.url = nil
        for (day, recent) in recentDays {
            guard var previous = store.load(day: day) else { continue }
            let floor = redact(&previous, preservingFloor: recent.floor)
            recentDays[day] = (floor, recent.end)
        }
        for day in retained.keys { retained[day]?.log.removeTitles() }
        invalidateReads()
        store.enqueue(.removeTitles)
        onSave()
        reconcile()
    }

    private func redact(_ day: inout ActivityDayLog, preservingFloor floor: Int) -> Int {
        let owned = Set(day.stretches.lazy.filter { $0.continuity >= floor }.map(\.id))
        day.removeTitles()
        return day.stretches.lazy.filter { owned.contains($0.id) }.map(\.continuity).min()
            ?? ((day.stretches.map(\.continuity).max() ?? -1) + 1)
    }

    // MARK: Events

    func frontAppDidChange() {
        invalidateReads()
        reconcile()
    }

    func systemWillSleep() { isAsleep = true; suspend(); sleptSinceSeen = true }
    func systemDidWake() { isAsleep = false; sleptSinceSeen = true; resume() }
    func screenDidLock() { isLocked = true; suspend() }
    func screenDidUnlock() { isLocked = false; resume() }

    private func suspend() {
        if open != nil, awayStart == nil { awayStart = creditedEnd(at: clock()) }
        invalidateReads()
        reconcile()
        idleFloor = clock()
        recentDays.removeAll()
    }

    private func resume() {
        invalidateReads()
        idleFloor = clock()
        reconcile()
    }

    /// Set the clock back and every open stretch would end before it began.
    /// The notice may come after a wake-up has already read the new clock;
    /// that wake-up dealt with the change (see `clockJumped`), so it is not
    /// dealt with twice.
    /// The Mac's time zone changed (a flight, a manual change). Days are
    /// cut at the new zone's midnight from now on: the open stretch ends
    /// here and is saved, the calendar takes the new zone, and if that makes
    /// it another day the new day's file is opened. Not a midnight roll,
    /// which assumes time moved forward over midnight. F-TZ1.
    func timeZoneDidChange(to zone: TimeZone = .current) {
        guard zone != calendar.timeZone else { return }
        guard isStarted, settings.enabled else { calendar.timeZone = zone; return }
        let t = clock()
        closeOpen(at: min(creditedEnd(at: t), t), at: t)
        let written = writesEnqueued
        if hasUnsaved || hasSavedSnapshot { save(at: t) }
        calendar.timeZone = zone
        if ActivityDayLog.key(for: t, calendar: calendar) != log.day {
            retainRolledDay(wroteIt: writesEnqueued != written, at: t)
            if let end = log.stretches.map(\.end).max() { recentDays[log.day] = (dayContinuityFloor, end) }
            loadToday()
        }
        gap()
        awayStart = nil
        idleFloor = t
        lastSavedAt = t
        markSeen(t)
        reconcile()
    }

    func clockDidChange() {
        if uptime != nil, !clockJumped() { return }
        clockChanged()
    }

    /// Whether wall time since `lastSeen` disagrees with uptime by more than
    /// a moment, with no sleep in between to explain it.
    private func clockJumped() -> Bool {
        guard let uptime, let lastSeenUptime, !sleptSinceSeen else { return false }
        let wall = clock().timeIntervalSince(lastSeen)
        return abs(wall - (uptime() - lastSeenUptime)) > Self.clockJumpTolerance
    }

    /// More than this between the wall clock and uptime is a changed date.
    nonisolated static let clockJumpTolerance: TimeInterval = 2

    /// Everything up to `lastSeen` was on the old clock: it ends there, and
    /// what follows starts on the new one.
    private func clockChanged() {
        let t = clock()
        closeOpen(at: lastSeen, at: lastSeen)
        if hasUnsaved { save(at: lastSeen) }
        lastSeen = t
        gap()
        awayStart = nil
        idleFloor = t
        dayContinuityFloor = continuity
        recentDays.removeAll()
        lastSavedAt = t
        markSeen(t)
        reconcile()
    }

    private func markSeen(_ t: Date) {
        lastSeen = t
        lastSeenUptime = uptime?()
        sleptSinceSeen = false
    }

    /// A running session: silence counts as reading until it stops running.
    func setFocusRunning(_ running: Bool) {
        guard running != focusRunning else { return }
        // Settle the ordinary idle rule before a session begins counting
        // silence, and never use its old last-input date as the new start.
        if running, isStarted { reconcile(); isIdle = false }
        focusRunning = running
        if isStarted { idleFloor = clock() }
        reconcile()
    }

    // MARK: The one decision

    /// Brings the record in line with the Mac right now, then sets the next
    /// wake-up. Every event and every timer ends up here.
    private func reconcile() {
        guard isStarted else { return }
        guard settings.enabled else {
            host.arm(after: nil) {}
            return
        }
        // A changed date read before its notice: settle it on the old clock
        // first, rather than close what is open at a time on the new one.
        if clockJumped() { clockChanged(); return }
        let t = clock()
        markSeen(t)
        correctIdle(at: t)
        roll(to: t)
        observe(at: t)
        if let lastSavedAt, hasPending, t.timeIntervalSince(lastSavedAt) >= Self.saveInterval {
            save(at: t)
        } else if lastSavedAt == nil, hasPending {
            lastSavedAt = t
        }
        if hasStuckPast, t.timeIntervalSince(lastPastTry ?? .distantPast) >= Self.saveInterval { retryPast(at: t) }
        scheduleWake(at: t)
    }

    private var hasPending: Bool { hasUnsaved || open != nil }

    private func observe(at t: Date) {
        guard !isLocked, !isAsleep, !isPaused(at: t) else {
            closeOpen(at: creditedEnd(at: t), at: t)
            if hasUnsaved { save(at: t) }
            if isPaused(at: t) {
                idleFloor = t
                recentDays.removeAll()
                awayStart = nil
            }
            isIdle = false
            return
        }
        let since = idleSeconds
        if !focusRunning, since >= settings.idleCutoff {
            if open != nil, awayStart == nil { awayStart = creditedEnd(at: t) }
            closeOpen(at: creditedEnd(at: t), at: t)
            if hasUnsaved { save(at: t) }
            isIdle = true
            return
        }
        let returning = isIdle
        isIdle = false
        guard let front = host.frontApp(), isRecordable(front) else {
            closeOpen(at: t, at: t)
            return
        }
        if let open, open.segment.appID != front.id || open.pid != front.pid {
            closeOpen(at: t, at: t, continues: true)
        }
        if open == nil {
            let start = returning ? max(t.addingTimeInterval(-since), idleFloor ?? .distantPast) : t
            open = OpenStretch(segment: FocusActivitySegment(start: start, end: t, appID: front.id, appName: front.name,
                                                             continuity: continuity),
                               pid: front.pid,
                               awaitingFirstRead: ActivityProbe.needsProbe(front.id, titles: settings.titles))
            failedProbes = 0
            if let away = awayStart {
                awayStart = nil
                if start > away { onReturn(DateInterval(start: away, end: start)) }
            }
        }
        probeIfDue(front, at: t)
    }

    private var idleSeconds: TimeInterval { max(0, host.secondsSinceInput()) }
    /// How long since any input, for a card that should only come up to
    /// someone at the Mac. One call, nothing polled.
    var secondsSinceInput: TimeInterval { idleSeconds }

    private func isRecordable(_ app: ActivityFrontApp) -> Bool {
        app.isRegular && !Self.notWork.contains(app.id) && !settings.excluded.contains(app.id)
    }

    /// Where credit ends if counting stopped now: now, unless the person had
    /// already gone. A session's silence counts, up to when the session stopped.
    private func creditedEnd(at t: Date) -> Date {
        guard !focusRunning else { return t }
        let since = idleSeconds
        guard since >= settings.idleCutoff else { return t }
        return min(t, max(t.addingTimeInterval(-since), idleFloor ?? .distantPast))
    }

    /// A periodic snapshot and a context change may both predate the idle
    /// cutoff. Retract that provisional tail as soon as absence is known.
    private func correctIdle(at t: Date) {
        if focusRunning { recentDays.removeAll(); return }
        // Once absence has been settled there is no new tail to scan on
        // each ten-second poll, including when a late probe comes back.
        if isIdle, open == nil, recentDays.isEmpty { return }
        let input = max(t.addingTimeInterval(-idleSeconds), idleFloor ?? .distantPast)
        recentDays = recentDays.filter { $0.value.end > input }
        guard idleSeconds >= settings.idleCutoff else { return }
        let end = min(t, input)
        if log.trim(after: end, continuityAtLeast: dayContinuityFloor) { hasUnsaved = true }
        for (day, recent) in recentDays {
            if retained[day] != nil {
                // Not on disk yet, or not readable: the correction is made to
                // what is held, and goes with it.
                if retained[day]?.log.trim(after: end, continuityAtLeast: recent.floor) == true { flushPast(day) }
                continue
            }
            // Retention may already have removed a day. Never recreate it.
            guard var previous = store.load(day: day),
                  previous.trim(after: end, continuityAtLeast: recent.floor) else { continue }
            writePast(previous)
            onSave()
        }
        recentDays.removeAll()
    }

    private func closing(_ open: OpenStretch, at end: Date) -> FocusActivitySegment? {
        var segment = open.segment
        segment.end = end
        guard segment.seconds >= Self.shortestStretch else { return nil }
        return segment
    }

    /// `end` is where credit stops; `t` is when that was decided. `continues`
    /// is a change of context with no time missing between the two.
    private func closeOpen(at end: Date, at t: Date, continues: Bool = false) {
        guard let closed = open else { return }
        open = nil
        if savedOpenID == closed.segment.id { hasUnsaved = true }
        if !continues { gap() }
        guard let segment = closing(closed, at: min(end, t)) else { return }
        file(segment)
    }

    private func gap() { continuity += 1; invalidateReads() }

    private func file(_ segment: FocusActivitySegment) {
        for (day, piece) in ActivityDayLog.split(segment, calendar: calendar) {
            if day == log.day {
                log.add(piece)
                hasUnsaved = true
            } else {
                filePast(piece, day: day)
            }
        }
    }

    // MARK: Past days

    /// Time that belongs to a day that is no longer today. A file that can't
    /// be read is never taken for an empty day: the time is held until it can
    /// be joined to what is there.
    private func filePast(_ piece: FocusActivitySegment, day: String) {
        if retained[day] != nil {
            retained[day]?.log.add(piece)
        } else {
            switch store.loadFile(day: day) {
            case .loaded(var onDisk):
                onDisk.add(piece)
                retained[day] = RetainedDay(log: onDisk, whole: true)
            case .absent, .corrupt:
                // A file that can't be decoded is set aside by the store at
                // the write, as it is for today.
                var fresh = ActivityDayLog(day: day)
                fresh.add(piece)
                retained[day] = RetainedDay(log: fresh, whole: true)
            case .inaccessible:
                var fresh = ActivityDayLog(day: day)
                fresh.add(piece)
                retained[day] = RetainedDay(log: fresh, whole: false)
            }
            lastPastTry = lastPastTry ?? clock()
            limitRetained()
        }
        flushPast(day)
    }

    private func limitRetained() {
        while retained.count > Self.maxRetainedPastDays, let oldest = retained.keys.min() {
            Self.logger.error("Gave up on unsaved time for a past day: too many days are waiting")
            retained[oldest] = nil
        }
    }

    /// Writes a whole past day that was read from its file (or had none)
    /// and changed: held in `retained` until the write lands, so one that
    /// fails is tried again (`retryPast`) rather than lost. Handed to the
    /// store before the bound is applied, so a day older than every held one
    /// is still written once.
    private func writePast(_ day: ActivityDayLog) {
        retained[day.day] = RetainedDay(log: day, whole: true)
        lastPastTry = lastPastTry ?? clock()
        flushPast(day.day)
        limitRetained()
    }

    /// Hands a held day to the store. A write already out is overtaken by
    /// this one (the store keeps them in order); only the newest is waited on.
    private func flushPast(_ day: String) {
        guard var entry = retained[day] else { return }
        if !entry.whole {
            switch store.loadFile(day: day) {
            case .inaccessible:
                return
            case .loaded(let onDisk):
                var merged = onDisk
                for stretch in entry.log.stretches { merged.add(stretch) }
                merged.adoptExtras(from: entry.log)
                entry.log = merged
            case .absent, .corrupt:
                break
            }
            entry.whole = true
        }
        entry.inFlight = true
        entry.sent = entry.log
        retained[day] = entry
        store.enqueue(.write(entry.log))
    }

    private func pastWriteFinished(_ outcome: ActivityDayStore.Outcome) {
        guard let day = outcome.day, var entry = retained[day], entry.inFlight,
              outcome.written == entry.sent else { return }
        entry.inFlight = false
        retained[day] = entry
        if outcome.succeeded {
            retained[day] = nil
        } else {
            lastPastTry = clock()
        }
    }

    /// Held days with no write out: they failed, or could not be read yet.
    private var hasStuckPast: Bool { retained.values.contains { !$0.inFlight } }

    private func retryPast(at t: Date) {
        lastPastTry = t
        for day in retained.keys.sorted() where retained[day]?.inFlight == false { flushPast(day) }
    }

    // MARK: Days

    private func loadToday() {
        guard settings.enabled else { return }
        let key = ActivityDayLog.key(for: clock(), calendar: calendar)
        let file = store.loadFile(day: key)
        let loaded = file.log
        log = loaded ?? ActivityDayLog(day: key)
        // A corrupt file is set aside by the store at the first write.
        todayUnreadable = file == .inaccessible
        savesFailing = todayUnreadable
        continuity = max(continuity, (log.stretches.map(\.continuity).max() ?? -1) + 1)
        dayContinuityFloor = continuity
        hasSavedSnapshot = loaded != nil
        savedOpenID = nil
        hasUnsaved = false
    }

    /// Crossing midnight ends the day's file: the stretch in progress is cut
    /// there and goes on in the next day's, and old days are let go.
    private func roll(to t: Date) {
        let key = ActivityDayLog.key(for: t, calendar: calendar)
        guard key != log.day else { return }
        let midnight = calendar.startOfDay(for: t)
        var carried = open
        if open != nil {
            let credited = creditedEnd(at: t)
            closeOpen(at: min(midnight, credited), at: t, continues: true)
            if credited <= midnight { carried = nil }
        }
        let written = writesEnqueued
        if hasUnsaved || hasSavedSnapshot { save(at: t) }
        retainRolledDay(wroteIt: writesEnqueued != written, at: t)
        if let end = log.stretches.map(\.end).max() {
            recentDays[log.day] = (dayContinuityFloor, end)
        }
        loadToday()
        if var carried {
            carried.segment.id = UUID().uuidString
            carried.segment.start = midnight
            carried.segment.continuity = continuity
            open = carried
        }
        prune()
    }

    /// Yesterday's whole record is held until its write lands: the outcome
    /// comes after today's file is already the one in memory.
    private func retainRolledDay(wroteIt: Bool, at t: Date) {
        if wroteIt {
            retained[log.day] = RetainedDay(log: log, whole: true, inFlight: true, sent: lastWritten)
        } else if todayUnreadable, !log.isEmpty {
            // Its file couldn't be read, so none of it was written.
            retained[log.day] = RetainedDay(log: log, whole: false)
        } else {
            return
        }
        lastPastTry = lastPastTry ?? t
        limitRetained()
    }

    private func prune() {
        let today = ActivityDayLog.key(for: clock(), calendar: calendar)
        guard lastPruneDay != today else { return }
        lastPruneDay = today
        guard let first = ActivityDayLog.retentionStart(days: settings.retentionDays, today: clock(), calendar: calendar) else { return }
        // A day retention lets go of is not written back.
        for day in retained.keys where day < first { retained[day] = nil }
        store.enqueue(.prune(before: first))
    }

    private func save(at t: Date) {
        lastSavedAt = t
        if hasStuckPast { retryPast(at: t) }
        var snapshot = log
        if let open, let segment = closing(open, at: creditedEnd(at: t)) {
            snapshot.add(segment)
        }
        if todayUnreadable {
            switch store.loadFile(day: log.day) {
            case .inaccessible:
                // Still can't be read: keep everything for the next try.
                hasUnsaved = true
                savesFailing = true
                return
            case .loaded(let onDisk):
                // Readable again: what was there comes first, then this run.
                var merged = onDisk
                for stretch in log.stretches { merged.add(stretch) }
                merged.adoptExtras(from: log)
                log = merged
                snapshot = log
                if let open, let segment = closing(open, at: creditedEnd(at: t)) { snapshot.add(segment) }
                hasSavedSnapshot = true
            case .absent, .corrupt:
                break
            }
            todayUnreadable = false
        }
        hasUnsaved = false
        // An empty correction must replace a nonempty periodic snapshot.
        // An untouched/off recorder still never creates a file.
        guard !snapshot.isEmpty || hasSavedSnapshot else { return }
        hasSavedSnapshot = true
        savedOpenID = open?.segment.id
        writesEnqueued += 1
        lastWritten = snapshot
        store.enqueue(.write(snapshot))
        onSave()
    }

    // MARK: Changes to recorded days

    /// Labels time away. The part on each day goes in that day's file; it
    /// never covers recorded time, the stretch still open included.
    /// `alsoTaken`: time the day's file doesn't hold but a session's own
    /// record does, which a label must not cover either.
    func labelAway(_ interval: DateInterval, with label: AwayLabel, alsoTaken: [DateInterval] = []) {
        let t = clock()
        let openInterval = open.flatMap { closing($0, at: creditedEnd(at: t)) }.map { DateInterval(start: $0.start, end: $0.end) }
        let taken = (openInterval.map { [$0] } ?? []) + alsoTaken
        for (day, piece) in ActivityAway.split(interval, calendar: calendar) {
            change(day: day) {
                let previous = $0.away
                $0.label(piece, with: label, alsoTaken: taken)
                return $0.away != previous
            }
        }
    }

    func removeAway(id: String, day: String) {
        change(day: day) {
            let previous = $0.away
            $0.removeAway(id: id)
            return $0.away != previous
        }
    }

    /// Freeze the open sample at the instant of the edit. Future time in
    /// the same window always starts automatic, even before the next probe.
    func editVisits(_ changes: [ActivityVisitChange], day: String, undoing: Bool = false) -> [ActivityVisitChange]? {
        guard isStarted, settings.enabled, !changes.isEmpty else { return nil }
        var undo: [ActivityVisitChange]?
        // Work on a copy only when the visible selection includes unsaved
        // time. A stale request must leave both the clock and the file alone.
        let end = creditedEnd(at: clock())
        let pending = day == log.day ? open.flatMap { closing($0, at: end) } : nil
        change(day: day) { record in
            if let pending, changes.contains(where: { $0.interval.end > pending.start }) {
                var snapshot = record
                snapshot.add(pending)
                undo = snapshot.editVisits(changes, undoing: undoing)
                guard undo != nil else { return false }
                record = snapshot
                open?.segment.start = end
                open?.segment.id = UUID().uuidString
            } else {
                undo = record.editVisits(changes, undoing: undoing)
            }
            return undo != nil
        }
        return undo
    }

    /// The day's one-line highlight; nil or blank removes it.
    func setHighlight(_ text: String?, day: String) {
        let kept = ActivityDayLog.keptHighlight(text)
        change(day: day) {
            guard $0.highlight != kept else { return false }
            $0.highlight = kept
            return true
        }
    }

    /// Changes a day's file through the recorder, which owns today's and any
    /// past day still waiting to be written, so neither write undoes the other.
    private func change(day: String, _ edit: (inout ActivityDayLog) -> Bool) {
        guard isStarted, settings.enabled else { return }
        if day == log.day {
            guard edit(&log) else { return }
            hasUnsaved = true
            save(at: clock())
        } else if retained[day] != nil {
            guard edit(&retained[day]!.log) else { return }
            flushPast(day)
            pastDayEdits[day, default: 0] += 1
            onSave()
        } else {
            switch store.loadFile(day: day) {
            case .loaded(var onDisk):
                guard edit(&onDisk) else { return }
                writePast(onDisk)
                pastDayEdits[day, default: 0] += 1
                onSave()
            case .absent:
                var fresh = ActivityDayLog(day: day)
                guard edit(&fresh) else { return }
                guard !fresh.isEmpty else { return }
                writePast(fresh)
                pastDayEdits[day, default: 0] += 1
                onSave()
            case .corrupt, .inaccessible:
                return
            }
        }
    }

    // MARK: Reading the front window

    private func invalidateReads() {
        generation &+= 1
        lastProbeAt = nil
        lastProbeCheck = nil
        lastDetail = nil
        failedProbes = 0
    }

    private func probeIfDue(_ front: ActivityFrontApp, at t: Date) {
        guard ActivityProbe.needsProbe(front.id, titles: settings.titles) else { return }
        guard !probeInFlight else { return }
        if let lastProbeAt, t.timeIntervalSince(lastProbeAt) >= Self.probeInterval { lastProbeCheck = t }
        // A read forgotten by a switch is due at once, unless one only just began.
        if lastProbeAt == nil, let started = lastProbeStartedAt,
           (0..<Self.switchProbeSpacing).contains(t.timeIntervalSince(started)) { return }
        guard Self.shouldProbe(lastProbeAt: lastProbeAt, now: t, secondsSinceInput: idleSeconds,
                               awaitingFirstRead: open?.awaitingFirstRead ?? true) else { return }
        probeInFlight = true
        lastProbeCheck = t
        lastProbeAt = t
        lastProbeStartedAt = t
        let asked = generation
        let titles = settings.titles
        host.probe(front, titles: titles) { [weak self] detail in
            self?.finishProbe(detail, for: front, asked: asked, at: t, titles: titles)
        }
    }

    /// Whether a read is worth making. Nothing read can have changed if there
    /// was no input since the last one (a streaming page's title may be
    /// noticed late, on purpose). The first read of a stretch always happens.
    nonisolated static func shouldProbe(lastProbeAt: Date?, now: Date, secondsSinceInput: TimeInterval,
                                        awaitingFirstRead: Bool) -> Bool {
        guard let lastProbeAt else { return true }
        let elapsed = now.timeIntervalSince(lastProbeAt)
        guard elapsed >= probeInterval else { return false }
        return awaitingFirstRead || secondsSinceInput <= elapsed
    }

    /// How long to wait before the next look: the usual spacing while there is
    /// input, the long one once a whole interval has passed with none.
    nonisolated static func probeSpacing(secondsSinceInput: TimeInterval) -> TimeInterval {
        secondsSinceInput >= probeInterval ? quietProbeInterval : probeInterval
    }

    private func finishProbe(_ detail: ActivityDetail?, for app: ActivityFrontApp, asked: Int, at requested: Date, titles: Bool) {
        // A result can arrive at midnight or just after the idle cutoff even
        // when no timer has run. Reconcile before it can close a stretch.
        // Keep the in-flight flag until then to avoid overlapping requests.
        if isStarted { reconcile() }
        probeInFlight = false
        guard isStarted else { return }
        // Things moved on while it was out: it describes nothing now, and a
        // cleared or opted-out name must not come back through it.
        guard asked == generation, settings.enabled, titles == settings.titles,
              !isLocked, !isAsleep, !isIdle,
              !settings.excluded.contains(app.id), !isPaused(at: clock()),
              let front = host.frontApp(), front.id == app.id, front.pid == app.pid else {
            reconcile()
            return
        }
        let t = clock()
        // A slow result cannot become fresh on arrival. Count it as a failed
        // read so repeated timeouts also retire the old site's attribution.
        if let detail, (0..<Self.detailLifetime).contains(t.timeIntervalSince(requested)) {
            lastDetail = (detail, app.id, app.pid, requested)
            failedProbes = 0
            take(detail, for: app, at: t)
        } else {
            failedProbes += 1
            lastDetail = nil
            if open?.awaitingFirstRead == true {
                // App time, then: a browser that can't be read says nothing
                // about the page, and nothing about it is recorded.
                open?.awaitingFirstRead = false
            } else if failedProbes >= 2, open?.segment.site != nil || open?.segment.title != nil {
                // The page can't be read any more, so it can't be vouched for.
                change(to: nil, title: nil, at: t)
            }
        }
        scheduleWake(at: t)
    }

    private func take(_ detail: ActivityDetail, for app: ActivityFrontApp, at t: Date) {
        let site = ActivityTimeline.safeDaySite(detail.site ?? detail.domain)
        let title = settings.titles ? detail.title : nil
        // Domain only unless names are on; the domain is already in `site`.
        let detailURL = settings.titles ? detail.url : nil
        guard let current = open else { return }
        open?.awaitingFirstRead = false
        if current.awaitingFirstRead {
            open?.segment.site = site
            open?.segment.title = title
            open?.segment.url = detailURL
        } else if current.segment.url != nil, detailURL != nil,
                  !ActivityTimeline.samePage(current.segment.url, detailURL) {
            change(to: site, title: title, url: detailURL, at: t)
        } else if current.segment.site == site,
                  current.segment.title == nil || (title == nil && !Self.namesItsWindow(app.id)) {
            // A name arriving late, or one read that returned none.
            // A coding or document app's read that names nothing is a real
            // answer, though (a shell at the home folder, the document
            // closed): keeping the old name would bill the next hour to a
            // project left behind. A window it couldn't read at all comes
            // back as a failed read instead (ActivityProbe.detail).
            open?.segment.title = title ?? current.segment.title
            open?.segment.url = detailURL ?? current.segment.url
        } else if current.segment.site != site || current.segment.title != title {
            change(to: site, title: title, url: detailURL, at: t)
        } else {
            open?.segment.url = detailURL ?? current.segment.url
        }
    }

    /// Apps whose read is the focused window's title alone, so no title
    /// means the window names nothing, not that the name is still coming.
    static func namesItsWindow(_ bundleID: String) -> Bool {
        ActivityProjectTitle.isProjectApp(bundleID) || ActivityProbe.documentApps.contains(bundleID)
    }

    private func change(to site: String?, title: String?, url: String? = nil, at t: Date) {
        guard let current = open else { return }
        var next = current
        closeOpen(at: t, at: t, continues: true)
        next.segment = FocusActivitySegment(start: t, end: t, appID: current.segment.appID, appName: current.segment.appName,
                                            site: site, title: title, url: url, continuity: continuity)
        next.awaitingFirstRead = false
        open = next
    }

    // MARK: The next wake-up

    private func scheduleWake(at t: Date) {
        guard isStarted, settings.enabled, !isLocked, !isAsleep else {
            host.arm(after: nil) {}
            return
        }
        var wait = calendar.dateInterval(of: .day, for: t).map { $0.end.timeIntervalSince(t) } ?? 3600
        if isPaused(at: t), let pausedUntil = settings.pausedUntil {
            wait = min(wait, pausedUntil.timeIntervalSince(t))
        } else {
            if isIdle { wait = min(wait, Self.idlePollInterval) }
            if open != nil, !focusRunning { wait = min(wait, settings.idleCutoff - idleSeconds) }
            if open != nil, !probeInFlight, let front = host.frontApp(),
               ActivityProbe.needsProbe(front.id, titles: settings.titles) {
                let spacing = Self.probeSpacing(secondsSinceInput: idleSeconds)
                let due = lastProbeAt.map { _ in spacing - t.timeIntervalSince(lastProbeCheck ?? t) } ?? 0
                wait = min(wait, due)
            }
            if hasPending {
                let saved = lastSavedAt ?? t
                wait = min(wait, Self.saveInterval - t.timeIntervalSince(saved))
            }
            if hasStuckPast { wait = min(wait, Self.saveInterval - t.timeIntervalSince(lastPastTry ?? t)) }
        }
        host.arm(after: max(1, wait)) { [weak self] in self?.reconcile() }
    }
}

/// The Mac itself.
@MainActor
final class SystemActivityHost: ActivityRecorderHost {
    private let queue: DispatchQueue
    private var timer: Timer?

    private var fire: (@MainActor () -> Void)?

    init(queue: DispatchQueue) {
        self.queue = queue
        // The display coming back is the likeliest moment for the person to
        // return, and the idle poll is slow now: look straight away.
        // The host lives as long as the app, so the observer is never removed.
        _ = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.screensDidWakeNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if self?.timer != nil { self?.fire?() } }
        }
    }

    func frontApp() -> ActivityFrontApp? {
        guard let app = NSWorkspace.shared.frontmostApplication,
              let identity = ActivityFrontApp.identity(bundleID: app.bundleIdentifier, executable: app.executableURL,
                                                       localizedName: app.localizedName)
        else { return nil }
        return ActivityFrontApp(id: identity.id, name: identity.name, pid: app.processIdentifier,
                                isRegular: app.activationPolicy == .regular)
    }

    /// Any input, from anything in this login session. Needs no permission
    /// and tells nothing about what the input was.
    func secondsSinceInput() -> TimeInterval {
        guard let any = CGEventType(rawValue: ~0) else { return 0 }
        return CGEventSource.secondsSinceLastEventType(.combinedSessionState, eventType: any)
    }

    func probe(_ app: ActivityFrontApp, titles: Bool, completion: @escaping @MainActor (ActivityDetail?) -> Void) {
        queue.async {
            let detail = ActivityProbe.detail(bundleID: app.id, pid: app.pid, titles: titles)
            DispatchQueue.main.async { MainActor.assumeIsolated { completion(detail) } }
        }
    }

    func arm(after seconds: TimeInterval?, fire: @escaping @MainActor () -> Void) {
        timer?.invalidate()
        timer = nil
        self.fire = seconds == nil ? nil : fire
        guard let seconds else { return }
        let next = Timer(timeInterval: seconds, repeats: false) { _ in MainActor.assumeIsolated { fire() } }
        // Let macOS bundle this with other wake-ups. Every wake re-reads the
        // clock and the last input, so a late one shifts nothing recorded.
        next.tolerance = min(5, seconds * 0.25)
        RunLoop.main.add(next, forMode: .common)
        timer = next
    }
}
