//
//  ActivityAwayViews.swift
//  Nidus
//
//  The pieces of the Activity day view that speak of time away from the Mac:
//  the chips that label a gap (or change a label), the hatched swatch, the
//  "Away from the Mac" list, and the day's one-line highlight. All take
//  plain values, so a render needs no recorder.
//

import SwiftUI

/// What the ribbon can do about time away on the day it shows.
struct ActivityAwayActions {
    var labels: [AwayLabel]
    /// The empty gap (at least `ActivityAway.laterMinimum`) around a moment,
    /// or nil when the moment is in recorded or labelled time, or isn't one
    /// that can be labelled (later than now).
    var gapAt: (Date) -> DateInterval?
    /// Labels an interval; it clips to the gaps itself.
    var label: (DateInterval, AwayLabel) -> Void
    /// Removes a labelled entry by its id.
    var remove: (String) -> Void
}

/// Where a click on the ribbon landed, and so what the chips will do.
struct ActivityAwayTarget: Identifiable, Equatable {
    let id = UUID()
    var interval: DateInterval
    /// The entry clicked, when it was labelled already.
    var entryID: String?
    var entryName: String?

    /// "Away 47m · 10:12–10:59 AM", or the label's name when there is one.
    var title: String {
        let times = ActivityCallout.timeRange(interval.start, interval.end)
        return [entryName ?? "Away", ActivityDuration.string(interval.duration), times].joined(separator: " \u{00B7} ")
    }
}

/// The label chips in a popover: one line each, with its symbol.
struct ActivityAwayChips: View {
    let target: ActivityAwayTarget
    let labels: [AwayLabel]
    let choose: (AwayLabel) -> Void
    let remove: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(verbatim: target.title)
                .font(.solanum(.caption))
                .foregroundStyle(Solanum.inkMuted)
                .padding(.bottom, 4)
            ForEach(labels) { label in
                Button { choose(label) } label: {
                    HStack(spacing: 7) {
                        Image(systemName: label.symbol)
                            .frame(width: 16)
                            .foregroundStyle(Solanum.clayText)
                        Text(verbatim: label.name)
                            .foregroundStyle(Solanum.ink)
                        Spacer(minLength: 8)
                        if target.entryID != nil, label.name == target.entryName {
                            Image(systemName: "checkmark").foregroundStyle(Solanum.inkMuted)
                        }
                    }
                    .font(.solanum(.label))
                    .padding(.vertical, 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            if target.entryID != nil {
                Divider().padding(.vertical, 3)
                Button(action: remove) {
                    Text("Remove label")
                        .font(.solanum(.label))
                        .foregroundStyle(Solanum.clayText)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(12)
        .frame(minWidth: 190, alignment: .leading)
    }
}

/// Diagonal stripes over a tint: how time away is told from recorded time.
enum ActivityAwayHatch {
    static let spacing: CGFloat = 5

    /// Draws labelled time into `rect`: the tint at low strength, then stripes.
    static func draw(_ context: GraphicsContext, in rect: CGRect, color: Color) {
        context.fill(Path(rect), with: .color(color.opacity(0.32)))
        context.drawLayer { layer in
            layer.clip(to: Path(rect))
            var stripes = Path()
            var x = rect.minX - rect.height
            while x < rect.maxX {
                stripes.move(to: CGPoint(x: x, y: rect.maxY))
                stripes.addLine(to: CGPoint(x: x + rect.height, y: rect.minY))
                x += spacing
            }
            layer.stroke(stripes, with: .color(color.opacity(0.85)), lineWidth: 1.2)
        }
    }
}

/// A small hatched swatch, for the legend.
struct ActivityAwaySwatch: View {
    var color: Color = Solanum.other
    var body: some View {
        Canvas { context, size in
            ActivityAwayHatch.draw(context, in: CGRect(origin: .zero, size: size), color: color)
        }
        .frame(width: 10, height: 8)
        .clipShape(RoundedRectangle(cornerRadius: Solanum.markRadius))
        .accessibilityHidden(true)
    }
}

// MARK: - The list

/// One row of "Away from the Mac".
struct ActivityAwayRow: Identifiable, Equatable {
    var id: String
    var name: String
    /// The label's symbol, when the label still exists.
    var symbol: String?
    var seconds: TimeInterval
    var count: Int
}

enum ActivityAwayList {
    /// The rows for a range, longest first. A label that has since been
    /// deleted still reads, by the name its entries kept, without a symbol.
    static func rows(_ entries: [AwayEntry], labels: [AwayLabel]) -> [ActivityAwayRow] {
        ActivityAway.summary(entries).map { row in
            ActivityAwayRow(id: row.name, name: row.name,
                            symbol: labels.first { $0.id == row.labelID }?.symbol,
                            seconds: row.seconds, count: row.count)
        }
    }
}

/// The small list: label, total, count.
struct ActivityAwayListView: View {
    let rows: [ActivityAwayRow]

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text("Away from the Mac")
                .font(.solanum(.label, weight: .medium))
                .foregroundStyle(Solanum.ink)
                .padding(.vertical, 6)
            ForEach(rows) { row in
                HStack(spacing: 8) {
                    Image(systemName: row.symbol ?? "circle.dashed")
                        .frame(width: 16)
                        .foregroundStyle(row.symbol == nil ? Solanum.inkFaint : Solanum.clayText)
                    Text(verbatim: row.name)
                        .font(.solanum(.label))
                        .foregroundStyle(Solanum.ink)
                        .lineLimit(1)
                    Spacer(minLength: 8)
                    Text(verbatim: ActivityDuration.string(row.seconds))
                        .font(.solanum(.caption, weight: .medium, design: .rounded))
                        .foregroundStyle(Solanum.inkMuted)
                        .monospacedDigit()
                    Text(verbatim: row.count == 1 ? "1 time" : "\(row.count) times")
                        .font(.solanum(.caption))
                        .foregroundStyle(Solanum.inkMuted)
                        .frame(minWidth: 52, alignment: .trailing)
                }
                .padding(.vertical, 4)
                .accessibilityElement(children: .combine)
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 6)
    }
}

// MARK: - The highlight

/// The day's one line, quiet, at the top of the day.
struct ActivityDayHighlight: View {
    let text: String

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 6) {
            Image(systemName: "quote.opening")
                .font(.solanum(.caption))
                .foregroundStyle(Solanum.inkFaint)
            Text(verbatim: text)
                .font(.solanum(.label, weight: .regular))
                .foregroundStyle(Solanum.inkMuted)
                .fixedSize(horizontal: false, vertical: true)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 4)
        .accessibilityElement(children: .combine)
        .accessibilityLabel("Highlight: \(text)")
    }
}
