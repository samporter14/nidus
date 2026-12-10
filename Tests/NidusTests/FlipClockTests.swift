//
//  FlipClockTests.swift
//  NidusTests
//
//  The menu bar's flip clock: what it reads, which tiles flip, that its
//  width holds still minute to minute, the setting and its migration from
//  the old time switch, and what one flip costs to draw.
//

import AppKit
import Foundation
import Testing
@testable import Nidus

struct FlipClockFaceTests {
    private func face(remaining: TimeInterval = 0, elapsed: TimeInterval = 0, breakRemaining: TimeInterval = 0,
                      onBreak: Bool = false, openEnded: Bool = false, paused: Bool = false,
                      block: (number: Int, of: Int)? = nil) -> FlipClockFace {
        FlipClockFace.make(remaining: remaining, elapsed: elapsed, breakRemaining: breakRemaining,
                           onBreak: onBreak, openEnded: openEnded, paused: paused, block: block)
    }

    @Test func aFullSessionReadsItsLength() {
        let f = face(remaining: 25 * 60)
        #expect(f.digits == "25")
        #expect(f.showsUnit)
        #expect(f.alpha == 1)
        #expect(f.prefix.isEmpty)
    }

    @Test func minutesLeftRoundUpSoTheLastMinuteReadsOne() {
        #expect(face(remaining: 24 * 60 + 1).digits == "25")
        #expect(face(remaining: 40).digits == "01")
        #expect(face(remaining: 0.2).digits == "01")
        #expect(face(remaining: 0).digits == "00")
    }

    @Test func underTenIsZeroPadded() {
        #expect(face(remaining: 5 * 60).digits == "05")
    }

    @Test func anHourOrMoreReadsHoursAndMinutesWithoutTheUnit() {
        let justUnder = face(remaining: 59 * 60 + 1)
        #expect(justUnder.digits == "1:00")
        #expect(!justUnder.showsUnit)
        #expect(face(remaining: 85 * 60).digits == "1:25")
        #expect(face(remaining: 59 * 60).digits == "59")
        #expect(face(remaining: 59 * 60).showsUnit)
    }

    @Test func openEndedCountsUpRoundingDown() {
        #expect(face(elapsed: 59, openEnded: true).digits == "00")
        #expect(face(elapsed: 61, openEnded: true).digits == "01")
        #expect(face(elapsed: 90 * 60 + 30, openEnded: true).digits == "1:30")
    }

    @Test func aBreakReadsItsOwnMinutesDimmed() {
        let f = face(remaining: 600, breakRemaining: 4 * 60 + 10, onBreak: true, block: (2, 3))
        #expect(f.digits == "05")
        #expect(f.alpha == FlipClockFace.breakAlpha)
        #expect(f.prefix.isEmpty)
    }

    @Test func pausedIsFainterThanABreak() {
        #expect(face(remaining: 600, paused: true).alpha == FlipClockFace.pausedAlpha)
        #expect(FlipClockFace.pausedAlpha < FlipClockFace.breakAlpha)
    }

    @Test func aSequenceBlockKeepsItsNumberAsText() {
        let f = face(remaining: 18 * 60 + 40, block: (2, 3))
        #expect(f.prefix == "2/3 \u{00B7} ")
        #expect(f.digits == "19")
    }

    @Test func secondsTickingWithinAMinuteGiveTheSameFace() {
        // The menu bar is told every second; equal faces draw nothing.
        #expect(face(remaining: 24 * 60 + 59) == face(remaining: 24 * 60 + 1))
        #expect(face(remaining: 24 * 60 + 1) != face(remaining: 24 * 60))
    }
}

struct FlipClockArtTests {
    private func face(_ digits: String, unit: Bool = true) -> FlipClockFace {
        FlipClockFace(digits: digits, showsUnit: unit)
    }

    @Test func onlyTheDigitThatChangedFlips() {
        let changed = FlipClockArt.changedDigits(from: face("25"), to: face("24"))
        #expect(changed.count == 1)
        #expect(changed.first?.index == 1)
        #expect(changed.first?.from == "5")
    }

    @Test func bothDigitsFlipAtTheTens() {
        let changed = FlipClockArt.changedDigits(from: face("20"), to: face("19"))
        #expect(changed.map(\.index) == [0, 1])
    }

    @Test func nothingFlipsWhenNothingChanged() {
        #expect(FlipClockArt.changedDigits(from: face("25"), to: face("25")).isEmpty)
        #expect(FlipClockArt.flipFrames(from: face("25"), to: face("25")).isEmpty)
    }

    @Test func aFirstShowFlipsEveryTileInFromBlank() {
        let changed = FlipClockArt.changedDigits(from: nil, to: face("1:25", unit: false))
        #expect(changed.map(\.index) == [0, 2, 3])
        #expect(changed.allSatisfy { $0.from == " " })
    }

    @Test func aNewLayoutFlipsInFromBlank() {
        let changed = FlipClockArt.changedDigits(from: face("1:00", unit: false), to: face("59"))
        #expect(changed.map(\.index) == [0, 1])
        #expect(changed.allSatisfy { $0.from == " " })
    }

    @Test func oneFlipIsAShortRunOfFrames() {
        let frames = FlipClockArt.flipFrames(from: face("25"), to: face("24"))
        #expect(frames.count == FlipClockArt.frameCount)
        #expect(frames.allSatisfy { $0.isTemplate })
        #expect(FlipClockArt.flipDuration <= 0.35)
    }

    @Test func theWidthHoldsStillMinuteToMinute() {
        let widths = Set((0..<60).map { FlipClockArt.width(of: face(String(format: "%02d", $0))) })
        #expect(widths.count == 1)
        let hours = Set((60..<180).map { m -> CGFloat in
            let t = FlipClockFace.tiles(minutes: m)
            return FlipClockArt.width(of: face(t.digits, unit: t.showsUnit))
        })
        #expect(hours.count == 1)
    }

    @Test func theImageIsATemplateAsTallAsATile() {
        let image = FlipClockArt.image(face("25"))
        #expect(image.isTemplate)
        #expect(image.size.height == FlipClockArt.tileHeight)
    }

    @Test func theSplitIsARealGap() throws {
        // Through the middle of the first tile, every pixel is clear, so
        // the menu bar shows through whatever its colour.
        let scale: CGFloat = 2
        let image = try #require(FlipClockArt.bitmap(face("88"), scale: scale))
        let data = try #require(image.dataProvider?.data)
        let bytes = CFDataGetBytePtr(data)!
        let row = Int(FlipClockArt.tileHeight * scale / 2) // the seam row, counted from the top
        let tilePixels = Int(FlipClockArt.tileWidth * scale)
        var opaque = 0
        for x in 2..<(tilePixels - 2) {
            let alpha = bytes[row * image.bytesPerRow + x * 4 + 3]
            if alpha > 8 { opaque += 1 }
        }
        #expect(opaque == 0)
    }

    @Test func theDigitIsSolidAndTheTileFaint() throws {
        let scale: CGFloat = 2
        let image = try #require(FlipClockArt.bitmap(face("88"), scale: scale))
        let data = try #require(image.dataProvider?.data)
        let bytes = CFDataGetBytePtr(data)!
        var maxAlpha: UInt8 = 0
        var corner: UInt8 = 255
        let tilePixels = Int(FlipClockArt.tileWidth * scale), h = Int(FlipClockArt.tileHeight * scale)
        for y in 0..<h {
            for x in 0..<tilePixels {
                maxAlpha = max(maxAlpha, bytes[y * image.bytesPerRow + x * 4 + 3])
            }
        }
        // Inside the tile, away from the digit: the faint fill.
        corner = bytes[3 * image.bytesPerRow + 1 * 4 + 3 + 4 * 2]
        #expect(maxAlpha > 200)
        #expect(corner > 20 && corner < 80)
    }

    @Test func drawingAFlipIsCheap() {
        // Timing for the PR: one full flip of two digits, eight frames, at 2x.
        let old = face("20"), new = face("19")
        let changed = FlipClockArt.changedDigits(from: old, to: new)
        let clock = ContinuousClock()
        let runs = 20
        let elapsed = clock.measure {
            for _ in 0..<runs {
                for frame in 1...FlipClockArt.frameCount {
                    let p = CGFloat(frame) / CGFloat(FlipClockArt.frameCount)
                    _ = FlipClockArt.bitmap(new, flips: changed.map { FlipClockFlip(index: $0.index, from: $0.from, progress: p) }, scale: 2)
                }
            }
        }
        let perFlip = elapsed / runs
        print("FLIPCLOCK-COST one two-digit flip (\(FlipClockArt.frameCount) frames at 2x): \(perFlip)")
        #expect(perFlip < .milliseconds(50))
    }
}

@MainActor
struct MenuBarStyleTests {
    private func model(_ name: String) -> (NidusModel, UserDefaults) {
        let suite = "local.sam.nidus.tests.menu-bar-style.\(name)"
        let defaults = UserDefaults(suiteName: suite)!
        defaults.removePersistentDomain(forName: suite)
        let model = NidusModel()
        model.preferencesOverride = NidusHost.Preferences(defaults: defaults)
        return (model, defaults)
    }

    @Test func theBrainIsTheDefault() {
        let (model, _) = model("default")
        #expect(model.menuBarStyle == .brain)
        #expect(!model.menuBarShowsTime)
    }

    @Test func theOldTimeSwitchReadsAsBrainAndTime() {
        let (model, _) = model("migrate")
        model.setPreference(true, NidusModel.Key.menuBarShowsTime)
        #expect(model.menuBarStyle == .brainAndTime)
        #expect(model.menuBarShowsTime)
    }

    @Test func choosingTheFlipClockTurnsTheOldSwitchOff() {
        let (model, _) = model("flip")
        model.menuBarShowsTime = true
        model.menuBarStyle = .flipClock
        #expect(model.menuBarStyle == .flipClock)
        #expect(!model.menuBarShowsTime)
        #expect(model.preference(NidusModel.Key.menuBarShowsTime, default: true) == false)
    }

    @Test func theAliasStillWorks() {
        let (model, _) = model("alias")
        model.menuBarShowsTime = true
        #expect(model.menuBarStyle == .brainAndTime)
        model.menuBarShowsTime = false
        #expect(model.menuBarStyle == .brain)
        model.menuBarStyle = .flipClock
        model.menuBarShowsTime = false
        #expect(model.menuBarStyle == .flipClock)
    }
}
