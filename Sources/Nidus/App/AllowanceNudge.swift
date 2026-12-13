//
//  AllowanceNudge.swift
//  Nidus
//
//  A daily allowance reached ("30 min of News today"): one quiet card at the
//  top of the screen, once a day for each category, and nothing else. It
//  never blocks, never starts a session and never comes back the same day,
//  relaunch included. It is looked at each time the day's record is saved
//  (every couple of minutes while time is counted) and, during a session,
//  at most once a minute; only while a category has an allowance and
//  all-day tracking is on.
//

import SwiftUI

extension NidusModel.Key {
    /// Which allowances have had their card today (AllowanceLedger).
    static let allowanceNudges = "allowanceNudgesShown"
}

/// The categories whose card was shown, for one day. A new day starts empty.
struct AllowanceLedger: Codable, Equatable, Sendable {
    var day: String = ""
    var shown: Set<String> = []

    /// What was shown on `day`: nothing when the ledger is from another day.
    func shown(on day: String) -> Set<String> { day == self.day ? shown : [] }

    mutating func record(_ id: String, on day: String) {
        if day != self.day {
            self.day = day
            shown = []
        }
        shown.insert(id)
    }
}

enum AllowanceNudge {
    /// Between two looks at the day.
    static let interval: TimeInterval = 60
    /// How long the card stays up. It asks nothing and goes by itself.
    static let duration: TimeInterval = 20

    /// The allowances today has used up and that have had no card yet, in
    /// the order the categories are listed.
    static func due(totals: [ActivityCategoryTotal], categorizer: ActivityCategorizer,
                    shown: Set<String>) -> [CategoryTargetProgress] {
        CategoryTargetProgress.allowanceRows(totals: totals, categorizer: categorizer)
            .filter { $0.isMet && !shown.contains($0.groupID) }
    }

    /// Whether anyone is there to see the card: the screen unlocked and input
    /// in the last two minutes, as the end-of-day card asks. The day's record
    /// is saved on locking and for a while after anyone leaves, and a card
    /// shown to nobody would still use up the day's one card.
    static func someoneIsThere(secondsSinceInput: TimeInterval, screenLocked: Bool) -> Bool {
        !screenLocked && secondsSinceInput <= EndOfDay.recentInput
    }

    /// "30 min of News today".
    static func title(_ progress: CategoryTargetProgress) -> String {
        "\(ActivityDuration.string(progress.target)) of \(progress.name) today"
    }

    static let detail = "That's your daily allowance. Nothing is blocked."
    static let shortDetail = "Your daily allowance"
}

extension NidusModel {
    static let allowanceHUDID = "activity.allowance"

    var allowanceLedger: AllowanceLedger {
        get { preference(Key.allowanceNudges, default: AllowanceLedger()) }
        set { setPreference(newValue, Key.allowanceNudges) }
    }

    /// Called with the controller's clock. Cheap when nothing has an
    /// allowance: it returns before reading the day.
    func checkAllowances(now: Date = Date()) {
        guard !Demo.isActive, let controller, tracksActivityAllDay else { return }
        if let last = lastAllowanceCheck, (0..<AllowanceNudge.interval).contains(now.timeIntervalSince(last)) { return }
        let categorizer = activityCategorizer
        guard !categorizer.allowances.isEmpty, allowanceTask == nil else { return }
        lastAllowanceCheck = now
        let day = ActivityDayLog.key(for: now, calendar: .current)
        let shown = allowanceLedger.shown(on: day)
        // Every allowance already had its card today: nothing to work out.
        guard categorizer.allowances.contains(where: { !shown.contains($0.id) }) else { return }
        let log = controller.activityRecorder.today().hiding(controller.activityExcludedApps)
        guard log.day == day else { return }
        allowanceTask = Task { [weak self] in
            let due = await Task.detached(priority: .utility) {
                AllowanceNudge.due(totals: categorizer.totals(of: log.countedStretches(by: categorizer)), categorizer: categorizer, shown: shown)
            }.value
            guard let self else { return }
            allowanceTask = nil
            // Nobody there: not shown and not recorded, so a later look shows it.
            guard let current = self.controller,
                  AllowanceNudge.someoneIsThere(secondsSinceInput: current.activityRecorder.secondsSinceInput,
                                                screenLocked: current.screenIsLocked) else { return }
            // One card at a time; the next is shown at a later look.
            if let first = due.first, presentAllowanceHUD(first) {
                var ledger = allowanceLedger
                ledger.record(first.groupID, on: day)
                allowanceLedger = ledger
            }
        }
    }

    /// Shows the card unless another one is up. True when it was shown.
    @discardableResult
    func presentAllowanceHUD(_ progress: CategoryTargetProgress) -> Bool {
        guard let host, !host.hud.isShowing else { return false }
        let title = AllowanceNudge.title(progress)
        let request = HUDRequest(
            id: Self.allowanceHUDID,
            duration: AllowanceNudge.duration,
            accessibilityLabel: "\(title). \(AllowanceNudge.detail)"
        ) { [weak self] in
            AllowanceCard(symbol: progress.symbol, tint: ActivityInk.series(progress.tint), title: title,
                          detail: AllowanceNudge.detail, shortDetail: AllowanceNudge.shortDetail,
                          dismiss: { self?.host?.hud.dismiss(id: Self.allowanceHUDID) })
        }
        guard host.hud.present(request) else { return false }
        host.feedback.play(.tick)
        return true
    }
}

/// "30 min of News today", with OK. The longer line gives way first.
struct AllowanceCard: View {
    let symbol: String
    let tint: Color
    let title: String
    let detail: String
    let shortDetail: String
    let dismiss: () -> Void

    var body: some View {
        ViewThatFits(in: .horizontal) {
            row(detail, last: false)
            row(shortDetail, last: true)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }

    private func row(_ detail: String, last: Bool) -> some View {
        HStack(alignment: .center, spacing: NidusSpacing.md) {
            if !last {
                // The category's own colour, never clay: clay means focus.
                Image(systemName: symbol)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(tint)
                    .frame(width: 28, height: 28)
                    .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                    .accessibilityHidden(true)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title)
                    .font(.solanum(.title, weight: .medium))
                    .foregroundStyle(AdaptiveColors.surfacePrimaryText)
                Text(verbatim: detail)
                    .font(.solanum(.label, weight: .regular))
                    .foregroundStyle(AdaptiveColors.surfaceSecondaryText)
            }
            .lineLimit(1)
            .truncationMode(.tail)
            .fixedSize(horizontal: !last, vertical: false)
            Spacer(minLength: NidusSpacing.sm)
            Button("OK", action: dismiss)
                .buttonStyle(.bordered)
                .fixedSize()
                .accessibilityLabel("Dismiss")
        }
    }
}
