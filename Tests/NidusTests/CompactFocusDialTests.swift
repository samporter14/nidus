import Foundation
import Testing
@testable import Nidus

@Suite("Focus Dial in the popover and widget")
struct CompactFocusDialTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Detroit")!
        return calendar
    }

    private func day(_ month: Int = 3, _ date: Int = 10) -> DateInterval {
        let start = calendar.date(from: DateComponents(year: 2026, month: month, day: date))!
        return calendar.dateInterval(of: .day, for: start)!
    }

    private func snapshot(_ data: ActivityFocusDialData) throws -> WidgetSnapshot {
        let today = WidgetToday(day: WidgetToday.key(for: data.day.start, calendar: calendar), dial: .init(data))
        let encoded = try JSONEncoder().encode(WidgetSnapshot(today: today))
        return try JSONDecoder().decode(WidgetSnapshot.self, from: encoded)
    }

    @Test func popoverAndWidgetShowWorkOutsideSessionsAndNoPrivateLabels() throws {
        let interval = day()
        func at(_ hour: Int) -> Date { interval.start.addingTimeInterval(Double(hour * 3600)) }
        let category = FocusCategory(id: "lab", name: "Lab", symbol: "circle",
                                     apps: [BlockedApp(bundleID: "private.app", name: "Private")], websites: [], role: .work)
        let away = AwayLabel(id: "bench", name: "Bench", symbol: "flask", countAs: ActivityCategorizer.workID)
        let groups = ActivityCategorizer(categories: [category], work: FocusCategory.workSeed, awayLabels: [away])
        var log = ActivityDayLog(day: "2026-03-10")
        log.add(.init(start: at(9), end: at(10), appID: "private.app", appName: "Private", title: "Draft"))
        log.label(DateInterval(start: at(11), end: at(12)), with: away)
        let live = ActivityRibbon.Focus(id: "live", sessionID: nil, start: at(13), end: at(14), name: "Research")
        let overview = TodayOverview(log: log, sessions: [], live: live, liveFocused: 3600,
                                     tracking: true, now: at(14), categorizer: groups, calendar: calendar)
        let data = TodayOverview.focusDial(log: log, sessions: [], live: live, day: interval, categorizer: groups, calendar: calendar)
        #expect(data.workSeconds == 7200)
        #expect(data.focus == [DateInterval(start: at(13), end: at(14))])
        #expect(try snapshot(data).focusDial(at: at(14), calendar: calendar) == overview.dial)
        let json = try JSONEncoder().encode(WidgetToday.Dial(data))
        let object = try #require(JSONSerialization.jsonObject(with: json) as? [String: Any])
        #expect(Set(object.keys) == ["workSeconds", "work", "focus"])
        for name in ["private.app", "Draft", "Research", "Bench"] {
            #expect(!String(decoding: json, as: UTF8.self).contains(name))
        }
    }

    @Test func overnightFocusAloneSurvivesWithoutFillingTodayOrTheWorkRing() throws {
        let interval = day()
        let session = SessionEntry(start: interval.start.addingTimeInterval(-600), end: interval.start.addingTimeInterval(1800),
                                   focused: 2400, planned: nil, outcome: .completed)
        let overview = TodayOverview(log: ActivityDayLog(day: "2026-03-10"), sessions: [session], live: nil, liveFocused: 0,
                                     tracking: false, now: session.end, categorizer: .init(categories: [], work: .workSeed),
                                     calendar: calendar)
        #expect(overview.state == .data)
        let stored = try snapshot(overview.dial)
        #expect(stored.today(at: session.end, calendar: calendar) == nil)
        let data = try #require(stored.focusDial(at: session.end, calendar: calendar))
        #expect(data.focus == [DateInterval(start: interval.start, end: session.end)])
        #expect(data.work.isEmpty && data.workSeconds == 0)
        #expect(stored.focusDial(at: interval.end, calendar: calendar) == nil)
    }

    @Test func widgetMinuteCoverageIsBoundedAndRetainsExactCenterEvenOnClockChanges() throws {
        for interval in [day(3, 8), day(11, 1)] {
            let minutes = Int(interval.duration / 60)
            let pieces = stride(from: 1, to: minutes, by: 2).map { minute in
                DateInterval(start: interval.start.addingTimeInterval(Double(minute * 60)), duration: 1)
            }
            let data = ActivityFocusDialData(day: interval, work: pieces, focus: [interval], workSeconds: Double(pieces.count))
            let stored = try snapshot(data)
            let dial = try #require(stored.focusDial(at: interval.start, calendar: calendar))
            #expect(dial.workSeconds == data.workSeconds)
            #expect(dial.work.count == pieces.count)
            #expect(dial.work.last?.end == interval.end)
            #expect(dial.focus == [interval])
            #expect(try JSONEncoder().encode(stored.today?.dial).count < 1024)
        }
    }

    @Test func missingOrBrokenRingsDoNotLoseTheOriginalSummary() throws {
        for extra in ["", #","dial":"invalid""#, #","dial":{"workSeconds":1800,"work":"","focus":""}"#] {
            let json = #"{"today":{"day":"2026-03-10","work":1800\#(extra)}}"#
            let stored = try JSONDecoder().decode(WidgetSnapshot.self, from: Data(json.utf8))
            #expect(stored.today?.work == 1800)
            #expect(stored.focusDial(at: day().start, calendar: calendar) == nil)
        }
        #expect(WidgetToday.Dial(.init(day: day(), work: [], focus: [], workSeconds: 0)) == nil)
    }
}
