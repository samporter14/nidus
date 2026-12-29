//
//  ActivityDayRibbon.swift
//  Nidus
//
//  One day to clock scale. Empty track is time nothing was counted: away,
//  idle or asleep. A day can hold hundreds of stretches, so they are drawn
//  in one Canvas, and offered to VoiceOver one by one.
//

import SwiftUI

struct ActivityDayRibbon: View {
    let ribbon: ActivityRibbon
    var calendar: Calendar = .current
    let openSession: (UUID) -> Void
    /// The popover's small ribbon: a thin track, bars without names, one axis
    /// row, and no legend. Hover details come in the shared callout.
    var compact = false
    /// The calendar's events over the ribbon. Never in the compact one.
    var calendarBand: CalendarBandState = .hidden
    /// Labelling time away by clicking the ribbon; nil where it isn't offered.
    var awayActions: ActivityAwayActions?
    /// The day's stretches, for what was in front during an event. Read
    /// only while an event is hovered.
    var stretches: [FocusActivitySegment] = []
    var now: Date = Date()
    var colorByCategory: Binding<Bool>? = nil
    var editVisit: ((Date) -> Void)?
    @State private var pointedTime: Date?

    /// nil fits the whole day, including activity that comes in later.
    @State var zoom: DateInterval? = nil
    @GestureState private var preview: DateInterval?

    @State private var hovered: ActivityRibbon.Block?
    @State private var hoveredFocus: ActivityRibbon.Focus?
    @State private var hoveredEvent: CalendarBandItem?
    @State private var hoveredAway: ActivityRibbon.Away?
    @State private var hoveredGap: DateInterval?
    @State private var labelling: ActivityAwayTarget?
    @State private var labellingX: CGFloat = 0
    @State private var pointer: CGPoint?
    @State private var width: CGFloat = 0
    @Environment(\.colorSchemeContrast) private var contrast

    private static let space = "ribbon"

    private var trackHeight: CGFloat { compact ? 16 : 26 }
    /// Hover finds a stretch within this many points, however narrow it is.
    private let hoverReach: CGFloat = 3
    /// Narrower than this, a focus bar has no room for its name.
    private let nameWidth: CGFloat = 58
    private let barHeight: CGFloat = 5
    private var stripHeight: CGFloat { compact ? 2 : 3 }

    var body: some View {
        if compact { compactBody } else { fullBody }
    }

    /// One row of 12pt under the track: where the day starts and "now".
    private var compactBody: some View {
        VStack(alignment: .leading, spacing: 4) {
            focusBars(ribbon)
            if ribbon.trackIsEmpty {
                // Too small for a line over the track: the faint track, then
                // the line under it, in the axis's place.
                track(ribbon).opacity(0.35).accessibilityHidden(true)
                Text(Self.emptyMessage)
                    .font(.solanum(.caption))
                    .foregroundStyle(Solanum.inkMuted)
            } else {
            VStack(alignment: .leading, spacing: 4) {
                track(ribbon)
                HStack {
                    Text(verbatim: ribbon.span.start.formatted(date: .omitted, time: .shortened))
                    Spacer(minLength: 0)
                    Text(verbatim: abs(ribbon.span.end.timeIntervalSinceNow) < 600
                         ? "now" : ribbon.span.end.formatted(date: .omitted, time: .shortened))
                }
                .font(.solanum(.caption))
                .foregroundStyle(Solanum.inkMuted)
                .frame(maxWidth: .infinity, minHeight: 12, maxHeight: 12, alignment: .leading)
                .accessibilityHidden(true)
            }
            }
        }
        .coordinateSpace(name: Self.space)
        .activityHoverCallout(callout, at: pointer)
        .zIndex(callout == nil ? 0 : 1)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    static let emptyMessage = "The timeline appears once something is counted"

    private var viewport: ActivityRibbonViewport {
        let events: [CalendarBandItem]
        if case .events(let items) = calendarBand { events = items } else { events = [] }
        return ActivityRibbonViewport(span: ribbon.span, events: events, zoom: zoom)
    }

    private func show(_ range: DateInterval) {
        zoom = range == viewport.bounds ? nil : range
    }

    private var fullBody: some View {
        let base = viewport
        let view = ActivityRibbonViewport(span: base.bounds, zoom: preview ?? zoom)
        let shown = ribbon.showing(view)
        return VStack(alignment: .leading, spacing: 7) {
            ActivityRibbonZoomControls(viewport: view, calendar: calendar, colorByCategory: colorByCategory, change: show)
            VStack(alignment: .leading, spacing: 5) {
                calendarStrip(shown, view)
                focusBars(shown, detailed: view.isZoomed)
                VStack(alignment: .leading, spacing: 5) {
                    track(shown, detailed: view.showsPages)
                        .focusable()
                        // A click focuses it for the keys; only keyboard navigation needs the ring.
                        .focusEffectDisabled(!NSApplication.shared.isFullKeyboardAccessEnabled)
                        .accessibilityValue(ActivityCallout.timeRange(shown.span.start, shown.span.end, calendar: calendar))
                        .accessibilityHint("Plus and minus zoom, left and right move through the day, zero fits the whole day")
                        .accessibilityAction(named: "Zoom in") { show(base.scaled(by: 2)) }
                        .accessibilityAction(named: "Zoom out") { show(base.scaled(by: 0.5)) }
                        .accessibilityAction(named: "Fit whole day") { show(base.bounds) }
                    axis(shown, view)
                }
                .chartEmptyState(ribbon.trackIsEmpty, Self.emptyMessage)
            }
            .contentShape(Rectangle())
            .background(ActivityRibbonScroll(scroll: scroll))
            .simultaneousGesture(MagnifyGesture()
                .updating($preview) { value, state, _ in
                    state = base.scaled(by: value.magnification, at: value.startAnchor.x)
                }
                .onEnded { show(base.scaled(by: $0.magnification, at: $0.startAnchor.x)) })
            .simultaneousGesture(DragGesture(minimumDistance: 5)
                .updating($preview) { value, state, _ in
                    state = base.panned(by: -value.translation.width / max(1, width))
                }
                .onEnded { show(base.panned(by: -$0.translation.width / max(1, width))) })
            if view.isZoomed {
                ActivityRibbonScrubber(viewport: view, ribbon: ribbon, calendar: calendar, change: show)
            }
            legend(zoomed: view.isZoomed)
        }
        .onKeyPress(keys: ["+", "=", "-", "0", .leftArrow, .rightArrow]) { press in
            guard press.modifiers.intersection([.command, .option, .control]).isEmpty else { return .ignored }
            switch press.key {
            case "+", "=": show(base.scaled(by: 2))
            case "-": show(base.scaled(by: 0.5))
            case "0": show(base.bounds)
            case .leftArrow: show(base.panned(by: -0.5))
            case .rightArrow: show(base.panned(by: 0.5))
            default: return .ignored
            }
            return .handled
        }
        .onChange(of: view.visible) {
            pointer = nil
            hovered = nil
            hoveredFocus = nil
            hoveredEvent = nil
            hoveredAway = nil
            hoveredGap = nil
            labelling = nil
        }
        .coordinateSpace(name: Self.space)
        .activityHoverCallout(callout, at: pointer)
        .zIndex(callout == nil ? 0 : 1)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
    }

    private func scroll(_ event: NSEvent, at fraction: Double) -> Bool {
        let dx = event.scrollingDeltaX, dy = event.scrollingDeltaY
        let scale = event.hasPreciseScrollingDeltas ? 1.0 : 16.0
        if event.modifierFlags.contains(.option), dy != 0 {
            show(viewport.scaled(by: exp(dy * scale / 160), at: fraction))
        } else if abs(dx) > abs(dy), viewport.isZoomed {
            show(viewport.panned(by: -dx * scale / max(1, width)))
        } else {
            return false
        }
        return true
    }

    private func barWidth(_ bar: ActivityRibbon.Focus, on ribbon: ActivityRibbon, in total: CGFloat) -> CGFloat {
        max(6, total * (ribbon.position(of: bar.end) - ribbon.position(of: bar.start)))
    }

    /// Room for names only when one of them fits.
    private func focusHeight(_ ribbon: ActivityRibbon) -> CGFloat {
        if ribbon.focus.isEmpty { return 0 }
        if compact { return barHeight }
        return ribbon.focus.contains { barWidth($0, on: ribbon, in: width) >= nameWidth } ? 22 : barHeight
    }

    /// What the pointer is over, for the shared hover callout.
    private var callout: ActivityCallout? {
        if let hoveredEvent { return Self.callout(of: hoveredEvent, ribbon: ribbon, stretches: stretches, now: now) }
        if let hoveredAway {
            return ActivityCallout(title: hoveredAway.hoverText, rows: [],
                                   footnote: awayActions == nil ? "Away from the Mac" : "Away from the Mac \u{00B7} click to change")
        }
        if let hoveredGap {
            return ActivityCallout(title: ActivityCallout.timeRange(hoveredGap.start, hoveredGap.end, calendar: calendar), rows: [],
                                   footnote: "Click to say where you were")
        }
        if let hoveredFocus {
            return ActivityCallout(
                title: ActivityCallout.timeRange(hoveredFocus.start, hoveredFocus.end, calendar: calendar),
                rows: [.init(id: hoveredFocus.id, name: hoveredFocus.name,
                             value: ActivityDuration.string(hoveredFocus.end.timeIntervalSince(hoveredFocus.start)),
                             color: Solanum.focus)],
                footnote: "Focus session")
        }
        guard let hovered else { return nil }
        return Self.callout(of: hovered, color: ActivityInk.series(ribbon.tint(ofSeries: hovered.series)), calendar: calendar)
    }

    /// An event's hover: its title and time, and what happened during it.
    static func callout(of event: CalendarBandItem, ribbon: ActivityRibbon, stretches: [FocusActivitySegment],
                        now: Date) -> ActivityCallout {
        let during = CalendarBand.during(DateInterval(start: event.start, end: max(event.start, event.end)),
                                         stretches: stretches, away: ribbon.away.map { ($0.name, $0.interval) }, now: now)
        return ActivityCallout(title: CalendarBand.hoverText(event), rows: [], footnote: during)
    }

    static func callout(of block: ActivityRibbon.Block, color: Color, calendar: Calendar = .current) -> ActivityCallout {
        ActivityCallout(
            title: ActivityCallout.timeRange(block.start, block.end, calendar: calendar),
            rows: [.init(id: block.id, name: block.name, value: ActivityDuration.string(block.seconds), color: color)],
            footnote: [block.detail, block.absorbedNote].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " \u{00B7} ").nilIfEmpty)
    }

    static func description(of block: ActivityRibbon.Block) -> String {
        let times = block.start.formatted(date: .omitted, time: .shortened) + "–" + block.end.formatted(date: .omitted, time: .shortened)
        return ([times, block.name, block.detail].compactMap { $0 } + [ActivityDuration.string(block.seconds), block.absorbedNote].compactMap { $0 })
            .joined(separator: " · ")
    }

    /// The calendar band, or its one button before access was asked for.
    @ViewBuilder
    private func calendarStrip(_ ribbon: ActivityRibbon, _ viewport: ActivityRibbonViewport) -> some View {
        switch calendarBand {
        case .hidden:
            EmptyView()
        case .allow(let allow):
            ActivityCalendarAllowButton(action: allow)
        case .events(let items):
            let visible = items.filter { viewport.containsTime(from: $0.start, to: $0.end) }
            ActivityCalendarBandStrip(ribbon: ribbon, items: visible, hover: { item, point in
                hoveredEvent = item
                if item != nil {
                    hovered = nil
                    hoveredFocus = nil
                    hoveredAway = nil
                    hoveredGap = nil
                    pointer = point
                } else if hoveredFocus == nil, hovered == nil {
                    pointer = nil
                }
            }, space: Self.space)
            .frame(height: ActivityCalendarBandStrip.height(of: items), alignment: .top)
        }
    }

    private func focusBars(_ ribbon: ActivityRibbon, detailed: Bool = false) -> some View {
        // Keep the track under the pointer as a session enters or leaves the view.
        let focusHeight = detailed && !self.ribbon.focus.isEmpty ? 22 : focusHeight(ribbon)
        return GeometryReader { proxy in
            ForEach(ribbon.focus) { bar in
                let x = proxy.size.width * ribbon.position(of: bar.start)
                let width = barWidth(bar, on: ribbon, in: proxy.size.width)
                Button {
                    if let id = bar.sessionID { openSession(id) }
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Spacer(minLength: 0)
                        if !compact, width >= nameWidth {
                            Text(verbatim: bar.name)
                                .font(.solanum(.caption))
                                .foregroundStyle(Solanum.clayText)
                                .lineLimit(1)
                        }
                        Capsule().fill(Solanum.focus).frame(height: barHeight)
                    }
                    .frame(width: width, height: focusHeight, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(bar.sessionID == nil)
                .offset(x: min(x, max(0, proxy.size.width - width)))
                .help(bar.name)
                .onContinuousHover(coordinateSpace: .named(Self.space)) { phase in
                    switch phase {
                    case .active(let point):
                        hoveredFocus = bar
                        hovered = nil
                        hoveredEvent = nil
                        hoveredAway = nil
                        hoveredGap = nil
                        pointer = point
                    case .ended:
                        if hoveredFocus == bar { hoveredFocus = nil; pointer = nil }
                    }
                }
                .accessibilityLabel("Focus session, \(bar.name), \(bar.start.formatted(date: .omitted, time: .shortened)) to \(bar.end.formatted(date: .omitted, time: .shortened))")
                .accessibilityHint(bar.sessionID == nil ? "Still running" : "Opens the session recap")
            }
        }
        .frame(height: focusHeight)
    }

    private func track(_ ribbon: ActivityRibbon, detailed: Bool = false) -> some View {
        GeometryReader { proxy in
            Canvas { context, size in
                let shape = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: Solanum.frameRadius, style: .continuous)
                context.fill(shape, with: .color(Solanum.track(contrast)))
                context.clip(to: shape)
                // One series a pixel column (ActivityRibbonColumns).
                let spans = ribbon.blocks.map { block in
                    (from: size.width * ribbon.position(of: block.start), to: size.width * ribbon.position(of: block.end),
                     series: block.series)
                }
                for run in ActivityRibbonColumns.runs(spans, width: size.width) {
                    let rect = CGRect(x: CGFloat(run.x), y: 0, width: CGFloat(run.width), height: size.height)
                    context.fill(Path(rect), with: .color(ActivityInk.series(ribbon.tint(ofSeries: run.series))))
                }
                for block in ribbon.blocks {
                    if detailed, block.start > ribbon.span.start {
                        let frame = ribbon.frame(of: block, in: size)
                        if frame.width >= 4 {
                            context.fill(Path(CGRect(x: frame.minX, y: 0, width: 1, height: size.height)), with: .color(Solanum.raised))
                        }
                    }
                    for strip in block.absorbed where strip.end > ribbon.span.start && strip.start < ribbon.span.end {
                        let rect = ribbon.frame(of: strip, in: size, stripHeight: stripHeight)
                        // A hairline over it, so a color shared with the block still shows.
                        context.fill(Path(rect.insetBy(dx: 0, dy: -0.5).offsetBy(dx: 0, dy: -0.5)), with: .color(Solanum.raised))
                        context.fill(Path(rect), with: .color(ActivityInk.series(ribbon.tint(ofSeries: strip.series))))
                    }
                }
                for item in ribbon.away {
                    let rect = ribbon.frame(from: item.start, to: item.end, in: size)
                    ActivityAwayHatch.draw(context, in: rect, color: ActivityInk.series(item.tint ?? ActivityTint.quiet))
                }
                if let hovered {
                    let rect = ribbon.frame(of: hovered, in: size)
                    context.fill(Path(rect), with: .color(Solanum.ink.opacity(0.18)))
                }
                if let hoveredAway {
                    context.fill(Path(ribbon.frame(from: hoveredAway.start, to: hoveredAway.end, in: size)), with: .color(Solanum.ink.opacity(0.14)))
                }
                if contrast == .increased {
                    context.stroke(shape, with: .color(Solanum.edge(contrast)), lineWidth: 1)
                }
            }
            .overlay(alignment: .leading) {
                if detailed { pageNames(ribbon, in: proxy.size) }
            }
            .contentShape(Rectangle())
            .onContinuousHover(coordinateSpace: .named(Self.space)) { phase in
                switch phase {
                case .active(let point):
                    let width = max(1, proxy.size.width)
                    let fraction = Double(point.x / width)
                    hoveredFocus = nil
                    hoveredEvent = nil
                    if editVisit != nil { pointedTime = ribbon.date(at: fraction) }
                    let reach = Double(hoverReach / width)
                    let away = compact ? nil : ribbon.away(at: fraction, reach: 0)
                    hovered = away == nil ? ribbon.block(at: fraction, reach: reach) : nil
                    hoveredAway = hovered == nil ? (away ?? ribbon.away(at: fraction, reach: reach)) : nil
                    hoveredGap = hovered == nil && hoveredAway == nil ? awayActions?.gapAt(ribbon.date(at: fraction)) : nil
                    pointer = hovered == nil && hoveredAway == nil && hoveredGap == nil ? nil : point
                case .ended:
                    hovered = nil
                    hoveredAway = nil
                    hoveredGap = nil
                    pointer = nil
                }
            }
            .contextMenu {
                if let editVisit, let date = pointedTime {
                    Button("Just This Visit…", systemImage: "clock.badge.checkmark") { editVisit(date) }
                }
            }
            .onTapGesture { point in
                guard let awayActions else { return }
                let fraction = Double(point.x / max(1, proxy.size.width))
                let found: ActivityAwayTarget?
                if let item = ribbon.away(at: fraction, reach: 0) {
                    found = ActivityAwayTarget(interval: item.interval, entryID: item.id, entryName: item.name)
                } else if ribbon.block(at: fraction, reach: 0) == nil,
                          let gap = awayActions.gapAt(ribbon.date(at: fraction)) {
                    found = ActivityAwayTarget(interval: gap)
                } else {
                    found = nil
                }
                labellingX = point.x
                labelling = found
            }
            .popover(item: $labelling, attachmentAnchor: .rect(.rect(CGRect(x: labellingX, y: 0, width: 1, height: trackHeight))),
                     arrowEdge: .bottom) { target in
                if let awayActions {
                    ActivityAwayChips(target: target, labels: awayActions.labels, choose: { label in
                        awayActions.label(target.interval, label)
                        labelling = nil
                    }, remove: {
                        if let id = target.entryID { awayActions.remove(id) }
                        labelling = nil
                    })
                }
            }
        }
        .frame(height: trackHeight)
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Day timeline")
        .accessibilityChildren {
            ForEach(ribbon.blocks) { block in
                Rectangle().accessibilityLabel(Self.description(of: block))
            }
            ForEach(ribbon.away) { item in
                Rectangle().accessibilityLabel("Away, \(item.hoverText)")
            }
        }
    }

    /// Show titles only when there's room. The full title and duration
    /// remain available through the callout and VoiceOver at any width.
    private func pageNames(_ ribbon: ActivityRibbon, in size: CGSize) -> some View {
        ZStack(alignment: .leading) {
            ForEach(ribbon.labelledBlocks(in: size, minimumWidth: nameWidth)) { block in
                let rect = ribbon.frame(of: block, in: size)
                Text(verbatim: block.pageTitle ?? block.name)
                    .font(.solanum(.caption, weight: .medium))
                    .lineLimit(1)
                    .truncationMode(.middle)
                    .foregroundStyle(Solanum.ink)
                    .padding(.horizontal, 4)
                    .padding(.vertical, 1)
                    .background(Solanum.raised.opacity(0.9), in: .rect(cornerRadius: 3))
                    .frame(width: rect.width - 10, alignment: .leading)
                    .offset(x: rect.minX + 5)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private func axis(_ ribbon: ActivityRibbon, _ viewport: ActivityRibbonViewport) -> some View {
        GeometryReader { proxy in
            let ticks = viewport.ticks(width: proxy.size.width, calendar: calendar)
            let xs: [CGFloat] = ticks.map { proxy.size.width * CGFloat(ribbon.position(of: $0)) }
            let places = ActivityRibbonViewport.labelPlacements(xs, width: proxy.size.width, halfLabel: viewport.isZoomed ? 26 : 20)
            let hour = Date.FormatStyle(calendar: calendar, timeZone: calendar.timeZone).hour()
            ForEach(Array(ticks.enumerated()), id: \.element) { index, tick in
                let wholeHour = calendar.component(.minute, from: tick) == 0 && !viewport.isZoomed
                let label = Text(tick.formatted(wholeHour ? hour : hour.minute()))
                    .font(.solanum(.caption, weight: .medium))
                    .foregroundStyle(Solanum.inkFaint)
                    .fixedSize()
                switch places[index] {
                case .leading: label.frame(width: proxy.size.width, height: 12, alignment: .leading)
                case .trailing: label.frame(width: proxy.size.width, height: 12, alignment: .trailing)
                case .center: label.position(x: xs[index], y: 6)
                case .hidden: EmptyView()
                }
            }
        }
        .frame(height: 14)
        .accessibilityHidden(true)
    }

    /// Every entry at full size; what doesn't fit goes to a second line.
    private func legend(zoomed: Bool) -> some View {
        FlowLayout(spacing: 13, lineSpacing: 4) {
            if zoomed, !ribbon.series.isEmpty {
                Text("Day totals").foregroundStyle(Solanum.inkMuted)
            }
            ForEach(Array(ribbon.series.enumerated()), id: \.element.id) { index, item in
                ActivityLegend(color: ActivityInk.series(ribbon.tint(ofSeries: index)), title: "\(item.name)  \(ActivityDuration.string(item.seconds))")
                    .lineLimit(1)
            }
            if !ribbon.away.isEmpty {
                HStack(spacing: 4) {
                    ActivityAwaySwatch()
                    Text("Time away").foregroundStyle(Solanum.inkMuted)
                }
                .accessibilityElement(children: .combine)
            }
        }
        .font(.solanum(.caption))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.top, 3)
    }
}

private extension String {
    var nilIfEmpty: String? { isEmpty ? nil : self }
}

extension ActivityRibbon {
    /// Day and session records can overlap. Match the first-hit rule used for
    /// hovering and reserve space for one name at a time, without hiding data.
    func labelledBlocks(in size: CGSize, minimumWidth: CGFloat) -> [Block] {
        var right: CGFloat = 0
        return blocks.filter { block in
            let rect = frame(of: block, in: size)
            guard rect.width >= minimumWidth, rect.minX >= right else { return false }
            right = rect.maxX
            return true
        }
    }
}

private extension ActivityRibbon {
    func frame(of block: ActivityRibbon.Block, in size: CGSize) -> CGRect {
        frame(from: block.start, to: block.end, in: size)
    }

    func frame(from start: Date, to end: Date, in size: CGSize) -> CGRect {
        let x = size.width * position(of: start)
        let right = size.width * position(of: end)
        return CGRect(x: x, y: 0, width: max(1, right - x), height: size.height)
    }

    func frame(of strip: ActivityRibbon.Absorbed, in size: CGSize, stripHeight: CGFloat) -> CGRect {
        let x = size.width * position(of: strip.start)
        let end = size.width * position(of: strip.end)
        return CGRect(x: x, y: size.height - stripHeight, width: max(1, end - x), height: stripHeight)
    }
}
