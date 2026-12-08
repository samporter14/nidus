import Testing
@testable import Nidus

@Suite("Day ribbon: one series a pixel column")
struct RibbonColumnsTests {
    typealias Run = ActivityRibbonColumns.Run

    @Test func longBlocksFillTheirColumns() {
        let runs = ActivityRibbonColumns.runs([(0, 10, 0), (10, 20, 1)], width: 30)
        #expect(runs == [Run(x: 0, width: 10, series: 0), Run(x: 10, width: 10, series: 1)])
    }

    @Test func aGlanceDoesNotWinAColumnItBarelyTouches() {
        // A tenth of a point of chat inside a column that is nine tenths Word.
        let runs = ActivityRibbonColumns.runs([(0, 4.9, 0), (4.9, 5.0, 2), (5.0, 10, 0)], width: 10)
        #expect(runs == [Run(x: 0, width: 10, series: 0)], "the last painted no longer wins the pixel")
    }

    @Test func theSeriesWithMostTimeInAColumnWins() {
        let runs = ActivityRibbonColumns.runs([(3.0, 3.3, 1), (3.3, 3.4, 2), (3.4, 3.45, 1), (3.45, 3.95, 2)], width: 5)
        #expect(runs == [Run(x: 3, width: 1, series: 2)])
    }

    @Test func aLoneMomentStillShows() {
        let runs = ActivityRibbonColumns.runs([(12.2, 12.25, 3)], width: 40)
        #expect(runs == [Run(x: 12, width: 1, series: 3)])
    }

    @Test func aThousandSliversBecomeAFewRuns() {
        // Word for 9 parts in 10 of every point, chat for 1: 300 columns of Word.
        var spans: [(from: Double, to: Double, series: Int)] = []
        for i in 0..<1000 {
            let x = Double(i) * 0.3
            spans.append((x, x + 0.27, 0))
            spans.append((x + 0.27, x + 0.3, 1))
        }
        #expect(ActivityRibbonColumns.runs(spans, width: 300) == [Run(x: 0, width: 300, series: 0)])
    }

    @Test func emptyColumnsStayEmpty() {
        let runs = ActivityRibbonColumns.runs([(0, 2, 0), (8, 10, 0)], width: 10)
        #expect(runs == [Run(x: 0, width: 2, series: 0), Run(x: 8, width: 2, series: 0)])
    }
}
