//
//  AwayTests.swift
//  NidusTests
//
//  0.8.0, "Where were you?": when to ask, how time away is kept and clipped,
//  and everywhere it counts (categories, targets, the widget, the export,
//  drift). Time away is never a stretch, so the lists never see it.
//

import AppKit
import Foundation
import Testing
@testable import Nidus

private var utc: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    return calendar
}

/// Seconds after 09:00 UTC on 2026-11-04.
private func at(_ seconds: TimeInterval) -> Date {
    ISO8601DateFormatter().date(from: "2026-11-04T09:00:00Z")!.addingTimeInterval(seconds)
}

private func time(_ text: String) -> Date { ISO8601DateFormatter().date(from: text)! }

private func gap(_ from: TimeInterval, _ to: TimeInterval) -> DateInterval {
    DateInterval(start: at(from), end: at(to))
}

private func stretch(_ start: TimeInterval, _ seconds: TimeInterval, _ app: String = "Word", continuity: Int = 0) -> FocusActivitySegment {
    FocusActivitySegment(start: at(start), end: at(start + seconds), appID: "id." + app, appName: app, continuity: continuity)
}

private let bench = AwayLabel.defaults[0]
private let meeting = AwayLabel.defaults[1]
private let lunch = AwayLabel.defaults[3]

private var workGroup: FocusCategory {
    var work = FocusCategory.workSeed
    work.apps = [BlockedApp(bundleID: "id.Word", name: "Word")]
    return work
}

private var social: FocusCategory {
    FocusCategory(id: "social", name: "Social", symbol: "circle", apps: [BlockedApp(bundleID: "id.Feed", name: "Feed")],
                  websites: [])
}

private func categorizer(labels: [AwayLabel] = AwayLabel.defaults, work: FocusCategory? = nil) -> ActivityCategorizer {
    ActivityCategorizer(categories: [social], work: work ?? workGroup, awayLabels: labels)
}

private func dayLog(stretches: [FocusActivitySegment] = [], away: [AwayEntry] = []) -> ActivityDayLog {
    var log = ActivityDayLog(day: "2026-11-04")
    for stretch in stretches { log.add(stretch) }
    log.away = away.isEmpty ? nil : away
    return log
}

private func entry(_ from: TimeInterval, _ to: TimeInterval, _ label: AwayLabel = bench) -> AwayEntry {
    AwayEntry(start: at(from), end: at(to), labelID: label.id, labelName: label.name)
}

// MARK: - When to ask

@Suite("Away: when to ask")
struct AwayAskingTests {
    private let hours = AwayAskingHours()

    private func ask(_ gap: DateInterval, minutes: Int = 15, hours: AwayAskingHours = AwayAskingHours(), tracking: Bool = true) -> Bool {
        ActivityAway.shouldAsk(gap: gap, thresholdMinutes: minutes, hours: hours, tracking: tracking, calendar: utc)
    }

    @Test func aGapAsOldAsTheThresholdIsAsked() {
        #expect(ask(gap(0, 15 * 60)))
        #expect(!ask(gap(0, 15 * 60 - 1)))
        #expect(ask(gap(0, 10 * 60), minutes: 10))
        #expect(!ask(gap(0, 59 * 60), minutes: 60))
    }

    @Test func offAsksNothing() {
        #expect(!ask(gap(0, 3 * 3600), minutes: 0))
    }

    @Test func allDayTrackingOffAsksNothing() {
        #expect(!ask(gap(0, 3600), tracking: false))
    }

    @Test func theGapHasToStartInsideTheAskingHours() {
        // 09:00 is inside 7-20; 06:59 and 20:00 are not.
        #expect(ask(gap(0, 1800)))
        #expect(!ask(DateInterval(start: time("2026-11-04T06:59:00Z"), duration: 1800)))
        #expect(!ask(DateInterval(start: time("2026-11-04T20:00:00Z"), duration: 1800)))
        #expect(ask(DateInterval(start: time("2026-11-04T07:00:00Z"), duration: 1800)))
        // It is where it started that counts, not where it ended.
        #expect(ask(DateInterval(start: time("2026-11-04T19:50:00Z"), duration: 3600)))
    }

    @Test func hoursAcrossMidnightWork() {
        let night = AwayAskingHours(startMinute: 22 * 60, endMinute: 2 * 60)
        #expect(ask(DateInterval(start: time("2026-11-04T23:00:00Z"), duration: 1800), hours: night))
        #expect(ask(DateInterval(start: time("2026-11-05T01:00:00Z"), duration: 1800), hours: night))
        #expect(!ask(DateInterval(start: time("2026-11-05T02:00:00Z"), duration: 1800), hours: night))
        #expect(!ask(DateInterval(start: time("2026-11-04T12:00:00Z"), duration: 1800), hours: night))
    }

    @Test func aGapHeldByAStrictSessionIsAskableForFourHours() {
        let gap = gap(0, 1800)
        #expect(ActivityAway.stillAskable(gap, at: gap.end.addingTimeInterval(3 * 3600)))
        #expect(!ActivityAway.stillAskable(gap, at: gap.end.addingTimeInterval(4 * 3600)))
    }
}

// MARK: - Off until chosen (0.8.1)

@MainActor
@Suite("Away: asking is off until a threshold is chosen")
struct AwayDefaultTests {
    private func model(_ name: String) -> NidusModel {
        let suite = "local.sam.nidus.tests.away-default.\(name)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let model = NidusModel()
        model.preferencesOverride = NidusHost.Preferences(defaults: defaults)
        return model
    }

    @Test func aPreferenceNobodySetIsOff() {
        let model = model("unset")
        #expect(ActivityAway.defaultThresholdMinutes == 0)
        #expect(model.awayAskMinutes == 0)
        // Off asks about nothing, however long the gap.
        #expect(!ActivityAway.shouldAsk(gap: gap(0, 3 * 3600), thresholdMinutes: model.awayAskMinutes,
                                        hours: model.awayAskingHours, tracking: true, calendar: utc))
    }

    @Test func aChosenThresholdIsKept() {
        let model = model("chosen")
        model.awayAskMinutes = 15
        #expect(model.awayAskMinutes == 15)
        #expect(ActivityAway.shouldAsk(gap: gap(0, 15 * 60), thresholdMinutes: model.awayAskMinutes,
                                       hours: model.awayAskingHours, tracking: true, calendar: utc))
    }

    @Test func aValueThatIsNoChoiceReadsAsOff() {
        let model = model("damaged")
        model.setPreference(7, NidusModel.Key.awayAskMinutes)
        #expect(model.awayAskMinutes == 0)
    }

    @Test func offIsOneOfTheChoices() {
        #expect(ActivityAway.thresholdChoices.contains(ActivityAway.defaultThresholdMinutes))
        #expect(AwayChoices.askName(ActivityAway.defaultThresholdMinutes) == "Off")
    }

    @Test func theCaptionSaysWhereToLabelWhenOff() {
        #expect(AwayChoices.askCaption(0).contains("click an empty gap"))
        #expect(AwayChoices.askCaption(15).contains("a card asks"))
    }
}

// MARK: - The card

@Suite("Away: the card")
struct AwayCardTests {
    private let labels = AwayLabel.defaults + [
        AwayLabel(id: "a", name: "A", symbol: "circle"), AwayLabel(id: "b", name: "B", symbol: "circle"),
        AwayLabel(id: "c", name: "C", symbol: "circle"),
    ]

    @Test func chipsAreTheFirstSixInOrder() {
        let chips = ActivityAway.chips(labels, meetingFirst: false)
        #expect(chips.map(\.name) == ["Bench", "Meeting", "Seminar", "Lunch", "A", "B"])
    }

    @Test func aMeetingMovesMeetingFirst() {
        let chips = ActivityAway.chips(labels, meetingFirst: true)
        #expect(chips.map(\.name) == ["Meeting", "Bench", "Seminar", "Lunch", "A", "B"])
    }

    @Test func aMeetingBeyondTheSixthIsBroughtIn() {
        var many = (0..<8).map { AwayLabel(id: "x\($0)", name: "X\($0)", symbol: "circle") }
        many.append(meeting)
        #expect(ActivityAway.chips(many, meetingFirst: true).first?.name == "Meeting")
        #expect(!ActivityAway.chips(many, meetingFirst: false).contains { $0.isMeeting })
    }

    private func event(_ from: TimeInterval, _ to: TimeInterval, allDay: Bool = false, declined: Bool = false,
                       cancelled: Bool = false) -> CalendarEvent {
        CalendarEvent(title: "Lab meeting", start: at(from), end: at(to), isAllDay: allDay, isDeclined: declined,
                      isCancelled: cancelled)
    }

    @Test func anEventCoveringHalfTheGapNamesIt() {
        let gap = gap(0, 3600)
        #expect(ActivityAway.coveringEvent(gap, in: [event(0, 1800)])?.title == "Lab meeting")
        #expect(ActivityAway.coveringEvent(gap, in: [event(-600, 1800)]) != nil, "Exactly half is enough")
        #expect(ActivityAway.coveringEvent(gap, in: [event(-600, 1799)]) == nil)
        #expect(ActivityAway.coveringEvent(gap, in: [event(-600, 2400)]) != nil)
        #expect(ActivityAway.coveringEvent(gap, in: [event(0, 1799)]) == nil)
    }

    @Test func aLongEventAroundTheGapCovers() {
        #expect(ActivityAway.coveringEvent(gap(600, 1200), in: [event(0, 7200)]) != nil)
    }

    @Test func allDayDeclinedAndCancelledEventsNeverCount() {
        let gap = gap(0, 3600)
        #expect(ActivityAway.coveringEvent(gap, in: [event(0, 3600, allDay: true)]) == nil)
        #expect(ActivityAway.coveringEvent(gap, in: [event(0, 3600, declined: true)]) == nil)
        #expect(ActivityAway.coveringEvent(gap, in: [event(0, 3600, cancelled: true)]) == nil)
    }

    @Test func theEventCoveringMostWins() {
        var short = event(0, 2000)
        short.title = "Short"
        var long = event(0, 3000)
        long.title = "Long"
        #expect(ActivityAway.coveringEvent(gap(0, 3600), in: [short, long])?.title == "Long")
    }

    @Test func theTitleLineSaysHowLongAndWhen() {
        let title = AwayCardText.title(DateInterval(start: time("2026-11-04T10:12:00Z"), end: time("2026-11-04T10:59:00Z")), calendar: utc)
        #expect(title.hasPrefix("Away 47 min · 10:12"))
        #expect(title.contains("10:59") && title.contains("AM"))
        let across = AwayCardText.times(DateInterval(start: time("2026-11-04T11:40:00Z"), end: time("2026-11-04T12:20:00Z")), calendar: utc)
        #expect(across.contains("AM") && across.contains("PM"))
    }
}

// MARK: - In the day's file

@Suite("Away: in the day's file")
struct AwayStorageTests {
    @Test func anOldFileWithoutAwayDecodesWithNil() throws {
        let old = #"{"version":1,"day":"2026-11-04","totals":[],"stretches":[],"truncated":false}"#
        let log = try JSONDecoder().decode(ActivityDayLog.self, from: Data(old.utf8))
        #expect(log.away == nil)
        #expect(log.highlight == nil)
        let written = String(decoding: try JSONEncoder().encode(log), as: UTF8.self)
        #expect(!written.contains("\"away\""))
    }

    @Test func anEntryRoundTrips() throws {
        let log = dayLog(away: [entry(0, 1800)])
        let back = try JSONDecoder().decode(ActivityDayLog.self, from: JSONEncoder().encode(log))
        #expect(back.away == log.away)
        #expect(!log.isEmpty)
    }

    @Test func aLabelNeverCoversRecordedTime() {
        var log = dayLog(stretches: [stretch(1800, 1800)])
        log.label(gap(0, 5400), with: bench)
        #expect(log.awayEntries.map { $0.interval } == [gap(0, 1800), gap(3600, 5400)])
        #expect(log.stretches.count == 1, "It is not a stretch")
    }

    @Test func aLabelNeverCoversTheStretchStillOpen() {
        var log = dayLog()
        log.label(gap(0, 3600), with: bench, alsoTaken: [gap(2400, 3600)])
        #expect(log.awayEntries.map { $0.interval } == [gap(0, 2400)])
    }

    @Test func aNewLabelReplacesTheOldWhereTheyMeet() {
        var log = dayLog()
        log.label(gap(0, 3600), with: bench)
        log.label(gap(1800, 2400), with: lunch)
        #expect(log.awayEntries.map { $0.interval } == [gap(0, 1800), gap(1800, 2400), gap(2400, 3600)])
        #expect(log.awayEntries.map(\.labelName) == ["Bench", "Lunch", "Bench"])
        #expect(Set(log.awayEntries.map(\.id)).count == 3, "Each piece keeps an id of its own")
        // Labelling it all again leaves one entry.
        log.label(gap(0, 3600), with: meeting)
        #expect(log.awayEntries.map(\.labelName) == ["Meeting"])
    }

    @Test func removingTheLastEntryLeavesNoField() {
        var log = dayLog(away: [entry(0, 600)])
        log.removeAway(id: log.awayEntries[0].id)
        #expect(log.away == nil)
    }

    @Test func aRenamedOrDeletedLabelKeepsItsNameInTheEntry() {
        var log = dayLog()
        log.label(gap(0, 600), with: bench)
        // The label is gone from the list; the entry still reads right.
        #expect(log.awayEntries[0].labelName == "Bench")
        #expect(!categorizer(labels: []).counts(awayLabel: log.awayEntries[0].labelID))
    }

    @Test func aGapBetweenStretchesIsFoundAroundAMoment() {
        let log = dayLog(stretches: [stretch(0, 600), stretch(3000, 600)])
        let bounds = gap(0, 4000)
        #expect(log.unlabelledGap(at: at(1000), within: bounds) == gap(600, 3000))
        #expect(log.unlabelledGap(at: at(300), within: bounds) == nil, "Recorded time")
        var gone = log
        gone.label(gap(600, 3000), with: bench)
        #expect(gone.unlabelledGap(at: at(1000), within: bounds) == nil, "Already labelled")
        #expect(log.unlabelledGap(at: at(3300), within: bounds) == nil)
        let short = dayLog(stretches: [stretch(0, 600), stretch(800, 600)])
        #expect(short.unlabelledGap(at: at(700), within: bounds) == nil, "Under five minutes")
    }

    @Test func aGapSplitsAtMidnight() {
        let across = DateInterval(start: time("2026-11-04T23:30:00Z"), end: time("2026-11-05T00:30:00Z"))
        let parts = ActivityAway.split(across, calendar: utc)
        #expect(parts.map(\.day) == ["2026-11-04", "2026-11-05"])
        #expect(parts.map(\.interval.duration) == [1800, 1800])
    }

    @Test func theHighlightIsOneTrimmedLine() {
        #expect(ActivityDayLog.keptHighlight("  one\ntwo ") == "one two")
        #expect(ActivityDayLog.keptHighlight("   ") == nil)
        #expect(ActivityDayLog.keptHighlight(String(repeating: "x", count: 500))?.count == ActivityDayLog.highlightLimit)
    }

    @Test func theSummaryTotalsByLabelLongestFirst() {
        let rows = ActivityAway.summary([entry(0, 600), entry(1000, 2200), entry(3000, 3300, lunch), entry(4000, 4600)])
        #expect(rows.map(\.name) == ["Bench", "Lunch"])
        #expect(rows[0].seconds == 2400)
        #expect(rows[0].count == 3)
    }
}

// MARK: - The recorder

@MainActor
private final class AwayHost: ActivityRecorderHost {
    var front: ActivityFrontApp?
    var idle: TimeInterval = 0
    private var fire: (@MainActor () -> Void)?

    func frontApp() -> ActivityFrontApp? { front }
    func secondsSinceInput() -> TimeInterval { idle }
    func probe(_ app: ActivityFrontApp, titles: Bool, completion: @escaping @MainActor (ActivityDetail?) -> Void) {
        completion(nil)
    }
    func arm(after seconds: TimeInterval?, fire: @escaping @MainActor () -> Void) {
        self.fire = seconds == nil ? nil : fire
    }
    func wake() { fire?() }
}

@MainActor
private final class AwayRig {
    static let word = ActivityFrontApp(id: "com.microsoft.Word", name: "Word", pid: 11)
    let clock = TestClock()
    let host = AwayHost()
    let directory: URL
    let store: ActivityDayStore
    let recorder: ActivityRecorder
    private(set) var returns: [DateInterval] = []

    init(at start: String = "2026-11-04T09:00:00Z") {
        clock.now = time(start)
        directory = FileManager.default.temporaryDirectory.appendingPathComponent("nidus-away-\(UUID().uuidString)")
        store = ActivityDayStore(directory: directory)
        let clock = clock
        recorder = ActivityRecorder(store: store, host: host, now: { clock.now }, calendar: utc)
        recorder.apply(ActivityRecorderSettings(enabled: true))
        recorder.onReturn = { [weak self] gap in self?.returns.append(gap) }
        host.front = Self.word
        recorder.start()
    }
    deinit { try? FileManager.default.removeItem(at: directory) }

    func work(_ seconds: TimeInterval) {
        clock.advance(seconds)
        host.wake()
    }
    func leave(_ seconds: TimeInterval) {
        clock.advance(seconds)
        host.idle += seconds
        host.wake()
    }
    func comeBack() {
        host.idle = 0
        clock.advance(1)
        host.wake()
    }
    func day(_ key: String) -> ActivityDayLog? { store.flush(); return store.load(day: key) }
}

@MainActor
@Suite("Away: the recorder")
struct AwayRecorderTests {
    @Test func comingBackAfterIdleFiresOnceWithTheBackDatedStart() {
        let rig = AwayRig()
        rig.work(100)
        rig.leave(1500)
        #expect(rig.returns.isEmpty, "Nothing until someone is back")
        rig.comeBack()
        #expect(rig.returns.count == 1)
        // Credit stopped at the last input, 100 s in; the return is 1601 s in.
        #expect(rig.returns.first == DateInterval(start: time("2026-11-04T09:01:40Z"), end: time("2026-11-04T09:26:41Z")))
        rig.work(60)
        #expect(rig.returns.count == 1, "Working on does not ask again")
    }

    @Test func aPauseIsNotATimeAway() {
        let rig = AwayRig()
        rig.work(100)
        rig.leave(1500)
        var settings = rig.recorder.settings
        settings.pausedUntil = rig.clock.now.addingTimeInterval(600)
        rig.recorder.apply(settings)
        rig.work(10)
        rig.clock.advance(1200)
        settings.pausedUntil = nil
        rig.recorder.apply(settings)
        rig.comeBack()
        #expect(rig.returns.isEmpty)
    }

    @Test func labellingWritesThroughTheRecorderAndNeverCoversTheOpenStretch() {
        let rig = AwayRig()
        rig.work(600)
        // Asked for through the open stretch (9:00 to 9:10): it is not covered.
        rig.recorder.labelAway(DateInterval(start: time("2026-11-04T08:00:00Z"), end: time("2026-11-04T09:05:00Z")), with: bench)
        let log = rig.recorder.today()
        #expect(log.awayEntries.map(\.interval) == [DateInterval(start: time("2026-11-04T08:00:00Z"), end: time("2026-11-04T09:00:00Z"))])
        #expect(rig.day("2026-11-04")?.awayEntries.count == 1)
    }

    @Test func aLabelledGapAcrossMidnightIsKeptOnBothDays() {
        let rig = AwayRig(at: "2026-11-05T00:40:00Z")
        rig.recorder.labelAway(DateInterval(start: time("2026-11-04T23:30:00Z"), end: time("2026-11-05T00:30:00Z")), with: lunch)
        let before = rig.day("2026-11-04")
        #expect(before?.awayEntries.map(\.seconds) == [1800])
        #expect(rig.recorder.today().awayEntries.map(\.seconds) == [1800])
    }

    @Test func removingALabelThroughTheRecorder() {
        let rig = AwayRig()
        rig.work(600)
        rig.recorder.labelAway(DateInterval(start: time("2026-11-04T08:00:00Z"), end: time("2026-11-04T08:30:00Z")), with: bench)
        let id = rig.recorder.today().awayEntries[0].id
        rig.recorder.removeAway(id: id, day: "2026-11-04")
        #expect(rig.recorder.today().away == nil)
    }

    /// Review 2026-12-12: a change to an earlier day is counted, so a cache of
    /// finished days (the week, trends and drift) reads that day again.
    @Test func changingAnEarlierDayCountsAnEditForThatDayOnly() {
        let rig = AwayRig(at: "2026-11-05T00:40:00Z")
        #expect(rig.recorder.pastDayEdits.isEmpty)
        rig.recorder.labelAway(DateInterval(start: time("2026-11-04T23:30:00Z"), end: time("2026-11-05T00:30:00Z")), with: lunch)
        #expect(rig.recorder.pastDayEdits == ["2026-11-04": 1], "today is never cached, so it isn't counted")
        let id = rig.day("2026-11-04")?.awayEntries.first?.id ?? ""
        rig.recorder.removeAway(id: id, day: "2026-11-04")
        #expect(rig.recorder.pastDayEdits == ["2026-11-04": 2])
        #expect(rig.day("2026-11-04")?.away == nil)
    }
}

// MARK: - Counting

@Suite("Away: counting")
struct AwayCountingTests {
    private func seconds(_ id: String, in totals: [ActivityCategoryTotal]) -> TimeInterval {
        totals.first { $0.id == id }?.seconds ?? 0
    }

    @Test func aWorkLabelAddsToWork() {
        let log = dayLog(stretches: [stretch(0, 600)], away: [entry(1000, 2800)])
        let sorter = categorizer()
        let totals = sorter.totals(of: log.countedStretches(by: sorter))
        #expect(seconds(ActivityCategorizer.workID, in: totals) == 2400)
        // Without the label's time it is just the stretch.
        #expect(seconds(ActivityCategorizer.workID, in: sorter.totals(of: log.stretches)) == 600)
    }

    @Test func aLabelCountingNowhereIsInNoCategoryNotEvenUncategorized() {
        let log = dayLog(stretches: [stretch(0, 600)], away: [entry(1000, 2800, lunch)])
        let sorter = categorizer()
        let totals = sorter.totals(of: log.countedStretches(by: sorter))
        #expect(seconds(ActivityCategorizer.uncategorizedID, in: totals) == 0)
        #expect(totals.reduce(0) { $0 + $1.seconds } == 600)
        #expect(log.countedStretches(by: sorter).count == 1)
    }

    @Test func aLabelCountsWhereItNowSaysAndAfterItsCategoryIsGoneNowhere() {
        let log = dayLog(away: [entry(0, 1200, bench)])
        let toSocial = AwayLabel(id: bench.id, name: "Bench", symbol: "flask", countAs: "social")
        let sorter = categorizer(labels: [toSocial])
        #expect(seconds("social", in: sorter.totals(of: log.countedStretches(by: sorter))) == 1200)
        let gone = AwayLabel(id: bench.id, name: "Bench", symbol: "flask", countAs: "deleted")
        let orphan = categorizer(labels: [gone])
        #expect(orphan.totals(of: log.countedStretches(by: orphan)).isEmpty)
    }

    @Test func theScopeCountsAwayInCategoriesAndNowhereElse() {
        let log = dayLog(stretches: [stretch(0, 600)], away: [entry(1000, 2800)])
        let sorter = categorizer()
        let scope = ActivityScope(logs: [log], sessions: [], awayFrom: sorter, calendar: utc)
        #expect(seconds(ActivityCategorizer.workID, in: scope.categoryTotals(using: sorter)) == 2400)
        #expect(scope.stretches.count == 1, "Not on the timeline")
        #expect(scope.totals.observed == 600, "Not at-the-Mac time")
        #expect(scope.totals.apps.map(\.name) == ["Word"], "Not in Apps")
        let inWork = scope.totals(in: ActivityCategorizer.workID, using: sorter, calendar: utc)
        #expect(inWork.apps.map(\.name) == ["Word"], "Not in the Work-filtered lists")
        // Without the categories, as before.
        let plain = ActivityScope(logs: [log], sessions: [], calendar: utc)
        #expect(seconds(ActivityCategorizer.workID, in: plain.categoryTotals(using: sorter)) == 600)
    }

    @Test func aNarrowedScopeNeverGainsAway() {
        let log = dayLog(stretches: [stretch(0, 600)], away: [entry(1000, 2800)])
        let sorter = categorizer()
        let scope = ActivityScope(logs: [log], sessions: [], narrowed: true, live: gap(0, 3000), awayFrom: sorter, calendar: utc)
        #expect(seconds(ActivityCategorizer.workID, in: scope.categoryTotals(using: sorter)) == 600)
    }

    @Test func awayThatCountsInNoCategoryIsNotInTheScope() {
        let log = dayLog(stretches: [stretch(0, 600)], away: [entry(1000, 2800, lunch)])
        let sorter = categorizer()
        let scope = ActivityScope(logs: [log], sessions: [], awayFrom: sorter, calendar: utc)
        #expect(scope.categoryTotals(using: sorter).reduce(0) { $0 + $1.seconds } == 600)
    }

    @Test func aDailyTargetAndAnAllowanceCountAway() {
        var work = workGroup
        work.dailyTarget = 3600
        var social = social
        social.dailyAllowance = 900
        let sorter = ActivityCategorizer(categories: [social], work: work,
                                         awayLabels: [AwayLabel(id: "scroll", name: "Scrolling", symbol: "circle", countAs: "social")]
                                             + AwayLabel.defaults)
        let log = dayLog(stretches: [stretch(0, 1200)], away: [entry(2000, 4400), entry(5000, 6000, AwayLabel(id: "scroll", name: "Scrolling", symbol: "circle", countAs: "social"))])
        let totals = sorter.totals(of: log.countedStretches(by: sorter))
        let target = CategoryTargetProgress.rows(totals: totals, categorizer: sorter).first
        #expect(target?.done == 3600, "1200 s of Word and 2400 s away, all Work")
        #expect(target?.isMet == true)
        let allowance = AllowanceNudge.due(totals: totals, categorizer: sorter, shown: [])
        #expect(allowance.map(\.groupID) == ["social"], "1000 s away counts toward the 900 s allowance")
        // And not from the stretches alone.
        #expect(AllowanceNudge.due(totals: sorter.totals(of: log.stretches), categorizer: sorter, shown: []).isEmpty)
    }

    @Test func theTodaySummaryCountsAwayAsWork() {
        let log = dayLog(stretches: [stretch(0, 600), stretch(700, 300, "Feed")], away: [entry(1000, 2800), entry(3000, 3600, lunch)])
        let today = ActivityTodaySummary.build(log: log, categorizer: categorizer(), calendar: utc)
        #expect(today.work == 600 + 1800)
        #expect(today.distracting == 300)
        #expect(today.other == 0, "Lunch counts nowhere")
        #expect(ActivityTodaySummary.workMinutes(today) == 40)
    }

    @Test func theWeekDigestCountsAwayByDayAndLeavesTheGridAlone() {
        let stretches = [stretch(0, 600)]
        let sorter = categorizer()
        let withAway = ActivityDayDigest(stretches: stretches, away: [entry(1000, 2800), entry(3000, 3600, lunch)], categorizer: sorter, calendar: utc)
        let without = ActivityDayDigest(stretches: stretches, categorizer: sorter, calendar: utc)
        #expect(withAway.byDay["2026-11-04"]?[ActivityCategorizer.workID] == 2400)
        #expect(without.byDay["2026-11-04"]?[ActivityCategorizer.workID] == 600)
        #expect(withAway.heatmap == without.heatmap)
    }

    @Test func theDigestSignatureChangesWithTheLabels() {
        let one = ActivityDigestSignature(version: 0, excluded: [], work: workGroup, categories: [], overrides: ActivityOverrides(),
                                          awayLabels: AwayLabel.defaults)
        var changed = AwayLabel.defaults
        changed[3].countAs = ActivityCategorizer.workID
        let two = ActivityDigestSignature(version: 0, excluded: [], work: workGroup, categories: [], overrides: ActivityOverrides(),
                                          awayLabels: changed)
        #expect(one != two)
    }
}

// MARK: - Export and drift

@Suite("Away: export and drift")
struct AwayExportAndDriftTests {
    @Test func theCSVHasOneRowAPieceOfTimeAway() throws {
        let log = dayLog(stretches: [stretch(0, 600)], away: [entry(1000, 2800, bench), entry(3000, 3600, lunch)])
        let csv = ActivityExport.csv(logs: [log], sessions: [], calendar: utc)
        let rows = csv.split(separator: "\r\n").map(String.init)
        #expect(rows.count == 4)
        #expect(rows[0] == ActivityExport.columns.joined(separator: ","))
        #expect(rows[1].contains(",Word,"))
        #expect(rows[2].contains(",Away,,Bench,,false,,,1800.0,"))
        #expect(rows[3].contains(",Away,,Lunch,,false,,,600.0,"))
        #expect(rows[2].split(separator: ",", omittingEmptySubsequences: false).count == ActivityExport.columns.count)
    }

    @Test func theAnalysisColumnsComeAfterTheOldOnes() throws {
        #expect(Array(ActivityExport.columns.prefix(11)) ==
                ["date", "start", "end", "app", "host", "title", "url", "in_focus", "project", "goal", "seconds"])
        #expect(Array(ActivityExport.columns.suffix(5)) == ["category", "counts_as", "bundle_id", "kind", "start_local"])
        let session = SessionEntry(start: at(5000), end: at(5600), focused: 600, planned: 600, outcome: .completed)
        let log = dayLog(stretches: [stretch(0, 600), stretch(600, 300, "Feed"), stretch(900, 60, "Notes")],
                         away: [entry(1000, 2800, bench), entry(3000, 3600, lunch)])
        let csv = ActivityExport.csv(logs: [log], sessions: [session], categorizer: categorizer(), calendar: utc)
        let rows = csv.split(separator: "\r\n").dropFirst().map { $0.split(separator: ",", omittingEmptySubsequences: false).map(String.init) }
        #expect(rows.allSatisfy { $0.count == ActivityExport.columns.count })
        let tail = rows.map { Array($0.suffix(5)) }
        #expect(tail[0] == ["Work", "work", "id.Word", "app", "2026-11-04 09:00:00"])
        #expect(tail[1] == ["Social", "distracting", "id.Feed", "app", "2026-11-04 09:10:00"])
        #expect(tail[2] == ["Uncategorized", "", "id.Notes", "app", "2026-11-04 09:15:00"])
        #expect(tail[3] == ["Work", "work", "", "away", "2026-11-04 09:16:40"], "Bench counts as Work")
        #expect(tail[4] == ["Uncategorized", "", "", "away", "2026-11-04 09:50:00"], "Lunch counts as nothing")
    }

    @Test func startLocalIsTheCalendarsOwnClock() throws {
        var newYork = Calendar(identifier: .gregorian)
        newYork.timeZone = TimeZone(identifier: "America/New_York")!
        let csv = ActivityExport.csv(logs: [dayLog(stretches: [stretch(0, 600)])], sessions: [], calendar: newYork)
        let row = try #require(csv.split(separator: "\r\n").dropLast(0).last)
        #expect(row.hasSuffix(",,,id.Word,app,2026-11-04 04:00:00"), "no categorizer: category and counts_as blank")
    }

    @Test func aSessionWithNoDailyRecordIsKindSession() {
        let session = SessionEntry(start: at(0), end: at(600), focused: 600, planned: 600, outcome: .completed,
                                   foreground: ["id.Word": 600], names: ["id.Word": "Word"])
        let csv = ActivityExport.csv(logs: [], sessions: [session], categorizer: categorizer(), calendar: utc)
        #expect(csv.contains(",Work,work,id.Word,session,2026-11-04 09:00:00"))
    }

    @Test func awayIsNeverInFocusEvenInsideASession() {
        let session = SessionEntry(start: at(900), end: at(3000), focused: 1800, planned: 1800, outcome: .completed)
        let log = dayLog(away: [entry(1000, 2800)])
        let csv = ActivityExport.csv(logs: [log], sessions: [session], calendar: utc)
        #expect(csv.contains(",Away,,Bench,,false,"))
    }

    private func chains(_ stretches: [FocusActivitySegment], away: [AwayEntry] = []) -> [ActivityDriftChain] {
        ActivityDrift.chains(in: stretches, categorizer: categorizer(), away: away.map(\.interval))
    }

    @Test func timeAwayBetweenTheOriginAndTheDriftBreaksTheChain() {
        let stretches = [stretch(0, 300), stretch(310, 300, "Feed")]
        #expect(chains(stretches).count == 1)
        #expect(chains(stretches, away: [entry(300, 310)]).isEmpty)
        // Away elsewhere in the day does not.
        #expect(chains(stretches, away: [entry(900, 1200)]).count == 1)
    }

    @Test func timeAwayInsideADistractionSplitsIt() {
        let stretches = [stretch(0, 300), stretch(300, 200, "Feed"), stretch(520, 200, "Feed")]
        let joined = chains(stretches)
        #expect(joined.count == 1)
        #expect(joined[0].seconds == 400, "A twenty second gap joins the two")
        let split = chains(stretches, away: [entry(500, 520)])
        #expect(split.count == 1)
        #expect(split[0].seconds == 200, "Away ends the run: only the first side follows Word")
    }
}

// MARK: - 0.8.3 review: a session's own record is taken time too

@Suite("Time away never counts over a session's own record")
struct AwaySessionOverlapTests {
    // 9:00–9:15 and 10:00–10:10 in the day's file; a session 9:15–9:45 with
    // no daily record; asked at 9:50.
    private var log: ActivityDayLog { dayLog(stretches: [stretch(0, 900), stretch(3600, 600)]) }
    private var session: SessionEntry {
        SessionEntry(start: at(900), end: at(2700), focused: 1800, planned: 1800, outcome: .completed,
                     activitySegments: [stretch(900, 1800)])
    }
    private var dayBounds: DateInterval { DateInterval(start: at(-9 * 3600), end: at(5400)) }

    private func work(_ scope: ActivityScope, _ sorter: ActivityCategorizer) -> TimeInterval {
        scope.categoryTotals(using: sorter).first { $0.id == ActivityCategorizer.workID }?.seconds ?? 0
    }

    @Test func theGapOfferedIsOnlyTheTimeNothingCovers() {
        let scope = ActivityScope(logs: [log], sessions: [session], calendar: utc)
        #expect(scope.sessionOnlyIntervals == [gap(900, 2700)])
        let offered = log.unlabelledGap(at: at(3000), within: dayBounds, alsoTaken: scope.sessionOnlyIntervals)
        #expect(offered == gap(2700, 3600), "9:45–10:00, not 9:15–10:00")
    }

    @Test func savingALabelOverTheSessionKeepsWorkWithinTheClock() {
        let sorter = categorizer()
        let scope = ActivityScope(logs: [log], sessions: [session], calendar: utc)
        var labelled = log
        // Even a label asked for over the whole gap is clipped where it's saved.
        labelled.label(gap(900, 3600), with: bench, alsoTaken: scope.sessionOnlyIntervals)
        #expect(labelled.awayEntries.map(\.interval) == [gap(2700, 3600)])
        let after = ActivityScope(logs: [labelled], sessions: [session], awayFrom: sorter, calendar: utc)
        #expect(work(after, sorter) == 70 * 60, "70 minutes of Work in 70 minutes")
    }

    @Test func aLabelSavedBeforeTheCheckIsCutWhereItIsRead() {
        let sorter = categorizer()
        let old = dayLog(stretches: [stretch(0, 900), stretch(3600, 600)], away: [entry(900, 3600)])
        let scope = ActivityScope(logs: [old], sessions: [session], awayFrom: sorter, calendar: utc)
        #expect(work(scope, sorter) == 70 * 60)
        #expect(scope.awayEntries.map(\.interval) == [gap(2700, 3600)])
        #expect(ActivityScope.savedAwayID(scope.awayEntries[0].id) == old.awayEntries[0].id)
    }
}
