import Foundation
import Testing
@testable import Nidus

/// Counting fixes from the Gemini review: each test pins one of them.
@MainActor
@Suite struct GeminiCountingFixesTests {
    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "UTC")!
        return calendar
    }
    private func date(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

    // MARK: The popover's today (C5)

    @Test func thePopoverShowsAnEmptyTodayWhenTheRecorderHoldsAnOlderDay() {
        var old = ActivityDayLog(day: "2026-11-04")
        let then = date("2026-11-04T09:00:00Z")
        old.add(FocusActivitySegment(start: then, end: then.addingTimeInterval(60), appID: "id.Word", appName: "Word"))
        let nextMorning = TodayOverview.todaysLog(old, now: date("2026-11-05T09:00:00Z"), calendar: utc)
        #expect(nextMorning.day == "2026-11-05")
        #expect(nextMorning.isEmpty, "Tracking off overnight: yesterday is not today")
        let sameDay = TodayOverview.todaysLog(old, now: date("2026-11-04T17:00:00Z"), calendar: utc)
        #expect(sameDay.seconds == 60)
    }

    // MARK: A deleted category and time away (C9)

    private func model(_ name: String) -> NidusModel {
        let suite = "local.sam.nidus.tests.gemini-counting.\(name)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let model = NidusModel()
        model.preferencesOverride = NidusHost.Preferences(defaults: defaults)
        return model
    }

    private func category(_ id: String) -> FocusCategory {
        FocusCategory(id: id, name: id.capitalized, symbol: "circle", apps: [], websites: [])
    }

    @Test func deletingACategoryStopsTimeAwayCountingUnderIt() {
        let model = model("delete-away")
        model.categories = [category("gym"), category("ai")]
        model.awayLabels = [AwayLabel(id: "run", name: "Run", symbol: "figure.run", countAs: "gym"),
                            AwayLabel(id: "bench", name: "Bench", symbol: "flask", countAs: ActivityCategorizer.workID)]
        model.deleteCategory("gym")
        #expect(model.awayLabels.map(\.countAs) == [nil, ActivityCategorizer.workID])
    }

    @Test func mergingACategoryMovesTimeAwayWithIt() {
        let labels = [AwayLabel(id: "run", name: "Run", symbol: "figure.run", countAs: "gym"),
                      AwayLabel(id: "lunch", name: "Lunch", symbol: "fork.knife", countAs: nil)]
        #expect(AwayLabel.recounting(labels, from: "gym", to: "health").map(\.countAs) == ["health", nil])
    }

    @Test func aDeletedCategoryBuildsTheActivityScopeAgain() {
        let start = date("2026-11-04T00:00:00Z")
        func key(_ categories: [FocusCategory]) -> ActivityCacheKey {
            ActivityCacheKey(version: 0, dayVersion: 0, start: start, end: start.addingTimeInterval(86_400), projectID: nil,
                             focusOnly: false, excluded: [], work: FocusCategory.workSeed, categories: categories,
                             overrides: ActivityOverrides(), categoryFilter: nil)
        }
        #expect(key([category("gym"), category("ai")]).scope != key([category("ai")]).scope)
        var renamed = category("ai")
        renamed.name = "Assistants"
        #expect(key([category("ai")]).scope == key([renamed]).scope, "An edit that keeps every category needs no new scope")
    }

    // MARK: Stats hide excluded apps (C10)

    @Test func whereYouFocusedLeavesOutAppsExcludedFromActivity() {
        let now = date("2026-11-04T12:00:00Z")
        let entry = SessionEntry(start: now.addingTimeInterval(-1800), end: now, focused: 1500, planned: 1500,
                                 outcome: .completed, goal: "", blocks: [:], quits: [:],
                                 foreground: ["id.Secret": 900, "id.Word": 600],
                                 names: ["id.Secret": "Secret", "id.Word": "Word"])
        var cache = HistorySummaryCache()
        let all = cache.stats(version: 1, now: now, calendar: utc, sessions: [entry])
        #expect(all.topApps.map(\.key) == ["id.Secret", "id.Word"])
        let hidden = cache.stats(version: 1, now: now, calendar: utc, excluded: ["id.Secret"], sessions: [entry])
        #expect(hidden.topApps.map(\.key) == ["id.Word"], "Excluding an app recounts, with the same history")
    }

    // MARK: Away-only days in the daily average (D1)

    @Test func aDaySpentOnlyAwayIsADayOfTheAverage() {
        var atTheMac = ActivityDayLog(day: "2026-11-04")
        let monday = date("2026-11-04T09:00:00Z")
        atTheMac.add(FocusActivitySegment(start: monday, end: monday.addingTimeInterval(3600), appID: "id.Word", appName: "Word"))
        var away = ActivityDayLog(day: "2026-11-05")
        let tuesday = date("2026-11-05T09:00:00Z")
        away.away = [AwayEntry(start: tuesday, end: tuesday.addingTimeInterval(4 * 3600), labelID: "bench", labelName: "Bench")]
        let scope = ActivityScope(logs: [atTheMac, away], sessions: [], calendar: utc)
        #expect(scope.totals.trackedDays.count == 1, "Mac time alone")
        let week = DateInterval(start: date("2026-11-02T00:00:00Z"), duration: 7 * 86_400)
        let days = CategoryTarget.trackedDays(scope.countedDays(calendar: utc), in: week,
                                              now: date("2026-11-06T12:00:00Z"), calendar: utc)
        #expect(days == 2)
    }

    // MARK: End of day counts time away (D2)

    @Test func aDayMostlyAwayStillGetsItsEndOfDayCard() {
        let now = date("2026-11-04T18:00:00Z") // a Wednesday
        var log = ActivityDayLog(day: "2026-11-04")
        let start = date("2026-11-04T09:00:00Z")
        log.add(FocusActivitySegment(start: start, end: start.addingTimeInterval(600), appID: "id.Word", appName: "Word"))
        log.away = [AwayEntry(start: start.addingTimeInterval(3600), end: start.addingTimeInterval(4 * 3600),
                              labelID: "bench", labelName: "Bench")]
        #expect(log.seconds < EndOfDay.minimumRecorded)
        let recorded = EndOfDay.recordedSeconds(of: log)
        #expect(recorded == 600 + 3 * 3600)
        #expect(EndOfDay.isDue(now: now, settings: EndOfDaySettings(), lastShownDay: EndOfDayLedger(), recordedSeconds: recorded,
                               sessionRunning: false, secondsSinceInput: 0, calendar: utc))
    }

    // MARK: The popover's ribbon on a day away (D3)

    @Test func aDaySpentOnlyAwayDrawsItsTrack() {
        let day = DateInterval(start: date("2026-11-04T00:00:00Z"), duration: 86_400)
        let start = date("2026-11-04T09:00:00Z")
        let away = [AwayEntry(start: start, end: start.addingTimeInterval(3600), labelID: "bench", labelName: "Bench")]
        let ribbon = ActivityRibbon(stretches: [], sessions: [], day: day, now: date("2026-11-04T12:00:00Z"),
                                    calendar: utc, away: away)
        #expect(ribbon.blocks.isEmpty)
        #expect(!ribbon.trackIsEmpty, "The compact ribbon is not dimmed as empty")
        let nothing = ActivityRibbon(stretches: [], sessions: [], day: day, now: date("2026-11-04T12:00:00Z"), calendar: utc)
        #expect(nothing.trackIsEmpty)
    }

    // MARK: "Where were you?" after a night away (D12)

    @Test func aNightAwayIsNotAskedAbout() {
        // Locked at 7:50 PM, back at 9 AM: inside the asking hours by its start.
        let night = DateInterval(start: date("2026-11-04T19:50:00Z"), end: date("2026-11-05T09:00:00Z"))
        #expect(!ActivityAway.shouldAsk(gap: night, thresholdMinutes: 15, hours: AwayAskingHours(), tracking: true, calendar: utc))
        let afternoon = DateInterval(start: date("2026-11-04T13:00:00Z"), duration: 3 * 3600)
        #expect(ActivityAway.shouldAsk(gap: afternoon, thresholdMinutes: 15, hours: AwayAskingHours(), tracking: true, calendar: utc))
    }

    @Test func aGapAcrossMidnightNamesBothDays() {
        let gap = DateInterval(start: date("2026-11-04T22:40:00Z"), end: date("2026-11-05T07:10:00Z"))
        let text = AwayCardText.times(gap, calendar: utc)
        let weekday = Date.FormatStyle(calendar: utc, timeZone: utc.timeZone).weekday(.abbreviated)
        #expect(text.contains(gap.start.formatted(weekday)) && text.contains(gap.end.formatted(weekday)))
        let sameDay = AwayCardText.times(DateInterval(start: date("2026-11-04T10:12:00Z"), end: date("2026-11-04T10:59:00Z")),
                                         calendar: utc)
        #expect(!sameDay.contains(gap.start.formatted(weekday)), "A gap inside one day shows times alone")
    }

    // MARK: "In focus" counts the running session (C4, live part)

    @Test func inFocusCountsTheSessionRunningNow() {
        let today = DateInterval(start: date("2026-11-04T00:00:00Z"), duration: 86_400)
        let start = date("2026-11-04T10:00:00Z")
        let project = UUID()
        #expect(ActivityFilterScope.liveFocused(start: start, elapsed: 1500, sessionProjectID: nil, filter: nil, in: today) == 1500)
        #expect(ActivityFilterScope.liveFocused(start: nil, elapsed: nil, sessionProjectID: nil, filter: nil, in: today) == 0,
                "No session running")
        #expect(ActivityFilterScope.liveFocused(start: start, elapsed: 1500, sessionProjectID: nil, filter: project, in: today) == 0,
                "Another project's session is filtered out")
        let yesterday = DateInterval(start: date("2026-11-03T00:00:00Z"), duration: 86_400)
        #expect(ActivityFilterScope.liveFocused(start: start, elapsed: 1500, sessionProjectID: nil, filter: nil, in: yesterday) == 0)
    }

    // MARK: The allowance card needs someone there (C7)

    @Test func theAllowanceCardWaitsForSomeoneAtTheMac() {
        #expect(AllowanceNudge.someoneIsThere(secondsSinceInput: 5, screenLocked: false))
        #expect(!AllowanceNudge.someoneIsThere(secondsSinceInput: 5, screenLocked: true), "Behind the lock screen")
        #expect(!AllowanceNudge.someoneIsThere(secondsSinceInput: EndOfDay.recentInput + 1, screenLocked: false), "Gone a while")
    }
}
