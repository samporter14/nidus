//
//  AwayRenders.swift
//  Nidus
//
//  "Where were you?" for the render run: the card plain, with a meeting on
//  the calendar, and the Settings sections for time away and end of day.
//  Fictional values only; nothing is written to the day files.
//

#if NIDUS_RENDERS  // debug builds only: not in the app that ships (Package.swift)

import SwiftUI

extension RenderSurfaces {
    static func renderAwayCard(model: NidusModel, in directory: URL) async {
        let labels = AwayLabel.defaults
        let title = "Away 47 min · 10:12–10:59 AM"
        await shoot(HUDCardView(content: AnyView(AwayCard(title: title, during: nil,
                                                          chips: ActivityAway.chips(labels, meetingFirst: false),
                                                          highlightMeeting: false, choose: { _ in }, skip: {}))),
                    width: HUDPresenter.width, name: "card-away", in: directory, padded: true)
        await shoot(HUDCardView(content: AnyView(AwayCard(title: title, during: "Lab meeting",
                                                          chips: ActivityAway.chips(labels, meetingFirst: true),
                                                          highlightMeeting: true, choose: { _ in }, skip: {}))),
                    width: HUDPresenter.width, name: "card-away-meeting", in: directory, padded: true)
        await shoot(NidusSettingsPage { NidusSettingsCard { AwaySettingsSection(model: model, expanded: true) } },
                    width: 640, height: 620, name: "settings-time-away", in: directory)
        await shoot(NidusSettingsPage { EndOfDaySettingsSection(model: model) },
                    width: 640, height: 220, name: "settings-end-of-day", in: directory)
    }
}

#endif
