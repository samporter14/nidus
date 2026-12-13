//
//  ActivityLabLog.swift
//  Nidus
//
//  One day written up as Markdown, for a lab notebook: the highlight, the
//  focus sessions, time by category, the documents and pages that took the
//  most time, coding projects and labelled time away. Built from what the
//  day's file and the session history already hold; nothing else is read.
//
//  Pure, so the whole page is tested from a fixture day. Times are written
//  in the calendar's time zone, 24-hour, so a log reads the same anywhere.
//

import Foundation

enum ActivityLabLog {
    /// The documents and pages listed, longest first.
    static let topTitleLimit = 15

    /// "Nidus lab log 2026-12-08.md".
    static func fileName(for day: Date, calendar: Calendar) -> String {
        "Nidus lab log \(ActivityDayLog.key(for: day, calendar: calendar)).md"
    }

    /// The day containing `day` as Markdown. `logs` may hold other days and
    /// `sessions` other sessions: only the day's own are used. `excluded`
    /// apps are taken out as Activity takes them out. Categories are read by
    /// `categorizer` as Activity reads them now.
    static func markdown(day: Date, logs: [ActivityDayLog], sessions: [SessionEntry], categorizer: ActivityCategorizer,
                         excluded: Set<String> = [], calendar: Calendar, now: Date, appVersion: String) -> String {
        let key = ActivityDayLog.key(for: day, calendar: calendar)
        let dayLogs = logs.filter { $0.day == key }.map { $0.hiding(excluded) }
        let interval = calendar.dateInterval(of: .day, for: day)
            ?? DateInterval(start: calendar.startOfDay(for: day), duration: 86_400)
        let daySessions = sessions.filter { $0.start < interval.end && $0.end > interval.start }
            .sorted { $0.start < $1.start }
        let stretches = dayLogs.flatMap(\.stretches).filter { $0.end > $0.start }

        var lines = ["# Lab log \u{2014} \(dayTitle(day, calendar: calendar))", ""]
        if let highlight = dayLogs.compactMap(\.highlight).last, !highlight.isEmpty {
            lines += ["> " + escaped(highlight), ""]
        }
        var sections = 0
        func section(_ title: String, _ body: [String]) {
            guard !body.isEmpty else { return }
            sections += 1
            lines += ["## " + title, ""] + body + [""]
        }
        section("Focus sessions", daySessions.map { sessionLine($0, calendar: calendar) })
        section("Time by category", categoryLines(dayLogs, categorizer: categorizer))
        section("Documents and pages", titleLines(stretches))
        section("Coding projects", projectLines(stretches))
        section("Time away", ActivityAway.summary(dayLogs.flatMap(\.awayEntries)).map { row in
            "- \(escaped(row.name)) \u{2014} \(duration(row.seconds))"
        })
        if sections == 0 { lines += ["Nothing was recorded on this day.", ""] }
        lines += ["---", "", "Exported from Nidus \(appVersion) on \(dateText(now, calendar: calendar))."]
        return lines.joined(separator: "\n") + "\n"
    }

    // MARK: Sections

    /// "- 09:00–10:30 · Read the Smith paper · Thesis · 85 min focused · completed, goal finished"
    static func sessionLine(_ session: SessionEntry, calendar: Calendar) -> String {
        var parts = [timeRange(session.start, session.end, calendar: calendar)]
        parts.append(session.goal.isEmpty ? "No goal" : escaped(session.goal))
        if let project = session.projectName, !project.isEmpty { parts.append("Project: " + escaped(project)) }
        parts.append(duration(session.focused) + " focused")
        var outcome: String
        switch session.outcome {
        case .completed: outcome = "completed"
        case .endedEarly: outcome = "ended early"
        case .expiredWhileAway: outcome = "completed while Nidus was closed"
        }
        if let finished = session.finished { outcome += finished ? ", goal finished" : ", goal not finished" }
        parts.append(outcome)
        return "- " + parts.joined(separator: " \u{00B7} ")
    }

    /// Each group's time and share, longest first, then the total. Labelled
    /// time away counts where its label says, as on the Activity page.
    static func categoryLines(_ logs: [ActivityDayLog], categorizer: ActivityCategorizer) -> [String] {
        let totals = categorizer.totals(of: logs.flatMap { $0.countedStretches(by: categorizer) })
        guard !totals.isEmpty else { return [] }
        let all = totals.reduce(0) { $0 + $1.seconds }
        return totals.map { "- \(escaped($0.name)): \(duration($0.seconds)) (\(percent($0.share)))" }
            + ["- **Total: \(duration(all))**"]
    }

    /// The named stretches by time, joined by name, site and app, with the
    /// latest address as a link. Coding projects are left to their own list.
    static func titleLines(_ stretches: [FocusActivitySegment], limit: Int = topTitleLimit) -> [String] {
        struct Row { var title: String; var site: String?; var app: String; var url: String?; var seconds: TimeInterval; var first: Date }
        var rows: [String: Row] = [:]
        for stretch in stretches {
            // A coding app's title is its project, listed under Coding projects.
            guard ActivityOverrides.project(appID: stretch.appID, title: stretch.title) == nil,
                  let title = stretch.title?.trimmingCharacters(in: .whitespacesAndNewlines), !title.isEmpty else { continue }
            let key = [title, stretch.site ?? "", stretch.appName].joined(separator: "\u{1}")
            var row = rows[key] ?? Row(title: title, site: stretch.site, app: stretch.appName, url: nil, seconds: 0,
                                       first: stretch.start)
            row.seconds += stretch.seconds
            if let url = ActivityProbe.keptURL(stretch.url) { row.url = url }
            rows[key] = row
        }
        let ranked = rows.values.sorted { $0.seconds != $1.seconds ? $0.seconds > $1.seconds : $0.first < $1.first }
        return ranked.prefix(limit).enumerated().map { index, row in
            let name = escaped(row.title)
            let link = row.url.map { "[\(name)](\(linkTarget($0)))" } ?? name
            let source = [row.site, row.app].compactMap { $0 }.map(escaped).joined(separator: " \u{00B7} ")
            return "\(index + 1). \(link) \u{2014} \(source) \u{2014} \(duration(row.seconds))"
        }
    }

    /// Coding projects by time, longest first.
    static func projectLines(_ stretches: [FocusActivitySegment]) -> [String] {
        var seconds: [String: TimeInterval] = [:]
        for stretch in stretches {
            guard let project = ActivityOverrides.project(appID: stretch.appID, title: stretch.title) else { continue }
            seconds[project, default: 0] += stretch.seconds
        }
        return seconds.sorted { $0.value != $1.value ? $0.value > $1.value : $0.key < $1.key }
            .map { "- \(escaped($0.key)) \u{2014} \(duration($0.value))" }
    }

    // MARK: Text

    /// Text with Markdown's own characters escaped, so a page called
    /// "*Draft* [v2]" reads as written and can't make a link, emphasis or
    /// HTML. A leading "#", "+" or "-" is escaped too, so a highlight can't
    /// turn into a heading or a list. Dots and dashes inside stay as they
    /// are, so "nature.com" still reads as itself in the plain file.
    /// Line breaks become spaces: every entry is one line.
    static func escaped(_ text: String) -> String {
        let specials: Set<Character> = ["\\", "`", "*", "_", "[", "]", "<", ">", "|", "~"]
        var out = ""
        if let first = text.first, "#+-".contains(first) { out.append("\\") }
        for character in text {
            if character == "\n" || character == "\r" || character == "\r\n" { out.append(" "); continue }
            if specials.contains(character) { out.append("\\") }
            out.append(character)
        }
        return out
    }

    /// An address as a link target: spaces and parentheses encoded so the
    /// link ends where it should.
    static func linkTarget(_ url: String) -> String {
        url.replacingOccurrences(of: " ", with: "%20")
            .replacingOccurrences(of: "(", with: "%28")
            .replacingOccurrences(of: ")", with: "%29")
    }

    /// "45 min", "1 h 5 min", "2 h", "<1 min".
    static func duration(_ seconds: TimeInterval) -> String {
        guard seconds.isFinite, seconds > 0 else { return "0 min" }
        let minutes = Int((seconds / 60).rounded())
        if minutes == 0 { return "<1 min" }
        let hours = minutes / 60, rest = minutes % 60
        if hours == 0 { return "\(rest) min" }
        return rest == 0 ? "\(hours) h" : "\(hours) h \(rest) min"
    }

    /// "42%"; "<1%" for a sliver.
    static func percent(_ share: Double) -> String {
        let value = Int((share * 100).rounded())
        return value == 0 && share > 0 ? "<1%" : "\(value)%"
    }

    /// "Tuesday, December 8, 2026".
    static func dayTitle(_ date: Date, calendar: Calendar) -> String {
        formatter("EEEE, MMMM d, yyyy", calendar: calendar).string(from: date)
    }

    /// "December 13, 2026".
    static func dateText(_ date: Date, calendar: Calendar) -> String {
        formatter("MMMM d, yyyy", calendar: calendar).string(from: date)
    }

    /// "09:00–10:30".
    static func timeRange(_ start: Date, _ end: Date, calendar: Calendar) -> String {
        let time = formatter("HH:mm", calendar: calendar)
        return time.string(from: start) + "\u{2013}" + time.string(from: end)
    }

    private static func formatter(_ format: String, calendar: Calendar) -> DateFormatter {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = format
        return formatter
    }
}
