//
//  EndOfDay.swift
//  Nidus
//
//  The end-of-day card (0.8): once a day, after a set time, one card that
//  adds up the day and asks two optional things, a first step for tomorrow
//  and a one-line highlight. This file is the pure part: when the card is
//  due, what it says about the day, and the note its first step becomes.
//  The card and its trigger are App/EndOfDayCard.swift.
//
//  Nothing here reads a clock, a file or a window.
//

import Foundation

/// The day the card was last answered on, kept in preferences, and the
/// offers made today that nobody answered. One day at a time: a new day
/// starts with nothing shown.
struct EndOfDayLedger: Codable, Equatable, Sendable {
    /// The day the card was saved or closed by hand (0.8.0: the day it
    /// appeared). Done for that day.
    var day: String = ""
    /// The day of `offeredAt` and `offers`. Optional, so a 0.8.0 ledger
    /// (only `day`) still reads.
    var offeredDay: String?
    /// When the card last came up unanswered on `offeredDay`.
    var offeredAt: Date?
    /// How often it came up on `offeredDay` and went without an answer
    /// (timed out, replaced, or a session started).
    var offers: Int?

    func wasShown(on day: String) -> Bool { !day.isEmpty && self.day == day }

    /// Saved or closed by hand: nothing more today.
    mutating func record(on day: String) { self.day = day }

    /// The card came up. Until it is answered, this counts as an offer.
    mutating func offer(on day: String, at date: Date) {
        offers = offeredDay == day ? (offers ?? 0) + 1 : 1
        offeredDay = day
        offeredAt = date
    }

    /// Unanswered offers on `day`, and the last of them.
    func offers(on day: String) -> (count: Int, last: Date?) {
        offeredDay == day ? (offers ?? 0, offeredAt) : (0, nil)
    }
}

/// What Settings says about the card.
struct EndOfDaySettings: Equatable, Sendable {
    var enabled = true
    /// Minutes after midnight.
    var minute = 17 * 60 + 30
    var weekdaysOnly = true
}

/// The day's numbers, as the card shows them.
struct EndOfDaySummary: Equatable, Sendable {
    /// A run of Work in recorded time.
    struct Stretch: Equatable, Sendable {
        var start: Date
        var end: Date
        var seconds: TimeInterval { max(0, end.timeIntervalSince(start)) }
    }

    struct AwayTotal: Equatable, Sendable {
        var name: String
        var seconds: TimeInterval
    }

    /// Recorded time plus every labelled stretch away.
    var total: TimeInterval
    /// Time counted as Work, including away time labelled as Work: every
    /// group whose role is Work (the Work group and any category set to
    /// Work), as the Today widget counts it.
    var work: TimeInterval
    /// Work's daily target, nil when it has none. The target belongs to the
    /// Work group alone.
    var workTarget: TimeInterval?
    /// Time in the Work group alone, which is what its target is measured
    /// against. nil reads as `work` (no other category is set to Work).
    var workGroup: TimeInterval? = nil
    /// The longest unbroken run of recorded Work (any group whose role is
    /// Work), nil when there was none.
    var longestWork: Stretch?
    /// Labelled time away, longest first.
    var away: [AwayTotal]
    var focusSessions: Int
    var focusSeconds: TimeInterval
}

enum EndOfDay {
    /// Less recorded time than this and the day isn't worth a card.
    static let minimumRecorded: TimeInterval = 30 * 60
    /// Work stretches this close (or closer) belong to one run.
    static let joinGap: TimeInterval = 60
    /// How long the card waits for a hand before it goes by itself. Typing
    /// and the pointer on it keep it up.
    static let duration: TimeInterval = 10 * 60
    /// The note's goal, which is also what tells it from a session's.
    static let noteGoal = "End of day"
    /// It comes up only to someone at the Mac: input this recently.
    static let recentInput: TimeInterval = 2 * 60
    /// An offer nobody answered comes back once, no sooner than this.
    static let offerAgainAfter: TimeInterval = 30 * 60
    /// Offers a day, the first one included.
    static let maximumOffers = 2

    // MARK: When

    /// Whether the card is due now: on, a day it runs, at or after the time
    /// (and so before midnight), not answered yet today, at least half an
    /// hour recorded, no session running (the caller looks again when one
    /// ends), and someone at the Mac: input in the last two minutes, since
    /// saves of the day's record go on a while after anyone leaves. An offer
    /// nobody answered (it timed out, another card replaced it, a session
    /// started) comes back once, half an hour later at the soonest.
    static func isDue(now: Date, settings: EndOfDaySettings, lastShownDay: EndOfDayLedger, recordedSeconds: TimeInterval,
                      sessionRunning: Bool, secondsSinceInput: TimeInterval, calendar: Calendar) -> Bool {
        guard settings.enabled, !sessionRunning else { return false }
        guard recordedSeconds >= minimumRecorded else { return false }
        guard secondsSinceInput <= recentInput else { return false }
        if settings.weekdaysOnly, calendar.isDateInWeekend(now) { return false }
        let parts = calendar.dateComponents([.hour, .minute], from: now)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        guard minute >= settings.minute else { return false }
        let day = ActivityDayLog.key(for: now, calendar: calendar)
        guard !lastShownDay.wasShown(on: day) else { return false }
        let offered = lastShownDay.offers(on: day)
        guard offered.count < maximumOffers else { return false }
        if let last = offered.last, now.timeIntervalSince(last) < offerAgainAfter { return false }
        return true
    }

    /// The day's recorded time, as the card's total counts it: time at the
    /// Mac and labelled time away. Whether the card is due goes by this too,
    /// so a day spent mostly away still gets one.
    static func recordedSeconds(of log: ActivityDayLog) -> TimeInterval {
        log.seconds + log.awaySeconds
    }

    // MARK: What

    /// The day in numbers. `sessions` may hold other days; only those that
    /// began on `now`'s day count.
    static func summary(log: ActivityDayLog, categorizer: ActivityCategorizer, sessions: [SessionEntry],
                        now: Date, calendar: Calendar) -> EndOfDaySummary {
        let counted = log.countedStretches(by: categorizer)
        let totals = categorizer.totals(of: counted)
        // Work is every group whose role is Work, as the widget counts it.
        let work = totals.filter { categorizer.role(forGroup: $0.id) == .work }.reduce(0) { $0 + $1.seconds }
        let workGroup = totals.first { $0.id == ActivityCategorizer.workID }?.seconds ?? 0
        let target = categorizer.targets.first { $0.id == ActivityCategorizer.workID }?.target
        let today = sessions.filter { calendar.isDate($0.start, inSameDayAs: now) }
        return EndOfDaySummary(
            total: recordedSeconds(of: log),
            work: work,
            workTarget: target,
            workGroup: target != nil && workGroup != work ? workGroup : nil,
            longestWork: longestWork(in: log.stretches, categorizer: categorizer),
            away: ActivityAway.summary(log.awayEntries).map { .init(name: $0.name, seconds: $0.seconds) },
            focusSessions: today.count,
            focusSeconds: today.reduce(0) { $0 + max(0, $1.focused) })
    }

    /// The longest run of recorded Work: time in any group whose role is
    /// Work. Two Work stretches belong to one
    /// run when what lies between them (a gap, or time in anything else) is
    /// `joinGap` or less. Away time is never in `stretches`, so it is never
    /// part of a run and a long one breaks it.
    static func longestWork(in stretches: [FocusActivitySegment], categorizer: ActivityCategorizer) -> EndOfDaySummary.Stretch? {
        var judged: [String: Bool] = [:]
        let work = stretches.filter { $0.end > $0.start }.filter { stretch in
            let project = ActivityOverrides.project(appID: stretch.appID, title: stretch.title)
            let key = stretch.appID + "\u{1}" + (stretch.url ?? stretch.site ?? "") + "\u{1}" + (project ?? "")
            if let known = judged[key] { return known }
            let group = categorizer.category(appID: stretch.appID, site: stretch.site, url: stretch.url, title: project)
            let isWork = categorizer.role(forGroup: group) == .work
            judged[key] = isWork
            return isWork
        }.sorted { $0.start < $1.start }
        var best: EndOfDaySummary.Stretch?
        var run: EndOfDaySummary.Stretch?
        for stretch in work {
            if var open = run, stretch.start.timeIntervalSince(open.end) <= joinGap {
                open.end = max(open.end, stretch.end)
                run = open
            } else {
                if let run, run.seconds > (best?.seconds ?? 0) { best = run }
                run = .init(start: stretch.start, end: stretch.end)
            }
        }
        if let run, run.seconds > (best?.seconds ?? 0) { best = run }
        return best
    }

    // MARK: Tomorrow's first step

    /// The note "Tomorrow's first step" becomes, or nil when nothing was
    /// typed. A web address in the text (one that says http:// or https://)
    /// becomes the note's link and leaves the words, unless it is all there
    /// is. It has no session and no history entry, so it is in no list of
    /// sessions, and it is the newest note, which is the one the popover
    /// offers next morning.
    static func resumeNote(from typed: String, now: Date, id: UUID = UUID()) -> ResumeNote? {
        let words = typed.components(separatedBy: .whitespacesAndNewlines).filter { !$0.isEmpty }
        var link: WorkspaceResource?
        var rest: [String] = []
        for word in words {
            if link == nil, let resource = webLink(in: word) {
                link = resource
            } else {
                rest.append(word)
            }
        }
        let text = rest.isEmpty ? words.joined(separator: " ") : rest.joined(separator: " ")
        let note = ResumeNote(id: id, text: text, resource: link, goal: noteGoal, createdAt: now)
        return note.hasContent ? note : nil
    }

    private static func webLink(in word: String) -> WorkspaceResource? {
        let lower = word.lowercased()
        guard lower.hasPrefix("http://") || lower.hasPrefix("https://") else { return nil }
        // A full stop or bracket after the address belongs to the sentence.
        let trimmed = word.trimmingCharacters(in: CharacterSet(charactersIn: ".,;:!?)]}\"'"))
        return ResumeResources.webPage(from: trimmed)
    }
}
