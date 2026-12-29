//
//  ActivityVisit.swift
//  Nidus
//

import Foundation

/// nil means the current rules decide. Corrections live with the sampled
/// time, so redaction, exclusions and retention work as they do for any visit.
enum ActivityVisitChoice: String, Codable, Sendable {
    case work, personal, excluded

    var groupID: String {
        switch self {
        case .work: return ActivityCategorizer.workID
        case .personal: return ActivityCategorizer.personalID
        case .excluded: return ActivityCategorizer.excludedID
        }
    }
}

/// Use the file's original day even after a time-zone change.
struct ActivityVisitRecord: Equatable, Sendable, Identifiable {
    let day: String
    let stretch: FocusActivitySegment
    var id: String { stretch.id }
}

/// A conditional change, also used for Undo. Never keep a copy of a page,
/// title or entire day to replay later. Time removed since the edit stays gone.
struct ActivityVisitChange: Equatable, Sendable {
    let id: String
    let interval: DateInterval
    let from: ActivityVisitChoice?
    let to: ActivityVisitChoice?

    init(_ visit: FocusActivitySegment, to: ActivityVisitChoice?, within selection: DateInterval? = nil) {
        id = visit.id
        let left = max(visit.start, selection?.start ?? visit.start)
        let right = min(visit.end, selection?.end ?? visit.end)
        interval = DateInterval(start: left, end: max(left, right))
        from = visit.visitChoice
        self.to = to
    }
}

extension ActivityDayLog {
    /// Apply the entire selection together. Split only at the requested
    /// edges. No credit or debit here, as the observed seconds did not change.
    mutating func editVisits(_ changes: [ActivityVisitChange], undoing: Bool = false) -> [ActivityVisitChange]? {
        var pending: [String: ActivityVisitChange] = [:]
        for change in changes where change.from != change.to {
            guard change.interval.duration > 0, pending[change.id] == nil else { return nil }
            pending[change.id] = change
        }
        guard !pending.isEmpty else { return nil }
        var updated: [FocusActivitySegment] = []
        updated.reserveCapacity(stretches.count)
        // Undo can restore a single sampled interval. Discard the artificial
        // boundaries instead of letting repeated edits grow the day file.
        func append(_ visit: FocusActivitySegment) {
            if undoing, let last = updated.last, last.visitChoice == visit.visitChoice,
               ActivityTimeline.touches(last, visit), ActivityTimeline.sameContext(last, visit) {
                updated[updated.count - 1].end = visit.end
            } else {
                updated.append(visit)
            }
        }
        var undo: [ActivityVisitChange] = []
        for visit in stretches {
            guard let change = pending.removeValue(forKey: visit.id) else {
                append(visit)
                continue
            }
            let span = change.interval
            guard visit.visitChoice == change.from, visit.start <= span.start, visit.end >= span.end,
                  !ActivityAway.isAway(appID: visit.appID) else { return nil }
            var middle = visit
            if visit.start < span.start {
                var before = visit
                before.end = span.start
                append(before)
                middle.id = UUID().uuidString
                middle.start = span.start
            }
            middle.end = span.end
            middle.visitChoice = change.to
            append(middle)
            undo.append(ActivityVisitChange(middle, to: change.from))
            if visit.end > span.end {
                var after = visit
                after.id = UUID().uuidString
                after.start = span.end
                append(after)
            }
        }
        guard pending.isEmpty, updated.count <= Self.stretchLimit else { return nil }
        stretches = updated
        return undo
    }
}
