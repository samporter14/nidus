//
//  ActivitySearch.swift
//  Nidus
//
//  "Which paper was I reading on Tuesday?": a search over the days of
//  activity still kept on this Mac. It reads what the day files and the
//  session history already hold (page and window names, sites, addresses,
//  apps, coding projects, labelled time away, the day's highlight, session
//  goals and projects) and nothing else. Nothing leaves the Mac.
//
//  Pure: the page loads the days and hands them here, so every rule below is
//  tested without a model or a disk.
//

import Foundation

enum ActivitySearch {
    /// More hits than anyone reads; past it the page says the list was cut.
    static let resultLimit = 200
    /// Stretches of the same page or window this close together are one hit:
    /// a quick look at another app in the middle of reading doesn't split it.
    static let mergeGap: TimeInterval = 5 * 60

    // MARK: The query

    /// What was typed, as words that must all be found. Case and accents
    /// don't matter ("resume" finds "Résumé"), and each word may be anywhere
    /// in what a hit holds, part of a longer word included ("nat" finds
    /// "nature.com").
    struct Query: Equatable, Sendable {
        let words: [String]

        init(_ text: String) {
            words = ActivitySearch.fold(text).split(whereSeparator: \.isWhitespace).map(String.init)
        }

        var isEmpty: Bool { words.isEmpty }

        /// Every word is somewhere in the text, which is folded first.
        func matches(_ text: String) -> Bool {
            guard !words.isEmpty else { return false }
            let folded = ActivitySearch.fold(text)
            return words.allSatisfy { folded.contains($0) }
        }
    }

    /// Lower case with accents folded, so the comparison ignores both.
    static func fold(_ text: String) -> String {
        text.folding(options: [.caseInsensitive, .diacriticInsensitive], locale: nil).lowercased()
    }

    // MARK: The range

    /// How far back to look. Everything kept is "All".
    enum DayRange: String, CaseIterable, Identifiable, Sendable {
        case all, week, month
        var id: String { rawValue }

        var title: String {
            switch self {
            case .all: return "All"
            case .week: return "Last 7 days"
            case .month: return "Last 30 days"
            }
        }

        /// The number of days, today included; nil for all of them.
        var days: Int? {
            switch self {
            case .all: return nil
            case .week: return 7
            case .month: return 30
            }
        }

        /// The first day key inside the range; nil for no limit.
        func firstDay(now: Date, calendar: Calendar) -> String? {
            days.flatMap { ActivityDayLog.retentionStart(days: $0, today: now, calendar: calendar) }
        }

        /// The day keys to read, oldest first; nil means every file there is.
        func dayKeys(now: Date, calendar: Calendar) -> [String]? {
            guard let days else { return nil }
            return (0..<days).reversed().compactMap { back in
                calendar.date(byAdding: .day, value: -back, to: now).map { ActivityDayLog.key(for: $0, calendar: calendar) }
            }
        }
    }

    // MARK: Hits

    /// One thing found: a stretch of one page or window (stretches close
    /// together joined), a focus session, labelled time away, or a day's
    /// highlight.
    struct Hit: Identifiable, Equatable, Sendable {
        enum Kind: String, Sendable { case activity, session, away, highlight }

        var id: String
        var kind: Kind
        /// `YYYY-MM-DD`, the day it is in.
        var day: String
        var start: Date
        var end: Date
        /// Time counted: the stretches' own time for activity (gaps between
        /// joined stretches left out), the focused time for a session.
        var seconds: TimeInterval
        var appID: String?
        var appName: String
        /// The page or window name, a session's goal, an away label, or the
        /// highlight itself.
        var title: String?
        /// A site label or domain.
        var site: String?
        /// The page's latest address, kept without query or fragment.
        var url: String?
        /// A coding app's project, or a session's project.
        var project: String?
        /// How many stretches were joined into this hit.
        var count = 1
    }

    struct Result: Equatable, Sendable {
        /// Newest first, at most the limit.
        var hits: [Hit]
        /// How many were found before the list was cut.
        var total: Int
        /// Whether any day searched still holds page or window names. False
        /// when names aren't kept, so the page can say why titles never match.
        var titlesRecorded: Bool

        var capped: Bool { total > hits.count }

        static let empty = Result(hits: [], total: 0, titlesRecorded: true)
    }

    /// What a stretch is searched by: its name, site, address, app and, for
    /// a coding app, its project.
    static func text(of stretch: FocusActivitySegment) -> String {
        [stretch.title, stretch.site, stretch.url, stretch.appName,
         ActivityOverrides.project(appID: stretch.appID, title: stretch.title)]
            .compactMap { $0 }.joined(separator: "\n")
    }

    /// Everything in `logs` and `sessions` that the query finds, inside the
    /// range, newest first and at most `limit`. Excluded apps are taken out
    /// first, as every Activity view takes them out (ActivityDayLog.hiding).
    static func search(_ query: Query, logs: [ActivityDayLog], sessions: [SessionEntry], excluded: Set<String> = [],
                       range: DayRange = .all, now: Date, calendar: Calendar, limit: Int = resultLimit) -> Result {
        let first = range.firstDay(now: now, calendar: calendar)
        let days = logs.filter { first == nil || $0.day >= first! }
        let titles = days.isEmpty || days.contains { $0.hasTitles }
        guard !query.isEmpty else { return Result(hits: [], total: 0, titlesRecorded: titles) }
        var hits: [Hit] = []
        for log in days {
            let visible = log.hiding(excluded)
            hits += activityHits(query, in: visible)
            for entry in visible.awayEntries where entry.seconds > 0 {
                guard query.matches(entry.labelName + "\n" + ActivityAway.appName) else { continue }
                hits.append(Hit(id: "away-" + entry.id, kind: .away, day: log.day, start: entry.start, end: entry.end,
                                seconds: entry.seconds, appName: ActivityAway.appName, title: entry.labelName))
            }
            if let highlight = visible.highlight, query.matches(highlight),
               let start = date(ofDay: log.day, calendar: calendar) {
                hits.append(Hit(id: "highlight-" + log.day, kind: .highlight, day: log.day, start: start, end: start,
                                seconds: 0, appName: "Highlight", title: highlight))
            }
        }
        for session in sessions {
            let day = ActivityDayLog.key(for: session.start, calendar: calendar)
            guard first == nil || day >= first! else { continue }
            let text = [session.goal, session.projectName ?? ""].joined(separator: "\n")
            guard query.matches(text) else { continue }
            hits.append(Hit(id: "session-" + session.id.uuidString, kind: .session, day: day, start: session.start,
                            end: session.end, seconds: session.focused, appName: "Focus session",
                            title: session.goal.isEmpty ? nil : session.goal, project: session.projectName))
        }
        hits.sort { $0.start != $1.start ? $0.start > $1.start : $0.id < $1.id }
        return Result(hits: Array(hits.prefix(max(0, limit))), total: hits.count, titlesRecorded: titles)
    }

    /// The day's stretches the query finds, joined where the same app, name
    /// and site come back within `mergeGap` of the last time.
    static func activityHits(_ query: Query, in log: ActivityDayLog) -> [Hit] {
        var hits: [Hit] = []
        var open: [String: Int] = [:]
        for stretch in log.stretches where stretch.end > stretch.start && query.matches(text(of: stretch)) {
            let key = [stretch.appID, stretch.title ?? "", stretch.site ?? ""].joined(separator: "\u{1}")
            if let index = open[key], stretch.start.timeIntervalSince(hits[index].end) <= mergeGap {
                hits[index].end = max(hits[index].end, stretch.end)
                hits[index].seconds += stretch.seconds
                hits[index].count += 1
                if let url = stretch.url { hits[index].url = url }
                continue
            }
            open[key] = hits.count
            hits.append(Hit(id: "activity-" + stretch.id, kind: .activity, day: log.day, start: stretch.start,
                            end: stretch.end, seconds: stretch.seconds, appID: stretch.appID, appName: stretch.appName,
                            title: stretch.title, site: stretch.site, url: stretch.url,
                            project: ActivityOverrides.project(appID: stretch.appID, title: stretch.title)))
        }
        return hits
    }

    /// Midnight at the start of a day key, in the calendar's time zone.
    static func date(ofDay key: String, calendar: Calendar) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }
}
