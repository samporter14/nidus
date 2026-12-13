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
}
