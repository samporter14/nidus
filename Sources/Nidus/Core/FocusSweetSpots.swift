//
//  FocusSweetSpots.swift
//  Nidus
//
//  Compare timer outcomes from the local history. A timer reaching zero
//  and the user saying a goal was finished are separate observations.
//

import Foundation

struct FocusSweetSpots: Equatable, Sendable {
    static let weeks = 8
    static let windowHours = 3
    static let minimumSessions = 5
    static let minimumDays = 3
    static let minimumLead = 10 // percentage points

    enum Axis: CaseIterable, Sendable {
        case startHour, plannedMinutes, weekday
    }

    struct Sample: Equatable, Sendable {
        private(set) var sessions = 0
        private(set) var completed = 0
        private(set) var withBlocks = 0
        private var dates = Set<Date>()
        var days: Int { dates.count }
        var rate: Double { sessions == 0 ? 0 : Double(completed) / Double(sessions) }
        var eligible: Bool { sessions >= minimumSessions && days >= minimumDays }

        fileprivate mutating func add(day: Date, completed: Bool, blocked: Bool) {
            dates.insert(day)
            sessions += 1
            if completed { self.completed += 1 }
            if blocked { withBlocks += 1 }
        }
    }

    struct Group: Equatable, Sendable, Identifiable {
        let id: Int
        let sample: Sample
    }

    struct Comparison: Equatable, Sendable {
        let groups: [Group]

        /// Require two independent groups. The margin is a display rule,
        /// not a test of statistical significance. Compare exact fractions
        /// so a 90% vs 80% difference clears the margin.
        var leader: Group? {
            guard groups.count >= 2 else { return nil }
            let first = groups[0].sample, second = groups[1].sample
            let gap = first.completed * second.sessions - second.completed * first.sessions
            return gap * 100 >= minimumLead * first.sessions * second.sessions ? groups[0] : nil
        }

        fileprivate init(_ samples: [Int: Sample]) {
            groups = samples.compactMap { key, sample in
                sample.eligible ? Group(id: key, sample: sample) : nil
            }.sorted {
                let a = $0.sample, b = $1.sample
                if a.rate != b.rate { return a.rate > b.rate }
                if a.sessions != b.sessions { return a.sessions > b.sessions }
                return $0.id < $1.id
            }
        }
    }

    private(set) var total = Sample()
    private let comparisons: [Axis: Comparison]

    subscript(_ axis: Axis) -> Comparison { comparisons[axis] ?? Comparison([:]) }

    init(sessions: [SessionEntry], now: Date = Date(), calendar: Calendar = .current, projectID: UUID? = nil) {
        let today = calendar.startOfDay(for: now)
        let firstDay = calendar.date(byAdding: .day, value: 1 - Self.weeks * 7, to: today) ?? today
        var samples: [Axis: [Int: Sample]] = [:]
        for entry in sessions {
            // No comparable deadline for open-ended sessions, or observed
            // finish for timers expiring while Nidus was closed. Always use
            // planned length (including extensions), even after an early end.
            guard entry.start >= firstDay, entry.end <= now, entry.start < entry.end,
                  projectID == nil || entry.projectID == projectID,
                  entry.outcome != .expiredWhileAway,
                  entry.focused.isFinite, entry.focused >= SessionEntry.minimumFocus,
                  let planned = entry.planned, let minutes = Int(exactly: (planned / 60).rounded()), minutes > 0
            else { continue }

            let day = calendar.startOfDay(for: entry.start)
            let hour = calendar.component(.hour, from: entry.start)
            let window = hour - hour % Self.windowHours
            let weekday = calendar.component(.weekday, from: entry.start)
            let completed = entry.outcome == .completed
            // One flag per session. A quit may follow a block of the same app.
            let blocked = entry.blocks.values.contains { $0 > 0 }
            total.add(day: day, completed: completed, blocked: blocked)
            samples[.startHour, default: [:]][window, default: Sample()].add(day: day, completed: completed, blocked: blocked)
            samples[.plannedMinutes, default: [:]][minutes, default: Sample()].add(day: day, completed: completed, blocked: blocked)
            samples[.weekday, default: [:]][weekday, default: Sample()].add(day: day, completed: completed, blocked: blocked)
        }
        comparisons = samples.mapValues(Comparison.init)
    }
}
