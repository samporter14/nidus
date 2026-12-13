//
//  EndOfDayTests.swift
//  NidusTests
//
//  0.8: the end-of-day card's rules: when it is due, the day's numbers (the
//  longest unbroken Work stretch above all), and the note the first step
//  becomes.
//

import Foundation
import Testing
@testable import Nidus

private let calendar: Calendar = {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "UTC")!
    calendar.locale = Locale(identifier: "en_US_POSIX")
    return calendar
}()

/// 2026-12-02 is a Wednesday, 2026-12-05 a Saturday.
private func date(_ day: Int, _ hour: Int, _ minute: Int = 0, _ second: Int = 0) -> Date {
    calendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: hour, minute: minute, second: second))!
}

private let xcode = ActivityProjectTitle.xcodeID
private let notes = "com.apple.Notes"
private let work = ActivityCategorizer.workID

private func categorizer(workTarget: TimeInterval? = nil) -> ActivityCategorizer {
    var seed = FocusCategory.workSeed
    seed.apps = [BlockedApp(bundleID: "com.work.app", name: "Work app")]
    seed.dailyTarget = workTarget
    let other = FocusCategory(id: "plain", name: "Plain", symbol: "circle",
                              apps: [BlockedApp(bundleID: notes, name: "Notes")], websites: [])
    return ActivityCategorizer(categories: [other], work: seed, awayLabels: [
        AwayLabel(id: "bench", name: "Bench", symbol: "flask", countAs: work),
        AwayLabel(id: "lunch", name: "Lunch", symbol: "fork.knife", countAs: nil),
    ])
}

private func stretch(_ app: String, from start: Date, minutes: Double) -> FocusActivitySegment {
    FocusActivitySegment(start: start, end: start.addingTimeInterval(minutes * 60), appID: app, appName: app)
}

private func stretch(_ app: String, from start: Date, seconds: TimeInterval) -> FocusActivitySegment {
    FocusActivitySegment(start: start, end: start.addingTimeInterval(seconds), appID: app, appName: app)
}

@Suite("End of day: when it is due")
struct EndOfDayDueTests {
    private let settings = EndOfDaySettings()   // on, 5:30 PM, weekdays only
    private func due(_ now: Date, settings: EndOfDaySettings? = nil, ledger: EndOfDayLedger = EndOfDayLedger(),
                     recorded: TimeInterval = 3600, running: Bool = false, idle: TimeInterval = 5) -> Bool {
        EndOfDay.isDue(now: now, settings: settings ?? self.settings, lastShownDay: ledger, recordedSeconds: recorded,
                       sessionRunning: running, secondsSinceInput: idle, calendar: calendar)
    }

    private func key(_ now: Date) -> String { ActivityDayLog.key(for: now, calendar: calendar) }

    @Test func onlyToSomeoneAtTheMac() {
        #expect(due(date(2, 17, 31), idle: 120))
        #expect(!due(date(2, 17, 31), idle: 121), "saves go on after anyone leaves; nobody has touched the Mac")
    }

    @Test func appearingIsAnOfferAndAnAnswerEndsTheDay() {
        var ledger = EndOfDayLedger()
        ledger.offer(on: key(date(2, 17, 31)), at: date(2, 17, 31))
        #expect(!ledger.wasShown(on: key(date(2, 17, 31))), "appearing does not record the day")
        ledger.record(on: key(date(2, 17, 35)))
        #expect(!due(date(2, 19), ledger: ledger), "saved or closed by hand: nothing more today")
    }

    @Test func anUnansweredOfferComesBackOnceHalfAnHourLater() {
        var ledger = EndOfDayLedger()
        ledger.offer(on: key(date(2, 17, 31)), at: date(2, 17, 31))
        #expect(!due(date(2, 17, 50), ledger: ledger), "not within half an hour")
        #expect(due(date(2, 18, 1), ledger: ledger))
        ledger.offer(on: key(date(2, 18, 1)), at: date(2, 18, 1))
        #expect(!due(date(2, 19, 30), ledger: ledger), "once more, not again")
        #expect(due(date(3, 17, 31), ledger: ledger), "the next day starts over")
    }

    @Test func yesterdaysOfferDoesNotHoldTodayBack() {
        var ledger = EndOfDayLedger()
        ledger.offer(on: key(date(2, 23, 50)), at: date(2, 23, 50))
        ledger.offer(on: key(date(2, 23, 55)), at: date(2, 23, 55))
        #expect(ledger.offers(on: key(date(3, 17, 30))).count == 0)
        #expect(due(date(3, 17, 30), ledger: ledger))
    }

    @Test func aLedgerFrom080StillReads() throws {
        let old = Data(#"{"day":"2026-12-02"}"#.utf8)
        let ledger = try JSONDecoder().decode(EndOfDayLedger.self, from: old)
        #expect(ledger.wasShown(on: "2026-12-02"))
        #expect(ledger.offers(on: "2026-12-03").count == 0)
    }

    @Test func dueAtAndAfterTheTimeNotBefore() {
        #expect(!due(date(2, 17, 29)))
        #expect(due(date(2, 17, 30)))
        #expect(due(date(2, 23, 59)))
    }

    @Test func onceADay() {
        var ledger = EndOfDayLedger()
        #expect(due(date(2, 18), ledger: ledger))
        ledger.record(on: ActivityDayLog.key(for: date(2, 18), calendar: calendar))
        #expect(!due(date(2, 19), ledger: ledger))
        // The next day is a new day.
        #expect(due(date(3, 18), ledger: ledger))
    }

    @Test func weekdaysOnlySkipsTheWeekend() {
        #expect(!due(date(5, 18)))
        var everyDay = settings
        everyDay.weekdaysOnly = false
        #expect(due(date(5, 18), settings: everyDay))
    }

    @Test func offIsNeverDue() {
        var off = settings
        off.enabled = false
        #expect(!due(date(2, 18), settings: off))
    }

    @Test func aShortDayIsSkipped() {
        #expect(!due(date(2, 18), recorded: 29 * 60 + 59))
        #expect(due(date(2, 18), recorded: 30 * 60))
    }

    @Test func notWhileASessionRunsButAfterIt() {
        #expect(!due(date(2, 18), running: true))
        #expect(due(date(2, 18), running: false))
    }

    @Test func theTimeIsTheSettingsOwn() {
        var early = settings
        early.minute = 9 * 60
        #expect(due(date(2, 9, 0), settings: early))
        #expect(!due(date(2, 8, 59), settings: early))
    }

    @Test func theLedgerRoundTripsAndStartsEmpty() throws {
        var ledger = EndOfDayLedger()
        #expect(!ledger.wasShown(on: ""))
        ledger.record(on: "2026-12-02")
        ledger.offer(on: "2026-12-03", at: Date(timeIntervalSince1970: 1_800_000_000))
        let back = try JSONDecoder().decode(EndOfDayLedger.self, from: JSONEncoder().encode(ledger))
        #expect(back.wasShown(on: "2026-12-02"))
        #expect(!back.wasShown(on: "2026-12-03"))
        #expect(back.offers(on: "2026-12-03").count == 1)
    }
}

@Suite("End of day: longest Work stretch")
struct EndOfDayLongestStretchTests {
    private let cat = categorizer()
    private let w = "com.work.app"

    private func longest(_ stretches: [FocusActivitySegment]) -> EndOfDaySummary.Stretch? {
        EndOfDay.longestWork(in: stretches, categorizer: cat)
    }

    @Test func aGapOfSixtySecondsJoinsAndSixtyOneBreaks() {
        let start = date(2, 9)
        let joined = longest([stretch(w, from: start, minutes: 30),
                              stretch(w, from: start.addingTimeInterval(30 * 60 + 60), minutes: 30)])
        #expect(joined?.seconds == 3660)
        #expect(joined?.start == start)
        let broken = longest([stretch(w, from: start, minutes: 30),
                              stretch(w, from: start.addingTimeInterval(30 * 60 + 61), minutes: 20)])
        #expect(broken?.seconds == 1800)
    }

    @Test func otherTimeBetweenJoinsWhenShortAndBreaksWhenLong() {
        let start = date(2, 9)
        let end = start.addingTimeInterval(20 * 60)
        let quick = longest([stretch(w, from: start, minutes: 20),
                             stretch(notes, from: end, seconds: 40),
                             stretch(w, from: end.addingTimeInterval(40), minutes: 10)])
        #expect(quick?.seconds == 1840, "\(String(describing: quick))")
        let slow = longest([stretch(w, from: start, minutes: 20),
                            stretch(notes, from: end, seconds: 90),
                            stretch(w, from: end.addingTimeInterval(90), minutes: 10)])
        #expect(slow?.seconds == 1200)
    }

    @Test func theLongestOfSeveralIsTheOneReported() {
        let a = date(2, 9), b = date(2, 13)
        let result = longest([stretch(w, from: a, minutes: 25), stretch(w, from: b, minutes: 50)])
        #expect(result == .init(start: b, end: b.addingTimeInterval(50 * 60)))
    }

    @Test func noWorkIsNoStretch() {
        #expect(longest([stretch(notes, from: date(2, 9), minutes: 50)]) == nil)
        #expect(longest([]) == nil)
    }

    @Test func awayTimeIsNeverPartOfOne() {
        // Work, a labelled hour at the bench that counts as Work, then Work:
        // the recorded stretches are 10 minutes apart from nothing joined.
        let start = date(2, 9)
        var log = ActivityDayLog(day: "2026-12-02")
        log.add(stretch(w, from: start, minutes: 30))
        log.add(stretch(w, from: start.addingTimeInterval(90 * 60), minutes: 20))
        log.label(DateInterval(start: start.addingTimeInterval(30 * 60), end: start.addingTimeInterval(90 * 60)),
                  with: AwayLabel(id: "bench", name: "Bench", symbol: "flask", countAs: work))
        let counted = categorizer()
        #expect(EndOfDay.longestWork(in: log.stretches, categorizer: counted)?.seconds == 1800)
    }
}

@Suite("End of day: the day in numbers")
struct EndOfDaySummaryTests {
    private let w = "com.work.app"

    private func day() -> ActivityDayLog {
        var log = ActivityDayLog(day: "2026-12-02")
        log.add(stretch(w, from: date(2, 9), minutes: 120))
        log.add(stretch(notes, from: date(2, 11), minutes: 30))
        log.label(DateInterval(start: date(2, 12), end: date(2, 13)),
                  with: AwayLabel(id: "bench", name: "Bench", symbol: "flask", countAs: work))
        log.label(DateInterval(start: date(2, 13), end: date(2, 13, 40)),
                  with: AwayLabel(id: "lunch", name: "Lunch", symbol: "fork.knife", countAs: nil))
        return log
    }

    private func session(at start: Date, focused: TimeInterval) -> SessionEntry {
        SessionEntry(start: start, end: start.addingTimeInterval(focused), focused: focused, planned: nil, outcome: .completed)
    }

    private func summary(target: TimeInterval? = nil, sessions: [SessionEntry] = []) -> EndOfDaySummary {
        EndOfDay.summary(log: day(), categorizer: categorizer(workTarget: target), sessions: sessions,
                         now: date(2, 18), calendar: calendar)
    }

    @Test func totalIsRecordedPlusEveryLabelledAway() {
        let log = day()
        let result = summary()
        // 150 min recorded, 60 + 40 min away.
        #expect(result.total == 150 * 60 + 100 * 60)
        #expect(result.total == log.seconds + log.awaySeconds)
    }

    @Test func workCountsAwayLabelledAsWorkAndNothingElse() {
        // 120 min of the work app, plus the hour at the bench; lunch counts nowhere.
        #expect(summary().work == 180 * 60)
    }

    @Test func workTargetIsReadFromTheCategorizerOrAbsent() {
        #expect(summary().workTarget == nil)
        let six: TimeInterval = 6 * 3600
        #expect(summary(target: six).workTarget == six)
    }

    @Test func awayIsTotalledByLabelLongestFirst() {
        #expect(summary().away == [.init(name: "Bench", seconds: 3600), .init(name: "Lunch", seconds: 2400)])
    }

    @Test func longestStretchIgnoresAwayTime() {
        #expect(summary().longestWork == .init(start: date(2, 9), end: date(2, 11)))
    }

    @Test func focusSessionsCountOnlyTodays() {
        let result = summary(sessions: [session(at: date(2, 10), focused: 1800), session(at: date(2, 14), focused: 3600),
                                        session(at: date(1, 10), focused: 5400)])
        #expect(result.focusSessions == 2)
        #expect(result.focusSeconds == 5400)
        #expect(summary().focusSessions == 0)
    }
}

/// Review 2026-12-12: the card and the Today widget mean the same thing by
/// Work, every group whose role is Work, not only the built-in Work group.
@Suite("End of day: Work is every group set to Work")
struct EndOfDayWorkRoleTests {
    private let writer = "com.example.Writer"

    private func counted(workTarget: TimeInterval? = nil) -> ActivityCategorizer {
        var seed = FocusCategory.workSeed
        seed.dailyTarget = workTarget
        seed.apps = [BlockedApp(bundleID: "com.work.app", name: "Work app")]
        let writing = FocusCategory(id: "writing", name: "Writing", symbol: "pencil",
                                    apps: [BlockedApp(bundleID: writer, name: "Writer")], websites: [], role: .work)
        return ActivityCategorizer(categories: [writing], work: seed)
    }

    @Test func aCategorySetToWorkCountsAsWorkOnTheCardAsOnTheWidget() {
        var log = ActivityDayLog(day: "2026-12-02")
        log.add(stretch(writer, from: date(2, 9), minutes: 45))
        let categorizer = counted()
        let summary = EndOfDay.summary(log: log, categorizer: categorizer, sessions: [], now: date(2, 18), calendar: calendar)
        let widget = ActivityTodaySummary.build(log: log, categorizer: categorizer, calendar: calendar)
        #expect(summary.work == 45 * 60)
        #expect(TimeInterval(widget.work) == summary.work)
        #expect(summary.longestWork == .init(start: date(2, 9), end: date(2, 9, 45)))
        #expect(summary.workGroup == nil, "no target, nothing to tell apart")
    }

    @Test func theTargetLineSaysWhatTheWorkGroupHasWhenOthersAddToWork() {
        var log = ActivityDayLog(day: "2026-12-02")
        log.add(stretch(writer, from: date(2, 9), minutes: 45))
        log.add(stretch("com.work.app", from: date(2, 10), minutes: 60))
        let summary = EndOfDay.summary(log: log, categorizer: counted(workTarget: 6 * 3600), sessions: [],
                                       now: date(2, 18), calendar: calendar)
        #expect(summary.work == 105 * 60)
        #expect(summary.workGroup == TimeInterval(60 * 60))
        let line = EndOfDayLines.work(summary)
        #expect(line.contains("Work group"), "\(line)")
        #expect(line.hasSuffix("of \(ActivityDuration.string(6 * 3600))"), "\(line)")
    }

    @Test func aDistractingCategoryStaysOutOfWork() {
        var log = ActivityDayLog(day: "2026-12-02")
        log.add(stretch(notes, from: date(2, 9), minutes: 45))
        let summary = EndOfDay.summary(log: log, categorizer: categorizer(), sessions: [], now: date(2, 18), calendar: calendar)
        #expect(summary.work == 0)
        #expect(summary.longestWork == nil)
    }
}

@Suite("End of day: tomorrow's first step")
struct EndOfDayNoteTests {
    @Test func theStepBecomesANoteWithTheEndOfDayGoalAndNoEntry() throws {
        let when = date(2, 18)
        let note = try #require(EndOfDay.resumeNote(from: "  Rerun plate 4  ", now: when))
        #expect(note.text == "Rerun plate 4")
        #expect(note.goal == "End of day")
        #expect(note.entryID == nil)
        #expect(note.projectID == nil)
        #expect(note.createdAt == when)
        #expect(note.resource == nil)
    }

    @Test func aWebAddressInTheTextIsTheLink() throws {
        let note = try #require(EndOfDay.resumeNote(from: "Read https://example.org/plan. then rerun", now: date(2, 18)))
        #expect(note.resource?.kind == .webPage)
        #expect(note.resource?.url == "https://example.org/plan")
        #expect(note.text == "Read then rerun")
    }

    @Test func aLoneAddressKeepsItsText() throws {
        let note = try #require(EndOfDay.resumeNote(from: "https://example.org/plan", now: date(2, 18)))
        #expect(note.resource != nil)
        #expect(note.text == "https://example.org/plan")
    }

    @Test func nothingTypedIsNoNote() {
        #expect(EndOfDay.resumeNote(from: "", now: date(2, 18)) == nil)
        #expect(EndOfDay.resumeNote(from: "  \n ", now: date(2, 18)) == nil)
    }

    @Test func aWordLikeAnAddressWithoutASchemeIsNotALink() throws {
        let note = try #require(EndOfDay.resumeNote(from: "check example.org later", now: date(2, 18)))
        #expect(note.resource == nil)
    }

    @Test func theNewestNoteIsTheOneOffered() throws {
        let older = ResumeNote(text: "Earlier", createdAt: date(2, 12))
        let eod = try #require(EndOfDay.resumeNote(from: "Tomorrow", now: date(2, 18)))
        #expect(ResumeChoices.suggested(in: ResumeChoices.ordered([older, eod], projectID: nil), selectedID: nil)?.id == eod.id)
    }

    @MainActor @Test func theStepIsKeptInTheStoreWithNoSessionHistory() throws {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("eod-\(UUID().uuidString)", isDirectory: true)
            .appendingPathComponent(ResumeNoteStore.fileName)
        let store = ResumeNoteStore(url: url)
        let note = try #require(EndOfDay.resumeNote(from: "Plate 4", now: date(2, 18)))
        store.add(note)
        #expect(ResumeNoteStore(url: url).notes.map(\.goal) == ["End of day"])
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    @Test func theCardsLinesReadAsTheSpecSays() {
        let start = date(2, 9, 10)
        let summary = EndOfDaySummary(total: 400 * 60, work: 312 * 60, workTarget: 360 * 60,
                                      longestWork: .init(start: start, end: start.addingTimeInterval(95 * 60)),
                                      away: [.init(name: "Bench", seconds: 70 * 60), .init(name: "Lunch", seconds: 40 * 60)],
                                      focusSessions: 2, focusSeconds: 90 * 60)
        let locale = Locale(identifier: "en_US")
        let line = EndOfDayLines.longest(summary, calendar: calendar, locale: locale) ?? ""
        // The system puts a narrow no-break space before AM.
        let plain = line.replacingOccurrences(of: "\u{202F}", with: " ")
        #expect(plain.hasSuffix("9:10\u{2013}10:45 AM"), "\(plain)")
        #expect(EndOfDayLines.focus(summary)?.hasPrefix("2 focus sessions") == true)
        #expect(EndOfDayLines.away(summary)?.hasPrefix("Bench ") == true)
        var bare = summary
        bare.workTarget = nil
        #expect(!EndOfDayLines.work(bare).contains(" of "))
        #expect(EndOfDayLines.work(summary).contains(" of "))
    }
}

@MainActor
struct EndOfDayDraftTests {
    /// Setting a field once must not recurse (an @Observable didSet that
    /// writes back always did, and crashed on the first keystroke).
    @Test func fieldsCutWithoutRecursing() {
        let draft = EndOfDayDraft(day: "2026-12-03")
        var edits = 0
        draft.onEdit = { edits += 1 }
        draft.step = "Rerun plate 4"
        draft.highlight = "one\ntwo"
        #expect(draft.step == "Rerun plate 4")
        #expect(draft.highlight == "one two")
        draft.step = String(repeating: "a", count: ResumeNote.textLimit + 20)
        #expect(draft.step.count == ResumeNote.textLimit)
        #expect(edits == 3)
    }
}

@MainActor
@Suite("End of day: Return in each field")
struct EndOfDayReturnTests {
    @Test func returnInTheFirstStepMovesToAnEmptyHighlight() {
        let draft = EndOfDayDraft(day: "2026-12-02", step: "Rerun plate 4")
        var moved = false, saved = false
        EndOfDayReturn.inStep(draft: draft, moveToHighlight: { moved = true }, save: { saved = true })
        #expect(moved && !saved)
    }

    @Test func withAHighlightTypedReturnInTheFirstStepSaves() {
        let draft = EndOfDayDraft(day: "2026-12-02", step: "Rerun plate 4", highlight: "Clean curve")
        var moved = false, saved = false
        EndOfDayReturn.inStep(draft: draft, moveToHighlight: { moved = true }, save: { saved = true })
        #expect(!moved && saved)
    }

    @Test func returnInTheHighlightSavesWhenThereIsSomethingToSave() {
        var saved = false
        EndOfDayReturn.inHighlight(draft: EndOfDayDraft(day: "2026-12-02", highlight: "Clean curve"), save: { saved = true })
        #expect(saved)
        saved = false
        EndOfDayReturn.inHighlight(draft: EndOfDayDraft(day: "2026-12-02"), save: { saved = true })
        #expect(!saved)
    }
}
