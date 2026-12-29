// Shared by the app and the widget. This part of the dial needs no activity
// names, browsing details, or session identifiers.
import SwiftUI

struct ActivityFocusDialData: Sendable, Equatable {
    let day: DateInterval
    let work: [DateInterval]
    let focus: [DateInterval]
    /// May also include Work from records that kept totals alone.
    let workSeconds: TimeInterval

    /// An elapsed-time scale keeps both occurrences of a repeated hour, and
    /// gives a skipped hour no space. Midnight starts at twelve o'clock.
    func fraction(_ date: Date) -> Double {
        guard day.duration > 0 else { return 0 }
        return min(1, max(0, date.timeIntervalSince(day.start) / day.duration))
    }

    func hours(calendar: Calendar) -> [(date: Date, hour: Int)] {
        var ticks: [(Date, Int)] = []
        var time = day.start
        while time < day.end {
            ticks.append((time, calendar.component(.hour, from: time)))
            guard let end = calendar.dateInterval(of: .hour, for: time)?.end, end > time else { break }
            time = end
        }
        return ticks
    }
}

/// Drawing and hit testing share the same radii, including at widget sizes.
struct ActivityDialGeometry {
    enum Ring: CaseIterable { case work, focus }
    let diameter: CGFloat
    let center: CGPoint
    var numbered: Bool { diameter >= 160 }

    init(_ size: CGSize) {
        diameter = min(size.width, size.height)
        center = CGPoint(x: size.width / 2, y: size.height / 2)
    }

    func radius(_ ring: Ring) -> CGFloat {
        diameter * (ring == .work ? (numbered ? 0.35 : 0.412) : (numbered ? 0.275 : 0.32))
    }

    func width(_ ring: Ring) -> CGFloat {
        diameter * (ring == .work ? (numbered ? 0.072 : 0.088) : (numbered ? 0.05 : 0.064))
    }

    func hit(_ point: CGPoint) -> (ring: Ring, fraction: Double)? {
        let dx = point.x - center.x, dy = point.y - center.y
        let distance = hypot(dx, dy)
        guard distance > 0, diameter > 0 else { return nil }
        let ring: Ring = distance >= (radius(.work) + radius(.focus)) / 2 ? .work : .focus
        guard abs(distance - radius(ring)) <= width(ring) / 2 + 3 else { return nil }
        let turn = atan2(dx, -dy) / (2 * .pi)
        return (ring, turn < 0 ? turn + 1 : turn)
    }
}

struct ActivityFocusDialFace: View {
    let data: ActivityFocusDialData
    let workColor: Color
    let focusColor: Color
    var animated = false
    var calendar: Calendar = .current
    var highlight: (ring: ActivityDialGeometry.Ring, interval: DateInterval)?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var revealed = false

    var body: some View {
        ZStack {
            Canvas { context, size in
                let geometry = ActivityDialGeometry(size)
                for ring in ActivityDialGeometry.Ring.allCases {
                    let radius = geometry.radius(ring)
                    let box = CGRect(x: geometry.center.x - radius, y: geometry.center.y - radius,
                                     width: 2 * radius, height: 2 * radius)
                    context.stroke(Path(ellipseIn: box), with: .color(Solanum.track(contrast)), lineWidth: geometry.width(ring))
                }
                for tick in data.hours(calendar: calendar) {
                    let angle = data.fraction(tick.date) * 2 * Double.pi
                    let major = tick.hour.isMultiple(of: 3)
                    func point(_ radius: CGFloat) -> CGPoint {
                        CGPoint(x: geometry.center.x + sin(angle) * radius, y: geometry.center.y - cos(angle) * radius)
                    }
                    let inner = geometry.diameter * (geometry.numbered ? 0.40 : 0.47)
                    var mark = Path()
                    mark.move(to: point(inner))
                    mark.addLine(to: point(inner + geometry.diameter * (major ? 0.026 : 0.012)))
                    context.stroke(mark, with: .color(major ? Solanum.inkMuted : Solanum.strong), lineWidth: 1)
                    if major && geometry.numbered {
                        let label = Text(verbatim: String(format: "%02d", tick.hour))
                            .font(.solanum(.overline)).foregroundStyle(Solanum.inkMuted)
                        context.draw(label, at: point(geometry.diameter * 0.46))
                    }
                }
            }
            Canvas { context, size in
                let geometry = ActivityDialGeometry(size)
                for ring in ActivityDialGeometry.Ring.allCases {
                    let spans = ring == .work ? data.work : data.focus
                    let color = ring == .work ? workColor : focusColor
                    let radius = geometry.radius(ring)
                    func arc(_ span: DateInterval) -> Path {
                        var path = Path()
                        path.addArc(center: geometry.center, radius: radius,
                                    startAngle: .degrees(360 * data.fraction(span.start) - 90),
                                    endAngle: .degrees(360 * data.fraction(span.end) - 90), clockwise: false)
                        return path
                    }
                    var path = Path()
                    for span in spans { path.addPath(arc(span)) }
                    context.stroke(path, with: .color(color), lineWidth: geometry.width(ring))
                    if let highlight, highlight.ring == ring {
                        context.stroke(arc(highlight.interval), with: .color(Solanum.ink.opacity(0.2)), lineWidth: geometry.width(ring))
                    }
                }
            }
            .clipShape(Sweep(progress: !animated || reduceMotion || revealed ? 1 : 0))
        }
        .aspectRatio(1, contentMode: .fit)
        .onAppear {
            guard animated && !revealed else { return }
            if !reduceMotion {
                withAnimation(.easeInOut(duration: 0.85)) { revealed = true }
            } else { revealed = true }
        }
    }

    /// One clockwise pass, shared by both rings. The dial remains still on
    /// subsequent refreshes as new observations arrive.
    private struct Sweep: Shape {
        var progress: Double
        var animatableData: Double {
            get { progress }
            set { progress = newValue }
        }

        func path(in rect: CGRect) -> Path {
            if progress >= 1 { return Path(rect) }
            guard progress > 0 else { return Path() }
            let center = CGPoint(x: rect.midX, y: rect.midY)
            var path = Path()
            path.move(to: center)
            path.addArc(center: center, radius: max(rect.width, rect.height),
                        startAngle: .degrees(-90), endAngle: .degrees(360 * progress - 90), clockwise: false)
            path.closeSubpath()
            return path
        }
    }
}
