//
//  ActivityRibbonZoom.swift
//  Nidus
//

import SwiftUI

/// Dates, rather than a scale and a pixel offset, keep a chosen interval
/// still when the day grows to include more activity or the window resizes.
struct ActivityRibbonViewport {
    static let minimum: TimeInterval = 5 * 60
    let bounds: DateInterval
    let visible: DateInterval
    var isZoomed: Bool { visible != bounds }

    /// At a light zoom the day still reads best as apps. Pages and documents
    /// get a block each only when this much time or less is on screen.
    static let pageDetail: TimeInterval = 3 * 3600
    var showsPages: Bool { isZoomed && visible.duration <= Self.pageDetail }

    init(span: DateInterval, events: [CalendarBandItem] = [], zoom: DateInterval? = nil) {
        bounds = events.reduce(span) { frame, item in
            DateInterval(start: min(frame.start, item.start), end: max(frame.end, item.end))
        }
        if let zoom { visible = Self.clamp(zoom, to: bounds) } else { visible = bounds }
    }

    private static func clamp(_ range: DateInterval, to bounds: DateInterval) -> DateInterval {
        let duration = min(bounds.duration, max(minimum, range.duration))
        if duration == bounds.duration { return bounds }
        let start = max(bounds.start, min(range.start, bounds.end.addingTimeInterval(-duration)))
        return DateInterval(start: start, duration: duration)
    }

    /// Where a date falls across the whole day, from 0 to 1.
    func fraction(of date: Date) -> Double {
        bounds.duration > 0 ? min(1, max(0, date.timeIntervalSince(bounds.start) / bounds.duration)) : 0
    }

    func containsTime(from start: Date, to end: Date) -> Bool {
        start < end && end > visible.start && start < visible.end
    }

    /// Preserve the date under the pointer, unless we reach a day edge.
    func scaled(by factor: Double, at fraction: Double = 0.5) -> DateInterval {
        guard factor.isFinite, factor > 0 else { return visible }
        let duration = min(bounds.duration, max(Self.minimum, visible.duration / factor))
        let offset = (visible.duration - duration) * min(1, max(0, fraction))
        return Self.clamp(DateInterval(start: visible.start.addingTimeInterval(offset), duration: duration), to: bounds)
    }

    func panned(by screens: Double) -> DateInterval {
        let start = visible.start.addingTimeInterval(visible.duration * screens)
        return Self.clamp(DateInterval(start: start, duration: visible.duration), to: bounds)
    }

    /// Place ticks on local clock boundaries. Iterate in elapsed minutes so a
    /// skipped or repeated hour doesn't move a tick off its actual position.
    func ticks(width: CGFloat, calendar: Calendar) -> [Date] {
        let steps = [1, 2, 5, 10, 15, 30, 60, 120, 180, 240, 360, 720]
        let spacing = visible.duration / 60 / max(1, floor(width / 80))
        let step = steps.first { Double($0) >= spacing } ?? 1440
        let hour = calendar.dateInterval(of: .hour, for: visible.start)?.start ?? visible.start
        var tick = hour
        var result: [Date] = []
        while tick <= visible.end {
            if tick >= visible.start, step < 60 || calendar.component(.hour, from: tick) % (step / 60) == 0 {
                result.append(tick)
            }
            tick = tick.addingTimeInterval(Double(min(60, step)) * 60)
        }
        return result
    }

    /// Labels at the ends sit flush with the track. One that would spill past
    /// an end, or crowd a flush one, is left out rather than moved off its time.
    static func labelPlacements(_ xs: [CGFloat], width: CGFloat, halfLabel: CGFloat) -> [ActivityTickPlacement] {
        var result = xs.map { x -> ActivityTickPlacement in
            if x <= 0.5 { return .leading }
            if x >= width - 0.5 { return .trailing }
            return x < halfLabel || x > width - halfLabel ? .hidden : .center
        }
        let room = halfLabel * 3 + 4
        let startsFlush = result.first == .leading, endsFlush = result.last == .trailing
        for index in result.indices where result[index] == .center {
            if (startsFlush && xs[index] < room) || (endsFlush && xs[index] > width - room) { result[index] = .hidden }
        }
        return result
    }
}

enum ActivityTickPlacement: Equatable { case leading, center, trailing, hidden }

struct ActivityRibbonZoomControls: View {
    let viewport: ActivityRibbonViewport
    let calendar: Calendar
    let colorByCategory: Binding<Bool>?
    let change: (DateInterval) -> Void

    var body: some View {
        HStack(spacing: 8) {
            ControlGroup {
                Button("Zoom out", systemImage: "minus.magnifyingglass") { change(viewport.scaled(by: 0.5)) }
                    .labelStyle(.iconOnly)
                    .help("Zoom out (−)")
                    .disabled(!viewport.isZoomed)
                Button("Fit") { change(viewport.bounds) }
                    .accessibilityLabel("Fit whole day")
                    .help("Fit whole day (0)")
                    .disabled(!viewport.isZoomed)
                Button("Zoom in", systemImage: "plus.magnifyingglass") { change(viewport.scaled(by: 2)) }
                    .labelStyle(.iconOnly)
                    .help("Zoom in (+), pinch, or Option-scroll over the timeline")
                    .disabled(viewport.visible.duration <= ActivityRibbonViewport.minimum)
            }
            .fixedSize()
            Text(ActivityCallout.timeRange(viewport.visible.start, viewport.visible.end, calendar: calendar))
                .foregroundStyle(Solanum.inkMuted)
                .monospacedDigit()
                .lineLimit(1)
            Spacer(minLength: 0)
            if let colorByCategory {
                Text("Color by")
                    .foregroundStyle(Solanum.inkMuted)
                Picker("Color by", selection: colorByCategory) {
                    Text("App").tag(false)
                    Text("Category").tag(true)
                }
                .pickerStyle(.segmented)
                .labelsHidden()
                .fixedSize()
                .accessibilityLabel("Color the day by")
            }
        }
        .controlSize(.small)
        .font(.solanum(.caption))
    }
}

/// The whole day in miniature, with the part on screen framed. Drag the
/// frame to move, or click elsewhere to center the view there.
struct ActivityRibbonScrubber: View {
    let viewport: ActivityRibbonViewport
    let ribbon: ActivityRibbon
    let calendar: Calendar
    let change: (DateInterval) -> Void

    @Environment(\.colorSchemeContrast) private var contrast
    /// Where in the frame it was grabbed, as a fraction of the day.
    @State private var grab: Double?

    var body: some View {
        let shown = viewport.visible, day = viewport.bounds
        HStack(spacing: 6) {
            Button("Earlier", systemImage: "chevron.left") { change(viewport.panned(by: -0.5)) }
                .disabled(shown.start <= day.start)
                .help("Show earlier activity (←)")
            overview
            Button("Later", systemImage: "chevron.right") { change(viewport.panned(by: 0.5)) }
                .disabled(shown.end >= day.end)
                .help("Show later activity (→)")
        }
        .buttonStyle(.borderless)
        .labelStyle(.iconOnly)
        .controlSize(.small)
        .tint(Solanum.clayText)
    }

    private var overview: some View {
        let shown = viewport.visible, day = viewport.bounds
        let lead = viewport.fraction(of: shown.start), trail = viewport.fraction(of: shown.end)
        return GeometryReader { proxy in
            let width = proxy.size.width
            Canvas { context, size in
                let shape = Path(roundedRect: CGRect(origin: .zero, size: size), cornerRadius: 4, style: .continuous)
                var strip = context
                strip.clip(to: shape)
                strip.fill(shape, with: .color(Solanum.track(contrast)))
                for block in ribbon.blocks {
                    let x = size.width * viewport.fraction(of: block.start), end = size.width * viewport.fraction(of: block.end)
                    strip.fill(Path(CGRect(x: x, y: 0, width: max(1, end - x), height: size.height)),
                               with: .color(ActivityInk.series(ribbon.tint(ofSeries: block.series))))
                }
                let frame = Self.frame(lead: lead, trail: trail, in: size)
                for rest in [CGRect(x: 0, y: 0, width: frame.minX, height: size.height),
                             CGRect(x: frame.maxX, y: 0, width: max(0, size.width - frame.maxX), height: size.height)] {
                    strip.fill(Path(rest), with: .color(Solanum.raised.opacity(0.7)))
                }
                context.stroke(Path(roundedRect: frame.insetBy(dx: 0.75, dy: 0.75), cornerRadius: 3.5, style: .continuous),
                               with: .color(Solanum.clayText), lineWidth: 1.5)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { value in
                    guard width > 0 else { return }
                    // Test the frame as drawn: at five minutes it is wider than the time it marks.
                    let start = value.startLocation.x, frame = Self.frame(lead: lead, trail: trail, in: proxy.size)
                    let held = grab ?? (start >= frame.minX && start <= frame.maxX ? start / width - lead : (trail - lead) / 2)
                    grab = held
                    change(DateInterval(start: day.start.addingTimeInterval((value.location.x / width - held) * day.duration),
                                        duration: shown.duration))
                }
                .onEnded { _ in grab = nil })
        }
        .frame(height: 14)
        .pointerStyle(grab == nil ? .grabIdle : .grabActive)
        .accessibilityElement()
        .accessibilityLabel("Time of day")
        .accessibilityValue(ActivityCallout.timeRange(shown.start, shown.end, calendar: calendar))
        .accessibilityAdjustableAction { direction in
            switch direction {
            case .increment: change(viewport.panned(by: 0.5))
            case .decrement: change(viewport.panned(by: -0.5))
            @unknown default: break
            }
        }
        .help("Drag the frame to move through the day, or click to jump there")
    }

    /// Wide enough to see and grab, even at five minutes of a long day.
    private static func frame(lead: Double, trail: Double, in size: CGSize) -> CGRect {
        let width = max(8, size.width * (trail - lead))
        let x = min(size.width * lead, size.width - width)
        return CGRect(x: max(0, x), y: 0, width: min(width, size.width), height: size.height)
    }
}

/// Listen only over the visible chart. Leave vertical scrolling to the page
/// and keep SwiftUI's existing buttons, hover and away clicks hit-testable.
struct ActivityRibbonScroll: NSViewRepresentable {
    let scroll: (NSEvent, Double) -> Bool

    final class Region: NSView {
        var monitor: Any?
        var scroll: ((NSEvent, Double) -> Bool)?

        override func hitTest(_ point: NSPoint) -> NSView? { nil }

        func handle(_ event: NSEvent) -> Bool {
            guard window != nil, event.window === window, !isHiddenOrHasHiddenAncestor, bounds.width > 0 else { return false }
            let point = convert(event.locationInWindow, from: nil)
            guard visibleRect.contains(point) else { return false }
            return scroll?(event, point.x / bounds.width) == true
        }
    }

    func makeNSView(context: Context) -> Region {
        let region = Region()
        region.monitor = NSEvent.addLocalMonitorForEvents(matching: .scrollWheel) { [weak region] event in
            let handled = MainActor.assumeIsolated { region?.handle(event) == true }
            return handled ? nil : event
        }
        return region
    }

    func updateNSView(_ nsView: Region, context: Context) { nsView.scroll = scroll }

    static func dismantleNSView(_ nsView: Region, coordinator: ()) {
        if let monitor = nsView.monitor { NSEvent.removeMonitor(monitor) }
    }
}
