import SwiftUI

struct ActivityFocusDialView: View {
    let dial: ActivityFocusDial
    var calendar: Calendar = .current
    let openSession: (UUID) -> Void
    @State private var pointer: CGPoint?

    private let side: CGFloat = 252
    private var total: String { ActivityFocusDialCompact.time(dial.data.workSeconds) }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 28) {
                clock
                legend.frame(minWidth: 170, maxWidth: 265, alignment: .leading)
            }
            VStack(spacing: 12) { clock; legend }
        }
        .frame(maxWidth: .infinity)
    }

    private var clock: some View {
        let selected = pointer.flatMap(selection)
        return ActivityFocusDialFace(data: dial.data, workColor: Solanum.work, focusColor: Solanum.focus,
                                     animated: true, calendar: calendar,
                                     highlight: selected.map { ($0.ring, $0.piece.interval) })
            .frame(width: side, height: side)
            .overlay {
                VStack(spacing: 1) {
                    Text(verbatim: total).font(.solanumFigure).foregroundStyle(Solanum.ink)
                        .lineLimit(1).minimumScaleFactor(0.72)
                    Text("Work").font(.solanum(.label)).foregroundStyle(Solanum.inkMuted)
                }
                .frame(width: side * 0.44)
            }
            .contentShape(Circle())
            .onContinuousHover { phase in
                switch phase {
                case .active(let point):
                    // Keep the readout in place within one visit. Rebuild
                    // only when the highlighted interval or recap changes.
                    let next = selection(point)
                    if next != selected { pointer = next == nil ? nil : point }
                case .ended: pointer = nil
                }
            }
            .onTapGesture { point in
                if let id = selection(point)?.sessionID { openSession(id) }
            }
            .activityHoverCallout(selected.map(callout), at: pointer)
            .accessibilityElement(children: .contain)
            .accessibilityLabel("Focus Dial, \(total) of Work")
            .accessibilityChildren {
                ForEach(dial.work.indices, id: \.self) { index in
                    let piece = dial.work[index]
                    Rectangle().accessibilityLabel("Work, \(piece.name), \(range(piece.interval)), \(piece.detail)")
                }
                ForEach(dial.focus.indices, id: \.self) { index in
                    let piece = dial.focus[index]
                    let label = "\(piece.detail), \(piece.name), \(range(piece.interval))"
                    if let id = piece.sessionID {
                        Button(label) { openSession(id) }.accessibilityHint("Opens the session recap")
                    } else {
                        Rectangle().accessibilityLabel(label)
                    }
                }
            }
    }

    private var legend: some View {
        VStack(alignment: .leading, spacing: 14) {
            VStack(alignment: .leading, spacing: 4) {
                key("Work", ring: "Outer", color: Solanum.work)
                if let longest = dial.data.work.max(by: { $0.duration < $1.duration }) {
                    Text("Longest stretch · \(ActivityDuration.string(longest.duration))")
                    Text(verbatim: range(longest))
                } else if dial.data.workSeconds == 0 {
                    Text("No Work recorded in this view.")
                }
                if dial.unplacedWork > 0 {
                    Text("\(ActivityDuration.string(dial.unplacedWork)) of Work has no recorded clock times.")
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                key("Focus sessions", ring: "Inner", color: Solanum.focus)
                if dial.focus.isEmpty {
                    Text("No sessions in this view.")
                } else {
                    Text("\(dial.focus.count) \(dial.focus.count == 1 ? "session" : "sessions") · Includes pauses")
                }
            }
            if !dial.work.isEmpty || !dial.focus.isEmpty {
                Text(dial.focus.contains { $0.sessionID != nil }
                     ? "Hover for details. Click a session to open its recap." : "Hover for details.")
                    .font(.solanum(.caption))
            }
        }
        .font(.solanum(.label, weight: .regular))
        .foregroundStyle(Solanum.inkMuted)
        .fixedSize(horizontal: false, vertical: true)
    }

    private func key(_ label: String, ring: String, color: Color) -> some View {
        HStack(spacing: 6) {
            Circle().fill(color).frame(width: 8, height: 8)
            Text(ring)
            Text(label).font(.solanum(.label)).foregroundStyle(Solanum.ink)
        }
    }

    private struct Selection: Equatable {
        let ring: ActivityDialGeometry.Ring
        let piece: ActivityFocusDial.Piece
        let sessionID: UUID?
    }

    private func selection(_ point: CGPoint) -> Selection? {
        let geometry = ActivityDialGeometry(CGSize(width: side, height: side))
        guard let hit = geometry.hit(point) else { return nil }
        let day = dial.data.day
        let date = day.start.addingTimeInterval(day.duration * hit.fraction)
        let reach = 2 * day.duration / (2 * .pi * geometry.radius(hit.ring))
        guard let piece = dial.piece(at: date, ring: hit.ring, reach: reach) else { return nil }
        let session = hit.ring == .focus ? piece.sessionID : dial.piece(at: date, ring: .focus)?.sessionID
        return Selection(ring: hit.ring, piece: piece, sessionID: session)
    }

    private func callout(_ selected: Selection) -> ActivityCallout {
        let piece = selected.piece
        let row = ActivityCallout.Row(id: "visit", name: piece.name, value: ActivityDuration.string(piece.interval.duration),
                                      color: selected.ring == .work ? Solanum.work : Solanum.focus)
        let hint = selected.sessionID == nil ? "" : " · Click for recap"
        return ActivityCallout(title: range(piece.interval), rows: [row], footnote: piece.detail + hint)
    }

    private func range(_ span: DateInterval) -> String {
        if dial.data.day.duration == 86_400 {
            return ActivityCallout.timeRange(span.start, span.end, calendar: calendar)
        }
        // Distinguish repeated local times when clocks change.
        let formatter = DateFormatter()
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.setLocalizedDateFormatFromTemplate("jmmz")
        return formatter.string(from: span.start) + "–" + formatter.string(from: span.end)
    }
}
