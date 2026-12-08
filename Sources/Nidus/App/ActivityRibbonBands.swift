//
//  ActivityRibbonBands.swift
//  Nidus
//
//  A day by category reads as a few blocks, not hundreds of slivers. Runs of
//  one category join across small gaps, and a short interruption goes into
//  what it interrupted. What a block holds stays in its detail, each block
//  keeps the time actually counted inside it, and what it took from another
//  category stays visible as strips along its bottom edge.
//

import Foundation

enum ActivityRibbonBands {
    /// Two runs this close together are one sitting.
    static let bridge: TimeInterval = 15 * 60
    /// Tried smallest first, so a short run joins its neighbor before that
    /// neighbor is itself judged.
    static let steps: [TimeInterval] = [60, 3 * 60, 5 * 60, 10 * 60]
    private static let namesShown = 3
    /// The longest strips a block draws. A busy block can hold hundreds of
    /// slivers, and that many would read as a solid bar. The rest stay in words.
    static let stripLimit = 12
    /// Strips of one category this close together are one strip.
    private static let touching: TimeInterval = 2

    private struct Band {
        var first: ActivityRibbon.Block
        var end: Date
        var series: Int
        /// Seconds by name, across everything inside.
        var parts: [String: TimeInterval]
        /// Every block inside, for what came from another series.
        var blocks: [ActivityRibbon.Block]
        var seconds: TimeInterval { parts.values.reduce(0, +) }
        var start: Date { first.start }

        init(_ block: ActivityRibbon.Block) {
            first = block
            end = block.end
            series = block.series
            parts = [block.name: block.seconds]
            blocks = [block]
        }

        mutating func take(_ other: Band) {
            if other.start < start { first = other.first }
            end = max(end, other.end)
            parts.merge(other.parts, uniquingKeysWith: +)
            blocks += other.blocks
        }
    }

    static func merged(_ blocks: [ActivityRibbon.Block], seriesName: (Int) -> String) -> [ActivityRibbon.Block] {
        var bands = coalesced(blocks.sorted { $0.start < $1.start }.map(Band.init))
        for step in steps {
            bands = coalesced(absorbing(bands, shorterThan: step))
        }
        return bands.map { band in
            let named = band.parts.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            let shown = named.prefix(namesShown).map(\.key).joined(separator: ", ")
            let rest = named.count - namesShown
            let taken = band.blocks.filter { $0.series != band.series }
            return ActivityRibbon.Block(id: band.first.id, start: band.start, end: band.end, series: band.series,
                                        name: seriesName(band.series),
                                        detail: rest > 0 ? "\(shown) and \(rest) more" : shown,
                                        counted: band.seconds,
                                        absorbed: strips(taken),
                                        absorbedNote: note(taken))
        }
    }

    /// In time order, one category's touching pieces joined, at most `stripLimit`.
    private static func strips(_ taken: [ActivityRibbon.Block]) -> [ActivityRibbon.Absorbed] {
        var joined: [ActivityRibbon.Absorbed] = []
        for block in taken.sorted(by: { $0.start < $1.start }) {
            if let last = joined.last, last.series == block.series, block.start.timeIntervalSince(last.end) <= touching {
                joined[joined.count - 1].end = max(last.end, block.end)
            } else {
                joined.append(ActivityRibbon.Absorbed(start: block.start, end: block.end, series: block.series))
            }
        }
        guard joined.count > stripLimit else { return joined }
        return joined.sorted { $0.seconds == $1.seconds ? $0.start < $1.start : $0.seconds > $1.seconds }
            .prefix(stripLimit)
            .sorted { $0.start < $1.start }
    }

    private static func note(_ taken: [ActivityRibbon.Block]) -> String? {
        guard !taken.isEmpty else { return nil }
        var seconds: [String: TimeInterval] = [:]
        for block in taken { seconds[block.name, default: 0] += block.seconds }
        let named = seconds.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
        let shown = named.prefix(namesShown).map { "\($0.key) \(ActivityDuration.string($0.value))" }.joined(separator: ", ")
        let rest = named.count - namesShown
        return "including " + (rest > 0 ? "\(shown) and \(rest) more" : shown)
    }

    private static func coalesced(_ bands: [Band]) -> [Band] {
        var result: [Band] = []
        for band in bands {
            if let last = result.last, last.series == band.series, band.start.timeIntervalSince(last.end) <= bridge {
                result[result.count - 1].take(band)
            } else {
                result.append(band)
            }
        }
        return result
    }

    /// A short band goes to the longer neighbor within reach, and the
    /// neighbor keeps its category. One with neither stands alone: an
    /// isolated moment is still what happened.
    private static func absorbing(_ bands: [Band], shorterThan limit: TimeInterval) -> [Band] {
        var result: [Band] = []
        var index = 0
        while index < bands.count {
            let band = bands[index]
            let previous = result.last.flatMap { band.start.timeIntervalSince($0.end) <= bridge ? $0 : nil }
            let next = index + 1 < bands.count && bands[index + 1].start.timeIntervalSince(band.end) <= bridge
                ? bands[index + 1] : nil
            guard band.seconds < limit, previous != nil || next != nil else {
                result.append(band)
                index += 1
                continue
            }
            if let previous, previous.seconds >= next?.seconds ?? 0 {
                result[result.count - 1].take(band)
                index += 1
            } else if var next {
                next.take(band)
                result.append(next)
                index += 2
            }
        }
        return result
    }
}

/// How the ribbon's track is painted: one series per pixel column, the one
/// with the most seconds in it. A day of thousands of short stretches drew
/// each at least a pixel wide, so the last glance painted won the pixel and
/// the ribbon read as a barcode. A column that only one thing touches is
/// still that thing's, so a lone moment still shows. Drawing only: the
/// blocks, their hover and their time are unchanged.
enum ActivityRibbonColumns {
    struct Run: Equatable {
        /// In points from the leading edge, whole columns.
        var x: Int
        var width: Int
        var series: Int
    }

    /// `spans` are each block's leading and trailing edges in points and its
    /// series, in any order. Returns runs of adjacent columns of one series.
    static func runs(_ spans: [(from: Double, to: Double, series: Int)], width: Double) -> [Run] {
        let columns = Int(width.rounded(.up))
        guard columns > 0 else { return [] }
        var shares = [[Int: Double]](repeating: [:], count: columns)
        for span in spans {
            let from = max(0, min(span.from, width)), to = max(from, min(span.to, width))
            let first = min(columns - 1, Int(from.rounded(.down)))
            let last = min(columns - 1, max(first, Int(to.rounded(.up)) - 1))
            for column in first...last {
                // A span narrower than a column still counts a little, so it
                // can hold a column nothing else touches.
                let covered = max(min(to, Double(column + 1)) - max(from, Double(column)), 1e-6)
                shares[column][span.series, default: 0] += covered
            }
        }
        var result: [Run] = []
        for (column, share) in shares.enumerated() {
            // Most time wins; a tie goes to the lower series, the bigger one.
            guard let winner = share.max(by: { $0.value == $1.value ? $0.key > $1.key : $0.value < $1.value })?.key else { continue }
            if let last = result.last, last.series == winner, last.x + last.width == column {
                result[result.count - 1].width += 1
            } else {
                result.append(Run(x: column, width: 1, series: winner))
            }
        }
        return result
    }
}
