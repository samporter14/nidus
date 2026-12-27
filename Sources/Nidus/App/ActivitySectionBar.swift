//
//  ActivitySectionBar.swift
//  Nidus
//
//  Activity's sidebar and the row of section links for narrow windows.
//  Both follow the same anchors as the page scrolls.
//

import SwiftUI

enum ActivitySection: String, CaseIterable, Identifiable, Hashable {
    case overview, day, bars, week, trends, hours, drift, apps, projects, sessions
    var id: String { rawValue }

    var title: String {
        switch self {
        case .overview: return "Overview"
        case .day: return "Timeline"
        case .bars: return "Daily pattern"
        case .week: return "Week"
        case .trends: return "Trends"
        case .hours: return "Hours"
        case .drift: return "Drift"
        case .apps: return "Apps"
        case .projects: return "Projects"
        case .sessions: return "Sessions"
        }
    }

    var symbol: String {
        switch self {
        case .overview: "square.grid.2x2"
        case .day: "chart.bar.xaxis"
        case .bars: "chart.bar"
        case .week: "calendar"
        case .trends: "chart.line.uptrend.xyaxis"
        case .hours: "clock"
        case .drift: "arrow.triangle.branch"
        case .apps: "macwindow.on.rectangle"
        case .projects: "folder"
        case .sessions: "timer"
        }
    }

    /// The sections a period shows, top to bottom. A day has its ribbon; a
    /// week or a month has the daily bars instead.
    static func shown(for period: ActivityPeriod, shape: ActivityPageShape = .full, hasProjects: Bool = false) -> [ActivitySection] {
        guard shape == .full else { return shape == .awayOnly && period == .today ? [.overview, .day] : [.overview] }
        let main: [ActivitySection] = period == .today ? [.overview, .day, .week, .hours, .drift, .apps]
                                                       : [.overview, .bars, .week, .trends, .hours, .drift, .apps]
        return main + (hasProjects ? [.projects] : []) + [.sessions]
    }

    /// The section in view: the last whose top has reached `threshold`, or
    /// the first when none has. `tops` is each section's distance from the
    /// top of the scroll view.
    static func active(tops: [ActivitySection: CGFloat], order: [ActivitySection], threshold: CGFloat) -> ActivitySection? {
        var result = order.first
        for section in order {
            guard let top = tops[section] else { continue }
            if top <= threshold { result = section }
        }
        return result
    }
}

/// Where each section is, as the page scrolls. Only `active` is observed, so
/// scrolling redraws the bar and nothing else.
@MainActor @Observable
final class ActivitySectionTracker {
    private(set) var active: ActivitySection?
    @ObservationIgnored private var chosen: ActivitySection?
    @ObservationIgnored private var tops: [ActivitySection: CGFloat] = [:]
    /// The sections the page shows now. One that has gone is forgotten; one
    /// scrolled out of a lazy list keeps the last place it reported.
    @ObservationIgnored var order: [ActivitySection] = ActivitySection.shown(for: .today) {
        didSet {
            guard order != oldValue else { return }
            chosen = nil
            tops = tops.filter { order.contains($0.key) }
            refresh()
        }
    }

    /// How far below the top edge a section counts as the one in view.
    static let threshold: CGFloat = 80

    func update(_ section: ActivitySection, top: CGFloat) {
        tops[section] = top
        refresh()
    }

    /// Near the end of the page a header can't reach the top. Keep the
    /// clicked destination selected until the user starts scrolling again.
    func choose(_ section: ActivitySection) {
        chosen = section
        refresh()
    }

    func resumeTracking() {
        chosen = nil
        refresh()
    }

    private func refresh() {
        let next = chosen ?? ActivitySection.active(tops: tops, order: order, threshold: Self.threshold)
        if next != active { active = next }
    }
}

extension View {
    /// Marks the top of a section: what the bar scrolls to, and what it
    /// watches.
    func activitySectionAnchor(_ section: ActivitySection, tracker: ActivitySectionTracker) -> some View {
        self
            .id(section)
            .onGeometryChange(for: CGFloat.self) { $0.frame(in: .scrollView).minY } action: { top in
                tracker.update(section, top: top)
            }
    }
}

struct ActivitySectionBar: View {
    let sections: [ActivitySection]
    let tracker: ActivitySectionTracker
    let jump: (ActivitySection) -> Void

    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 2) {
                ForEach(sections) { section in
                    let on = tracker.active == section
                    Button { jump(section) } label: {
                        Text(section.title)
                            .font(.solanum(.label, weight: .medium))
                            .foregroundStyle(on ? Solanum.ink : Solanum.inkMuted)
                            .padding(.horizontal, 10)
                            .frame(minHeight: 24)
                            .background {
                                if on {
                                    RoundedRectangle(cornerRadius: 7)
                                        .fill(Solanum.segmentOn)
                                        .overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(Solanum.hairline))
                                }
                            }
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Jump to \(section.title)")
                    .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
        }
        .background(Solanum.page)
        .overlay(alignment: .bottom) { Rectangle().fill(Solanum.hairline).frame(height: 1) }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Sections")
    }
}

struct ActivitySidebar: View {
    @ObservedObject var model: NidusModel
    let sections: [ActivitySection]
    let tracker: ActivitySectionTracker
    let jump: (ActivitySection) -> Void

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 3) {
                    row("Search", icon: "magnifyingglass", action: model.openActivitySearch)
                        .help("Search activity (⌘F)")
                    row(model.workReviewTitle, icon: "checklist", action: model.openWorkReview)
                    Divider().padding(.vertical, 9)
                    ForEach(sections) { section in
                        row(section.title, icon: section.symbol, selected: (tracker.active ?? .overview) == section) {
                            jump(section)
                        }
                    }
                }
                .padding(12)
            }
            Divider()
            row("Activity settings", icon: "gearshape") { model.openSettings(.activity) }
                .padding(12)
        }
        .frame(width: 186)
        .background(.bar)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Activity sections")
    }

    private func row(_ title: String, icon: String, selected: Bool = false, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 9) {
                Image(systemName: icon)
                    .frame(width: 18)
                    .foregroundStyle(selected ? Solanum.clayText : Solanum.inkMuted)
                Text(title)
                    .lineLimit(1)
                    .font(.solanum(.body, weight: selected ? .semibold : .regular))
            }
            .foregroundStyle(selected ? Solanum.clayText : Solanum.ink)
            .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
            .padding(.horizontal, 9)
            .background(Solanum.clay.opacity(selected ? 0.12 : 0), in: RoundedRectangle(cornerRadius: 7))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
