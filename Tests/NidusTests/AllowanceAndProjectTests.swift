//
//  AllowanceAndProjectTests.swift
//  NidusTests
//
//  0.7.2: daily allowances (decoding, rows, the once-a-day card) and "Count
//  as" for coding projects (the override's place in the order, its saved
//  form, and every view that judges a stretch reading it).
//

import Foundation
import Testing
@testable import Nidus

private let terminal = ActivityProjectTitle.terminalID
private let xcode = ActivityProjectTitle.xcodeID
private let notes = "com.apple.Notes"

private func stretch(_ app: String, title: String? = nil, site: String? = nil, seconds: TimeInterval = 60,
                     at offset: TimeInterval = 0) -> FocusActivitySegment {
    let start = Date(timeIntervalSince1970: 1_000_000 + offset)
    return FocusActivitySegment(start: start, end: start.addingTimeInterval(seconds), appID: app, appName: app,
                                site: site, title: title)
}

@Suite("Daily allowances")
struct AllowanceTests {
    private func category(_ extra: String) throws -> FocusCategory {
        let json = """
        {"id":"news","name":"News","symbol":"newspaper","apps":[],"websites":[]\(extra)}
        """
        return try JSONDecoder().decode(FocusCategory.self, from: Data(json.utf8))
    }

    @Test func aValidAllowanceDecodesAndAnythingElseIsNone() throws {
        #expect(try category(",\"dailyAllowance\":1800").dailyAllowance == 1800)
        for bad in ["\"30m\"", "-5", "0", "86401", "null", "[1]"] {
            #expect(try category(",\"dailyAllowance\":\(bad)").dailyAllowance == nil, "\(bad)")
        }
    }

    @Test func aBadAllowanceLosesOnlyItself() throws {
        let value = try category(",\"dailyTarget\":3600,\"dailyAllowance\":\"x\",\"color\":2")
        #expect(value.dailyAllowance == nil)
        #expect(value.dailyTarget == 3600)
        #expect(value.color == 2)
    }

    @Test func roundTripsAndIsWrittenOnlyWhenSet() throws {
        var value = try category("")
        #expect(!String(decoding: try JSONEncoder().encode(value), as: UTF8.self).contains("dailyAllowance"))
        value.dailyAllowance = 1800
        let data = try JSONEncoder().encode(value)
        #expect(String(decoding: data, as: UTF8.self).contains("dailyAllowance"))
        #expect(try JSONDecoder().decode(FocusCategory.self, from: data) == value)
    }

    private func setup(newsUsed: TimeInterval, videoUsed: TimeInterval = 0) -> (ActivityCategorizer, [ActivityCategoryTotal]) {
        var news = FocusCategory(id: "news", name: "News", symbol: "newspaper", apps: [], websites: [])
        news.dailyAllowance = 1800
        news.dailyTarget = 600
        var video = FocusCategory(id: "video", name: "Video", symbol: "play.rectangle", apps: [], websites: [])
        video.dailyAllowance = 3600
        let plain = FocusCategory(id: "plain", name: "Plain", symbol: "circle", apps: [], websites: [])
        let categorizer = ActivityCategorizer(categories: [plain, news, video], work: FocusCategory.workSeed)
        var totals = [ActivityCategoryTotal(id: "news", name: "News", symbol: "newspaper", seconds: newsUsed, share: 1)]
        if videoUsed > 0 {
            totals.append(ActivityCategoryTotal(id: "video", name: "Video", symbol: "play.rectangle", seconds: videoUsed, share: 0))
        }
        return (categorizer, totals)
    }

    @Test func rowsListEveryAllowanceApartFromTargets() {
        let (categorizer, totals) = setup(newsUsed: 1200)
        let rows = CategoryTargetProgress.allowanceRows(totals: totals, categorizer: categorizer)
        #expect(rows.map(\.groupID) == ["news", "video"])
        #expect(rows.allSatisfy { $0.isAllowance })
        #expect(rows[0].text == "News 20 min of 30 min allowed")
        #expect(!rows[0].isMet)
        #expect(rows[1].done == 0)
        // The same category's target is its own row, with its own id.
        let targets = CategoryTargetProgress.rows(totals: totals, categorizer: categorizer)
        #expect(targets.map(\.id) == ["news"])
        #expect(rows[0].id == "allowance:news")
        #expect(targets[0].isMet)
    }

    @Test func pastTheAllowanceReadsAsOver() {
        let (categorizer, totals) = setup(newsUsed: 2100)
        let row = CategoryTargetProgress.allowanceRows(totals: totals, categorizer: categorizer)[0]
        #expect(row.isMet)
        #expect(row.isOver)
        #expect(row.fraction == 1)
        #expect(row.accessibilityText == "News, 35 min of 30 min allowed, over")
    }

    @Test func thePopoverShowsTheAllowanceNearestItsEnd() {
        let (categorizer, totals) = setup(newsUsed: 600, videoUsed: 3000)
        let rows = CategoryTargetProgress.allowanceRows(totals: totals, categorizer: categorizer)
        #expect(CategoryTargetProgress.leadingAllowance(rows)?.groupID == "video")
        let (quiet, none) = setup(newsUsed: 0)
        #expect(CategoryTargetProgress.leadingAllowance(CategoryTargetProgress.allowanceRows(totals: none, categorizer: quiet)) == nil)
    }

    @Test @MainActor func theListTitleNamesWhatItHolds() {
        let (categorizer, totals) = setup(newsUsed: 600)
        let targets = CategoryTargetProgress.rows(totals: totals, categorizer: categorizer)
        let allowances = CategoryTargetProgress.allowanceRows(totals: totals, categorizer: categorizer)
        #expect(CategoryTargetList.title(for: targets) == "Daily targets")
        #expect(CategoryTargetList.title(for: allowances) == "Daily allowances")
        #expect(CategoryTargetList.title(for: targets + allowances) == "Daily targets and allowances")
    }

    @Test func aCardIsDueOnceTheAllowanceIsUsedUpAndNotAgain() {
        let (categorizer, under) = setup(newsUsed: 1740) // 29 min: times are compared as whole minutes
        #expect(AllowanceNudge.due(totals: under, categorizer: categorizer, shown: []).isEmpty)
        let (_, reached) = setup(newsUsed: 1800, videoUsed: 3700)
        #expect(AllowanceNudge.due(totals: reached, categorizer: categorizer, shown: []).map(\.groupID) == ["news", "video"])
        #expect(AllowanceNudge.due(totals: reached, categorizer: categorizer, shown: ["news"]).map(\.groupID) == ["video"])
        let first = AllowanceNudge.due(totals: reached, categorizer: categorizer, shown: [])[0]
        #expect(AllowanceNudge.title(first) == "30 min of News today")
    }

    @Test func theLedgerForgetsYesterday() throws {
        var ledger = AllowanceLedger()
        ledger.record("news", on: "2026-12-02")
        #expect(ledger.shown(on: "2026-12-02") == ["news"])
        #expect(ledger.shown(on: "2026-12-03").isEmpty)
        ledger.record("video", on: "2026-12-03")
        #expect(ledger.shown(on: "2026-12-03") == ["video"])
        let data = try JSONEncoder().encode(ledger)
        #expect(try JSONDecoder().decode(AllowanceLedger.self, from: data) == ledger)
    }
}

@Suite("Coding projects count as their own category")
struct ProjectCountAsTests {
    let reading = FocusCategory(id: "reading", name: "Reading", symbol: "book", apps: [], websites: [])

    private func categorizer(_ overrides: ActivityOverrides, workApps: [String] = []) -> ActivityCategorizer {
        var work = FocusCategory.workSeed
        work.apps = workApps.map { BlockedApp(bundleID: $0, name: $0) }
        return ActivityCategorizer(categories: [reading], work: work, overrides: overrides)
    }

    @Test func aProjectOverrideBeatsItsAppInEveryCodingApp() {
        var overrides = ActivityOverrides()
        overrides.set(.category("reading"), subject: .app(terminal), name: "Terminal")
        overrides.set(.work, subject: .project("nidus"), name: "nidus")
        let groups = categorizer(overrides)
        #expect(groups.category(appID: terminal, site: nil, title: "nidus") == ActivityCategorizer.workID)
        #expect(groups.category(appID: xcode, site: nil, title: "nidus") == ActivityCategorizer.workID)
        // Another project, or none, still counts as the app does.
        #expect(groups.category(appID: terminal, site: nil, title: "site") == "reading")
        #expect(groups.category(appID: terminal, site: nil) == "reading")
    }

    @Test func aProjectOverrideBeatsTheAppsListToo() {
        var overrides = ActivityOverrides()
        overrides.set(.uncategorized, subject: .project("scratch"), name: "scratch")
        let groups = categorizer(overrides, workApps: [xcode])
        #expect(groups.category(appID: xcode, site: nil, title: "scratch") == nil)
        #expect(groups.category(appID: xcode, site: nil, title: "nidus") == ActivityCategorizer.workID)
    }

    @Test func aDocumentTitleInAnotherAppNeverMatchesAProject() {
        var overrides = ActivityOverrides()
        overrides.set(.work, subject: .project("nidus"), name: "nidus")
        #expect(categorizer(overrides).category(appID: notes, site: nil, title: "nidus") == nil)
        #expect(ActivityOverrides.project(appID: notes, title: "nidus") == nil)
        #expect(ActivityOverrides.project(appID: terminal, title: "  ") == nil)
    }

    @Test func aProjectOverrideToARemovedCategoryIsSkipped() {
        var overrides = ActivityOverrides()
        overrides.set(.category("gone"), subject: .project("nidus"), name: "nidus")
        #expect(categorizer(overrides, workApps: [terminal]).category(appID: terminal, site: nil, title: "nidus")
                == ActivityCategorizer.workID)
    }

    @Test func totalsSplitOneAppByProject() {
        var overrides = ActivityOverrides()
        overrides.set(.work, subject: .project("nidus"), name: "nidus")
        overrides.set(.category("reading"), subject: .project("notes"), name: "notes")
        let totals = categorizer(overrides).totals(of: [
            stretch(terminal, title: "nidus", seconds: 600),
            stretch(terminal, title: "notes", seconds: 300, at: 600),
            stretch(terminal, title: "nidus", seconds: 60, at: 900),
            stretch(terminal, seconds: 120, at: 960),
        ])
        #expect(totals.first { $0.id == ActivityCategorizer.workID }?.seconds == 660)
        #expect(totals.first { $0.id == "reading" }?.seconds == 300)
        #expect(totals.first { $0.id == ActivityCategorizer.uncategorizedID }?.seconds == 120)
    }

    @Test func savedFormRoundTripsAndOlderFilesLoad() throws {
        var overrides = ActivityOverrides()
        overrides.set(.work, subject: .project("nidus"), name: "nidus")
        let data = try JSONEncoder().encode(overrides)
        let back = try JSONDecoder().decode(ActivityOverrides.self, from: data)
        #expect(back == overrides)
        #expect(back.countsAnythingAsWork)
        #expect(back.items.map(\.subject) == [.project("nidus")])
        let old = try JSONDecoder().decode(ActivityOverrides.self, from: Data(#"{"apps":{}}"#.utf8))
        #expect(old.projects.isEmpty)
    }

    @Test func removingOrMergingACategoryCarriesProjects() {
        var overrides = ActivityOverrides()
        overrides.set(.category("reading"), subject: .project("a"), name: "a")
        overrides.set(.category("other"), subject: .project("b"), name: "b")
        overrides.moveCategory("other", to: "reading")
        #expect(overrides.projects["b"]?.group == .category("reading"))
        overrides.removeCategory("reading")
        #expect(overrides.projects.isEmpty)
        overrides.set(.work, subject: .project("c"), name: "c")
        overrides.remove(.project("c"))
        #expect(overrides.isEmpty)
    }

    @Test func aProjectCountedSomewhereIsNotOfferedForSorting() {
        var overrides = ActivityOverrides()
        overrides.set(.work, subject: .project("nidus"), name: "nidus")
        let items = ActivityUncategorized.items(stretches: [stretch(terminal, title: "nidus", seconds: 600),
                                                            stretch(terminal, title: "other", seconds: 60, at: 600)],
                                                using: categorizer(overrides), overrides: overrides)
        #expect(items.map(\.subject) == [.app(terminal)])
        #expect(items.first?.seconds == 60)
    }

    @Test func theDocumentsRowForAProjectCountsAsTheProject() {
        let rank = ActivityRank(id: ActivityTotals.documentKey(appID: terminal, site: nil, title: "nidus"),
                                name: "nidus", seconds: 60, subtitle: nil, appID: terminal, site: nil, appName: "Terminal")
        let target = ActivityCountTarget(rank: rank, kind: .documents)
        #expect(target?.project == "nidus")
        #expect(target?.label == "nidus")
        let file = ActivityRank(id: ActivityTotals.documentKey(appID: notes, site: nil, title: "Plan"),
                                name: "Plan", seconds: 60, subtitle: nil, appID: notes, site: nil, appName: "Notes")
        #expect(ActivityCountTarget(rank: file, kind: .documents)?.project == nil)
    }
}
