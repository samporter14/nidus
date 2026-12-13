//
//  ActivitySearchTests.swift
//  NidusTests
//
//  Searching the kept days of activity: the words typed, what each kind of
//  record is found by, joining nearby stretches into one hit, the order and
//  the cap, the date range, excluded apps and days kept without names.
//

import Foundation
import Testing
@testable import Nidus

private let safari = "com.apple.Safari"
private let preview = "com.apple.Preview"
private let xcode = ActivityProjectTitle.xcodeID
private let slack = "com.tinyspeck.slackmacgap"

struct ActivitySearchTests {
    static let zone = ZonedCalendar("America/New_York")
    var calendar: Calendar { Self.zone.calendar }
    /// Sunday, December 13, 2026, noon.
    var now: Date { Self.zone.date(2026, 12, 13, 12) }

    func at(_ day: Int, _ hour: Int, _ minute: Int = 0) -> Date { Self.zone.date(2026, 12, day, hour, minute) }

    func stretch(_ app: String, _ name: String, title: String? = nil, site: String? = nil, url: String? = nil,
                 day: Int = 8, from start: (Int, Int), minutes: Double, id: String? = nil) -> FocusActivitySegment {
        let begin = at(day, start.0, start.1)
        return FocusActivitySegment(id: id ?? UUID().uuidString, start: begin, end: begin.addingTimeInterval(minutes * 60),
                                    appID: app, appName: name, site: site, title: title, url: url)
    }

    func log(_ day: Int, _ stretches: [FocusActivitySegment], away: [AwayEntry]? = nil,
             highlight: String? = nil) -> ActivityDayLog {
        var log = ActivityDayLog(day: String(format: "2026-12-%02d", day))
        log.stretches = stretches
        log.away = away
        log.highlight = highlight
        return log
    }

    func search(_ text: String, _ logs: [ActivityDayLog], sessions: [SessionEntry] = [], excluded: Set<String> = [],
                range: ActivitySearch.DayRange = .all, limit: Int = ActivitySearch.resultLimit) -> ActivitySearch.Result {
        ActivitySearch.search(.init(text), logs: logs, sessions: sessions, excluded: excluded, range: range,
                              now: now, calendar: calendar, limit: limit)
    }

    // MARK: The query

    @Test func wordsAreSplitFoldedAndAllRequired() {
        let query = ActivitySearch.Query("  Résumé   NATURE ")
        #expect(query.words == ["resume", "nature"])
        #expect(query.matches("My resume draft on nature.com"))
        #expect(query.matches("NATURE \u{2014} RÉSUMÉ"))
        #expect(!query.matches("My résumé"), "every word must be found")
        #expect(ActivitySearch.Query("   ").isEmpty)
        #expect(!ActivitySearch.Query("").matches("anything"))
    }

    @Test func aWordMayBePartOfALongerOne() {
        #expect(ActivitySearch.Query("nat").matches("nature.com"))
        #expect(ActivitySearch.Query("crispr").matches("A CRISPR–Cas9 screen"))
    }

    @Test func anEmptyQueryFindsNothing() {
        let result = search("  ", [log(8, [stretch(safari, "Safari", title: "Paper", from: (9, 0), minutes: 10)])])
        #expect(result.hits.isEmpty)
        #expect(result.total == 0)
    }

    // MARK: What is searched

    @Test func aStretchIsFoundByTitleSiteAddressAndApp() {
        let paper = stretch(safari, "Safari", title: "Single-cell atlas of the mouse retina", site: "nature.com",
                            url: "https://www.nature.com/articles/s41586-024-0001", from: (9, 0), minutes: 20)
        let logs = [log(8, [paper])]
        for text in ["mouse retina", "nature.com", "s41586", "safari", "RETINA safari"] {
            #expect(search(text, logs).hits.count == 1, "\(text)")
        }
        #expect(search("zebrafish", logs).hits.isEmpty)
        let hit = search("retina", logs).hits.first
        #expect(hit?.kind == .activity)
        #expect(hit?.title == "Single-cell atlas of the mouse retina")
        #expect(hit?.site == "nature.com")
        #expect(hit?.url == "https://www.nature.com/articles/s41586-024-0001")
        #expect(hit?.appName == "Safari")
        #expect(hit?.day == "2026-12-08")
    }

    @Test func aCodingProjectIsFound() {
        let logs = [log(9, [stretch(xcode, "Xcode", title: "nidus", from: (14, 0), minutes: 45)])]
        let hit = search("nidus", logs).hits.first
        #expect(hit?.project == "nidus")
        #expect(hit?.appName == "Xcode")
    }

    @Test func aSessionIsFoundByGoalAndProject() {
        let session = SessionEntry(start: at(10, 9), end: at(10, 10), focused: 3300, planned: 3600, outcome: .completed,
                                   goal: "Draft the methods section", projectName: "Thesis")
        for text in ["methods", "thesis", "methods thesis"] {
            let hits = search(text, [], sessions: [session]).hits
            #expect(hits.count == 1, "\(text)")
            #expect(hits.first?.kind == .session)
            #expect(hits.first?.seconds == 3300)
            #expect(hits.first?.project == "Thesis")
            #expect(hits.first?.day == "2026-12-10")
        }
    }

    @Test func labelledTimeAwayIsFoundByItsLabel() {
        let bench = AwayEntry(start: at(11, 13), end: at(11, 15), labelID: "bench", labelName: "Bench")
        let hits = search("bench", [log(11, [], away: [bench])]).hits
        #expect(hits.count == 1)
        #expect(hits.first?.kind == .away)
        #expect(hits.first?.seconds == 7200)
        #expect(hits.first?.title == "Bench")
    }

    @Test func theDaysHighlightIsFound() {
        let hits = search("western blot", [log(12, [], highlight: "Western blot finally worked")]).hits
        #expect(hits.count == 1)
        #expect(hits.first?.kind == .highlight)
        #expect(hits.first?.start == Self.zone.date(2026, 12, 12))
    }

    // MARK: Hits

    @Test func nearbyStretchesOfOnePageAreOneHit() {
        let title = "Gene regulatory networks review"
        let logs = [log(8, [
            stretch(preview, "Preview", title: title, from: (9, 0), minutes: 10, id: "a"),
            stretch(slack, "Slack", title: "general", from: (9, 10), minutes: 2),
            stretch(preview, "Preview", title: title, from: (9, 12), minutes: 8, id: "b"),
            // Long after: a hit of its own.
            stretch(preview, "Preview", title: title, from: (15, 0), minutes: 5, id: "c"),
        ])]
        let hits = search("regulatory", logs).hits
        #expect(hits.count == 2)
        let morning = hits.last
        #expect(morning?.start == at(8, 9, 0))
        #expect(morning?.end == at(8, 9, 20))
        #expect(morning?.seconds == 18.0 * 60, "the gap is not counted")
        #expect(morning?.count == 2)
        #expect(hits.first?.start == at(8, 15, 0))
    }

    @Test func theSameTitleInAnotherAppOrDayIsAnotherHit() {
        let logs = [
            log(8, [stretch(preview, "Preview", title: "Notes", from: (9, 0), minutes: 5),
                    stretch(safari, "Safari", title: "Notes", from: (9, 5), minutes: 5)]),
            log(9, [stretch(preview, "Preview", title: "Notes", from: (9, 0), minutes: 5)]),
        ]
        #expect(search("notes", logs).hits.count == 3)
    }

    @Test func aJoinedHitKeepsTheLatestAddress() {
        let logs = [log(8, [
            stretch(safari, "Safari", title: "Docs", site: "example.org", url: "https://example.org/a", from: (9, 0), minutes: 5),
            stretch(safari, "Safari", title: "Docs", site: "example.org", url: "https://example.org/b", from: (9, 5), minutes: 5),
        ])]
        #expect(search("docs", logs).hits.first?.url == "https://example.org/b")
    }

    @Test func newestFirstAndCapped() {
        let logs = (1...12).map { day in log(day, [stretch(preview, "Preview", title: "Protocol", day: day, from: (9, 0), minutes: 5)]) }
        let session = SessionEntry(start: at(12, 18), end: at(12, 19), focused: 3000, planned: nil, outcome: .endedEarly,
                                   goal: "Protocol cleanup")
        let all = search("protocol", logs, sessions: [session])
        #expect(all.total == 13)
        #expect(!all.capped)
        #expect(all.hits.first?.kind == .session)
        #expect(all.hits.map(\.start) == all.hits.map(\.start).sorted(by: >))
        let cut = search("protocol", logs, sessions: [session], limit: 5)
        #expect(cut.hits.count == 5)
        #expect(cut.total == 13)
        #expect(cut.capped)
        #expect(cut.hits.first?.kind == .session)
        #expect(cut.hits.last?.day == "2026-12-09")
    }

    // MARK: Range, exclusions, names

    @Test func theRangeKeepsOnlyRecentDays() {
        var old = log(1, [stretch(preview, "Preview", title: "Assay", day: 1, from: (9, 0), minutes: 5)])
        old.day = "2026-11-01"
        old.stretches[0].start = Self.zone.date(2026, 11, 1, 9)
        old.stretches[0].end = Self.zone.date(2026, 11, 1, 9, 5)
        let recent = log(10, [stretch(preview, "Preview", title: "Assay", day: 10, from: (9, 0), minutes: 5)])
        let weekAgo = log(6, [stretch(preview, "Preview", title: "Assay", day: 6, from: (9, 0), minutes: 5)])
        let oldSession = SessionEntry(start: Self.zone.date(2026, 11, 2, 9), end: Self.zone.date(2026, 11, 2, 10),
                                      focused: 3600, planned: nil, outcome: .completed, goal: "Assay")
        let logs = [old, weekAgo, recent]
        #expect(search("assay", logs, sessions: [oldSession]).total == 4)
        #expect(search("assay", logs, sessions: [oldSession], range: .month).hits.map(\.day) == ["2026-12-10", "2026-12-06"])
        // Today is the 13th: the last 7 days start on the 7th.
        #expect(search("assay", logs, sessions: [oldSession], range: .week).hits.map(\.day) == ["2026-12-10"])
    }

    @Test func aRangeNamesTheDaysToRead() {
        let keys = ActivitySearch.DayRange.week.dayKeys(now: now, calendar: calendar)
        #expect(keys == ["2026-12-07", "2026-12-08", "2026-12-09", "2026-12-10", "2026-12-11", "2026-12-12", "2026-12-13"])
        #expect(ActivitySearch.DayRange.all.dayKeys(now: now, calendar: calendar) == nil)
        #expect(ActivitySearch.DayRange.month.dayKeys(now: now, calendar: calendar)?.count == 30)
        #expect(ActivitySearch.DayRange.month.firstDay(now: now, calendar: calendar) == "2026-11-14")
    }

    @Test func excludedAppsAreNeverFound() {
        let logs = [log(8, [
            stretch(slack, "Slack", title: "Grant budget", from: (9, 0), minutes: 5),
            stretch(preview, "Preview", title: "Grant budget", from: (9, 5), minutes: 5),
        ])]
        let hits = search("grant", logs, excluded: [slack]).hits
        #expect(hits.map(\.appName) == ["Preview"])
        #expect(search("slack", logs, excluded: [slack]).hits.isEmpty)
    }

    @Test func daysWithoutNamesStillFindAppsAndSites() {
        let logs = [log(8, [stretch(safari, "Safari", site: "nature.com", from: (9, 0), minutes: 5)])]
        let result = search("nature", logs)
        #expect(result.hits.count == 1)
        #expect(result.hits.first?.title == nil)
        #expect(!result.titlesRecorded, "the page says names aren't kept")
        let named = search("x", [log(8, [stretch(safari, "Safari", title: "x", from: (9, 0), minutes: 5)])])
        #expect(named.titlesRecorded)
        #expect(search("x", []).titlesRecorded, "no days is not a privacy setting")
    }

    @Test func aDayKeyReadsBackAsItsMidnight() {
        #expect(ActivitySearch.date(ofDay: "2026-12-08", calendar: calendar) == Self.zone.date(2026, 12, 8))
        #expect(ActivitySearch.date(ofDay: "nonsense", calendar: calendar) == nil)
    }
}

/// Where Search opens in Settings, and the jump entries that find it.
@MainActor
struct ActivitySearchRoutingTests {
    @Test func searchOpensInsideTheActivityTab() {
        #expect(SettingsRoute.resolve(NidusModel.activitySearchPageID) == SettingsRoute(tab: .activity, pushes: true))
        #expect(NidusModel().makeSettingsPage(id: NidusModel.activitySearchPageID) != nil)
    }

    @Test func aDayOpensInsideTheActivityTab() {
        let id = NidusModel.activityDayPageID("2026-12-08")
        #expect(id == "activity:day:2026-12-08")
        #expect(SettingsRoute.resolve(id) == SettingsRoute(tab: .activity, pushes: true))
        #expect(NidusModel.activityDay(fromPageID: id) == "2026-12-08")
        #expect(NidusModel.activityDay(fromPageID: "activity:day:nonsense") == nil)
        #expect(NidusModel.activityDay(fromPageID: NidusModel.activitySearchPageID) == nil)
        #expect(NidusModel().makeSettingsPage(id: id) != nil)
    }

    @Test func jumpToFindsSearchAndTheLabLog() {
        #expect(SettingsJumpIndex.results(for: "search").first?.page == NidusModel.activitySearchPageID)
        #expect(SettingsJumpIndex.results(for: "lab log").first?.id == "lab-log")
        #expect(SettingsJumpIndex.results(for: "markdown").first?.id == "lab-log")
    }
}
