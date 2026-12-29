// The popover and desktop widgets share a center label and ring key.
import SwiftUI

struct ActivityFocusDialCompact: View {
    enum Layout { case face, beside, below }

    let data: ActivityFocusDialData
    let layout: Layout
    var fullColor = true
    var animated = false

    private var work: Color { fullColor ? Solanum.work : .primary }
    private var focus: Color { fullColor ? Solanum.focus : .primary.opacity(0.65) }
    private var ink: Color { fullColor ? Solanum.ink : .primary }
    private var muted: Color { fullColor ? Solanum.inkMuted : .secondary }

    var body: some View {
        Group {
            switch layout {
            case .face:
                face
            case .beside:
                HStack(spacing: 16) {
                    face
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Today").font(.solanum(.title)).foregroundStyle(ink)
                        key("Work", ring: "Outer", color: work)
                        key("Focus sessions", ring: "Inner", color: focus)
                        Text(note).font(.solanum(.caption)).foregroundStyle(muted)
                    }
                    .fixedSize(horizontal: true, vertical: false)
                }
            case .below:
                VStack(spacing: 8) {
                    face
                    HStack(spacing: 16) {
                        key("Work", ring: "Outer", color: work)
                        key("Focus sessions", ring: "Inner", color: focus)
                    }
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("Focus Dial, today")
        .accessibilityValue("Work \(Self.time(data.workSeconds)), outer ring. \(data.focus.isEmpty ? "No focus sessions" : "Focus sessions on the inner ring").")
    }

    private var note: String {
        if data.workSeconds == 0 { return "No Work yet today." }
        if data.work.isEmpty { return "Work times unavailable." }
        return "Midnight at the top"
    }

    private var face: some View {
        ActivityFocusDialFace(data: data, workColor: work, focusColor: focus, animated: animated)
            .overlay {
                GeometryReader { proxy in
                    let size = min(proxy.size.width, proxy.size.height)
                    VStack(spacing: 1) {
                        Text(verbatim: Self.time(data.workSeconds))
                            .font(size > 200 ? .solanumFigure : .solanumFigureSmall)
                            .lineLimit(1)
                            .minimumScaleFactor(0.6)
                            .foregroundStyle(ink)
                        Text("Work").font(.solanum(.caption)).foregroundStyle(muted)
                    }
                    .frame(width: size * 0.44)
                    .position(x: proxy.size.width / 2, y: proxy.size.height / 2)
                }
            }
    }

    private func key(_ label: String, ring: String, color: Color) -> some View {
        HStack(spacing: 5) {
            Circle().fill(color).frame(width: 7, height: 7)
            Text(ring).foregroundStyle(muted)
            Text(label).foregroundStyle(ink)
        }
        .font(.solanum(.label))
        .lineLimit(1)
    }

    static func time(_ seconds: TimeInterval) -> String {
        if seconds > 0, seconds < 60 { return "\(max(1, Int(seconds)))s" }
        let minutes = Int((seconds / 60).rounded())
        if minutes < 60 { return "\(minutes)m" }
        return minutes.isMultiple(of: 60) ? "\(minutes / 60)h" : "\(minutes / 60)h \(minutes % 60)m"
    }
}
