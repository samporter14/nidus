import Foundation
import Testing
@testable import Nidus

@MainActor
@Suite struct ActivityRibbonZoomTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "America/Detroit")!
        return calendar
    }

    private func at(_ hour: Double) -> Date {
        calendar.date(from: DateComponents(year: 2026, month: 11, day: 4))!.addingTimeInterval(hour * 3600)
    }

    private func span(_ a: Double, _ b: Double) -> DateInterval { DateInterval(start: at(a), end: at(b)) }

    private func stretch(_ from: Double, _ to: Double, _ title: String, site: String = "example.com") -> FocusActivitySegment {
        FocusActivitySegment(start: at(from), end: at(to), appID: "safari", appName: "Safari", site: site, title: title)
    }

    @Test func scalesAroundPointerAndClampsBothEnds() {
        let day = span(8, 18)
        let fit = ActivityRibbonViewport(span: day)
        let quarter = fit.scaled(by: 2, at: 0.25)
        #expect(quarter == span(9.25, 14.25))
        let zoom = ActivityRibbonViewport(span: day, zoom: quarter)
        #expect(zoom.panned(by: -8) == span(8, 13))
        #expect(zoom.panned(by: 8) == span(13, 18))
        #expect(zoom.scaled(by: 0.25) == day)
        #expect(zoom.scaled(by: 1000).duration == 300)
        #expect(fit.scaled(by: 10, at: 0).start == day.start)
        #expect(fit.scaled(by: 10, at: 1).end == day.end)
    }

    @Test func refreshKeepsTheSelectedDatesWhileFitIncludesLateEvents() {
        let late = CalendarBandItem(id: "event", start: at(20), end: at(21), row: 0, title: "", calendarName: "", isFree: false)
        let original = ActivityRibbonViewport(span: span(8, 18))
        let selected = original.scaled(by: 2)
        let refreshed = ActivityRibbonViewport(span: span(8, 19), events: [late], zoom: selected)
        #expect(refreshed.bounds == span(8, 21))
        #expect(refreshed.visible == selected)
        #expect(!refreshed.containsTime(from: late.start, to: late.end))
        #expect(refreshed.containsTime(from: at(8), to: at(20)))
        #expect(!refreshed.containsTime(from: at(8), to: selected.start))
        #expect(!refreshed.containsTime(from: selected.end, to: at(20)))
    }

    @Test func zoomRevealsPagesAndDocumentsInBothColorModes() {
        let pages = [stretch(9, 9.25, "One"), stretch(9.25, 9.5, "Two"),
                     stretch(9.5, 10, "Draft - Google Docs", site: "Google Docs")]
        let categorizer = ActivityCategorizer(categories: [], work: FocusCategory.workSeed)
        for mode in [ActivityRibbon.Coloring.app, .category(categorizer)] {
            let day = ActivityRibbon(stretches: pages, sessions: [], day: span(0, 24), now: at(17), colorBy: mode, calendar: calendar)
            let detail = day.showing(ActivityRibbonViewport(span: day.span, zoom: span(9, 10)))
            #expect(day.blocks.count == 1)
            #expect(detail.blocks.map { $0.pageTitle ?? $0.name } == ["One", "Two", "Draft"])
            #expect(detail.blocks.map(\.series) == [0, 0, 0])
            #expect(detail.series.map(\.seconds) == day.series.map(\.seconds))
            #expect(detail.date(at: 0.25) == at(9.25))
            #expect(detail.block(at: 0.4, reach: 0)?.pageTitle == "Two")
        }
    }

    @Test func aLightZoomKeepsTheDaysBlocksUntilThreeHoursAreOnScreen() {
        let pages = [stretch(9, 9.25, "One"), stretch(9.25, 9.5, "Two")]
        let day = ActivityRibbon(stretches: pages, sessions: [], day: span(0, 24), now: at(17), calendar: calendar)
        let fit = ActivityRibbonViewport(span: day.span)
        let light = ActivityRibbonViewport(span: day.span, zoom: fit.scaled(by: 2, at: 0))
        #expect(light.isZoomed && !light.showsPages)
        #expect(day.showing(light).blocks == day.blocks)
        #expect(ActivityRibbonViewport(span: day.span, zoom: span(8, 11)).showsPages)
        #expect(!ActivityRibbonViewport(span: day.span, zoom: span(8, 11.1)).showsPages)
        // A short day that fits is not zoomed, so it keeps its blocks too.
        #expect(!ActivityRibbonViewport(span: span(9, 11)).showsPages)
    }

    @Test func endLabelsSitFlushAndNoLabelMovesOffItsTime() {
        func places(_ xs: [CGFloat], _ width: CGFloat = 600) -> [ActivityTickPlacement] {
            ActivityRibbonViewport.labelPlacements(xs, width: width, halfLabel: 30)
        }
        #expect(places([0, 200, 400, 600]) == [.leading, .center, .center, .trailing])
        #expect(places([12, 212, 412, 590]) == [.hidden, .center, .center, .hidden])
        // Too close to a flush label to be read apart from it.
        #expect(places([0, 80, 160, 520, 600]) == [.leading, .hidden, .center, .hidden, .trailing])
        #expect(places([40, 120]) == [.center, .center])
        #expect(places([]).isEmpty)
    }

    @Test func theOverviewPlacesTheVisiblePartWithinTheWholeDay() {
        let zoom = ActivityRibbonViewport(span: span(8, 18), zoom: span(10.5, 13))
        #expect(zoom.fraction(of: zoom.visible.start) == 0.25)
        #expect(zoom.fraction(of: zoom.visible.end) == 0.5)
        #expect(zoom.fraction(of: at(6)) == 0)
        #expect(zoom.fraction(of: at(20)) == 1)
    }

    @Test func overlappingSessionsKeepTheirDataButNeverPrintOverAnotherName() {
        let items = [stretch(9, 10, "First"), stretch(9.5, 10.5, "Overlap"), stretch(11, 12, "Last")]
        let day = ActivityRibbon(stretches: items, sessions: [], day: span(0, 24), now: at(17), calendar: calendar)
        let view = day.showing(ActivityRibbonViewport(span: day.span, zoom: span(9, 12)))
        let labels = view.labelledBlocks(in: CGSize(width: 600, height: 30), minimumWidth: 58)
        #expect(labels.compactMap(\.pageTitle) == ["First", "Last"])
        #expect(view.blocks.count == 3)
        #expect(view.block(at: 0.42, reach: 0)?.pageTitle == "Overlap")
    }

    @Test func offscreenItemsLeaveNoEdgeHitsAndEditsKeepTheWholeAwayEntry() {
        let away = AwayEntry(start: at(10), end: at(12), labelID: "bench", labelName: "Bench")
        let live = ActivityRibbon.Focus(id: "live", sessionID: nil, start: at(9), end: at(10), name: "Draft")
        let day = ActivityRibbon(stretches: [stretch(9, 10, "Draft"), stretch(12, 13, "Results")], sessions: [],
                                 live: live, day: span(0, 24), now: at(17), calendar: calendar, away: [away])
        let window = day.showing(ActivityRibbonViewport(span: day.span, zoom: span(10, 12)))
        #expect(window.blocks.isEmpty && window.focus.isEmpty)
        #expect(window.block(at: 0, reach: 0.01) == nil)
        #expect(window.block(at: 1, reach: 0.01) == nil)
        let partial = day.showing(ActivityRibbonViewport(span: day.span, zoom: span(11, 11.25)))
        #expect(partial.away(at: 0.5, reach: 0)?.interval == away.interval)
        #expect(partial.away(at: 0.5, reach: 0)?.id == away.id)
        let after = day.showing(ActivityRibbonViewport(span: day.span, zoom: span(12, 13)))
        #expect(after.away(at: 0, reach: 0.01) == nil)
    }

    @Test func aPartlyVisibleEventStillSummarizesItsWholeInterval() {
        let entry = AwayEntry(start: at(10), end: at(11), labelID: "bench", labelName: "Bench")
        let pages = [stretch(9, 10, "Draft")]
        let day = ActivityRibbon(stretches: pages, sessions: [], day: span(0, 24), now: at(17), calendar: calendar, away: [entry])
        let event = CalendarBandItem(id: "event", start: at(9), end: at(11), row: 0, title: "", calendarName: "", isFree: false)
        let view = ActivityDayRibbon(ribbon: day, openSession: { _ in }, calendarBand: .events([event]),
                                     stretches: pages, now: at(17), colorByCategory: .constant(false), zoom: span(9, 9.25))
        let summary = ActivityDayRibbon.callout(of: event, ribbon: view.ribbon, stretches: view.stretches, now: view.now)
        #expect(summary.footnote?.contains("Bench") == true)
        #expect(summary.footnote?.contains("Safari") == true)
    }

    @Test func minuteTicksAreAlignedWithTheClockAndFitTheAvailableWidth() {
        let zoom = ActivityRibbonViewport(span: span(8, 18), zoom: span(9.05, 9.55))
        #expect(zoom.ticks(width: 495, calendar: calendar).map { calendar.component(.minute, from: $0) }
                == [5, 10, 15, 20, 25, 30])
        #expect(zoom.ticks(width: 250, calendar: calendar).map { calendar.component(.minute, from: $0) }
                == [10, 20, 30])
    }
}
