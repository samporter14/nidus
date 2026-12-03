//
//  CalendarBand.swift
//  Nidus
//
//  The calendar's events for one day as a thin band over the Activity
//  ribbon: which events show, and in which of two rows. Pure; the events
//  come in as values, so renders and tests never touch EventKit.
//

import Foundation

struct CalendarBandItem: Equatable, Sendable, Identifiable {
    var id: String
    var start: Date
    var end: Date
    /// 0 or 1.
    var row: Int
    /// Empty when titles are off.
    var title: String
    var calendarName: String
    /// Marked Free: drawn lighter.
    var isFree: Bool
    /// More than one event, merged because both rows were taken.
    var mergedCount = 1
}

enum CalendarBand {
    static let rows = 2

    /// Timed events that weren't declined or cancelled, inside `day`, cut to
    /// it, in two rows: each event takes the first row free at its start; one
    /// that finds both taken is merged into the second row's block.
    static func items(_ events: [CalendarEvent], in day: DateInterval) -> [CalendarBandItem] {
        let shown = events.filter { !$0.isAllDay && !$0.isDeclined && !$0.isCancelled && $0.end > $0.start
            && $0.end > day.start && $0.start < day.end }
            .sorted { ($0.start, $0.end, $0.title) < ($1.start, $1.end, $1.title) }
        var items: [CalendarBandItem] = []
        var rowEnds = [Date](repeating: .distantPast, count: rows)
        var lastInRow = [Int?](repeating: nil, count: rows)
        for (index, event) in shown.enumerated() {
            let start = max(event.start, day.start), end = min(event.end, day.end)
            if let row = rowEnds.firstIndex(where: { $0 <= start }) {
                items.append(CalendarBandItem(id: "cal-\(index)", start: start, end: end, row: row, title: event.title,
                                              calendarName: event.calendarName, isFree: event.isFree))
                rowEnds[row] = end
                lastInRow[row] = items.count - 1
            } else if let merge = lastInRow[rows - 1] {
                items[merge].end = max(items[merge].end, end)
                items[merge].mergedCount += 1
                items[merge].isFree = items[merge].isFree && event.isFree
                rowEnds[rows - 1] = items[merge].end
            }
        }
        return items
    }

    /// "Lab meeting · 10:00–11:00 AM · Work", for a hover. A merged block
    /// says how many events it holds.
    static func hoverText(_ item: CalendarBandItem) -> String {
        let time = item.start.formatted(date: .omitted, time: .shortened) + "–" + item.end.formatted(date: .omitted, time: .shortened)
        let name = item.mergedCount > 1 ? "\(item.mergedCount) events" : (item.title.isEmpty ? "Event" : item.title)
        return ([name, time] + (item.calendarName.isEmpty || item.mergedCount > 1 ? [] : [item.calendarName])).joined(separator: " · ")
    }
}
