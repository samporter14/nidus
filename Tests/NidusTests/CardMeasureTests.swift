//
//  CardMeasureTests.swift
//  NidusTests
//
//  A card is as tall as its content at the card's width (0.8.1). The probe
//  took NSHostingView's fitting size unpinned, which asks the content with
//  no width: a line that wraps at 420 was measured as one line and the card
//  came out short, so cards with wrapping text pinned their own width. (The
//  renders were also tall: their window grew to the content's height at no
//  width, one chip per row. RenderSurfaces.shoot pins its width now too.)
//

import AppKit
import SwiftUI
import Testing
@testable import Nidus

@MainActor
@Suite("Cards are measured at their width")
struct CardMeasureTests {
    /// The same content laid out at the card's inner width, with the card's
    /// padding: what the card should measure.
    private func heightAtCardWidth(_ content: AnyView) -> CGFloat {
        let inner = HUDPresenter.width - (HUDPresenter.inset + 4) * 2
        let probe = NSHostingView(rootView: content.frame(width: inner).fixedSize(horizontal: false, vertical: true))
        return ceil(probe.fittingSize.height) + HUDPresenter.inset * 2
    }

    private func check(_ name: String, _ content: some View) {
        let request = HUDRequest(id: name, duration: 10, accessibilityLabel: name) { content }
        let measured = HUDPresenter.size(of: request)
        let expected = heightAtCardWidth(request.content)
        #expect(measured.width == HUDPresenter.width)
        #expect(abs(measured.height - expected) <= 4, "\(name): measured \(measured.height), at 420 pt \(expected)")
    }

    @Test func textThatWrapsAtTheCardsWidth() {
        let long = String(repeating: "A sentence that wraps across the card. ", count: 6)
        check("wrapping", VStack(alignment: .leading, spacing: 4) {
            Text("Saved to your workspace").font(.headline)
            Text(long).font(.callout)
        })
    }

    @Test func theAwayCard() {
        check("away", AwayCard(title: "Away 47 min · 10:12–10:59 AM", during: nil,
                               chips: ActivityAway.chips(AwayLabel.defaults, meetingFirst: false),
                               highlightMeeting: false, choose: { _ in }, skip: {}))
    }

    @Test func theEndOfDayCard() {
        let morning = Date(timeIntervalSince1970: 1_800_000_000)
        let summary = EndOfDaySummary(
            total: 6 * 3600 + 40 * 60, work: 5 * 3600 + 12 * 60, workTarget: 6 * 3600,
            longestWork: .init(start: morning, end: morning.addingTimeInterval(95 * 60)),
            away: [.init(name: "Bench", seconds: 70 * 60), .init(name: "Lunch", seconds: 40 * 60)],
            focusSessions: 2, focusSeconds: 90 * 60)
        check("end-of-day", EndOfDayCard(summary: summary, draft: EndOfDayDraft(day: "2027-01-15")))
    }

    @Test func theFinishCardWithItsNextStep() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("nidus-measure-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let step = NextStepSession(seed: .init(goal: "Write the report"), historyIsOff: false,
                                   store: ResumeNoteStore(url: folder.appendingPathComponent(ResumeNoteStore.fileName)))
        check("finish", FocusWrapUpCard(title: "Session complete", detail: "25 min focused",
                                        mediumDetail: "25 min focused", shortDetail: "25 min", completed: true,
                                        nextStep: step, openActivity: {}, again: {}))
    }
}
