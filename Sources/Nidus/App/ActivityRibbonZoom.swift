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
}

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

/// A native slider makes even a five-minute window easy to grab.
struct ActivityRibbonScrubber: View {
    let viewport: ActivityRibbonViewport
    let calendar: Calendar
    let change: (DateInterval) -> Void

    var body: some View {
        let shown = viewport.visible, day = viewport.bounds
        HStack(spacing: 6) {
            Button("Earlier", systemImage: "chevron.left") { change(viewport.panned(by: -0.5)) }
                .disabled(shown.start <= day.start)
                .help("Show earlier activity (←)")
            Slider(value: Binding(get: { shown.start.timeIntervalSince(day.start) }, set: {
                change(DateInterval(start: day.start.addingTimeInterval($0), duration: shown.duration))
            }), in: 0...max(0, day.duration - shown.duration)) {
                Text("Time of day")
            }
            .labelsHidden()
            .accessibilityValue(ActivityCallout.timeRange(shown.start, shown.end, calendar: calendar))
            .help("Move through the day, or drag the timeline")
            Button("Later", systemImage: "chevron.right") { change(viewport.panned(by: 0.5)) }
                .disabled(shown.end >= day.end)
                .help("Show later activity (→)")
        }
        .buttonStyle(.borderless)
        .labelStyle(.iconOnly)
        .controlSize(.small)
        .tint(Solanum.clayText)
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
