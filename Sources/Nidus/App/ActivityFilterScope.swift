//
//  ActivityFilterScope.swift
//  Nidus
//
//  How the Activity page's filters meet the running session and the charts
//  built from all activity.
//

import Foundation

/// Decisions about how the Activity page's filters meet the running session
/// and the digest charts. Pure, so they can be tested without the view.
enum ActivityFilterScope {
    /// Whether the session running now belongs in a view filtered to
    /// `projectID`. With no project filter every session counts; with one,
    /// only a session planned under that project does.
    static func includesLive(sessionProjectID: UUID?, filter projectID: UUID?) -> Bool {
        projectID == nil || sessionProjectID == projectID
    }

    /// The running session's focused time to add to "In focus": the totals
    /// count finished sessions only, while "Observed" already holds the live
    /// stretch. Counted when the range shown holds the session's start (as a
    /// finished one is) and the project filter lets it in. `elapsed` already
    /// leaves pauses out.
    static func liveFocused(start: Date?, elapsed: TimeInterval?, sessionProjectID: UUID?, filter projectID: UUID?,
                            in interval: DateInterval) -> TimeInterval {
        guard let start, interval.start <= start, start < interval.end,
              includesLive(sessionProjectID: sessionProjectID, filter: projectID) else { return 0 }
        return max(0, elapsed ?? 0)
    }

    /// Whether the week glance, hour heatmap and drift list are showing
    /// more than the filters select. They are built from all activity, so
    /// the page says so whenever any filter is on.
    static func chartsIgnoreFilters(projectID: UUID?, focusOnly: Bool, category: String?) -> Bool {
        projectID != nil || focusOnly || category != nil
    }

    /// The note shown under the headers of the charts that ignore filters.
    static let unfilteredCaption = "All activity, regardless of filters"
}
