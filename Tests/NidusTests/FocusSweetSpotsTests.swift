import Foundation
import Testing
@testable import Nidus

@Suite("Focus sweet spots")
struct FocusSweetSpotsTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Detroit")!
        return calendar
    }

    private var now: Date {
        calendar.date(from: DateComponents(year: 2026, month: 3, day: 26, hour: 18))!
    }

    private func session(_ back: Int, hour: Int = 10, minutes: Int = 25, completed: Bool = true) -> SessionEntry {
        let day = calendar.date(byAdding: .day, value: -back, to: now)!
        let start = calendar.date(bySettingHour: hour, minute: 0, second: 0, of: day)!
        let planned = TimeInterval(minutes * 60)
        let focused = completed ? planned : 5 * 60
        return SessionEntry(start: start, end: start.addingTimeInterval(focused), focused: focused,
                            planned: planned, outcome: completed ? .completed : .endedEarly)
    }

    private func report(_ sessions: [SessionEntry], project: UUID? = nil) -> FocusSweetSpots {
        FocusSweetSpots(sessions: sessions, now: now, calendar: calendar, projectID: project)
    }

    @Test func onlyObservedTimedOutcomesCount() {
        var openEnded = session(2, completed: false), expired = session(3), invalid = session(4)
        openEnded.planned = nil
        expired.outcome = .expiredWhileAway
        invalid.planned = .infinity
        let empty = report([openEnded, expired, invalid, session(0, hour: 19)])
        #expect(empty == report([]))
        #expect(empty.total.rate == 0)

        var finishedGoal = session(2, completed: false), unfinishedGoal = session(3)
        finishedGoal.finished = true
        finishedGoal.blocks = ["app": 3, "site": 1]
        finishedGoal.quits = ["app": 1]
        unfinishedGoal.finished = false
        unfinishedGoal.blocks = ["site": 0]
        let total = report([openEnded, expired, finishedGoal, unfinishedGoal]).total
        #expect(total.sessions == 2)
        #expect(total.completed == 1)
        #expect(total.withBlocks == 1)
    }

    @Test func usesStartDateAcrossMidnightAndCalendarDaysAcrossDaylightSaving() {
        // The spring change lies inside the window. Exactly midnight at
        // the start of day 56 counts, one hour earlier does not.
        let first = session(55, hour: 0)
        let previous = session(56, hour: 23, minutes: 90)
        let late = (1...5).map { session($0, hour: 23, minutes: 90) }
        let result = report([first, previous] + late)
        #expect(result.total.sessions == 6)
        #expect(result.total.days == 6)
        #expect(result[.startHour].groups.map(\.id) == [21])
        #expect(result[.startHour].groups.first?.sample.sessions == 5)
    }

    @Test func needsTwoGroupsWithEnoughTimersAndDatesEach() {
        let oneMorning = (0..<6).map { index in
            var entry = session(1, hour: 9)
            let offset = TimeInterval(1800 * index)
            entry.start.addTimeInterval(offset)
            entry.end.addTimeInterval(offset)
            return entry
        }
        let thin = (1...4).map { session($0, hour: 13) }
        let regular = (1...5).map { session($0, hour: 17, completed: false) }
        let result = report(oneMorning + thin + regular)
        #expect(result.total.sessions == 15)
        #expect(result[.startHour].groups.map(\.id) == [15])
        #expect(result[.startHour].leader == nil)
        #expect(result[.plannedMinutes].groups.first?.sample.sessions == 15)
    }

    @Test func comparesPlannedTimeEvenWhenLongSessionsEndEarly() {
        let morning = (1...10).map { session($0, hour: 9, minutes: 25, completed: $0 <= 9) }
        let afternoon = (1...10).map { session($0, hour: 12, minutes: 60, completed: $0 <= 8) }
        let result = report(morning + afternoon)
        #expect(result[.startHour].leader?.id == 9)
        #expect(result[.plannedMinutes].leader?.id == 25)
        #expect(result[.plannedMinutes].groups.map(\.id) == [25, 60])
        #expect(result[.plannedMinutes].groups.last?.sample.sessions == 10)
        #expect(result[.plannedMinutes].groups.last?.sample.completed == 8)
        #expect(result[.weekday].groups.isEmpty)
    }

    @Test func tiesAndCloseRatesHaveNoHighlightAndStableOrder() {
        let am = (1...20).map { session($0, hour: 9, completed: $0 <= 18) }
        let pm = (1...20).map { session($0, hour: 13, completed: $0 <= 17) }
        #expect(report(am + pm)[.startHour].leader == nil)
        let tied = report(Array(pm.dropLast()) + Array(am.dropFirst()))
        #expect(tied[.startHour].leader == nil)
        #expect(tied[.startHour].groups.map(\.id) == [9, 12])
    }

    @Test func filtersProjectsBeforeCountingLocalWeekdays() {
        let project = UUID()
        let thursdays = (1...5).map { week in
            var entry = session(week * 7)
            entry.projectID = project
            return entry
        }
        let wednesdays = (1...5).map { session($0 * 7 + 1, completed: false) }
        let all = thursdays + wednesdays
        #expect(report(all)[.weekday].leader?.id == 5)
        let selected = report(all, project: project)
        #expect(selected.total.sessions == 5)
        #expect(selected[.weekday].leader == nil)
        #expect(report(all, project: UUID()).total.sessions == 0)
    }
}
