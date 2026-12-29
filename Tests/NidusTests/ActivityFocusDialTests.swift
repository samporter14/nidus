import Foundation
import Testing
@testable import Nidus

struct ActivityFocusDialTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Detroit")!
        return calendar
    }

    private var day: DateInterval {
        calendar.dateInterval(of: .day, for: calendar.date(from: DateComponents(year: 2026, month: 11, day: 4))!)!
    }

    private var categorizer: ActivityCategorizer {
        var work = FocusCategory.workSeed
        work.apps = [BlockedApp(bundleID: "writing", name: "Writing")]
        var reading = FocusCategory(id: "papers", name: "Papers", symbol: "book", apps: [], websites: ["nature.com"])
        reading.role = .work
        return ActivityCategorizer(categories: [reading], work: work, awayLabels: AwayLabel.defaults)
    }

    private func at(_ hour: Double) -> Date { day.start.addingTimeInterval(hour * 3600) }

    private func visit(_ start: Double, _ end: Double, app: String = "writing", site: String? = nil) -> FocusActivitySegment {
        FocusActivitySegment(start: at(start), end: at(end), appID: app, appName: app, site: site)
    }

    private func session(_ start: Double, _ end: Double) -> SessionEntry {
        SessionEntry(start: at(start), end: at(end), focused: (end - start) * 3600, planned: nil, outcome: .completed)
    }

    private func dial(_ log: ActivityDayLog, sessions: [SessionEntry] = [], narrowed: Bool = false,
                      live: ActivityRibbon.Focus? = nil) -> ActivityFocusDial {
        let scope = ActivityScope(logs: [log], sessions: sessions, narrowed: narrowed, awayFrom: categorizer, calendar: calendar)
        return ActivityFocusDial(scope: scope, sessions: sessions, live: live, day: day, using: categorizer)
    }

    @Test func workIsAUnionAcrossVisitsAndLabelsIndependentOfSessions() {
        var log = ActivityDayLog(day: "2026-11-04")
        log.add(visit(8, 10))
        log.add(visit(9, 11, app: "browser", site: "nature.com"))
        log.add(visit(15, 16, app: "game"))
        log.away = [
            AwayEntry(start: at(10.5), end: at(12), labelID: "bench", labelName: "Bench"),
            AwayEntry(start: at(12), end: at(13), labelID: "lunch", labelName: "Lunch"),
            AwayEntry(start: at(13), end: at(14), labelID: "meeting", labelName: "Meeting")
        ]
        let finished = session(15, 16)
        let dial = dial(log, sessions: [finished])
        #expect(dial.data.workSeconds == 5 * 3600)
        #expect(dial.data.work == [DateInterval(start: at(8), end: at(12)), DateInterval(start: at(13), end: at(14))])
        #expect(dial.piece(at: at(11), ring: .work)?.name == "Bench")
        #expect(dial.piece(at: at(13), ring: .work)?.name == "Meeting")
        #expect(dial.piece(at: at(12), ring: .work) == nil)
        #expect(dial.piece(at: at(15.5), ring: .focus)?.sessionID == finished.id)
        #expect(dial.piece(at: at(15.5), ring: .work) == nil)
    }

    @Test func narrowScopeAndOverlappingSessionsPreserveOnlyTheirUnion() {
        var log = ActivityDayLog(day: "2026-11-04")
        log.add(visit(7, 18))
        let result = dial(log, sessions: [session(9, 11), session(10, 12)], narrowed: true)
        #expect(result.data.workSeconds == 3 * 3600)
        #expect(result.data.work == result.data.focus)
        #expect(result.focus.count == 2)
    }

    @Test func crossingMidnightClipsBothRingsAndLiveHasNoRecap() {
        var crossing = session(-1, 1)
        crossing.activitySegments = [visit(-1, 1)]
        let sessions = ActivityFocusDial.overlapping([session(-1, 0), crossing, session(24, 25)], day: day)
        #expect(sessions == [crossing])
        let live = ActivityRibbon.Focus(id: "live", sessionID: nil, start: at(23), end: at(25), name: "Review")
        let result = dial(ActivityDayLog(day: "2026-11-04"), sessions: sessions, live: live)
        #expect(result.data.workSeconds == 3600)
        #expect(result.data.work.first?.start == day.start)
        #expect(result.data.focus.last?.end == day.end)
        #expect(result.focus.last?.sessionID == nil)
        #expect(result.piece(at: at(0.5), ring: .focus)?.sessionID == crossing.id)
    }

    @Test func aggregateOnlyTimeContributesToTheCenterWithoutInventingAnArc() {
        var old = session(9, 10)
        old.foreground = ["writing": 920]
        let result = dial(ActivityDayLog(day: "2026-11-04"), sessions: [old])
        #expect(result.data.work.isEmpty)
        #expect(result.data.workSeconds == 920)
        #expect(result.unplacedWork == 920)
        #expect(result.data.focus.first?.duration == 3600)
    }

    @Test func retainedPortionOfTruncatedLogIsCountedOnce() {
        var log = ActivityDayLog(day: "2026-11-04")
        log.add(visit(9, 10))
        log.add(visit(11, 12))
        log.stretches.removeFirst()
        log.truncated = true
        let result = dial(log)
        #expect(result.data.work == [DateInterval(start: at(11), end: at(12))])
        #expect(result.unplacedWork == 3600)
        #expect(result.data.workSeconds == 7200)
    }

    @Test func correctionsChangeOnlyTheirOwnVisitEvenOnATruncatedDay() {
        var log = ActivityDayLog(day: "2026-11-04")
        log.add(visit(8, 9))
        log.add(visit(9, 10, app: "other"))
        log.add(visit(10, 11))
        log.add(visit(12, 13))
        log.stretches[0].visitChoice = .personal
        log.stretches[1].visitChoice = .work
        log.stretches[2].visitChoice = .excluded
        log.truncated = true
        let result = dial(log)
        #expect(result.data.work == [DateInterval(start: at(9), end: at(10)), DateInterval(start: at(12), end: at(13))])
        #expect(result.data.workSeconds == 7200)
        #expect(result.unplacedWork == 0)
    }

    @Test func geometryStartsAtMidnightAndDistinguishesRingsFromCenter() {
        let geometry = ActivityDialGeometry(CGSize(width: 250, height: 250))
        #expect(geometry.hit(geometry.center) == nil)
        let top = geometry.hit(CGPoint(x: 125, y: 125 - geometry.radius(.work)))
        #expect(top?.ring == .work)
        #expect(top?.fraction == 0)
        let right = geometry.hit(CGPoint(x: 125 + geometry.radius(.focus), y: 125))
        #expect(right?.ring == .focus)
        #expect(right?.fraction == 0.25)
    }

    @Test func localClockMarksFollowBothDaylightSavingTransitions() {
        for (month, date, length) in [(3, 8, 23), (11, 1, 25)] {
            let start = calendar.date(from: DateComponents(year: 2026, month: month, day: date))!
            let interval = calendar.dateInterval(of: .day, for: start)!
            let data = ActivityFocusDialData(day: interval, work: [], focus: [], workSeconds: 0)
            let ticks = data.hours(calendar: calendar)
            #expect(ticks.count == length)
            #expect(ticks.filter { $0.hour == 1 }.count == (length == 25 ? 2 : 1))
            #expect(ticks.filter { $0.hour == 2 }.count == (length == 23 ? 0 : 1))
            #expect(data.fraction(interval.end) == 1)
            #expect(data.fraction(ticks[2].date) == 2 / Double(length))
        }
    }
}
