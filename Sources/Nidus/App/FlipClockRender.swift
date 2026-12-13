//
//  FlipClockRender.swift
//  Nidus
//
//  `Nidus --render-flip-clock <dir>`: the menu bar's flip clock as PNGs at
//  2x, tinted the way macOS tints a template image, on a light bar, a dark
//  bar, the clear bar over a wallpaper, and highlighted (popover open); a
//  strip of one flip's frames; and Settings with the new picker. Prints the
//  time one flip takes to draw. Demo settings only; nothing starts a session.
//

#if NIDUS_RENDERS  // debug builds only: not in the app that ships (Package.swift)

import AppKit
import SwiftUI

extension RenderSurfaces {
    static func renderFlipClock(model: NidusModel, settings: SettingsWindowController, in directory: URL) async {
        let scale: CGFloat = 2
        let faces: [(String, FlipClockFace)] = [
            ("25min", FlipClockFace(digits: "25", showsUnit: true)),
            ("05min", FlipClockFace(digits: "05", showsUnit: true)),
            ("1h25", FlipClockFace(digits: "1:25", showsUnit: false)),
            ("paused", FlipClockFace(digits: "18", showsUnit: true, alpha: FlipClockFace.pausedAlpha)),
            ("break", FlipClockFace(digits: "04", showsUnit: true, alpha: FlipClockFace.breakAlpha)),
            ("sequence", FlipClockFace(prefix: "2/3 \u{00B7} ", digits: "19", showsUnit: true)),
        ]
        for bar in Bar.allCases {
            for (name, face) in faces {
                writeStrip(face, flips: [], bar: bar, scale: scale,
                           to: directory.appendingPathComponent("flipclock-\(bar.rawValue)-\(name).png"))
            }
        }

        // One flip, 25 to 24, every frame side by side, larger.
        let from = FlipClockFace(digits: "25", showsUnit: true), to = FlipClockFace(digits: "24", showsUnit: true)
        let changed = FlipClockArt.changedDigits(from: from, to: to)
        let frames = (0...FlipClockArt.frameCount).compactMap { frame -> CGImage? in
            let p = CGFloat(frame) / CGFloat(FlipClockArt.frameCount)
            return stripImage(frame == 0 ? from : to,
                              flips: frame == 0 ? [] : changed.map { FlipClockFlip(index: $0.index, from: $0.from, progress: p) },
                              bar: .dark, scale: 4)
        }
        writeRow(frames, to: directory.appendingPathComponent("flipclock-flip-frames.png"))

        // What one flip costs to draw: every frame, both digits, at 2x.
        let tens = FlipClockArt.changedDigits(from: FlipClockFace(digits: "20", showsUnit: true),
                                              to: FlipClockFace(digits: "19", showsUnit: true))
        let clock = ContinuousClock()
        let runs = 50
        let flip = clock.measure {
            for _ in 0..<runs {
                for frame in 1...FlipClockArt.frameCount {
                    let p = CGFloat(frame) / CGFloat(FlipClockArt.frameCount)
                    _ = FlipClockArt.bitmap(FlipClockFace(digits: "19", showsUnit: true),
                                            flips: tens.map { FlipClockFlip(index: $0.index, from: $0.from, progress: p) }, scale: 2)
                }
            }
        }
        let still = clock.measure {
            for _ in 0..<runs { _ = FlipClockArt.bitmap(FlipClockFace(digits: "19", showsUnit: true), scale: 2) }
        }
        print("FLIPCLOCK-COST still face at 2x: \(still / runs); two-digit flip, \(FlipClockArt.frameCount) frames at 2x: \(flip / runs)")

        // Settings with the picker on Flip clock.
        let before = model.menuBarStyle
        model.menuBarStyle = .flipClock
        await shootSettings(model, settings, tab: .general, name: "settings-general-flipclock", in: directory)
        model.menuBarStyle = before
    }

    enum Bar: String, CaseIterable {
        case light, dark, wallpaper, highlighted
    }

    /// A slice of menu bar, 24 pt tall: the clock as macOS would tint it,
    /// then the time of day, as a neighbour to judge it by.
    private static func stripImage(_ face: FlipClockFace, flips: [FlipClockFlip], bar: Bar, scale: CGFloat) -> CGImage? {
        let height: CGFloat = 24
        let clockText = NSAttributedString(string: "Thu 10 Dec  12:15", attributes: [.font: NSFont.menuBarFont(ofSize: 0)])
        let faceWidth = FlipClockArt.width(of: face)
        let width = ceil(12 + 22 + 10 + faceWidth + 14 + clockText.size().width + 12)
        guard let tile = FlipClockArt.bitmap(face, flips: flips, scale: scale),
              let ctx = CGContext(data: nil, width: Int(width * scale), height: Int(height * scale), bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.scaleBy(x: scale, y: scale)
        let all = CGRect(x: 0, y: 0, width: width, height: height)
        let ink: NSColor
        switch bar {
        case .light:
            ctx.setFillColor(NSColor(white: 0.95, alpha: 1).cgColor); ctx.fill(all)
            ink = NSColor(white: 0, alpha: 0.85)
        case .dark:
            ctx.setFillColor(NSColor(white: 0.14, alpha: 1).cgColor); ctx.fill(all)
            ink = NSColor(white: 1, alpha: 0.9)
        case .wallpaper:
            let colors = [NSColor(srgbRed: 0.21, green: 0.34, blue: 0.48, alpha: 1).cgColor,
                          NSColor(srgbRed: 0.49, green: 0.42, blue: 0.57, alpha: 1).cgColor,
                          NSColor(srgbRed: 0.81, green: 0.59, blue: 0.41, alpha: 1).cgColor] as CFArray
            if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 0.55, 1]) {
                ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: width, y: 0), options: [])
            }
            ink = .white
        case .highlighted:
            ctx.setFillColor(NSColor(white: 0.95, alpha: 1).cgColor); ctx.fill(all)
            ink = NSColor(white: 0, alpha: 0.85)
        }

        var x: CGFloat = 12
        // A neighbouring status icon, for scale.
        ctx.setFillColor(ink.withAlphaComponent(ink.alphaComponent * 0.9).cgColor)
        ctx.addPath(CGPath(roundedRect: CGRect(x: x + 3, y: 7, width: 16, height: 10), cornerWidth: 2.5, cornerHeight: 2.5, transform: nil))
        ctx.fillPath()
        x += 22 + 10

        let faceRect = CGRect(x: x, y: (height - FlipClockArt.tileHeight) / 2, width: faceWidth, height: FlipClockArt.tileHeight)
        if bar == .highlighted {
            ctx.setFillColor(NSColor(white: 0, alpha: 0.1).cgColor)
            ctx.addPath(CGPath(roundedRect: faceRect.insetBy(dx: -5, dy: -3), cornerWidth: 5, cornerHeight: 5, transform: nil))
            ctx.fillPath()
        }
        // Tinted as a template is: the image's alpha, in the bar's ink.
        ctx.saveGState()
        ctx.beginTransparencyLayer(in: faceRect, auxiliaryInfo: nil)
        ctx.draw(tile, in: faceRect)
        ctx.setBlendMode(.sourceIn)
        ctx.setFillColor(ink.cgColor)
        ctx.fill(faceRect)
        ctx.endTransparencyLayer()
        ctx.restoreGState()
        x += faceWidth + 14

        let previous = NSGraphicsContext.current
        NSGraphicsContext.current = NSGraphicsContext(cgContext: ctx, flipped: false)
        let text = NSAttributedString(string: clockText.string, attributes: [.font: NSFont.menuBarFont(ofSize: 0), .foregroundColor: ink])
        let font = NSFont.menuBarFont(ofSize: 0)
        text.draw(at: NSPoint(x: x, y: (height - font.capHeight) / 2 + font.descender))
        NSGraphicsContext.current = previous
        return ctx.makeImage()
    }

    private static func writeStrip(_ face: FlipClockFace, flips: [FlipClockFlip], bar: Bar, scale: CGFloat, to url: URL) {
        guard let image = stripImage(face, flips: flips, bar: bar, scale: scale) else { return }
        write(image, to: url)
    }

    private static func writeRow(_ images: [CGImage], to url: URL) {
        guard let first = images.first else { return }
        let gap = 8, w = images.reduce(0) { $0 + $1.width } + gap * (images.count - 1)
        guard let ctx = CGContext(data: nil, width: w, height: first.height, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        var x = 0
        for image in images {
            ctx.draw(image, in: CGRect(x: x, y: 0, width: image.width, height: image.height))
            x += image.width + gap
        }
        if let row = ctx.makeImage() { write(row, to: url) }
    }

    private static func write(_ image: CGImage, to url: URL) {
        let rep = NSBitmapImageRep(cgImage: image)
        try? rep.representation(using: .png, properties: [:])?.write(to: url)
    }
}

#endif
