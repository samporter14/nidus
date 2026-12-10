//
//  FlipClock.swift
//  Nidus
//
//  The menu bar's optional flip clock: the minutes of a session on small
//  split-flap tiles, in place of the brain. Settings, Menu bar during a
//  session, Flip clock.
//
//  Drawn as a template image, so macOS tints it like every other menu bar
//  item: light and dark bars, the clear bar over a wallpaper, Increase
//  Contrast, and the inverted highlight while the popover is open. Only the
//  alpha of what is drawn here counts: a tile is a faint fill, a digit is
//  solid, and the split through each tile is a real gap.
//
//  Cost: nothing runs between minutes. When the text changes, the digits
//  that changed flip once (about 0.3 s, a handful of small images); the
//  rest of the hour the image just sits in the button.
//

import AppKit

/// What the menu bar shows during a session.
enum MenuBarStyle: String, Codable, CaseIterable, Identifiable, Sendable {
    case brain
    case brainAndTime
    case flipClock

    var id: String { rawValue }

    var label: String {
        switch self {
        case .brain: "Brain"
        case .brainAndTime: "Brain and time"
        case .flipClock: "Flip clock"
        }
    }

    var subtitle: String {
        switch self {
        case .brain: "The brain fills as the session runs."
        case .brainAndTime: "Shows the countdown beside the brain while a session runs."
        case .flipClock: "Minutes left on small flip tiles, in place of the brain."
        }
    }
}

// MARK: - What the clock reads

/// The flip clock's face: what it reads and how strongly it is drawn. Equal
/// faces draw the same image, so a tick that changes nothing does nothing.
struct FlipClockFace: Equatable, Sendable {
    /// Plain text before the tiles: "2/3 · " for a block of a sequence.
    var prefix: String = ""
    /// The tiles: "25", "05", "1:25".
    var digits: String
    /// "min" after the tiles; left off once the time reads hours.
    var showsUnit: Bool
    /// 1 normally; dimmed on a break, fainter when paused.
    var alpha: CGFloat = 1

    static let pausedAlpha: CGFloat = 0.4
    static let breakAlpha: CGFloat = 0.55

    /// Whole minutes as the tiles show them: at least two digits, and H:MM
    /// from an hour up.
    static func tiles(minutes: Int) -> (digits: String, showsUnit: Bool) {
        let minutes = max(0, minutes)
        if minutes >= 60 {
            return ("\(minutes / 60):" + String(format: "%02d", minutes % 60), false)
        }
        return (String(format: "%02d", minutes), true)
    }

    /// Minutes left, rounded up, so a session never reads 00 while it still
    /// runs: 25:00 reads 25, 0:40 reads 01, 59:01 reads 1:00.
    static func minutesLeft(_ seconds: TimeInterval) -> Int {
        let whole = max(0, seconds).rounded(.up)
        return Int((whole / 60).rounded(.up))
    }

    /// Minutes gone, rounded down, for an open-ended session: 0:59 reads 00.
    static func minutesGone(_ seconds: TimeInterval) -> Int {
        Int((max(0, seconds) / 60).rounded(.down))
    }

    static func make(remaining: TimeInterval, elapsed: TimeInterval, breakRemaining: TimeInterval,
                     onBreak: Bool, openEnded: Bool, paused: Bool,
                     block: (number: Int, of: Int)?) -> FlipClockFace {
        let minutes: Int
        if onBreak {
            minutes = minutesLeft(breakRemaining)
        } else if openEnded {
            minutes = minutesGone(elapsed)
        } else {
            minutes = minutesLeft(remaining)
        }
        let (digits, unit) = tiles(minutes: minutes)
        var face = FlipClockFace(digits: digits, showsUnit: unit)
        if !onBreak, let block { face.prefix = "\(block.number)/\(block.of) \u{00B7} " }
        if paused { face.alpha = pausedAlpha } else if onBreak { face.alpha = breakAlpha }
        return face
    }
}

extension NidusModel {
    var flipClockFace: FlipClockFace {
        let run = isOnBreak ? nil : runningSequence
        return FlipClockFace.make(remaining: remaining, elapsed: elapsed, breakRemaining: breakRemaining,
                                  onBreak: isOnBreak, openEnded: isOpenEnded, paused: isPaused,
                                  block: run.map { ($0.blockNumber, $0.workCount) })
    }
}

// MARK: - Drawing

/// One digit mid-flip: the old digit's top half folds down over the hinge,
/// then the new digit's bottom half falls into place.
struct FlipClockFlip: Equatable, Sendable {
    /// Index into the face's digits.
    var index: Int
    /// The character it is leaving; " " for a blank tile.
    var from: Character
    /// 0 to 1.
    var progress: CGFloat
}

enum FlipClockArt {
    // Points. Tuned to sit like the menu bar's own items at its 13 pt font.
    static let tileWidth: CGFloat = 11
    static let tileHeight: CGFloat = 16
    static let cornerRadius: CGFloat = 3
    static let tileGap: CGFloat = 1.5
    static let colonWidth: CGFloat = 4
    static let seam: CGFloat = 1
    static let unitGap: CGFloat = 3
    /// The tile's fill; digits are solid.
    static let tileAlpha: CGFloat = 0.18
    /// The folding flap darkens as it turns edge-on.
    static let flapShade: CGFloat = 0.14
    static let unitAlpha: CGFloat = 0.7
    /// Frames in one flip and how long it takes.
    static let frameCount = 8
    static let flipDuration: TimeInterval = 0.3

    static var digitFont: NSFont { .monospacedDigitSystemFont(ofSize: 12.5, weight: .semibold) }
    static var unitFont: NSFont { .systemFont(ofSize: 11, weight: .medium) }
    static var prefixFont: NSFont { .monospacedDigitSystemFont(ofSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .regular) }

    /// The width the face takes, so the status item only changes size when
    /// the format does (59 min to 1:00), never minute to minute.
    static func width(of face: FlipClockFace) -> CGFloat {
        var x: CGFloat = 0
        if !face.prefix.isEmpty { x += ceil(text(face.prefix, prefixFont, 1).size().width) }
        for (i, ch) in face.digits.enumerated() {
            if i > 0 { x += tileGap }
            x += ch == ":" ? colonWidth : tileWidth
        }
        if face.showsUnit { x += unitGap + ceil(text("min", unitFont, 1).size().width) }
        return ceil(x)
    }

    /// The face as a template image, optionally with one digit mid-flip.
    static func image(_ face: FlipClockFace, flip: FlipClockFlip? = nil) -> NSImage {
        let size = NSSize(width: width(of: face), height: tileHeight)
        let image = NSImage(size: size, flipped: false) { _ in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            draw(face, flip: flip, in: ctx)
            return true
        }
        image.isTemplate = true
        image.accessibilityDescription = nil
        return image
    }

    /// The frames of a flip from `old` to `face`, one image per frame, for
    /// every digit that changed at once. Empty when nothing changed.
    static func flipFrames(from old: FlipClockFace?, to face: FlipClockFace) -> [NSImage] {
        let changed = changedDigits(from: old, to: face)
        guard !changed.isEmpty else { return [] }
        return (1...frameCount).map { frame in
            let progress = CGFloat(frame) / CGFloat(frameCount)
            let size = NSSize(width: width(of: face), height: tileHeight)
            let image = NSImage(size: size, flipped: false) { _ in
                guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
                draw(face, flips: changed.map { FlipClockFlip(index: $0.index, from: $0.from, progress: progress) }, in: ctx)
                return true
            }
            image.isTemplate = true
            return image
        }
    }

    /// Which tiles change between two faces, and from what. A face with a
    /// different layout (no old face, or 59 min to 1:00) flips in from blank.
    static func changedDigits(from old: FlipClockFace?, to face: FlipClockFace) -> [(index: Int, from: Character)] {
        let new = Array(face.digits)
        let previous = old.map { Array($0.digits) }
        let sameLayout = previous.map { was in
            was.count == new.count && zip(was, new).allSatisfy { a, b in (a == ":") == (b == ":") }
        } ?? false
        return new.enumerated().compactMap { (index, ch) -> (index: Int, from: Character)? in
            guard ch != ":" else { return nil }
            if sameLayout, let previous {
                return previous[index] == ch ? nil : (index: index, from: previous[index])
            }
            return (index: index, from: " ")
        }
    }

    /// A bitmap at a backing scale, for renders, tests and timing.
    static func bitmap(_ face: FlipClockFace, flips: [FlipClockFlip] = [], scale: CGFloat) -> CGImage? {
        let w = Int((width(of: face) * scale).rounded(.up)), h = Int((tileHeight * scale).rounded(.up))
        guard let ctx = CGContext(data: nil, width: max(w, 1), height: max(h, 1), bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        draw(face, flips: flips, in: ctx)
        NSGraphicsContext.current = previous
        return ctx.makeImage()
    }

    // MARK: Drawing

    static func draw(_ face: FlipClockFace, flip: FlipClockFlip? = nil, in ctx: CGContext) {
        draw(face, flips: flip.map { [$0] } ?? [], in: ctx)
    }

    static func draw(_ face: FlipClockFace, flips: [FlipClockFlip], in ctx: CGContext) {
        ctx.saveGState()
        defer { ctx.restoreGState() }
        ctx.setAlpha(face.alpha)
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        defer { ctx.endTransparencyLayer() }

        var x: CGFloat = 0
        if !face.prefix.isEmpty {
            let prefix = text(face.prefix, prefixFont, 1)
            let y = baseline(for: digitFont) + prefixFont.descender // the digits' baseline
            prefix.draw(at: NSPoint(x: 0, y: y))
            x += ceil(prefix.size().width)
        }
        for (i, ch) in face.digits.enumerated() {
            if i > 0 { x += tileGap }
            if ch == ":" {
                drawColon(at: x, in: ctx)
                x += colonWidth
                continue
            }
            let rect = CGRect(x: x, y: 0, width: tileWidth, height: tileHeight)
            if let flip = flips.first(where: { $0.index == i }) {
                drawFlippingTile(rect, from: flip.from, to: ch, progress: flip.progress, in: ctx)
            } else {
                drawTile(rect, ch, in: ctx)
            }
            x += tileWidth
        }
        if face.showsUnit {
            x += unitGap
            let unit = text("min", unitFont, unitAlpha)
            // On the digits' baseline, as "25 min" would be set in text.
            unit.draw(at: NSPoint(x: x, y: baseline(for: digitFont) + unitFont.descender))
        }
    }

    /// A still tile: fill, digit, and the gap through the middle.
    private static func drawTile(_ rect: CGRect, _ ch: Character, in ctx: CGContext) {
        fillTile(rect, alpha: tileAlpha, in: ctx)
        drawDigit(ch, in: rect)
        cutSeam(rect, in: ctx)
    }

    /// Halfway through, the top already shows the new digit and the bottom
    /// still the old; the flap covers the change.
    private static func drawFlippingTile(_ rect: CGRect, from old: Character, to new: Character,
                                         progress: CGFloat, in ctx: CGContext) {
        let p = min(max(progress, 0), 1)
        guard p < 1 else { return drawTile(rect, new, in: ctx) }
        let hinge = rect.midY
        let top = CGRect(x: rect.minX, y: hinge, width: rect.width, height: rect.height / 2)
        let bottom = CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: rect.height / 2)

        // Behind the flap: new top, old bottom.
        half(top, of: rect, in: ctx) { fillTile(rect, alpha: tileAlpha, in: ctx); drawDigit(new, in: rect) }
        half(bottom, of: rect, in: ctx) { fillTile(rect, alpha: tileAlpha, in: ctx); drawDigit(old, in: rect) }

        // The flap: the old top folding down to the hinge, then the new
        // bottom unfolding below it. Squashed on a cosine, as a card turning
        // about a horizontal axis looks from the front.
        let turn = cos(p * .pi)                       // 1 -> -1
        let squash = max(abs(turn), 0.04)
        let shade = flapShade * (1 - abs(turn))       // darkest edge-on
        let flapHalf = turn > 0 ? top : bottom
        let flapChar = turn > 0 ? old : new
        let visible = turn > 0
            ? CGRect(x: rect.minX, y: hinge, width: rect.width, height: rect.height / 2 * squash)
            : CGRect(x: rect.minX, y: hinge - rect.height / 2 * squash, width: rect.width, height: rect.height / 2 * squash)

        // Clear under the flap so the faint fills don't stack.
        ctx.saveGState()
        ctx.setBlendMode(.clear)
        ctx.fill(visible)
        ctx.restoreGState()

        ctx.saveGState()
        ctx.clip(to: visible)
        ctx.translateBy(x: 0, y: hinge)
        ctx.scaleBy(x: 1, y: squash)
        ctx.translateBy(x: 0, y: -hinge)
        half(flapHalf, of: rect, in: ctx) {
            fillTile(rect, alpha: tileAlpha + shade, in: ctx)
            drawDigit(flapChar, in: rect)
        }
        ctx.restoreGState()
        cutSeam(rect, in: ctx)
    }

    private static func half(_ part: CGRect, of rect: CGRect, in ctx: CGContext, _ body: () -> Void) {
        ctx.saveGState()
        ctx.clip(to: part)
        body()
        ctx.restoreGState()
    }

    private static func fillTile(_ rect: CGRect, alpha: CGFloat, in ctx: CGContext) {
        ctx.saveGState()
        ctx.setFillColor(NSColor.black.withAlphaComponent(alpha).cgColor)
        ctx.addPath(CGPath(roundedRect: rect, cornerWidth: cornerRadius, cornerHeight: cornerRadius, transform: nil))
        ctx.fillPath()
        ctx.restoreGState()
    }

    /// A real gap, so whatever is behind the menu bar shows through.
    private static func cutSeam(_ rect: CGRect, in ctx: CGContext) {
        ctx.saveGState()
        ctx.setBlendMode(.clear)
        ctx.fill(CGRect(x: rect.minX, y: rect.midY - seam / 2, width: rect.width, height: seam))
        ctx.restoreGState()
    }

    private static func drawDigit(_ ch: Character, in rect: CGRect) {
        guard ch != " " else { return }
        let string = text(String(ch), digitFont, 1)
        let width = string.size().width
        // Digits are cap height: centre that, not the line box.
        let y = rect.minY + baseline(for: digitFont) + digitFont.descender
        string.draw(at: NSPoint(x: (rect.midX - width / 2).snapped(to: 0.5), y: y))
    }

    private static func drawColon(at x: CGFloat, in ctx: CGContext) {
        let dot: CGFloat = 1.8
        let cx = x + colonWidth / 2
        ctx.saveGState()
        ctx.setFillColor(NSColor.black.cgColor)
        for cy in [tileHeight / 2 - 2.6, tileHeight / 2 + 2.6] {
            ctx.fillEllipse(in: CGRect(x: cx - dot / 2, y: cy - dot / 2, width: dot, height: dot))
        }
        ctx.restoreGState()
    }

    /// The baseline that centres a font's cap height on the tile.
    private static func baseline(for font: NSFont) -> CGFloat {
        ((tileHeight - font.capHeight) / 2).snapped(to: 0.5)
    }

    private static func text(_ string: String, _ font: NSFont, _ alpha: CGFloat) -> NSAttributedString {
        NSAttributedString(string: string, attributes: [
            .font: font,
            .foregroundColor: NSColor.black.withAlphaComponent(alpha),
        ])
    }
}

private extension CGFloat {
    /// Rounds to the nearest multiple of `step` (0.5 keeps 2x pixels sharp).
    func snapped(to step: CGFloat) -> CGFloat {
        (self / step).rounded() * step
    }
}
