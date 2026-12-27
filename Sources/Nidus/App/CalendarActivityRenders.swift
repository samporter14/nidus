//
//  CalendarActivityRenders.swift
//  Nidus
//
//  What the render run draws for 0.8's day view: the calendar band over the
//  ribbon (with a Free event, an overlap and a merged third), labelled time
//  away in hatching, the "Away from the Mac" list, the highlight line, and
//  the "Show your calendar here" button. Everything is fictional values; no
//  render asks EventKit, and nothing here reads or writes a day file. Added
//  at the end of the Activity run, so no earlier picture changes.
//

#if NIDUS_RENDERS  // debug builds only: not in the app that ships (Package.swift)

import SwiftUI

extension RenderSurfaces {
    /// One fictional working day, to clock scale, for the ribbon.
    private struct SampleDay {
        let calendar = Calendar.current
        let start: Date
        let interval: DateInterval

        init() {
            let calendar = Calendar.current
            start = calendar.startOfDay(for: Date())
            interval = calendar.dateInterval(of: .day, for: start) ?? DateInterval(start: start, duration: 86_400)
        }

        func at(_ hour: Double) -> Date { start.addingTimeInterval(hour * 3600) }

        func stretch(_ from: Double, _ to: Double, _ app: (String, String), site: String? = nil, title: String? = nil) -> FocusActivitySegment {
            FocusActivitySegment(start: at(from), end: at(to), appID: app.0, appName: app.1, site: site, title: title)
        }

        var stretches: [FocusActivitySegment] {
            let word = ("com.microsoft.Word", "Microsoft Word"), safari = ("com.apple.Safari", "Safari")
            let mail = ("com.apple.mail", "Mail"), slack = ("com.tinyspeck.slackmacgap", "Slack")
            return [stretch(8.5, 9.9, mail), stretch(9.9, 10.2, word, title: "Specific Aims"),
                    stretch(11.0, 11.6, safari, site: "nature.com"), stretch(11.6, 12.1, slack),
                    stretch(13.0, 13.9, word, title: "Manuscript · Results"), stretch(15.6, 17.0, word, title: "Manuscript · Results"),
                    stretch(17.0, 17.5, mail)]
        }

        /// Bench, lunch and a meeting, in the gaps between those.
        func away(_ labels: [AwayLabel]) -> [AwayEntry] {
            func entry(_ from: Double, _ to: Double, _ id: String) -> AwayEntry? {
                labels.first { $0.id == id }.map { AwayEntry(id: "render-\(id)-\(from)", start: at(from), end: at(to), labelID: $0.id, labelName: $0.name) }
            }
            return [entry(10.25, 11.0, "bench"), entry(12.2, 12.85, "lunch"), entry(14.0, 15.4, "meeting")].compactMap { $0 }
        }

        /// A timed event, an office hour marked Free, two that overlap, and a
        /// third over both that merges.
        var events: [CalendarEvent] {
            func event(_ title: String, _ from: Double, _ to: Double, free: Bool = false, name: String = "Work") -> CalendarEvent {
                CalendarEvent(title: title, start: at(from), end: at(to), isFree: free, calendarName: name)
            }
            return [event("Lab meeting", 10.0, 11.0), event("Office hours", 11.5, 13.0, free: true, name: "Teaching"),
                    event("Group seminar", 14.0, 15.5), event("Journal club", 14.5, 15.25), event("Committee check-in", 14.75, 16.0),
                    CalendarEvent(title: "Holiday", start: at(0), end: at(24), isAllDay: true)]
        }

        var session: SessionEntry {
            SessionEntry(start: at(13.0), end: at(13.9), focused: 0.9 * 3600, planned: 0.9 * 3600, outcome: .completed,
                         goal: "Manuscript results", finished: true)
        }

        func ribbon(by coloring: ActivityRibbon.Coloring, labels: [AwayLabel]) -> ActivityRibbon {
            ActivityRibbon(stretches: stretches, sessions: [session], day: interval, now: at(19), colorBy: coloring,
                           calendar: calendar, away: away(labels), awayLabels: labels)
        }
    }

    static func renderCalendarActivity(model: NidusModel, in directory: URL) async {
        let sample = SampleDay()
        let labels = AwayLabel.defaults
        let categorizer = ActivityCategorizer(categories: model.categories, work: model.workGroup, awayLabels: labels)
        let actions = ActivityAwayActions(labels: labels, gapAt: { _ in nil }, label: { _, _ in }, remove: { _ in })
        func card(_ ribbon: ActivityRibbon, band: CalendarBandState, zoom: DateInterval? = nil) -> some View {
            NidusSettingsPage {
                NidusSettingsCard {
                    ActivityDayRibbon(ribbon: ribbon, openSession: { _ in }, calendarBand: band, awayActions: actions,
                                      stretches: sample.stretches, now: sample.at(19),
                                      colorByCategory: zoom == nil ? nil : .constant(false), zoom: zoom)
                        .padding(.vertical, 8)
                }
            }
        }
        let items = CalendarBand.items(sample.events, in: sample.interval)

        // The band over the ribbon colored by category: away in its category's color, hatched.
        await shoot(card(sample.ribbon(by: .category(categorizer), labels: labels), band: .events(items)),
                    width: 640, height: 220, name: "calendar-band-category", in: directory)
        // Colored by app: away is neutral and hatched.
        await shoot(card(sample.ribbon(by: .app, labels: labels), band: .events(items)),
                    width: 640, height: 220, name: "calendar-band-app", in: directory)
        // The zoomed track keeps the event, focus bar, document and away labels aligned.
        let midday = DateInterval(start: sample.at(11.5), end: sample.at(14.5))
        await shoot(card(sample.ribbon(by: .app, labels: labels), band: .events(items), zoom: midday),
                    width: 600, height: 280, name: "activity-zoomed", in: directory)
        // A light zoom keeps the day's app blocks, and leaves out a label that would spill past an end.
        let light = DateInterval(start: sample.at(9.1), end: sample.at(14.6))
        await shoot(card(sample.ribbon(by: .app, labels: labels), band: .events(items), zoom: light),
                    width: 600, height: 280, name: "activity-zoomed-halfday", in: directory)
        // Titles off: the events are bars with no names behind them.
        let untitled = CalendarBand.items(sample.events.map { var event = $0; event.title = ""; event.calendarName = ""; return event },
                                          in: sample.interval)
        await shoot(card(sample.ribbon(by: .category(categorizer), labels: labels), band: .events(untitled)),
                    width: 640, height: 220, name: "calendar-band-untitled", in: directory)
        // Never asked: one small button where the band would be.
        await shoot(card(sample.ribbon(by: .category(categorizer), labels: labels), band: .allow({})),
                    width: 640, height: 220, name: "calendar-band-allow", in: directory)
        // No band (refused, or off), for comparison.
        await shoot(card(sample.ribbon(by: .category(categorizer), labels: labels), band: .hidden),
                    width: 640, height: 200, name: "calendar-band-hidden", in: directory)

        // Plan against actual (0.8.1): an event's hover says what was in front
        // during it. Two past events, and one still running at 2:45 PM.
        let appRibbon = sample.ribbon(by: .app, labels: labels)
        let lab = items.first { $0.title == "Lab meeting" }, office = items.first { $0.title == "Office hours" }
        let seminar = items.first { $0.title == "Group seminar" }
        let callouts = [(lab, sample.at(19)), (office, sample.at(19)), (seminar, sample.at(14.75))].compactMap { item, now in
            item.map { ActivityDayRibbon.callout(of: $0, ribbon: appRibbon, stretches: sample.stretches, now: now) }
        }
        await shoot(NidusSettingsPage {
            NidusSettingsCard {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(callouts.indices, id: \.self) { ActivityHoverCalloutView(callout: callouts[$0]) }
                }
                .padding(8)
            }
        }, width: 820, height: 220, name: "calendar-band-during", in: directory)

        // The label chips a click on a gap opens, and on a labelled block.
        let gap = DateInterval(start: sample.at(12.2), end: sample.at(12.85))
        let gapTarget = ActivityAwayTarget(interval: gap)
        let labelled = ActivityAwayTarget(interval: gap, entryID: "render", entryName: "Lunch")
        await shoot(NidusSettingsPage {
            NidusSettingsCard {
                HStack(alignment: .top, spacing: 16) {
                    ActivityAwayChips(target: gapTarget, labels: labels, choose: { _ in }, remove: {})
                    ActivityAwayChips(target: labelled, labels: labels, choose: { _ in }, remove: {})
                }
                .padding(8)
            }
        }, width: 640, height: 260, name: "away-label-chips", in: directory)

        // The list and the day's highlight, as they sit above and below the ribbon.
        let rows = ActivityAwayList.rows(sample.away(labels) + [AwayEntry(id: "render-extra", start: sample.at(17.6), end: sample.at(18.0),
                                                                           labelID: "bench", labelName: "Bench")], labels: labels)
        await shoot(NidusSettingsPage {
            ActivityDayHighlight(text: "Finished the Results draft and sent the figures to the lab.")
            NidusSettingsCard { ActivityAwayListView(rows: rows) }
        }, width: 640, height: 300, name: "away-list-and-highlight", in: directory)

        // Settings: the two switches, and the line for a refused calendar (a render is never given access).
        await shoot(NidusSettingsPane { Section { CalendarActivitySettingsSection(model: model) } }
            .background(Color(nsColor: .windowBackgroundColor)),
            width: 640, height: 260, name: "settings-calendar-activity", in: directory)
    }
}

#endif
