//
//  EndOfDayRenders.swift
//  Nidus
//
//  What the render run draws for the end-of-day card (0.8): the card with a
//  fictional day, empty and with both lines typed, then a smaller day with
//  no target, no stretch away and no sessions. Each is drawn in both themes
//  by `shoot`. Run at the very end of the card renders, so no earlier
//  picture changes.
//

#if NIDUS_RENDERS  // debug builds only: not in the app that ships (Package.swift)

import AppKit
import SwiftUI

extension RenderSurfaces {
    private static func sampleDay(calendar: Calendar = .current) -> (full: EndOfDaySummary, small: EndOfDaySummary) {
        let morning = calendar.date(bySettingHour: 9, minute: 10, second: 0, of: Date()) ?? Date()
        let full = EndOfDaySummary(
            total: 6 * 3600 + 40 * 60, work: 5 * 3600 + 12 * 60, workTarget: 6 * 3600,
            longestWork: .init(start: morning, end: morning.addingTimeInterval(95 * 60)),
            away: [.init(name: "Bench", seconds: 70 * 60), .init(name: "Lunch", seconds: 40 * 60)],
            focusSessions: 2, focusSeconds: 90 * 60)
        let small = EndOfDaySummary(
            total: 55 * 60, work: 38 * 60, workTarget: nil,
            longestWork: .init(start: morning, end: morning.addingTimeInterval(24 * 60)),
            away: [], focusSessions: 0, focusSeconds: 0)
        return (full, small)
    }

    static func renderEndOfDay(model: NidusModel, host: NidusHost, in directory: URL) async {
        let (full, small) = sampleDay()
        let day = ActivityDayLog.key(for: Date(), calendar: .current)
        let typed = EndOfDayDraft(day: day, step: "Rerun the plate 4 normalisation, notes at " + "https://" + "example.org/plate-4",
                                  highlight: "Finally got a clean standard curve")
        let cases: [(String, EndOfDaySummary, EndOfDayDraft)] = [
            ("card-end-of-day", full, EndOfDayDraft(day: day)),
            ("card-end-of-day-typed", full, typed),
            ("card-end-of-day-short", small, EndOfDayDraft(day: day)),
        ]
        for (name, summary, draft) in cases {
            await shoot(HUDCardView(content: AnyView(EndOfDayCard(summary: summary, draft: draft))),
                        width: HUDPresenter.width, name: name, in: directory, padded: true)
        }
        await shoot(ActivityHighlightLine(text: "Finally got a clean standard curve").padding(),
                    width: 420, name: "activity-highlight-line", in: directory)
    }
}

#endif
