//
//  AwayPrompt.swift
//  Nidus
//
//  "Where were you?": one card, asked on return from time away. It comes
//  when the gap was long enough, started inside the asking hours and all-day
//  tracking is on. During a strict session it waits, and is asked once the
//  session is over if the gap is still fresh. One card per gap: a newer gap
//  replaces one nobody answered, and a card that is not answered in 90
//  seconds is a Skip. Nothing here keeps a calendar title: it is read to be
//  shown, and goes with the card.
//

import SwiftUI

/// The words on the card.
enum AwayCardText {
    /// "Away 47 min · 10:12–10:59 AM".
    static func title(_ gap: DateInterval, calendar: Calendar = .current) -> String {
        "Away \(ActivityDuration.string(gap.duration)) · \(times(gap, calendar: calendar))"
    }

    /// "10:12–10:59 AM", or "11:40 AM–12:20 PM" when the two sides differ.
    /// A gap across midnight names both days ("Tue 10:40 PM–Wed 7:10 AM"),
    /// or the times alone would read as one stretch of a single day.
    static func times(_ gap: DateInterval, calendar: Calendar = .current) -> String {
        let sameDay = calendar.isDate(gap.start, inSameDayAs: gap.end)
        func parts(_ date: Date, meridiem: Bool) -> String {
            var format = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).hour(.defaultDigits(amPM: meridiem ? .abbreviated : .omitted)).minute()
            if !sameDay { format = format.weekday(.abbreviated) }
            return date.formatted(format)
        }
        let sameHalf = sameDay && (calendar.component(.hour, from: gap.start) < 12) == (calendar.component(.hour, from: gap.end) < 12)
        return parts(gap.start, meridiem: !sameHalf) + "–" + parts(gap.end, meridiem: true)
    }

    static let question = "What was it?"
    static func during(_ title: String) -> String { "During: \(title)" }
}

extension NidusModel {
    static let awayHUDID = "activity.away"

    /// The recorder saw someone come back after `gap`. Decides whether to ask.
    func awayGapEnded(_ gap: DateInterval) {
        guard !Demo.isActive, controller != nil,
              ActivityAway.shouldAsk(gap: gap, thresholdMinutes: awayAskMinutes, hours: awayAskingHours,
                                     tracking: tracksActivityAllDay, calendar: .current) else { return }
        // A newer gap replaces one nobody answered, shown or waiting.
        pendingAwayGap = gap
        retryPendingAwayCard()
    }

    /// Shows the waiting card if it can be shown now: no strict session, no
    /// other card up (an older away card is replaced), the gap still fresh.
    /// Cheap when nothing waits; called from the day's save and a session's end.
    func retryPendingAwayCard(now: Date = Date()) {
        guard let gap = pendingAwayGap else { return }
        guard !Demo.isActive, tracksActivityAllDay, ActivityAway.stillAskable(gap, at: now) else {
            pendingAwayGap = nil
            return
        }
        guard !isStrictSessionLive, awayCardTask == nil, let host else { return }
        if host.hud.isShowing, !host.hud.isShowing(id: Self.awayHUDID) { return }
        let showTitles = calendarTitlesInActivity
        let readsCalendar = calendarAccess == .authorized
        awayCardTask = Task { [weak self] in
            var during: String?
            var meeting = false
            if readsCalendar {
                let events = await EventKitCalendarSource.readDay(gap, includingTitles: showTitles)
                if let event = ActivityAway.coveringEvent(gap, in: events) {
                    meeting = true
                    if showTitles, !event.title.isEmpty { during = event.title }
                }
            }
            guard let self else { return }
            awayCardTask = nil
            // The gap may have been answered, replaced or held up meanwhile.
            guard pendingAwayGap == gap else {
                // A newer gap came while the calendar was read.
                retryPendingAwayCard()
                return
            }
            guard !isStrictSessionLive, let host = self.host,
                  !host.hud.isShowing || host.hud.isShowing(id: Self.awayHUDID) else { return }
            if presentAwayHUD(gap, meetingFirst: meeting, during: during) { pendingAwayGap = nil }
        }
    }

    /// Shows the card. True when it was shown.
    @discardableResult
    func presentAwayHUD(_ gap: DateInterval, meetingFirst: Bool, during: String?) -> Bool {
        guard let host else { return false }
        let title = AwayCardText.title(gap)
        let chips = ActivityAway.chips(awayLabels.filter { !$0.name.trimmingCharacters(in: .whitespaces).isEmpty }, meetingFirst: meetingFirst)
        let request = HUDRequest(
            id: Self.awayHUDID,
            duration: ActivityAway.cardLifetime,
            accessibilityLabel: [title, during.map(AwayCardText.during), AwayCardText.question].compactMap { $0 }.joined(separator: ". ")
        ) { [weak self] in
            AwayCard(title: title, during: during, chips: chips, highlightMeeting: meetingFirst,
                     choose: { label in
                         self?.controller?.activityRecorder.labelAway(gap, with: label)
                         self?.host?.hud.dismiss(id: Self.awayHUDID)
                         self?.host?.feedback.play(.tick)
                     },
                     skip: { self?.host?.hud.dismiss(id: Self.awayHUDID) })
        }
        guard host.hud.present(request) else { return false }
        host.feedback.play(.tick)
        return true
    }
}

/// "Away 47 min · 10:12–10:59 AM", what it was, and the labels to pick.
struct AwayCard: View {
    let title: String
    let during: String?
    let chips: [AwayLabel]
    let highlightMeeting: Bool
    let choose: (AwayLabel) -> Void
    let skip: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: NidusSpacing.sm) {
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title)
                    .font(.solanum(.title, weight: .medium))
                    .foregroundStyle(AdaptiveColors.surfacePrimaryText)
                Text(verbatim: during.map(AwayCardText.during) ?? AwayCardText.question)
                    .font(.solanum(.label, weight: .regular))
                    .foregroundStyle(AdaptiveColors.surfaceSecondaryText)
            }
            .lineLimit(1)
            .truncationMode(.tail)
            FlowLayout(spacing: 6) {
                ForEach(chips) { label in
                    chip(label)
                }
                Button("Skip", action: skip)
                    .buttonStyle(.borderless)
                    .controlSize(.small)
                    .foregroundStyle(AdaptiveColors.surfaceSecondaryText)
                    .accessibilityHint("Leaves this time unlabelled")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func chip(_ label: AwayLabel) -> some View {
        Button { choose(label) } label: {
            HStack(spacing: 5) {
                Image(systemName: label.symbol).font(.system(size: 11, weight: .medium)).accessibilityHidden(true)
                Text(verbatim: label.name).lineLimit(1)
            }
        }
        .buttonStyle(AwayChipStyle(prominent: highlightMeeting && label.isMeeting))
        .accessibilityLabel(label.name)
    }
}

/// A label chip: a hairline capsule, or a clay one (ink text) for the
/// meeting the calendar suggests. Drawn by hand so it reads the same on
/// glass and in renders.
struct AwayChipStyle: ButtonStyle {
    var prominent = false

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.solanum(.label, weight: .medium))
            .foregroundStyle(prominent ? Solanum.onClay : AdaptiveColors.surfacePrimaryText)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Capsule().fill(prominent ? Solanum.clay : Color.primary.opacity(0.06)))
            .overlay(Capsule().strokeBorder(prominent ? Color.clear : Color.primary.opacity(0.18), lineWidth: 0.5))
            .opacity(configuration.isPressed ? 0.7 : 1)
            .contentShape(Capsule())
    }
}
