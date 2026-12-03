import Foundation
import Testing
@testable import Nidus

@MainActor
@Suite struct AwayRibbonTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Detroit")!
        return calendar
    }
    private func at(_ hour: Double) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: 4))!.addingTimeInterval(hour * 3600)
    }
    private var day: DateInterval { calendar.dateInterval(of: .day, for: at(12))! }
    private func stretch(_ from: Double, _ to: Double, app: String = "Word") -> FocusActivitySegment {
        FocusActivitySegment(start: at(from), end: at(to), appID: "id." + app, appName: app)
    }
    private func entry(_ from: Double, _ to: Double, label: AwayLabel) -> AwayEntry {
        AwayEntry(start: at(from), end: at(to), labelID: label.id, labelName: label.name)
    }
    private let bench = AwayLabel(id: "bench", name: "Bench", symbol: "flask", countAs: ActivityCategorizer.workID)
    private let lunch = AwayLabel(id: "lunch", name: "Lunch", symbol: "fork.knife", countAs: nil)
    private var categorizer: ActivityCategorizer {
        ActivityCategorizer(categories: FocusCategory.presets.filter { $0.id == "news" }, work: FocusCategory.workSeed)
    }
    private var morningAndAfternoon: [FocusActivitySegment] { [stretch(9, 10), stretch(13, 14)] }
    private func ribbon(_ away: [AwayEntry], labels: [AwayLabel], by coloring: ActivityRibbon.Coloring,
                        stretches: [FocusActivitySegment]? = nil) -> ActivityRibbon {
        ActivityRibbon(stretches: stretches ?? morningAndAfternoon, sessions: [], day: day, now: at(23), colorBy: coloring,
                       calendar: calendar, away: away, awayLabels: labels)
    }

    // MARK: On the ribbon

    @Test func awayTakesTheTintOfItsCountAsCategory() {
        let shown = ribbon([entry(10, 11, label: bench)], labels: [bench, lunch], by: .category(categorizer))
        #expect(shown.away.count == 1)
        #expect(shown.away[0].tint == ActivityTint.work)
        #expect(shown.away[0].tint == categorizer.tint(of: ActivityCategorizer.workID))
    }

    @Test func awayCountedInACategoryUsesThatCategorysTint() {
        let news = AwayLabel(id: "read", name: "Reading", symbol: "newspaper", countAs: "news")
        let shown = ribbon([entry(10, 11, label: news)], labels: [news], by: .category(categorizer))
        #expect(shown.away[0].tint == categorizer.tint(of: "news"))
        #expect(shown.away[0].tint != nil)
    }

    @Test func awayThatCountsNowhereIsNeutral() {
        let shown = ribbon([entry(11, 12, label: lunch)], labels: [bench, lunch], by: .category(categorizer))
        #expect(shown.away[0].tint == nil)
    }

    @Test func awayWithADeletedLabelIsNeutral() {
        let shown = ribbon([entry(10, 11, label: bench)], labels: [lunch], by: .category(categorizer))
        #expect(shown.away[0].tint == nil)
        #expect(shown.away[0].name == "Bench")
    }

    @Test func coloredByAppAwayIsNeutralAndKeepsItsName() {
        let shown = ribbon([entry(10, 11, label: bench)], labels: [bench], by: .app)
        #expect(shown.away.map(\.tint) == [nil])
        #expect(shown.away.map(\.name) == ["Bench"])
    }

    @Test func awayIsNeverABlockOrASeries() {
        let stretches = morningAndAfternoon
        let plain = ActivityRibbon(stretches: stretches, sessions: [], day: day, now: at(23),
                                   colorBy: .category(categorizer), calendar: calendar)
        let shown = ribbon([entry(10, 13, label: bench)], labels: [bench], by: .category(categorizer), stretches: stretches)
        #expect(shown.blocks.map(\.id) == plain.blocks.map(\.id))
        #expect(shown.blocks.count == 2)
        #expect(shown.series.map(\.name) == plain.series.map(\.name))
        #expect(shown.series.map(\.seconds) == plain.series.map(\.seconds))
        #expect(!shown.away.isEmpty)
    }

    @Test func aDayOfOnlyAwayIsNotEmptyAndTheScaleReachesIt() {
        let shown = ActivityRibbon(stretches: [], sessions: [], day: day, now: at(23), calendar: calendar,
                                   away: [entry(19, 21, label: bench)], awayLabels: [bench])
        #expect(!shown.isEmpty)
        #expect(shown.span.end >= at(21))
    }

    @Test func hoverTextNamesTheLabelItsLengthAndTheTimes() {
        let shown = ribbon([entry(10, 10.75, label: bench)], labels: [bench], by: .app)
        let text = shown.away[0].hoverText
        #expect(text.hasPrefix("Bench · \(ActivityDuration.string(45 * 60)) · "))
        #expect(text.contains(at(10).formatted(date: .omitted, time: .shortened)))
        #expect(text.contains(at(10.75).formatted(date: .omitted, time: .shortened)))
    }

    @Test func aPointOnAwayFindsItAndANearMissFindsItWithinReach() {
        let shown = ribbon([entry(10, 11, label: bench)], labels: [bench], by: .app)
        let inside = shown.position(of: at(10.5))
        #expect(shown.away(at: inside, reach: 0)?.name == "Bench")
        #expect(shown.away(at: shown.position(of: at(12)), reach: 0) == nil)
        #expect(shown.away(at: shown.position(of: at(11)) + 0.001, reach: 0.002)?.name == "Bench")
        #expect(shown.date(at: shown.position(of: at(10.5))).timeIntervalSince(at(10.5)) < 1)
    }

    // MARK: In the scope

    @Test func awayStaysOutOfTheListsAndComesWithTheRange() {
        var log = ActivityDayLog(day: "2026-11-04")
        log.add(stretch(9, 10))
        log.label(DateInterval(start: at(10), end: at(11)), with: bench)
        let scope = ActivityScope(logs: [log], sessions: [], calendar: calendar)
        #expect(scope.awayEntries.map(\.labelName) == ["Bench"])
        #expect(scope.stretches.count == 1)
        #expect(scope.totals.apps.map(\.name) == ["Word"])
        #expect(scope.totals.observed == 3600)
    }

    @Test func aViewCutToFocusCarriesNoAway() {
        var log = ActivityDayLog(day: "2026-11-04")
        log.add(stretch(9, 10))
        log.label(DateInterval(start: at(10), end: at(11)), with: bench)
        let scope = ActivityScope(logs: [log], sessions: [], narrowed: true, calendar: calendar)
        #expect(scope.awayEntries.isEmpty)
    }

    // MARK: Labelling later

    private func dayLog() -> ActivityDayLog {
        var log = ActivityDayLog(day: "2026-11-04")
        log.add(stretch(9, 10))
        log.add(stretch(12, 13))
        log.label(DateInterval(start: at(10.5), end: at(11)), with: bench)
        return log
    }
    private var bounds: DateInterval { DateInterval(start: at(8), end: at(23)) }

    @Test func aGapIsBoundedByTheStretchesAndLabelsAroundIt() {
        let log = dayLog()
        #expect(log.unlabelledGap(at: at(10.2), within: bounds) == DateInterval(start: at(10), end: at(10.5)))
        #expect(log.unlabelledGap(at: at(11.5), within: bounds) == DateInterval(start: at(11), end: at(12)))
    }

    @Test func aGapIsBoundedByTheDayAndByNow() {
        let log = dayLog()
        #expect(log.unlabelledGap(at: at(8.5), within: bounds) == DateInterval(start: at(8), end: at(9)))
        #expect(log.unlabelledGap(at: at(14), within: bounds) == DateInterval(start: at(13), end: at(23)))
        let untilNow = DateInterval(start: at(8), end: at(15))
        #expect(log.unlabelledGap(at: at(14), within: untilNow) == DateInterval(start: at(13), end: at(15)))
        #expect(log.unlabelledGap(at: at(16), within: untilNow) == nil)
    }

    @Test func recordedAndLabelledTimeOffersNoGap() {
        let log = dayLog()
        #expect(log.unlabelledGap(at: at(9.5), within: bounds) == nil)
        #expect(log.unlabelledGap(at: at(10.75), within: bounds) == nil)
    }

    @Test func aGapUnderFiveMinutesOffersNothing() {
        var log = ActivityDayLog(day: "2026-11-04")
        log.add(stretch(9, 10))
        log.add(FocusActivitySegment(start: at(10).addingTimeInterval(4 * 60), end: at(11), appID: "id.Safari", appName: "Safari"))
        #expect(log.unlabelledGap(at: at(10).addingTimeInterval(120), within: bounds) == nil)
        var longer = ActivityDayLog(day: "2026-11-04")
        longer.add(stretch(9, 10))
        longer.add(FocusActivitySegment(start: at(10).addingTimeInterval(5 * 60), end: at(11), appID: "id.Safari", appName: "Safari"))
        #expect(longer.unlabelledGap(at: at(10).addingTimeInterval(120), within: bounds)
                == DateInterval(start: at(10), end: at(10).addingTimeInterval(5 * 60)))
    }

    @Test func relabellingReplacesTheEntryAndRemovingTakesItOut() {
        var log = dayLog()
        let lunchLabel = lunch
        log.label(DateInterval(start: at(10.5), end: at(11)), with: lunchLabel)
        #expect(log.awayEntries.map(\.labelName) == ["Lunch"])
        log.removeAway(id: log.awayEntries[0].id)
        #expect(log.awayEntries.isEmpty)
        #expect(log.unlabelledGap(at: at(10.75), within: bounds) == DateInterval(start: at(10), end: at(12)))
    }

    // MARK: The list

    @Test func theListTotalsByLabelAndKeepsSymbolsOfLabelsThatStillExist() {
        let entries = [entry(10, 11, label: bench), entry(14, 14.5, label: bench), entry(12, 12.25, label: lunch)]
        let rows = ActivityAwayList.rows(entries, labels: [bench])
        #expect(rows.map(\.name) == ["Bench", "Lunch"])
        #expect(rows.map(\.seconds) == [5400, 900])
        #expect(rows.map(\.count) == [2, 1])
        #expect(rows[0].symbol == "flask")
        // Lunch was deleted from the labels: its name stays, its symbol doesn't.
        #expect(rows[1].symbol == nil)
    }

    @Test func noAwayMakesNoRows() {
        #expect(ActivityAwayList.rows([], labels: [bench]).isEmpty)
    }
}
