//
//  ActivityExport.swift
//  Nidus
//
//  A separate, opt-in detailed CSV. The longstanding session CSV schema
//  remains stable for the tools that already consume it.
//

import Foundation

enum ActivityExport {
    /// The first eleven keep their places; 0.8.1 appended the last five for
    /// analysis in a spreadsheet or a notebook.
    static let columns = ["date", "start", "end", "app", "host", "title", "url", "in_focus", "project", "goal", "seconds",
                          "category", "counts_as", "bundle_id", "kind", "start_local"]

    /// Where a row came from: a recorded stretch, labelled time away, or a
    /// session with no daily record behind it.
    enum Kind: String { case app, away, session }

    /// One row a stretch, cut where a session starts or ends so `in_focus` is
    /// true of the whole row. A session with no daily record behind it gives
    /// its own rows, spanning the session; one partly in the record gives a
    /// row for each part of its timeline the record doesn't cover. `category` and `counts_as` are read
    /// by `categorizer` as Activity reads them now; without one they are blank.
    static func csv(logs: [ActivityDayLog], sessions: [SessionEntry], categorizer: ActivityCategorizer? = nil,
                    calendar: Calendar = .current) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let local = DateFormatter()
        local.locale = Locale(identifier: "en_US_POSIX")
        local.calendar = Calendar(identifier: .gregorian)
        local.timeZone = calendar.timeZone
        local.dateFormat = "yyyy-MM-dd HH:mm:ss"
        let stretches = logs.flatMap(\.stretches)
        var rows: [(start: Date, fields: [String])] = []
        func reading(appID: String, site: String?, url: String?, title: String?, choice: ActivityVisitChoice? = nil) -> [String] {
            guard let categorizer else { return ["", ""] }
            let group = choice?.groupID ?? categorizer.category(appID: appID, site: site, url: url, title: title)
            return [categorizer.label(of: group).name, categorizer.role(forGroup: group)?.rawValue ?? ""]
        }
        func add(_ start: Date, _ end: Date, app: String, appID: String, site: String?, title: String?, url: String?,
                 session: SessionEntry?, seconds: TimeInterval, kind: Kind, choice: ActivityVisitChoice? = nil) {
            rows.append((start, [ActivityDayLog.key(for: start, calendar: calendar), formatter.string(from: start),
                                 formatter.string(from: end), app, site ?? "", title ?? "", url ?? "",
                                 session == nil ? "false" : "true", session?.projectName ?? "", session?.goal ?? "",
                                 String(seconds)]
                         + reading(appID: appID, site: site, url: url, title: title, choice: choice)
                         + [appID, kind.rawValue, local.string(from: start)]))
        }
        for stretch in stretches {
            let overlapping = sessions.filter { $0.end > stretch.start && $0.start < stretch.end }
            let inside = overlapping.flatMap { [$0.start, $0.end] }.filter { $0 > stretch.start && $0 < stretch.end }
            let cuts = Array(Set(inside + [stretch.start, stretch.end])).sorted()
            for (start, end) in zip(cuts, cuts.dropFirst()) {
                let middle = start.addingTimeInterval(end.timeIntervalSince(start) / 2)
                add(start, end, app: stretch.appName, appID: stretch.appID, site: stretch.site, title: stretch.title,
                    url: stretch.url, session: overlapping.first { $0.start <= middle && middle < $0.end },
                    seconds: end.timeIntervalSince(start), kind: .app, choice: stretch.visitChoice)
            }
        }
        // Labelled time away is a row of its own: app Away, the label as its
        // title, never in focus.
        // Its bundle_id is blank: no app was in front.
        for entry in logs.flatMap(\.awayEntries) where entry.seconds > 0 {
            rows.append((entry.start, [ActivityDayLog.key(for: entry.start, calendar: calendar), formatter.string(from: entry.start),
                                       formatter.string(from: entry.end), ActivityAway.appName, "", entry.labelName, "",
                                       "false", "", "", String(entry.seconds)]
                         + reading(appID: ActivityAway.appPrefix + entry.labelID, site: nil, url: nil, title: nil)
                         + ["", Kind.away.rawValue, local.string(from: entry.start)]))
        }
        // A session partly in the daily record adds what its own timeline
        // shows and the record doesn't, worked out as Activity does
        // (ActivityCoverage.uncoveredPart); one not in it at all gives its
        // own rows, spanning the session.
        let days = logs.filter { !$0.isEmpty }
        let recorded = ActivityCoverage(intervals: days.lazy.flatMap(\.recordedIntervals))
        for session in sessions {
            if let missing = ActivityCoverage.uncoveredPart(of: session, recorded: recorded, days: days, calendar: calendar) {
                for piece in missing {
                    add(piece.start, piece.end, app: piece.appName, appID: piece.appID, site: piece.site, title: piece.title,
                        url: piece.url, session: session, seconds: piece.seconds, kind: .session)
                }
                continue
            }
            let details: [FocusActivity]
            if let activity = session.activity {
                details = activity
            } else {
                // Older sessions recorded only totals by application.
                details = session.foreground.keys.sorted().map { appID in
                    FocusActivity(id: appID, appID: appID, appName: session.names[appID] ?? appID,
                                  seconds: session.foreground[appID] ?? 0)
                }
            }
            for row in details where row.seconds.isFinite && row.seconds > 0 {
                add(session.start, session.end, app: row.appName, appID: row.appID, site: row.site, title: row.title,
                    url: nil, session: session, seconds: row.seconds, kind: .session)
            }
        }
        rows.sort { $0.start < $1.start }
        let lines = [columns.joined(separator: ",")] + rows.map { $0.fields.map(field).joined(separator: ",") }
        return lines.joined(separator: "\r\n") + "\r\n"
    }

    /// A leading apostrophe on text a spreadsheet would read as a formula.
    static func neutralized(_ text: String) -> String {
        let first = text.drop(while: { $0.isWhitespace }).first
        return first.map({ "=+-@".contains($0) }) == true ? "'" + text : text
    }

    /// RFC 4180 quoting plus a leading apostrophe for spreadsheet formulas.
    private static func field(_ text: String) -> String {
        let safe = neutralized(text)
        // By byte: CRLF is one Character, equal to neither "\n" nor "\r".
        if safe.utf8.contains(where: { $0 == 0x2C || $0 == 0x22 || $0 == 0x0A || $0 == 0x0D }) {
            return "\"" + safe.replacingOccurrences(of: "\"", with: "\"\"") + "\""
        }
        return safe
    }
}
