//
//  TodayPopoverPiece.swift
//  Nidus
//
//  The popover's lower half: today at a glance, under the Focus starter. It
//  holds its overview as view state, built when the popover opens and again
//  when the day's record changes, a session starts or ends, or a minute has
//  passed. The clock ticking every second does not touch it. Nothing here
//  outlives the popover: closing it releases the hosting tree.
//

import SwiftUI

extension NidusModel.Key {
    static let popoverFocusDial = "popoverFocusDial"
}

private enum TodayDisplay: Hashable {
    case list(ActivityListKind)
    case dial
}

struct TodayPopoverPiece: View {
    @ObservedObject var model: NidusModel
    @State private var overview: TodayOverview?
    /// Bumped on each rebuild, so the drawn content redraws only then.
    @State private var generation = 0
    @State private var display: TodayDisplay = .list(.apps)

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            header
            if let overview {
                switch overview.state {
                case .data, .empty:
                    TodayContent(overview: overview, generation: generation, display: display, choose: choose,
                                 model: model, counted: refresh)
                        .equatable()
                case .off:
                    HStack(spacing: NidusSpacing.sm) {
                        note("All-day tracking is off.")
                        Spacer(minLength: 0)
                        Button("Turn on", action: turnOn)
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                    }
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear {
            if model.preference(NidusModel.Key.popoverFocusDial, default: false) { display = .dial }
            refresh()
        }
        .onChange(of: refreshKey) { refresh() }
        // Cancelled by SwiftUI when the popover's tree goes.
        .task {
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(60))
                if Task.isCancelled { break }
                refresh()
            }
        }
    }

    /// One rebuild when the session ends and the break starts together.
    /// The model already forwards the controller's day changes.
    private struct RefreshKey: Equatable {
        let dayVersion: Int?
        let active, paused, onBreak: Bool
    }

    private var refreshKey: RefreshKey {
        RefreshKey(dayVersion: model.controller?.activityDayVersion, active: model.isActive,
                   paused: model.isPaused, onBreak: model.isOnBreak)
    }

    private func refresh() {
        overview = model.todayOverview()
        generation += 1
    }

    private func choose(_ next: TodayDisplay) {
        if (display == .dial) != (next == .dial) {
            model.setDisplayPreference(next == .dial, NidusModel.Key.popoverFocusDial)
        }
        display = next
    }

    private func turnOn() {
        // Tracking needs the history first; that is its own setting.
        guard model.recordsHistory else { return model.openStats() }
        model.activityTrackingEnabled = true
        model.activityAllDayEnabled = true
        refresh()
    }

    private func note(_ text: String) -> some View {
        Text(text)
            .font(.solanum(.label, weight: .regular))
            .foregroundStyle(Solanum.inkMuted)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: NidusSpacing.sm) {
                Overline("Today")
                if let week = model.botanicalWeek { FocusBotanicalStampRow(week: week) }
                Spacer(minLength: 0)
                Button(action: { model.openActivity() }) {
                    Label("Open Activity", systemImage: "arrow.up.right")
                        .labelStyle(TrailingIconLabelStyle())
                }
                .buttonStyle(.plain)
                .font(.solanum(.label))
                .foregroundStyle(Solanum.clayText)
                .help("Open Activity")
            }
            if let overview, overview.state == .data {
                Text(verbatim: Self.totals(overview))
                    .font(.solanum(.body, weight: .medium))
                    .foregroundStyle(Solanum.ink)
                    .lineLimit(1)
                    .padding(.leading, 2)
            }
            if let split = overview?.categorySplit, overview?.state == .data {
                CategorySplitLine(split: split)
                    .padding(.leading, 2)
            }
            if let target = overview?.target, overview?.state == .data {
                CategoryTargetLine(progress: target)
                    .padding(.leading, 2)
                    .padding(.top, 2)
            }
            if let allowance = overview?.allowance, overview?.state == .data {
                CategoryTargetLine(progress: allowance)
                    .padding(.leading, 2)
                    .padding(.top, 2)
            }
        }
    }

    /// "5h 12m · 1h 40m in focus · 30m away"; any part is left out when it is zero.
    static func totals(_ overview: TodayOverview) -> String {
        var parts: [String] = []
        if overview.atMac > 0 { parts.append(ActivityDuration.string(overview.atMac)) }
        if overview.focused > 0 { parts.append(ActivityDuration.string(overview.focused) + " in focus") }
        if overview.away > 0 { parts.append(ActivityDuration.string(overview.away) + " away") }
        return parts.joined(separator: " \u{00B7} ")
    }
}

/// "Work 3h 10m · AI 1h 05m · Messaging 40m · Other 12m", on one line. When
/// it does not fit, parts come off the end whole (Other first) rather than a
/// word being cut in half.
private struct CategorySplitLine: View {
    let split: CategorySplit

    var body: some View {
        ViewThatFits(in: .horizontal) {
            line(split.parts.count).fixedSize(horizontal: true, vertical: false)
            if split.parts.count > 3 { line(3).fixedSize(horizontal: true, vertical: false) }
            if split.parts.count > 2 { line(2).fixedSize(horizontal: true, vertical: false) }
            line(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .help(split.text())
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(split.text())
    }

    private func line(_ count: Int) -> some View {
        Text(verbatim: split.text(first: count))
            .font(.solanum(.label, weight: .regular))
            .foregroundStyle(Solanum.inkMuted)
            .lineLimit(1)
            .truncationMode(.tail)
    }
}

private struct TrailingIconLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 3) {
            configuration.title
            configuration.icon.font(.solanum(.caption, weight: .semibold))
        }
    }
}

/// The ribbon and top three, or the dial. Equatable on `generation` and the
/// chosen display, so the once-a-second redraws of the popover pass it by.
private struct TodayContent: View, Equatable {
    let overview: TodayOverview
    let generation: Int
    let display: TodayDisplay
    let choose: @MainActor (TodayDisplay) -> Void
    let model: NidusModel
    /// Rebuilds the overview after a row is counted as something else.
    let counted: () -> Void

    nonisolated static func == (a: TodayContent, b: TodayContent) -> Bool {
        a.generation == b.generation && a.display == b.display
    }

    /// Three rows of `rowHeight`, kept as the least height so choosing a
    /// list with fewer rows does not move what is below.
    private static let rowHeight: CGFloat = 24

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Picker("Show today", selection: Binding(get: { display }, set: { choose($0) })) {
                ForEach(ActivityListKind.popoverKinds) { Text($0.title).tag(TodayDisplay.list($0)) }
                Text("Focus Dial").tag(TodayDisplay.dial)
            }
            .pickerStyle(.segmented)
            .controlSize(.mini)
            .labelsHidden()
            .fixedSize()
            .accessibilityLabel("Show today")
            switch display {
            case .dial:
                ActivityFocusDialCompact(data: overview.dial, layout: .beside, animated: true)
                    .frame(maxWidth: .infinity)
                    .frame(height: 166)
            case .list(let kind):
                if overview.state == .empty {
                    Text("Nothing counted yet today.")
                        .font(.solanum(.label, weight: .regular))
                        .foregroundStyle(Solanum.inkMuted)
                } else {
                    ActivityDayRibbon(ribbon: overview.ribbon, openSession: { model.openActivity(sessionID: $0) }, compact: true)
                    list(kind)
                }
            }
        }
    }

    private func list(_ kind: ActivityListKind) -> some View {
        let rows = overview.rows(kind)
        return VStack(alignment: .leading, spacing: 0) {
            if rows.isEmpty {
                Text(Self.emptyNote(kind))
                    .font(.solanum(.label, weight: .regular))
                    .foregroundStyle(Solanum.inkMuted)
                    .frame(height: Self.rowHeight, alignment: .leading)
            } else {
                ForEach(rows) { row in
                    TodayRankRow(item: row, maximum: overview.maximum(for: kind), tint: kind.tint,
                                 target: kind == .apps ? .app(row.id) : row.reopenTarget,
                                 close: { model.menuBarItem?.closePopover() })
                        .frame(height: Self.rowHeight)
                        .activityCountAs(model: model, target: ActivityCountTarget(rank: row, kind: kind), counted: counted)
                }
            }
        }
        .frame(maxWidth: .infinity, minHeight: Self.rowHeight * CGFloat(TodayOverview.rowLimit), alignment: .topLeading)
    }

    static func emptyNote(_ kind: ActivityListKind) -> String {
        switch kind {
        case .apps: return "No apps counted yet."
        case .websites: return "No websites counted yet."
        case .documents: return "No documents counted yet."
        case .categories: return "Nothing counted yet."
        }
    }
}

/// A name, its time and a thin share of the longest. A row with somewhere
/// to go reopens it and lets the popover close.
private struct TodayRankRow: View {
    let item: ActivityRank
    let maximum: TimeInterval
    let tint: Color
    let target: ActivityReopen?
    let close: () -> Void
    @State private var hovering = false

    var body: some View {
        if let target {
            Button {
                target.perform()
                close()
            } label: { content.contentShape(Rectangle()) }
                .buttonStyle(.plain)
                .onHover { hovering = $0 }
                .help(item.url == nil && item.appID == nil ? "" : (target.isPage ? "Open again" : "Open the app"))
                .accessibilityHint(target.isPage ? "Opens the page" : "Opens the app")
        } else {
            content
        }
    }

    private var content: some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(spacing: 8) {
                Text(verbatim: item.name)
                    .font(.solanum(.label))
                    .foregroundStyle(Solanum.ink)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 8)
                if target != nil {
                    Image(systemName: "arrow.up.right")
                        .font(.solanum(.caption, weight: .semibold))
                        .foregroundStyle(Solanum.clayText)
                        .opacity(hovering ? 1 : 0)
                        .accessibilityHidden(true)
                }
                Text(ActivityDuration.string(item.seconds))
                    .font(.solanum(.caption, weight: .medium, design: .rounded))
                    .foregroundStyle(Solanum.inkMuted)
                    .monospacedDigit()
            }
            SolanumMagnitudeBar(fraction: item.seconds / max(1, maximum), color: tint)
        }
        .frame(maxHeight: .infinity, alignment: .center)
        .accessibilityElement(children: .combine)
    }
}

private extension ActivityReopen {
    var isPage: Bool { if case .page = self { return true } else { return false } }
}
