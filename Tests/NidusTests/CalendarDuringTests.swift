import Foundation
import Testing
@testable import Nidus

@Suite("Calendar band: plan against actual")
struct CalendarDuringTests {
    private let base = Date(timeIntervalSinceReferenceDate: 800_000_000)
    private func at(_ minutes: Double) -> Date { base.addingTimeInterval(minutes * 60) }
    private func stretch(_ from: Double, _ to: Double, _ app: String) -> FocusActivitySegment {
        FocusActivitySegment(start: at(from), end: at(to), appID: "id." + app, appName: app)
    }
    private var event: DateInterval { DateInterval(start: at(0), end: at(60)) }

    @Test func topAppsThenNothingRecorded() {
        let line = CalendarBand.during(event, stretches: [stretch(-10, 41, "Zoom"), stretch(41, 50, "Safari")], away: [], now: at(120))
        #expect(line == "During this: Zoom \(ActivityDuration.string(41 * 60)) \u{00B7} Safari \(ActivityDuration.string(9 * 60)) \u{00B7} nothing recorded \(ActivityDuration.string(10 * 60))")
    }

    @Test func onlyTheThreeAppsWithTheMostTime() {
        let line = CalendarBand.during(event, stretches: [stretch(0, 20, "A"), stretch(20, 35, "B"), stretch(35, 45, "C"), stretch(45, 60, "D")],
                                       away: [], now: at(120)) ?? ""
        #expect(line.contains("A ") && line.contains("B ") && line.contains("D ") && !line.contains("C "))
        #expect(!line.contains("nothing recorded"))
    }

    @Test func timeAwayIsNamedByItsLabel() {
        let line = CalendarBand.during(event, stretches: [stretch(0, 15, "Word")],
                                       away: [("Meeting", DateInterval(start: at(15), end: at(70)))], now: at(120)) ?? ""
        #expect(line == "During this: Word \(ActivityDuration.string(15 * 60)) \u{00B7} Meeting \(ActivityDuration.string(45 * 60))")
    }

    @Test func aRunningEventSaysSoFarAndCountsToNow() {
        let line = CalendarBand.during(event, stretches: [stretch(0, 20, "Zoom")], away: [], now: at(30)) ?? ""
        #expect(line == "So far: Zoom \(ActivityDuration.string(20 * 60)) \u{00B7} nothing recorded \(ActivityDuration.string(10 * 60))")
    }

    @Test func anEventNotYetBegunAddsNothing() {
        #expect(CalendarBand.during(event, stretches: [], away: [], now: at(-5)) == nil)
    }

    @Test func underAMinuteIsLeftOut() {
        let line = CalendarBand.during(event, stretches: [stretch(0, 59.5, "Zoom"), stretch(59.5, 60, "Slack")], away: [], now: at(90)) ?? ""
        #expect(!line.contains("Slack") && !line.contains("nothing recorded"))
    }
}
