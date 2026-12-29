// The outer ring answers "when was Work recorded?" The inner ring marks
// session windows, including pauses, just as the timeline does. They can
// overlap freely. A session alone never adds seconds to Work.
import Foundation

struct ActivityFocusDial: Sendable {
    struct Piece: Equatable, Sendable {
        let interval: DateInterval
        let name: String
        let detail: String
        var sessionID: UUID?
    }

    let data: ActivityFocusDialData
    let unplacedWork: TimeInterval
    /// The popover and widget only need the two rings and Work total.
    let work: [Piece]
    let focus: [Piece]
    private let overlappingWork: Bool

    static func overlapping(_ sessions: [SessionEntry], day: DateInterval) -> [SessionEntry] {
        sessions.filter { $0.start < day.end && $0.end > day.start && $0.end > $0.start }
    }

    init(scope: ActivityScope, sessions: [SessionEntry], live: ActivityRibbon.Focus? = nil,
         day: DateInterval, using categorizer: ActivityCategorizer, includeDetails: Bool = true) {
        func clipped(_ start: Date, _ end: Date) -> DateInterval? {
            let first = max(day.start, start), last = min(day.end, end)
            return last > first ? DateInterval(start: first, end: last) : nil
        }

        var visits: [Piece] = []
        var recorded: [DateInterval] = []
        var overlaps = false
        // Cache misses as well as hits. A corrected visit has its own key.
        var known: [String: String?] = [:]
        func record(_ stretch: FocusActivitySegment) {
            guard let span = clipped(stretch.start, stretch.end) else { return }
            let key = stretch.categoryKey
            let group: String?
            if let cached = known[key] {
                group = cached
            } else {
                let id = categorizer.category(for: stretch)
                group = ActivityWorkReview.isWork(id, using: categorizer) ? id : nil
                known[key] = .some(group)
            }
            guard let group else { return }
            if let last = recorded.last, span.start <= last.end {
                if span.start < last.end { overlaps = true }
                if span.end > last.end { recorded[recorded.count - 1].end = span.end }
            } else {
                recorded.append(span)
            }
            guard includeDetails else { return }
            let label = categorizer.label(of: group).name
            let away = ActivityAway.isAway(appID: stretch.appID)
            let name = away ? stretch.title ?? stretch.appName : stretch.site ?? stretch.appName
            let detail = away ? "Away · " + label : [stretch.site == nil ? nil : stretch.appName, stretch.title, label]
                .compactMap { $0 }.joined(separator: " · ")
            visits.append(Piece(interval: span, name: name, detail: detail))
        }
        // Both sources are already sorted by ActivityScope. Interleave them
        // once, without copying and re-sorting a full day's timeline.
        let timeline = scope.stretches.isEmpty
            ? scope.categoryStretches.filter { !ActivityAway.isAway(appID: $0.appID) } : scope.stretches
        var labels = scope.awayEntries.makeIterator()
        var next = labels.next()
        for stretch in timeline {
            while let entry = next, entry.start < stretch.start {
                record(ActivityAway.stretch(for: entry))
                next = labels.next()
            }
            record(stretch)
        }
        while let entry = next {
            record(ActivityAway.stretch(for: entry))
            next = labels.next()
        }
        work = visits
        overlappingWork = overlaps

        var windows: [Piece] = []
        var spans: [DateInterval] = []
        for entry in sessions {
            guard let span = clipped(entry.start, entry.end) else { continue }
            spans.append(span)
            guard includeDetails else { continue }
            let name = entry.goal.isEmpty ? (entry.projectName ?? "Focus") : entry.goal
            windows.append(Piece(interval: span, name: name, detail: "Focus session", sessionID: entry.id))
        }
        if let live, let span = clipped(live.start, live.end) {
            spans.append(span)
            if includeDetails { windows.append(Piece(interval: span, name: live.name, detail: "Live focus session")) }
        }
        windows.sort { $0.interval.start < $1.interval.start }
        focus = windows

        let seconds = recorded.reduce(0) { $0 + $1.duration }
        unplacedWork = min(max(0, day.duration - seconds), Self.unplaced(in: scope, day: day, using: categorizer))
        data = ActivityFocusDialData(day: day, work: recorded, focus: ActivityCoverage(intervals: spans).ranges,
                                     workSeconds: seconds + unplacedWork)
    }

    /// A truncated record's totals can still include retained visits. Debit
    /// just those not already separated by ActivityScope so retained visits
    /// use their own URL and corrections, which aggregate rows no longer know.
    private static func unplaced(in scope: ActivityScope, day: DateInterval,
                                 using categorizer: ActivityCategorizer) -> TimeInterval {
        guard !scope.categoryRows.isEmpty else { return 0 }
        struct Key: Hashable {
            let app: String
            let site: String?
            var title: String?
        }
        var totals: [Key: TimeInterval] = [:]
        for (date, row) in scope.categoryRows where date >= day.start && date < day.end {
            totals[Key(app: row.appID, site: row.site, title: row.title), default: 0] += max(0, row.seconds)
        }
        let exact = Set(scope.categoryStretches.map(\.id))
        for visit in scope.stretches where !exact.contains(visit.id) {
            var key = Key(app: visit.appID, site: visit.site, title: visit.title)
            // After the daily title limit a visit goes in the untitled row.
            let remaining = (totals[key] ?? 0) - visit.seconds
            totals[key] = max(0, remaining)
            if remaining < 0 && key.title != nil {
                key.title = nil
                totals[key] = max(0, (totals[key] ?? 0) + remaining)
            }
        }
        var seconds: TimeInterval = 0
        for (key, duration) in totals where duration > 0 {
            let group = categorizer.category(appID: key.app, site: key.site, title: key.title)
            if ActivityWorkReview.isWork(group, using: categorizer) { seconds += duration }
        }
        return seconds
    }

    /// Use half-open intervals so a boundary belongs to the next visit. A
    /// small reach keeps even a subpixel observation possible to inspect.
    func piece(at date: Date, ring: ActivityDialGeometry.Ring, reach: TimeInterval = 0) -> Piece? {
        let pieces = ring == .work ? work : focus
        // The normal day can have thousands of visits. Only use binary
        // search when the end times are known to be in order.
        var first = 0
        if ring == .work && !overlappingWork {
            let cutoff = date.addingTimeInterval(-reach)
            var end = pieces.count
            while first < end {
                let mid = first + (end - first) / 2
                if pieces[mid].interval.end <= cutoff { first = mid + 1 } else { end = mid }
            }
        }
        var closest: Piece?
        var distance = reach
        for piece in pieces[first...] {
            let span = piece.interval
            if span.start <= date && date < span.end { return piece }
            if span.start > date.addingTimeInterval(distance) { break }
            let gap = max(span.start.timeIntervalSince(date), date.timeIntervalSince(span.end))
            if gap < distance { distance = gap; closest = piece }
        }
        return closest
    }
}
