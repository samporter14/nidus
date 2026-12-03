import Foundation
import Testing
@testable import Nidus

@Suite struct CalendarBandTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Detroit")!
        return calendar
    }
    private func at(_ hour: Double) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: 4))!.addingTimeInterval(hour * 3600)
    }
    private var day: DateInterval { calendar.dateInterval(of: .day, for: at(12))! }
    private func event(_ title: String, _ start: Double, _ end: Double, allDay: Bool = false, declined: Bool = false,
                       cancelled: Bool = false, free: Bool = false, calendarName: String = "Work") -> CalendarEvent {
        CalendarEvent(title: title, start: at(start), end: at(end), isAllDay: allDay, isDeclined: declined,
                      isCancelled: cancelled, isFree: free, calendarName: calendarName)
    }

    @Test func allDayDeclinedAndCancelledEventsAreLeftOut() {
        let items = CalendarBand.items([event("Holiday", 0, 24, allDay: true), event("Skipped", 9, 10, declined: true),
                                        event("Gone", 10, 11, cancelled: true), event("Lab meeting", 11, 12)], in: day)
        #expect(items.map(\.title) == ["Lab meeting"])
    }

    @Test func aFreeEventStaysAndIsFlagged() {
        let items = CalendarBand.items([event("Office hours", 9, 10, free: true), event("Seminar", 13, 14)], in: day)
        #expect(items.map(\.isFree) == [true, false])
        #expect(items.count == 2)
    }

    @Test func eventsAreCutToTheDay() {
        let items = CalendarBand.items([event("Overnight", -2, 1), event("Late", 23, 26), event("Elsewhere", 30, 31)], in: day)
        #expect(items.map(\.title) == ["Overnight", "Late"])
        #expect(items[0].start == day.start)
        #expect(items[0].end == at(1))
        #expect(items[1].end == day.end)
    }

    @Test func eventsThatDoNotOverlapShareTheFirstRow() {
        let items = CalendarBand.items([event("A", 9, 10), event("B", 10, 11), event("C", 13, 14)], in: day)
        #expect(items.map(\.row) == [0, 0, 0])
    }

    @Test func anOverlapTakesTheSecondRow() {
        let items = CalendarBand.items([event("A", 9, 12), event("B", 10, 11), event("C", 11, 12.5)], in: day)
        #expect(items.map(\.title) == ["A", "B", "C"])
        // C starts when B ends, so the second row is free again.
        #expect(items.map(\.row) == [0, 1, 1])
    }

    @Test func aThirdOverlapMergesIntoTheSecondRow() {
        let items = CalendarBand.items([event("A", 9, 12), event("B", 10, 11), event("C", 10.5, 13)], in: day)
        #expect(items.count == 2)
        #expect(items[1].row == 1)
        #expect(items[1].mergedCount == 2)
        #expect(items[1].end == at(13))
        #expect(items[0].mergedCount == 1)
    }

    @Test func aMergedBlockIsFreeOnlyWhenEveryEventInItIs() {
        let free = CalendarBand.items([event("A", 9, 12), event("B", 10, 11, free: true), event("C", 10.5, 13, free: true)], in: day)
        #expect(free[1].isFree)
        let mixed = CalendarBand.items([event("A", 9, 12), event("B", 10, 11, free: true), event("C", 10.5, 13)], in: day)
        #expect(!mixed[1].isFree)
    }

    @Test func hoverTextHasTitleTimeAndCalendar() {
        let item = CalendarBand.items([event("Lab meeting", 10, 11, calendarName: "Tai lab")], in: day)[0]
        let text = CalendarBand.hoverText(item)
        #expect(text.hasPrefix("Lab meeting · "))
        #expect(text.hasSuffix(" · Tai lab"))
        #expect(text.contains(at(10).formatted(date: .omitted, time: .shortened)))
    }

    @Test func hoverTextWithoutTitlesSaysEventAndAMergedBlockCountsItsEvents() {
        let plain = CalendarBand.items([event("", 10, 11, calendarName: "")], in: day)[0]
        #expect(CalendarBand.hoverText(plain).hasPrefix("Event · "))
        let merged = CalendarBand.items([event("A", 9, 12), event("B", 10, 11), event("C", 10.5, 13)], in: day)[1]
        let text = CalendarBand.hoverText(merged)
        #expect(text.hasPrefix("2 events · "))
        #expect(!text.contains("Work"))
    }

    @Test func theBandIsAsTallAsTheRowsItUses() {
        let one = CalendarBand.items([event("A", 9, 10)], in: day)
        let two = CalendarBand.items([event("A", 9, 12), event("B", 10, 11)], in: day)
        #expect(ActivityCalendarBandStrip.height(of: []) == 0)
        #expect(ActivityCalendarBandStrip.height(of: one) == ActivityCalendarBandStrip.rowHeight)
        #expect(ActivityCalendarBandStrip.height(of: two) == 2 * ActivityCalendarBandStrip.rowHeight + ActivityCalendarBandStrip.rowGap)
    }
}
