//
//  ActivityAway.swift
//  Nidus
//
//  Time away from the Mac, labelled: "Bench", "Meeting", "Lunch". An entry
//  is kept in the day's file beside the stretches, never as one: it is in no
//  Apps, Websites or Documents list and is never merged with a stretch. Its
//  label says which category its time counts under ("Count as"), and that is
//  all it does: it is not focus time and not in a session's recap.
//
//  Category time is counted from `ActivityDayLog.countedStretches`: the
//  recorded stretches plus one stand-in stretch per entry, whose app id the
//  categorizer reads as the label (`ActivityAway.appPrefix`). Anything that
//  lists apps, sites or documents reads `stretches` and never sees them.
//

import Foundation

/// A name for time away, and where its time counts.
struct AwayLabel: Codable, Equatable, Hashable, Sendable, Identifiable {
    var id: String
    var name: String
    var symbol: String
    /// The group its time counts under: `ActivityCategorizer.workID`, a
    /// category's id, or nil for none (counted in no category).
    var countAs: String?

    init(id: String = UUID().uuidString, name: String, symbol: String, countAs: String? = nil) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.countAs = countAs
    }

    /// At most this many labels.
    static let maxCount = 12
    /// At most this many chips on the card.
    static let chipLimit = 6
    static let meetingID = "meeting"
    static let nameLimit = 40

    static let defaults: [AwayLabel] = [
        AwayLabel(id: "bench", name: "Bench", symbol: "flask", countAs: ActivityCategorizer.workID),
        AwayLabel(id: meetingID, name: "Meeting", symbol: "person.2", countAs: ActivityCategorizer.workID),
        AwayLabel(id: "seminar", name: "Seminar", symbol: "person.3", countAs: ActivityCategorizer.workID),
        AwayLabel(id: "lunch", name: "Lunch", symbol: "fork.knife", countAs: nil),
    ]

    /// Whether this is the label a meeting on the calendar suggests.
    var isMeeting: Bool { id == Self.meetingID || name.caseInsensitiveCompare("Meeting") == .orderedSame }

    /// The labels once category `id` is gone: those counted under it count
    /// under `target` (the category it merged into), or nowhere when it was
    /// deleted. Left pointing at a missing category, their time would land
    /// in Uncategorized.
    static func recounting(_ labels: [AwayLabel], from id: String, to target: String?) -> [AwayLabel] {
        labels.map { label in
            var label = label
            if label.countAs == id { label.countAs = target }
            return label
        }
    }
}

/// One labelled stretch of time away, inside one day.
struct AwayEntry: Codable, Equatable, Hashable, Sendable, Identifiable {
    var id: String
    var start: Date
    var end: Date
    var labelID: String
    /// Kept so the entry still reads right after its label is renamed away
    /// or deleted.
    var labelName: String

    init(id: String = UUID().uuidString, start: Date, end: Date, labelID: String, labelName: String) {
        self.id = id
        self.start = start
        self.end = end
        self.labelID = labelID
        self.labelName = labelName
    }

    var seconds: TimeInterval { max(0, end.timeIntervalSince(start)) }
    var interval: DateInterval { DateInterval(start: start, end: max(start, end)) }
}

/// When to ask "Where were you?", for the card.
struct AwayAskingHours: Codable, Equatable, Sendable {
    /// Minutes after midnight. A gap is asked about when it starts at or
    /// after `startMinute` and before `endMinute`.
    var startMinute = 7 * 60
    var endMinute = 20 * 60

    func contains(_ date: Date, calendar: Calendar) -> Bool {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        if startMinute <= endMinute { return minute >= startMinute && minute < endMinute }
        // Across midnight (say 22:00–02:00).
        return minute >= startMinute || minute < endMinute
    }
}

enum ActivityAway {
    /// The stand-in stretch's app id is this followed by the label's id.
    static let appPrefix = "nidus.away/"
    static let appName = "Away"

    /// "Ask about time away": Off (0) or a threshold in minutes.
    static let thresholdChoices = [0, 10, 15, 30, 60]
    /// Off until it is turned on (0.8.1; 0.8.0 asked after 15 minutes). A
    /// preference nobody set follows this, so the card stops for anyone who
    /// never chose a threshold. Gaps can be labelled on the day ribbon either
    /// way.
    static let defaultThresholdMinutes = 0
    /// Gaps shorter than this offer no chips on the ribbon.
    static let laterMinimum: TimeInterval = 5 * 60
    /// The card goes by itself after this, which is Skip.
    static let cardLifetime: TimeInterval = 90
    /// A gap held back by a strict session is still asked about after it,
    /// if it ended less than this long ago.
    static let holdLimit: TimeInterval = 4 * 3600
    /// A gap longer than this is a night or a weekend away, not something to
    /// label from a card: it is never asked about (the ribbon can still
    /// label it).
    static let longestAsked: TimeInterval = 12 * 3600
    /// A calendar event covering at least this share of a gap names it.
    static let coverShare = 0.5

    // MARK: Asking

    /// Whether a gap that just ended deserves the card: asking is on, the gap
    /// is at least the threshold and at most `longestAsked`, it started
    /// inside the asking hours and all-day tracking is on. A strict session
    /// is the caller's to judge.
    static func shouldAsk(gap: DateInterval, thresholdMinutes: Int, hours: AwayAskingHours, tracking: Bool,
                          calendar: Calendar) -> Bool {
        guard tracking, thresholdMinutes > 0 else { return false }
        guard gap.duration >= TimeInterval(thresholdMinutes) * 60, gap.duration <= longestAsked else { return false }
        return hours.contains(gap.start, calendar: calendar)
    }

    /// A gap held back during a strict session is still worth asking about.
    static func stillAskable(_ gap: DateInterval, at now: Date) -> Bool {
        now.timeIntervalSince(gap.end) < holdLimit
    }

    /// The event that covered at least half the gap, the one covering most.
    /// All-day, declined and cancelled events never count.
    static func coveringEvent(_ gap: DateInterval, in events: [CalendarEvent]) -> CalendarEvent? {
        guard gap.duration > 0 else { return nil }
        var best: (event: CalendarEvent, overlap: TimeInterval)?
        for event in events where !event.isAllDay && !event.isDeclined && !event.isCancelled {
            let overlap = min(event.end, gap.end).timeIntervalSince(max(event.start, gap.start))
            guard overlap >= gap.duration * coverShare else { continue }
            if overlap > (best?.overlap ?? 0) { best = (event, overlap) }
        }
        return best?.event
    }

    /// The chips in the card's order: Meeting first when a meeting covered
    /// the gap, then the rest as listed, at most `AwayLabel.chipLimit`.
    static func chips(_ labels: [AwayLabel], meetingFirst: Bool) -> [AwayLabel] {
        var ordered = labels
        if meetingFirst, let index = ordered.firstIndex(where: \.isMeeting) {
            ordered.insert(ordered.remove(at: index), at: 0)
        }
        return Array(ordered.prefix(AwayLabel.chipLimit))
    }

    // MARK: Time

    /// `interval` without the parts inside any of `taken`, in order.
    static func pieces(of interval: DateInterval, avoiding taken: [DateInterval]) -> [DateInterval] {
        var pieces = [interval]
        for block in taken.sorted(by: { $0.start < $1.start }) {
            pieces = pieces.flatMap { piece -> [DateInterval] in
                guard block.end > piece.start, block.start < piece.end else { return [piece] }
                var left: [DateInterval] = []
                if block.start > piece.start { left.append(DateInterval(start: piece.start, end: block.start)) }
                if block.end < piece.end { left.append(DateInterval(start: block.end, end: piece.end)) }
                return left
            }
        }
        return pieces.filter { $0.duration >= 1 }
    }

    /// The part of an interval on each calendar day it touches, in order.
    static func split(_ interval: DateInterval, calendar: Calendar) -> [(day: String, interval: DateInterval)] {
        var result: [(String, DateInterval)] = []
        var start = interval.start
        while start < interval.end {
            let next = calendar.dateInterval(of: .day, for: start)?.end ?? interval.end
            let end = min(next > start ? next : interval.end, interval.end)
            result.append((ActivityDayLog.key(for: start, calendar: calendar), DateInterval(start: start, end: end)))
            start = end
        }
        return result
    }

    /// The stand-in stretch an entry counts through.
    static func stretch(for entry: AwayEntry) -> FocusActivitySegment {
        FocusActivitySegment(id: "away-" + entry.id, start: entry.start, end: entry.end,
                             appID: appPrefix + entry.labelID, appName: appName, title: entry.labelName,
                             continuity: -1)
    }

    static func isAway(appID: String) -> Bool { appID.hasPrefix(appPrefix) }

    /// The label id inside a stand-in's app id, nil for any other app.
    static func labelID(fromAppID appID: String) -> String? {
        guard appID.hasPrefix(appPrefix) else { return nil }
        return String(appID.dropFirst(appPrefix.count))
    }

    /// Totals by label name for a day or a range, longest first.
    static func summary(_ entries: [AwayEntry]) -> [(name: String, labelID: String, seconds: TimeInterval, count: Int)] {
        var byName: [String: (labelID: String, seconds: TimeInterval, count: Int)] = [:]
        for entry in entries where entry.seconds > 0 {
            var row = byName[entry.labelName] ?? (entry.labelID, 0, 0)
            row.seconds += entry.seconds
            row.count += 1
            byName[entry.labelName] = row
        }
        return byName.map { (name: $0.key, labelID: $0.value.labelID, seconds: $0.value.seconds, count: $0.value.count) }
            .sorted { $0.seconds == $1.seconds ? $0.name < $1.name : $0.seconds > $1.seconds }
    }
}

// MARK: - In the day's file

extension ActivityDayLog {
    /// The longest highlight kept.
    static let highlightLimit = 160

    var awayEntries: [AwayEntry] { away ?? [] }
    var awaySeconds: TimeInterval { awayEntries.reduce(0) { $0 + $1.seconds } }

    /// What category time is counted from: the stretches, and a stand-in for
    /// each away entry whose label counts somewhere, in time order. Never for
    /// Apps, Websites or Documents.
    func countedStretches(by categorizer: ActivityCategorizer) -> [FocusActivitySegment] {
        let counted = awayEntries.filter { categorizer.counts(awayLabel: $0.labelID) }
        guard !counted.isEmpty else { return stretches }
        return (stretches + counted.map(ActivityAway.stretch(for:))).sorted { $0.start < $1.start }
    }

    /// Labels the part of `interval` inside this day that no recorded stretch
    /// (nor anything in `alsoTaken`, such as the stretch still open) covers.
    /// A label already there is replaced where the two overlap.
    mutating func label(_ interval: DateInterval, with label: AwayLabel, alsoTaken: [DateInterval] = []) {
        var entries = awayEntries
        // Cut what was there out of the interval's way.
        entries = entries.flatMap { entry -> [AwayEntry] in
            ActivityAway.pieces(of: entry.interval, avoiding: [interval]).enumerated().map { index, piece in
                var kept = entry
                if index > 0 { kept.id = UUID().uuidString }
                kept.start = piece.start
                kept.end = piece.end
                return kept
            }
        }
        for piece in ActivityAway.pieces(of: interval, avoiding: recordedIntervals + alsoTaken) {
            entries.append(AwayEntry(start: piece.start, end: piece.end, labelID: label.id, labelName: label.name))
        }
        entries.sort { $0.start < $1.start }
        away = entries.isEmpty ? nil : entries
    }

    mutating func removeAway(id: String) {
        var entries = awayEntries
        entries.removeAll { $0.id == id }
        away = entries.isEmpty ? nil : entries
    }

    /// The labelled entry at a moment, if any.
    func awayEntry(at date: Date) -> AwayEntry? {
        awayEntries.first { $0.start <= date && date < $0.end }
    }

    /// The empty time around a moment: between the recorded stretches (and
    /// labelled entries) either side of it, inside `bounds`. nil when the
    /// moment is in recorded or labelled time, or the gap is shorter than
    /// `minimum`.
    /// `alsoTaken`: time recorded elsewhere that the ribbon draws, such as a
    /// session's own record where this file has none.
    func unlabelledGap(at date: Date, within bounds: DateInterval,
                       minimum: TimeInterval = ActivityAway.laterMinimum,
                       alsoTaken: [DateInterval] = []) -> DateInterval? {
        guard bounds.contains(date) else { return nil }
        let taken = recordedIntervals + awayEntries.map(\.interval) + alsoTaken
        guard !taken.contains(where: { $0.start <= date && date < $0.end }) else { return nil }
        let start = taken.map(\.end).filter { $0 <= date }.max().map { max($0, bounds.start) } ?? bounds.start
        let end = taken.map(\.start).filter { $0 > date }.min().map { min($0, bounds.end) } ?? bounds.end
        guard end.timeIntervalSince(start) >= minimum else { return nil }
        return DateInterval(start: start, end: end)
    }

    /// A highlight as it is kept: one line, trimmed, at most the limit.
    static func keptHighlight(_ text: String?) -> String? {
        guard let text else { return nil }
        let line = text.replacingOccurrences(of: "\n", with: " ").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !line.isEmpty else { return nil }
        return String(line.prefix(highlightLimit))
    }

    /// Takes the away entries and highlight from another copy of this day
    /// (time from this run, joined to a file that could not be read before).
    mutating func adoptExtras(from other: ActivityDayLog) {
        if let entries = other.away, !entries.isEmpty {
            var merged = awayEntries
            for entry in entries where !merged.contains(where: { $0.id == entry.id }) { merged.append(entry) }
            away = merged.sorted { $0.start < $1.start }
        }
        if let highlight = other.highlight { self.highlight = highlight }
    }
}
