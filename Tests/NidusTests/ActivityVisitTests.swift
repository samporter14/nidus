import Foundation
import Testing
@testable import Nidus

@Suite("Just this visit")
struct ActivityVisitTests {
    private let day = "2026-11-04"
    private let start = ISO8601DateFormatter().date(from: "2026-11-04T09:00:00Z")!
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }
    private var work: FocusCategory {
        var group = FocusCategory.workSeed
        group.apps = [BlockedApp(bundleID: "com.apple.Safari", name: "Safari")]
        group.websites = []
        return group
    }
    private var rules: ActivityCategorizer { ActivityCategorizer(categories: [], work: work) }

    private func visit(_ offset: TimeInterval, _ seconds: TimeInterval) -> FocusActivitySegment {
        FocusActivitySegment(start: start + offset, end: start + offset + seconds,
                             appID: "com.apple.Safari", appName: "Safari", site: "example.org",
                             title: "Notes", url: "https://example.org/notes")
    }

    @Test func splitKeepsRawTimeAndRibbonBoundaries() throws {
        var log = ActivityDayLog(day: day)
        let original = visit(0, 2700)
        log.add(original)
        let totals = log.totals
        let middle = DateInterval(start: start + 900, duration: 900)
        let undo = log.editVisits([.init(original, to: .personal, within: middle)])
        #expect(undo?.first?.interval == middle)
        #expect(log.totals == totals)
        #expect(log.stretches.map(\.seconds) == [900, 900, 900])
        #expect(log.stretches.map(\.visitChoice) == [nil, .personal, nil])
        #expect(Set(log.stretches.map(\.id)).count == 3)
        #expect(ActivityTimeline.switchCount(log.stretches) == 0)
        let interval = try #require(calendar.dateInterval(of: .day, for: start))
        let ribbon = ActivityRibbon(stretches: log.stretches, sessions: [], day: interval,
                                    now: original.end, colorBy: .category(rules), calendar: calendar)
        #expect(ribbon.blocks.map { ribbon.series[$0.series].id } ==
                [ActivityCategorizer.workID, ActivityCategorizer.personalID, ActivityCategorizer.workID])
    }

    @Test func undoRestoresOnlyTheSelectionAfterRedactionAndMoreTime() throws {
        var log = ActivityDayLog(day: day)
        let original = visit(0, 60)
        log.add(original)
        let changes = log.editVisits([.init(original, to: .work)])
        let undo = try #require(changes)
        log.add(visit(60, 90))
        #expect(log.stretches.map(\.visitChoice) == [.work, nil])
        log.removeTitles()
        #expect(log.stretches.first?.visitChoice == .work)
        var hidden = log.hiding([original.appID])
        let rejected = hidden.editVisits(undo)
        #expect(rejected == nil)
        #expect(hidden.isEmpty)
        let redo = log.editVisits(undo)
        #expect(redo != nil)
        #expect(log.seconds == 150)
        #expect(log.stretches.allSatisfy { $0.visitChoice == nil && $0.title == nil && $0.url == nil })
        #expect(!log.hasTitles)
    }

    @Test func staleSelectionOrUndoCannotPartiallyOverwriteNewerChoices() throws {
        var log = ActivityDayLog(day: day)
        let first = visit(0, 60), second = visit(90, 60)
        log.add(first)
        log.add(second)
        let changes = log.editVisits([.init(second, to: .personal)])
        let undo = try #require(changes)
        let newer = log
        let stale = log.editVisits([.init(first, to: .work), .init(second, to: .excluded)])
        #expect(stale == nil)
        #expect(log == newer)
        log.trim(after: start + 130, continuityAtLeast: 0)
        let trimmed = log
        let rejected = log.editVisits(undo)
        #expect(rejected == nil)
        #expect(log == trimmed)
        #expect(log.seconds == 100)
    }

    // Four visits to the very same address. A cached rule for the first
    // cannot determine the other three, even for the same app and title.
    private func mixedDay() throws -> ActivityDayLog {
        var log = ActivityDayLog(day: day)
        log.add(visit(0, 60))
        let personal = visit(70, 120), excluded = visit(200, 180), work = visit(390, 240)
        log.add(personal)
        log.add(excluded)
        log.add(work)
        let result = log.editVisits([.init(personal, to: .personal), .init(excluded, to: .excluded), .init(work, to: .work)])
        try #require(result?.count == 3)
        return log
    }

    @Test func categoriesFiltersAndHourCacheHonorEachVisit() throws {
        let log = try mixedDay()
        let scope = ActivityScope(logs: [log], sessions: [], calendar: calendar)
        #expect(scope.totals.observed == 600)
        let categories = scope.categoryTotals(using: rules)
        #expect(categories.map(\.id) == [ActivityCategorizer.workID, ActivityCategorizer.personalID])
        #expect(categories.map(\.seconds) == [300, 120])
        #expect(categories.first?.share == 300.0 / 420)
        let personal = scope.totals(in: ActivityCategorizer.personalID, using: rules, calendar: calendar)
        #expect(personal.observed == 120)
        #expect(personal.sites.first?.seconds == 120)
        #expect(scope.totals(in: ActivityCategorizer.workID, using: rules, calendar: calendar).observed == 300)
        let digest = ActivityDayDigest(stretches: log.stretches, categorizer: rules, calendar: calendar)
        let slot = ActivityHourSlot(weekday: calendar.component(.weekday, from: start) - 1, hour: 9)
        let cell = digest.heatmap[weekday: slot.weekday, hour: slot.hour]
        #expect(cell.work == 300)
        #expect(cell.other == 120)
        var detail = ActivityHourDetail(slot: slot)
        detail.add(log.stretches, calendar: calendar)
        #expect(detail.seconds == cell.total)
    }

    @Test func reviewSeparatesExplicitWorkAndProtectsChoicesFromRuleChanges() throws {
        let log = try mixedDay()
        let items = log.stretches.map { ActivityWorkReview.Item($0, day: log.day) }
        let rows = ActivityWorkReview.rows(items, using: rules)
        #expect(rows.map(\.source) == [.visit, .appList])
        #expect(rows.map(\.seconds) == [240, 60])
        let marked = try #require(rows.first)
        #expect(marked.subject == nil)
        #expect(marked.recorded.first?.day == day)
        #expect(marked.recorded.first?.id == log.stretches.last?.id)
        let preview = ActivityWorkReview.preview(items, subject: .app("com.apple.Safari"), name: "Safari",
                                                 to: .uncategorized, overrides: ActivityOverrides(), using: rules)
        #expect(preview.before == 300)
        #expect(preview.after == 240)
        #expect(preview.moved == 60)
    }

    @Test func truncatedDayKeepsEvictedTimeAndCountsEachCorrectionOnce() throws {
        var log = try mixedDay()
        let evicted = log.stretches.removeFirst()
        log.truncated = true
        log.evicted = [DateInterval(start: evicted.start, end: evicted.end)]
        log.removeTitles()
        let inputs = log.categoryInputs
        #expect(inputs.rows.map(\.seconds) == [60])
        #expect(inputs.stretches.map(\.seconds) == [120, 180, 240])
        let scope = ActivityScope(logs: [log], sessions: [], includeTimeline: false, calendar: calendar)
        #expect(scope.totals.observed == 600)
        #expect(scope.categoryTotals(using: rules).map(\.seconds) == [300, 120])
        #expect(scope.totals(in: ActivityCategorizer.workID, using: rules, calendar: calendar).observed == 300)
    }

    @MainActor @Test func openVisitEditsStopAtTheDisplayedTimeAndSurviveSaving() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ActivityDayStore(directory: directory)
        let clock = TestClock()
        clock.now = start
        let recorder = ActivityRecorder(store: store, host: VisitHost(), now: { clock.now }, calendar: calendar)
        recorder.apply(ActivityRecorderSettings(enabled: true))
        recorder.start()
        clock.advance(60)
        let displayed = try #require(recorder.today().stretches.first)
        clock.advance(10)
        let undo = try #require(recorder.editVisits([.init(displayed, to: .personal)], day: day))
        clock.advance(30)
        let current = recorder.today()
        #expect(current.stretches.map(\.seconds) == [60, 40])
        #expect(current.stretches.map(\.visitChoice) == [.personal, nil])
        #expect(store.load(day: day)?.stretches.first?.visitChoice == .personal)
        #expect(recorder.editVisits(undo, day: day) != nil)
        recorder.stop()
        let saved = try #require(store.load(day: day))
        #expect(saved.seconds == 100)
        #expect(saved.stretches.allSatisfy { $0.visitChoice == nil })
    }

    @MainActor @Test func pastDayEditInvalidatesTheCachedDigestAndDoesNotRecreateClearedTime() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let store = ActivityDayStore(directory: directory)
        let clock = TestClock()
        clock.now = start + 86400
        let recorder = ActivityRecorder(store: store, host: VisitHost(), now: { clock.now }, calendar: calendar)
        recorder.apply(ActivityRecorderSettings(enabled: true))
        recorder.start()
        defer { recorder.stop(); store.flush() }
        var yesterday = ActivityDayLog(day: day)
        let entry = visit(0, 120)
        yesterday.add(entry)
        store.enqueue(.write(yesterday))
        let cache = ActivityDigestCache()
        let signature = ActivityDigestSignature(version: 0, excluded: [], work: work, categories: [], overrides: ActivityOverrides())
        func digest() async -> ActivityDayDigest {
            await cache.digest(grid: [day], week: [day], today: recorder.today().day, live: nil, signature: signature,
                               edits: recorder.pastDayEdits, categorizer: rules, calendar: calendar) { keys in
                await store.load(days: keys)
            }
        }
        let before = await digest()
        #expect(before.byDay[day]?[ActivityCategorizer.workID] == 120)
        let undo = try #require(recorder.editVisits([.init(entry, to: .excluded)], day: day))
        let after = await digest()
        #expect(after.heatmap.isEmpty)
        #expect(after.byDay.isEmpty)
        let saved = try #require(store.load(day: day))
        #expect(saved.stretches.first?.visitChoice == .excluded)
        #expect(saved.seconds == 120)
        recorder.clear()
        #expect(recorder.editVisits(undo, day: day) == nil)
        #expect(store.load(day: day) == nil)
    }
}

@MainActor
private final class VisitHost: ActivityRecorderHost {
    func frontApp() -> ActivityFrontApp? { ActivityFrontApp(id: "com.microsoft.Word", name: "Word", pid: 11) }
    func secondsSinceInput() -> TimeInterval { 0 }
    func probe(_ app: ActivityFrontApp, titles: Bool, completion: @escaping @MainActor (ActivityDetail?) -> Void) {
        completion(nil)
    }
    func arm(after seconds: TimeInterval?, fire: @escaping @MainActor () -> Void) {}
}
