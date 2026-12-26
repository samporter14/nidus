//
//  VirusMomentsRender.swift
//  Nidus
//
//  `Nidus --render-virus-moments <dir>`: the menu bar glyph's moments
//  (GlyphMoments.swift) as frame strips, at 2x on a light and a dark bar, as
//  macOS tints a template image, and larger for detail; and the resting
//  states side by side. Prints what drawing every frame of a moment costs.
//

#if NIDUS_RENDERS  // debug builds only: not in the app that ships (Package.swift)

import AppKit

extension RenderSurfaces {
    static func renderVirusMoments(in directory: URL) {
        let moments: [(String, [GlyphStep])] = [
            ("start", GlyphMoments.start),
            ("finish", GlyphMoments.finish(from: adjusted(.brain) { $0.fill = 0.94 })),
            ("break", GlyphMoments.breakBegins(from: adjusted(.brain) { $0.fill = 0.94 }, completed: true)),
            ("wake", GlyphMoments.wake),
            ("wake-into-session", GlyphMoments.wakeIntoSession),
        ]
        let frameCount = 14
        for (name, steps) in moments {
            let total = GlyphMoments.duration(steps)
            let states = (0..<frameCount).map { GlyphMoments.frame(steps, at: total * Double($0) / Double(frameCount - 1)) }
            for (bar, scale, pad) in [(MomentBar.light, 2.0, 3.0), (.dark, 2.0, 3.0), (.light, 6.0, 1.0)] {
                let tiles = states.compactMap { tile($0, bar: bar, scale: scale, pad: pad) }
                let suffix = scale > 2 ? "large" : bar.rawValue
                writeMomentRow(tiles, to: directory.appendingPathComponent("moment-\(name)-\(suffix).png"))
            }
            let clock = ContinuousClock()
            let cost = clock.measure {
                for state in states { _ = FocusGlyph.bitmap(state, pointSize: 18, scale: 2) }
            }
            print("\(name): \(String(format: "%.2f", total)) s, \(frameCount) frames drawn in \(cost)")
        }
        let resting: [GlyphState] = [.particle, adjusted(.brain) { $0.fill = 0.5 }, GlyphMoments.latent]
        for bar in [MomentBar.light, .dark] {
            writeMomentRow(resting.compactMap { tile($0, bar: bar, scale: 4, pad: 3) },
                           to: directory.appendingPathComponent("resting-\(bar.rawValue).png"))
        }
    }

    enum MomentBar: String { case light, dark }

    /// One frame on a square of menu bar, tinted as a template is.
    private static func tile(_ state: GlyphState, bar: MomentBar, scale: CGFloat, pad: CGFloat) -> CGImage? {
        let size: CGFloat = 18, side = size + 2 * pad
        guard let glyph = FocusGlyph.bitmap(state, pointSize: size, scale: scale),
              let ctx = CGContext(data: nil, width: Int(side * scale), height: Int(side * scale), bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        let ink: CGColor
        switch bar {
        case .light:
            ctx.setFillColor(NSColor(white: 0.95, alpha: 1).cgColor)
            ink = NSColor(white: 0, alpha: 0.85).cgColor
        case .dark:
            ctx.setFillColor(NSColor(white: 0.14, alpha: 1).cgColor)
            ink = NSColor(white: 1, alpha: 0.9).cgColor
        }
        ctx.fill(CGRect(x: 0, y: 0, width: side, height: side))
        let rect = CGRect(x: pad, y: pad, width: size, height: size)
        ctx.beginTransparencyLayer(in: rect, auxiliaryInfo: nil)
        ctx.draw(glyph, in: rect)
        ctx.setBlendMode(.sourceIn)
        ctx.setFillColor(ink)
        ctx.fill(rect)
        ctx.endTransparencyLayer()
        return ctx.makeImage()
    }

    private static func writeMomentRow(_ images: [CGImage], to url: URL) {
        guard let first = images.first else { return }
        let gap = 4, w = images.reduce(0) { $0 + $1.width } + gap * (images.count - 1)
        guard let ctx = CGContext(data: nil, width: w, height: first.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        var x = 0
        for image in images {
            ctx.draw(image, in: CGRect(x: x, y: 0, width: image.width, height: image.height))
            x += image.width + gap
        }
        guard let row = ctx.makeImage() else { return }
        try? NSBitmapImageRep(cgImage: row).representation(using: .png, properties: [:])?.write(to: url)
    }

    private static func adjusted(_ state: GlyphState, _ change: (inout GlyphState) -> Void) -> GlyphState {
        var s = state
        change(&s)
        return s
    }
}

#endif
