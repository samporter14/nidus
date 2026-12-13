//
//  EndOfDayCard.swift
//  Nidus
//
//  The end-of-day card (0.8): once a day, at or after the time set in
//  Settings, one card that adds up the day and offers two optional lines, a
//  first step for tomorrow and a highlight. It is looked at from the same two
//  places as allowances (each save of the day's record, and the controller's
//  clock during a session), never from a timer of its own, and again when a
//  session ends. The pure rules are Core/EndOfDay.swift.
//
//  It is a card in the HUD, not a window: the HUD's panel takes clicks
//  without making Nidus the active app, stays up while the pointer is on it
//  or a field holds the keyboard (as the wrap-up card's next step does), and
//  never takes the keyboard on its own. The card is shown only while another
//  card is not, and only to someone at the Mac. Its appearing is an offer;
//  the day is done once it is saved or closed by hand (0.8.1). An offer that
//  timed out, was replaced or was swept away by a session start comes back
//  once, half an hour later at the soonest.
//

import SwiftUI

extension NidusModel {
    static let endOfDayHUDID = "activity.end-of-day"

    var endOfDayLedger: EndOfDayLedger {
        get { preference(Key.endOfDayShown, default: EndOfDayLedger()) }
        set { setPreference(newValue, Key.endOfDayShown) }
    }

    var endOfDaySettings: EndOfDaySettings {
        EndOfDaySettings(enabled: endOfDayEnabled, minute: endOfDayMinute, weekdaysOnly: endOfDayWeekdaysOnly)
    }

    /// Called with the controller's clock, with each save of the day's
    /// record and when a session ends (`force`, which skips the minute
    /// between looks). Cheap: it returns before reading the day unless
    /// the card is on, all-day tracking is on, it is time and it has not
    /// been shown today.
    func checkEndOfDay(now: Date = Date(), force: Bool = false) {
        guard !Demo.isActive, let controller, tracksActivityAllDay, endOfDayEnabled, endOfDayTask == nil else { return }
        let calendar = Calendar.current
        let day = ActivityDayLog.key(for: now, calendar: calendar)
        let ledger = endOfDayLedger
        guard !ledger.wasShown(on: day), ledger.offers(on: day).count < EndOfDay.maximumOffers else { return }
        // The time and the day of the week come before anything is read.
        let settings = endOfDaySettings
        let parts = calendar.dateComponents([.hour, .minute], from: now)
        guard (parts.hour ?? 0) * 60 + (parts.minute ?? 0) >= settings.minute else { return }
        guard !(settings.weekdaysOnly && calendar.isDateInWeekend(now)) else { return }
        if !force, let last = lastEndOfDayCheck, (0..<AllowanceNudge.interval).contains(now.timeIntervalSince(last)) { return }
        lastEndOfDayCheck = now
        // A session is on, or its card or another is up: later.
        guard !isActive, host?.hud.isShowing == false else { return }
        let log = controller.activityRecorder.today().hiding(controller.activityExcludedApps)
        guard log.day == day else { return }
        guard EndOfDay.isDue(now: now, settings: settings, lastShownDay: ledger, recordedSeconds: EndOfDay.recordedSeconds(of: log),
                             sessionRunning: false, secondsSinceInput: controller.activityRecorder.secondsSinceInput,
                             calendar: calendar) else { return }
        let categorizer = activityCategorizer
        let sessions = controller.history.sessions
        endOfDayTask = Task { [weak self] in
            let summary = await Task.detached(priority: .utility) {
                EndOfDay.summary(log: log, categorizer: categorizer, sessions: sessions, now: now, calendar: calendar)
            }.value
            guard let self else { return }
            endOfDayTask = nil
            // The world may have moved while this was worked out.
            guard !isActive, presentEndOfDayHUD(summary, day: day) else { return }
            var ledger = endOfDayLedger
            ledger.offer(on: day, at: now)
            endOfDayLedger = ledger
        }
    }

    /// Saved or closed by hand: the day is done.
    private func answerEndOfDay(day: String) {
        var ledger = endOfDayLedger
        ledger.record(on: day)
        endOfDayLedger = ledger
    }

    /// Shows the card unless another one is up. True when it was shown.
    @discardableResult
    func presentEndOfDayHUD(_ summary: EndOfDaySummary, day: String) -> Bool {
        guard let host, !host.hud.isShowing else { return false }
        let draft = EndOfDayDraft(day: day)
        // Typing gives the card its time again.
        draft.onEdit = { [weak self] in self?.host?.hud.refresh(id: Self.endOfDayHUDID, duration: EndOfDay.duration) }
        let request = HUDRequest(
            id: Self.endOfDayHUDID,
            duration: EndOfDay.duration,
            accessibilityLabel: "End of day. " + EndOfDayLines.spoken(summary)
        ) { [weak self] in
            EndOfDayCard(summary: summary, draft: draft,
                         save: { self?.saveEndOfDay(draft) },
                         done: {
                             self?.answerEndOfDay(day: day)
                             self?.host?.hud.dismiss(id: Self.endOfDayHUDID)
                         })
        }
        guard host.hud.present(request) else { return false }
        host.feedback.play(.tick)
        return true
    }

    /// Save: the first step becomes a note that heads the popover tomorrow
    /// (no session, no history entry), and the highlight goes into the day's
    /// file through the recorder. Then the card goes.
    func saveEndOfDay(_ draft: EndOfDayDraft) {
        answerEndOfDay(day: draft.day)
        if let note = EndOfDay.resumeNote(from: draft.step, now: Date()) {
            resumeNotes?.add(note)
            selectedResumeNoteID = nil
        }
        if ActivityDayLog.keptHighlight(draft.highlight) != nil {
            controller?.activityRecorder.setHighlight(draft.highlight, day: draft.day)
        }
        objectWillChange.send()
        host?.hud.dismiss(id: Self.endOfDayHUDID)
    }
}

/// What is typed on the card.
@MainActor @Observable
final class EndOfDayDraft {
    let day: String
    // Under @Observable, assigning a property inside its own didSet calls
    // didSet again, so the cut text is only written back when it differs.
    var step = "" {
        didSet {
            let kept = String(step.prefix(ResumeNote.textLimit))
            if kept != step { step = kept; return }
            onEdit()
        }
    }
    var highlight = "" {
        didSet {
            let kept = String(highlight.components(separatedBy: .newlines).joined(separator: " ").prefix(ActivityDayLog.highlightLimit))
            if kept != highlight { highlight = kept; return }
            onEdit()
        }
    }
    @ObservationIgnored var onEdit: () -> Void = {}

    init(day: String, step: String = "", highlight: String = "") {
        self.day = day
        self.step = step
        self.highlight = highlight
    }

    /// Something worth saving was typed.
    var hasContent: Bool {
        !step.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            || !highlight.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }
}

// MARK: - Words

/// The card's lines, from the day's numbers.
enum EndOfDayLines {
    /// "Today: 6 hr 40 min".
    static func title(_ summary: EndOfDaySummary) -> String { "Today: \(ActivityDuration.string(summary.total))" }

    /// "Work 5 hr 12 min of 6 hr", or "Work 5 hr 12 min" with no target.
    /// The target is the Work group's own; when another category set to
    /// Work adds to the total, the line says how much of the target the
    /// Work group has: "Work 5 hr 12 min \u{00B7} Work group 4 hr of 6 hr".
    static func work(_ summary: EndOfDaySummary) -> String {
        let done = "Work \(ActivityDuration.string(summary.work))"
        guard let target = summary.workTarget else { return done }
        guard let group = summary.workGroup else { return "\(done) of \(ActivityDuration.string(target))" }
        return "\(done) \u{00B7} Work group \(ActivityDuration.string(group)) of \(ActivityDuration.string(target))"
    }

    /// "Longest Work stretch 1 hr 35 min \u{00B7} 9:10\u{2013}10:45 AM"; nil when there was none.
    static func longest(_ summary: EndOfDaySummary, calendar: Calendar = .current, locale: Locale = .current) -> String? {
        guard let stretch = summary.longestWork else { return nil }
        return "Longest Work stretch \(ActivityDuration.string(stretch.seconds)) \u{00B7} "
            + range(stretch.start, stretch.end, calendar: calendar, locale: locale)
    }

    /// "Bench 1 hr 10 min \u{00B7} Lunch 40 min"; nil when nothing was labelled.
    static func away(_ summary: EndOfDaySummary) -> String? {
        guard !summary.away.isEmpty else { return nil }
        return summary.away.map { "\($0.name) \(ActivityDuration.string($0.seconds))" }.joined(separator: " \u{00B7} ")
    }

    /// "2 focus sessions \u{00B7} 1 hr 30 min"; nil when there were none.
    static func focus(_ summary: EndOfDaySummary) -> String? {
        guard summary.focusSessions > 0 else { return nil }
        let noun = summary.focusSessions == 1 ? "focus session" : "focus sessions"
        return "\(summary.focusSessions) \(noun) \u{00B7} \(ActivityDuration.string(summary.focusSeconds))"
    }

    /// Every line, in order, without the title.
    static func lines(_ summary: EndOfDaySummary, calendar: Calendar = .current, locale: Locale = .current) -> [String] {
        [work(summary), longest(summary, calendar: calendar, locale: locale), away(summary), focus(summary)].compactMap { $0 }
    }

    static func spoken(_ summary: EndOfDaySummary) -> String {
        ([title(summary)] + lines(summary)).joined(separator: ". ") + ". Tomorrow\u{2019}s first step and a highlight are optional."
    }

    /// "9:10\u{2013}10:45 AM", or with both marks when they differ.
    static func range(_ start: Date, _ end: Date, calendar: Calendar, locale: Locale) -> String {
        func format(_ date: Date, _ pattern: String) -> String {
            let formatter = DateFormatter()
            formatter.calendar = calendar
            formatter.locale = locale
            formatter.timeZone = calendar.timeZone
            formatter.setLocalizedDateFormatFromTemplate(pattern)
            return formatter.string(from: date)
        }
        let first = format(start, "jmm"), second = format(end, "jmm")
        // The same am or pm on both: say it once, at the end.
        let mark = format(start, "a"), endMark = format(end, "a")
        if mark == endMark, !mark.isEmpty, first.hasSuffix(mark) || first.hasPrefix(mark) {
            let bare = first.replacingOccurrences(of: mark, with: "").trimmingCharacters(in: .whitespaces)
            return "\(bare)\u{2013}\(second)"
        }
        return "\(first)\u{2013}\(second)"
    }
}

// MARK: - The card

struct EndOfDayCard: View {
    let summary: EndOfDaySummary
    let draft: EndOfDayDraft
    var save: () -> Void = {}
    var done: () -> Void = {}
    @FocusState private var focus: EndOfDayFieldID?

    var body: some View {
        VStack(alignment: .leading, spacing: NidusSpacing.md) {
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: EndOfDayLines.title(summary))
                    .font(.solanum(.title, weight: .medium))
                    .foregroundStyle(AdaptiveColors.surfacePrimaryText)
                ForEach(EndOfDayLines.lines(summary), id: \.self) { line in
                    Text(verbatim: line)
                        .font(.solanum(.label, weight: .regular))
                        .foregroundStyle(AdaptiveColors.surfaceSecondaryText)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
            VStack(alignment: .leading, spacing: NidusSpacing.sm) {
                EndOfDayField(title: "Tomorrow\u{2019}s first step", prompt: "Where will you pick up?",
                              text: Binding(get: { draft.step }, set: { draft.step = $0 }),
                              help: "Optional. Up to \(ResumeNote.textLimit) characters. A web address in it opens when you pick this up.",
                              id: .step, focus: $focus,
                              submit: { EndOfDayReturn.inStep(draft: draft, moveToHighlight: { focus = .highlight }, save: save) },
                              escape: done)
                EndOfDayField(title: "Highlight", prompt: "One line about today",
                              text: Binding(get: { draft.highlight }, set: { draft.highlight = $0 }),
                              help: "Optional. One line, up to \(ActivityDayLog.highlightLimit) characters, shown on this day in Activity.",
                              id: .highlight, focus: $focus,
                              submit: { EndOfDayReturn.inHighlight(draft: draft, save: save) }, escape: done)
            }
            HStack(spacing: NidusSpacing.sm) {
                Spacer(minLength: 0)
                Button("Not now", action: done)
                    .buttonStyle(SolanumButtonStyle())
                    .fixedSize()
                    .accessibilityLabel("Not now, nothing saved")
                Button("Save", action: save)
                    .buttonStyle(SolanumPrimaryButtonStyle())
                    .disabled(!draft.hasContent)
                    .fixedSize()
                    .accessibilityLabel("Save")
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

enum EndOfDayFieldID: Hashable {
    case step, highlight
}

/// What Return does in each field. In the first step it moves on to the
/// highlight while that is empty (0.8.1: it saved and closed the card
/// before a highlight could be typed); in the highlight it saves.
@MainActor
enum EndOfDayReturn {
    static func inStep(draft: EndOfDayDraft, moveToHighlight: () -> Void, save: () -> Void) {
        if draft.highlight.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            moveToHighlight()
        } else if draft.hasContent {
            save()
        }
    }

    static func inHighlight(draft: EndOfDayDraft, save: () -> Void) {
        if draft.hasContent { save() }
    }
}

/// A one-line field with its name over it, in the card's own style.
private struct EndOfDayField: View {
    let title: String
    let prompt: String
    @Binding var text: String
    let help: String
    let id: EndOfDayFieldID
    var focus: FocusState<EndOfDayFieldID?>.Binding
    let submit: () -> Void
    let escape: () -> Void
    private var focused: Bool { focus.wrappedValue == id }

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(verbatim: title)
                .font(.solanum(.label))
                .foregroundStyle(Solanum.ink)
            TextField(prompt, text: $text)
                .textFieldStyle(.plain)
                .font(.solanum(.body))
                .foregroundStyle(Solanum.ink)
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(Solanum.raised, in: .rect(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(
                    focused ? Solanum.clayText : Solanum.strong, lineWidth: focused ? 2 : 1))
                .focused(focus, equals: id)
                .onSubmit(submit)
                .onKeyPress(.escape) {
                    escape()
                    return .handled
                }
                .help(help)
                .accessibilityLabel("\(title), optional")
        }
    }
}

// MARK: - In Activity

/// A day's highlight, one line, for the top of that day in Activity.
struct ActivityHighlightLine: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: NidusSpacing.sm) {
            Image(systemName: "text.quote")
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Solanum.inkMuted)
                .accessibilityHidden(true)
            Text(verbatim: text)
                .font(.solanum(.body))
                .foregroundStyle(AdaptiveColors.surfacePrimaryText)
                .lineLimit(2)
                .truncationMode(.tail)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Highlight: \(text)")
    }
}
