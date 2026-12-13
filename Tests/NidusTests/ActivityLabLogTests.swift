//
//  ActivityLabLogTests.swift
//  NidusTests
//
//  The daily lab log: one fixture day written out as Markdown, section by
//  section and in order, an empty day, escaping, and the file's name.
//

import Foundation
import Testing
@testable import Nidus

private let safari = "com.apple.Safari"
private let preview = "com.apple.Preview"
private let xcode = ActivityProjectTitle.xcodeID
private let slack = "com.tinyspeck.slackmacgap"

struct ActivityLabLogTests {
    static let zone = ZonedCalendar("America/New_York")
    var calendar: Calendar { Self.zone.calendar }
    /// Tuesday, December 8, 2026.
    var day: Date { Self.zone.date(2026, 12, 8, 15) }
    var now: Date { Self.zone.date(2026, 12, 13, 12) }

    func at(_ hour: Int, _ minute: Int = 0, day: Int = 8) -> Date { Self.zone.date(2026, 12, day, hour, minute) }

    func stretch(_ app: String, _ name: String, title: String? = nil, site: String? = nil, url: String? = nil,
                 from start: (Int, Int), minutes: Double) -> FocusActivitySegment {
        let begin = at(start.0, start.1)
        return FocusActivitySegment(start: begin, end: begin.addingTimeInterval(minutes * 60), appID: app, appName: name,
                                    site: site, title: title, url: url)
    }

    var categorizer: ActivityCategorizer {
        var work = FocusCategory.workSeed
        work.apps = [BlockedApp(bundleID: preview, name: "Preview"), BlockedApp(bundleID: xcode, name: "Xcode")]
        let social = FocusCategory(id: "social", name: "Social", symbol: "person", apps: [], websites: ["x.com"])
        return ActivityCategorizer(categories: [social], work: work, awayLabels: AwayLabel.defaults)
    }

    var fixture: ActivityDayLog {
        var log = ActivityDayLog(day: "2026-12-08")
        log.stretches = [
            stretch(preview, "Preview", title: "Gene *regulatory* [networks]", from: (9, 0), minutes: 40),
            stretch(safari, "Safari", title: "Single-cell atlas", site: "nature.com",
                    url: "https://www.nature.com/articles/abc?ref=feed", from: (9, 40), minutes: 30),
            stretch(safari, "Safari", title: "Home / X", site: "x.com", from: (10, 10), minutes: 10),
            stretch(xcode, "Xcode", title: "nidus", from: (10, 20), minutes: 60),
            stretch(slack, "Slack", title: "secret channel", from: (11, 20), minutes: 15),
        ]
        log.away = [
            AwayEntry(start: at(12), end: at(12, 30), labelID: "lunch", labelName: "Lunch"),
            AwayEntry(start: at(13), end: at(14, 30), labelID: "bench", labelName: "Bench"),
        ]
        log.highlight = "Western blot finally worked"
        return log
    }

    var sessions: [SessionEntry] {
        [
            SessionEntry(start: at(9), end: at(10), focused: 55 * 60, planned: 3600, outcome: .completed,
                         goal: "Read the GRN review", finished: true, projectName: "Thesis"),
            SessionEntry(start: at(16), end: at(16, 30), focused: 20 * 60, planned: 3600, outcome: .endedEarly, goal: ""),
            // Another day.
            SessionEntry(start: at(9, day: 9), end: at(10, day: 9), focused: 3600, planned: 3600, outcome: .completed,
                         goal: "Tomorrow's work"),
        ]
    }

    func markdown(_ logs: [ActivityDayLog], sessions: [SessionEntry] = [], excluded: Set<String> = [slack]) -> String {
        ActivityLabLog.markdown(day: day, logs: logs, sessions: sessions, categorizer: categorizer, excluded: excluded,
                                calendar: calendar, now: now, appVersion: "0.8.4")
    }

    @Test func aFullDayReadsInOrder() {
        let text = markdown([fixture], sessions: sessions)
        let lines = text.components(separatedBy: "\n")
        #expect(lines.first == "# Lab log \u{2014} Tuesday, December 8, 2026")
        #expect(lines.contains("> Western blot finally worked"))
        let headings = lines.filter { $0.hasPrefix("## ") }
        #expect(headings == ["## Focus sessions", "## Time by category", "## Documents and pages", "## Coding projects",
                             "## Time away"])
        #expect(text.hasSuffix("---\n\nExported from Nidus 0.8.4 on December 13, 2026.\n"))
    }

    @Test func sessionsHaveTheirTimeGoalProjectAndOutcome() {
        let lines = markdown([fixture], sessions: sessions).components(separatedBy: "\n")
        #expect(lines.contains("- 09:00\u{2013}10:00 \u{00B7} Read the GRN review \u{00B7} Project: Thesis \u{00B7} 55 min focused \u{00B7} completed, goal finished"))
        #expect(lines.contains("- 16:00\u{2013}16:30 \u{00B7} No goal \u{00B7} 20 min focused \u{00B7} ended early"))
        #expect(!lines.contains { $0.contains("Tomorrow") }, "only the day's own sessions")
    }

    @Test func categoriesCountAsActivityDoesWithTotals() {
        let lines = markdown([fixture]).components(separatedBy: "\n")
        // Work: Preview 40, Xcode 60 and Bench 90 (it counts as Work); Lunch counts nowhere.
        #expect(lines.contains("- Work: 3 h 10 min (83%)"))
        #expect(lines.contains("- Uncategorized: 30 min (13%)"))
        #expect(lines.contains("- Social: 10 min (4%)"))
        #expect(lines.contains("- **Total: 3 h 50 min**"))
        let work = lines.firstIndex(of: "- Work: 3 h 10 min (83%)") ?? 0
        let social = lines.firstIndex(of: "- Social: 10 min (4%)") ?? 0
        #expect(work < social, "longest first")
    }

    @Test func documentsAreRankedLinkedAndEscaped() {
        let lines = markdown([fixture]).components(separatedBy: "\n")
        #expect(lines.contains("1. Gene \\*regulatory\\* \\[networks\\] \u{2014} Preview \u{2014} 40 min"))
        #expect(lines.contains("2. [Single-cell atlas](https://www.nature.com/articles/abc) \u{2014} nature.com \u{00B7} Safari \u{2014} 30 min"),
                "the link drops the query, as the day file keeps addresses")
        #expect(lines.contains("3. Home / X \u{2014} x.com \u{00B7} Safari \u{2014} 10 min"))
        #expect(!lines.contains { $0.hasPrefix("4. ") }, "a coding project is listed under its own heading")
    }

    @Test func projectsAndTimeAway() {
        let lines = markdown([fixture]).components(separatedBy: "\n")
        #expect(lines.contains("- nidus \u{2014} 1 h"))
        #expect(lines.contains("- Bench \u{2014} 1 h 30 min"))
        #expect(lines.contains("- Lunch \u{2014} 30 min"))
        let bench = lines.firstIndex(of: "- Bench \u{2014} 1 h 30 min") ?? 0
        let lunch = lines.firstIndex(of: "- Lunch \u{2014} 30 min") ?? 0
        #expect(bench < lunch)
    }

    @Test func excludedAppsAreLeftOut() {
        let text = markdown([fixture], excluded: [slack])
        #expect(!text.contains("secret"))
        #expect(!text.contains("Slack"))
        let shown = markdown([fixture], excluded: [])
        #expect(shown.contains("secret channel"))
    }

    @Test func onlyTheDaysOwnFileIsUsed() {
        var other = fixture
        other.day = "2026-12-09"
        other.highlight = "Not this day"
        let text = markdown([other])
        #expect(!text.contains("Not this day"))
        #expect(text.contains("Nothing was recorded on this day."))
    }

    @Test func anEmptyDayIsShortAndSaysSo() {
        let text = markdown([])
        #expect(text == """
        # Lab log \u{2014} Tuesday, December 8, 2026

        Nothing was recorded on this day.

        ---

        Exported from Nidus 0.8.4 on December 13, 2026.

        """)
    }

    @Test func markdownCharactersAreEscaped() {
        #expect(ActivityLabLog.escaped("*Draft* [v2] <b>_x_ `code` a|b") == "\\*Draft\\* \\[v2\\] \\<b\\>\\_x\\_ \\`code\\` a\\|b")
        #expect(ActivityLabLog.escaped("# Not a heading") == "\\# Not a heading")
        #expect(ActivityLabLog.escaped("- not a list") == "\\- not a list")
        #expect(ActivityLabLog.escaped("nature.com - home") == "nature.com - home", "dots and inner dashes stay")
        #expect(ActivityLabLog.escaped("two\nlines") == "two lines")
        #expect(ActivityLabLog.linkTarget("https://a.org/x (1)") == "https://a.org/x%20%281%29")
    }

    @Test func durationsReadPlainly() {
        #expect(ActivityLabLog.duration(0) == "0 min")
        #expect(ActivityLabLog.duration(20) == "<1 min")
        #expect(ActivityLabLog.duration(45 * 60) == "45 min")
        #expect(ActivityLabLog.duration(3600) == "1 h")
        #expect(ActivityLabLog.duration(3900) == "1 h 5 min")
        #expect(ActivityLabLog.percent(0.001) == "<1%")
        #expect(ActivityLabLog.percent(0.5) == "50%")
    }

    @Test func theFileIsNamedForTheDay() {
        #expect(ActivityLabLog.fileName(for: day, calendar: calendar) == "Nidus lab log 2026-12-08.md")
        // Late in the evening in New York is the next day in UTC; the name follows the calendar.
        let late = Self.zone.date(2026, 12, 8, 23, 30)
        #expect(ActivityLabLog.fileName(for: late, calendar: calendar) == "Nidus lab log 2026-12-08.md")
    }
}
