import Foundation
import Testing
@testable import Nidus

struct ActivityInsightsFootprintTests {
    @Test func wholeVisitDoesNotDuplicateTheRecordAndUndoRejoinsCuts() throws {
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        var log = ActivityDayLog(day: "2026-05-09")
        let visit = FocusActivitySegment(start: start, end: start + 1800, appID: "editor",
                                         appName: "Editor", title: "A sample document")
        log.add(visit)
        let base = try ActivityDayStore.encode(log)
        #expect(!String(decoding: base, as: UTF8.self).contains("visitChoice"))
        let undoChanges = log.editVisits([.init(visit, to: .personal)])
        let undo = try #require(undoChanges)
        let increase = try ActivityDayStore.encode(log).count - base.count
        #expect(increase > 0 && increase <= 32)
        #expect(log.editVisits(undo, undoing: true) != nil)
        let time = DateInterval(start: start + 60, duration: 720)
        var splitSize = 0
        for _ in 0..<30 {
            let reverseChanges = log.editVisits([.init(visit, to: .personal, within: time)])
            let reverse = try #require(reverseChanges)
            splitSize = try ActivityDayStore.encode(log).count - base.count
            #expect(log.editVisits(reverse, undoing: true) != nil)
            #expect(log.stretches == [visit])
        }
        #expect(try ActivityDayStore.encode(log).count == base.count)
        print("Visit storage · whole +\(increase) bytes · sample partial +\(splitSize) bytes · 30 edits and undos +0")
    }

    @Test func fullDayAndWidgetStayBounded() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let start = calendar.startOfDay(for: Date(timeIntervalSinceReferenceDate: 800_000_000))
        let day = DateInterval(start: start, duration: 86400)
        var work = FocusCategory.workSeed
        work.websites = ["example.org"]
        let rules = ActivityCategorizer(categories: [], work: work)
        var log = ActivityDayLog(day: ActivityDayLog.key(for: start, calendar: calendar))
        for i in 0..<ActivityDayLog.stretchLimit {
            let t = start + Double(i * 10)
            log.add(.init(start: t, end: t + 7, appID: "browser", appName: "Browser",
                          site: i.isMultiple(of: 2) ? "example.org" : "example.net", title: "Sample \(i % 64)"))
        }
        let scope = ActivityScope(logs: [log], sessions: [], awayFrom: rules, calendar: calendar)
        // Time just the projection over an already loaded day. Avoid machine-dependent
        // timing assertions. The output size and retained metadata are hard limits.
        var durations: [Double] = []
        var bytes = 0
        for _ in 0..<7 {
            let startTime = ContinuousClock.now
            let compact = ActivityFocusDial(scope: scope, sessions: [], day: day, using: rules, includeDetails: false)
            let encoded = try JSONEncoder().encode(WidgetToday.Dial(compact.data))
            let elapsed = startTime.duration(to: .now).components
            durations.append(Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15)
            bytes = encoded.count
            #expect(compact.work.isEmpty && compact.focus.isEmpty)
            #expect(compact.data.workSeconds == Double(ActivityDayLog.stretchLimit / 2 * 7))
            #expect(encoded.count < 1024)
        }
        let full = ActivityFocusDial(scope: scope, sessions: [], day: day, using: rules)
        #expect(full.work.count == ActivityDayLog.stretchLimit / 2)
        #expect(full.data.work.count == full.work.count)
        // The next observation must not turn an excluded visit back into
        // automatic Work when the day is full.
        let first = log.stretches[0], second = log.stretches[1]
        let undo = log.editVisits([ActivityVisitChange(first, to: .excluded)])
        let reverse = try #require(undo)
        log.add(.init(start: start + 83000, end: start + 83002, appID: "other", appName: "Other"))
        #expect(log.stretches.count == ActivityDayLog.stretchLimit)
        #expect(log.stretches.first?.visitChoice == .excluded)
        #expect(log.evicted == [DateInterval(start: second.start, end: second.end)])
        let remaining = ActivityScope(logs: [log], sessions: [], calendar: calendar)
        let workSeconds = remaining.categoryTotals(using: rules).first { $0.id == ActivityCategorizer.workID }?.seconds
        #expect(workSeconds == full.data.workSeconds - first.seconds)
        #expect(log.editVisits(reverse, undoing: true) != nil)
        log.add(.init(start: start + 83005, end: start + 83007, appID: "other", appName: "Other"))
        #expect(log.evicted?.first == DateInterval(start: first.start, end: first.end))
        #expect(log.evicted?.last == DateInterval(start: second.start, end: second.end))
        print("Dial projection and JSON · \(log.stretches.count) visits · median \(durations.sorted()[3]) ms · \(bytes) bytes")
    }
}
