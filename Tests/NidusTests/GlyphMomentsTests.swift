//
//  GlyphMomentsTests.swift
//  NidusTests
//
//  The menu bar glyph's virus moments: where each one ends, that nothing
//  leaves the 24-unit square or keeps a virion showing at rest, that none
//  runs long, and that the frames draw.
//

import AppKit
import Foundation
import Testing
@testable import Nidus

struct GlyphMomentsTests {
    private func brain(fill: Double) -> GlyphState {
        var s = GlyphState.brain
        s.fill = fill
        return s
    }

    private var allMoments: [(String, [GlyphStep])] {
        [("start", GlyphMoments.start),
         ("finish", GlyphMoments.finish(from: brain(fill: 0.9))),
         ("break", GlyphMoments.breakBegins(from: brain(fill: 0.9), completed: true)),
         ("early break", GlyphMoments.breakBegins(from: brain(fill: 0.4), completed: false)),
         ("wake", GlyphMoments.wake),
         ("wake into session", GlyphMoments.wakeIntoSession)]
    }

    @Test func eachMomentEndsAtItsRestingState() {
        #expect(GlyphMoments.start.last?.state == .brain)
        #expect(GlyphMoments.finish(from: brain(fill: 0.9)).last?.state == .particle)
        #expect(GlyphMoments.breakBegins(from: brain(fill: 0.9), completed: true).last?.state == GlyphMoments.latent)
        #expect(GlyphMoments.wake.last?.state == .particle)
        #expect(GlyphMoments.wakeIntoSession.last?.state == .brain)
    }

    @Test func restingStatesShowNoVirionExceptTheLatentOne() {
        #expect(!GlyphState.particle.virions.contains(where: { $0.isShown }))
        #expect(!GlyphState.brain.virions.contains(where: { $0.isShown }))
        #expect(GlyphMoments.latent.virions.filter(\.isShown).count == 1)
        #expect(GlyphMoments.isLatent(GlyphMoments.latent))
        #expect(!GlyphMoments.isLatent(.brain))
        #expect(!GlyphMoments.isLatent(.particle))
    }

    @Test func everyStateHasAllItsVirions() {
        for (name, steps) in allMoments {
            for step in steps { #expect(step.state.virions.count == Virion.count, "\(name)") }
        }
    }

    @Test func momentsAreShortAndPlayOnce() {
        for (name, steps) in allMoments {
            let total = GlyphMoments.duration(steps)
            #expect(total > 0.3, "\(name) is \(total) s")
            #expect(total <= 2.5, "\(name) is \(total) s")
        }
    }

    /// Every virion that shows stays inside the square at every frame, its
    /// line included, the whole glyph's pop scale taken into account.
    @Test func virionsStayInsideTheGlyph() {
        for (name, steps) in allMoments {
            let total = GlyphMoments.duration(steps)
            for i in 0...120 {
                let s = GlyphMoments.frame(steps, at: total * Double(i) / 120)
                for v in s.virions where v.alpha > 0.05 && v.scale > 0.05 {
                    let r = Double(Virion.radius) * v.scale + Double(Virion.lineWidth) / 2
                    let reach = (r + max(abs(v.x - 12), abs(v.y - 12))) * s.scale
                    #expect(reach <= 12.05, "\(name) at frame \(i): a virion reaches \(reach) from the centre")
                }
            }
        }
    }

    @Test func framesFollowTheSteps() {
        let steps = GlyphMoments.start
        #expect(GlyphMoments.frame(steps, at: 0) == steps[0].state)
        #expect(GlyphMoments.frame(steps, at: GlyphMoments.duration(steps) + 1) == .brain)
        // Half way through the landing, the virion is between perch and brain.
        let toLanding = steps.prefix(4).reduce(0) { $0 + $1.duration }
        let mid = GlyphMoments.frame(steps, at: toLanding + 0.12)
        #expect(mid.virions[0].y > 3.05 && mid.virions[0].y < 5.2)
    }

    @Test func easingRunsFromZeroToOne() {
        for timing in [GlyphStep.Timing.ease, .easeOut, .linear] {
            #expect(timing.progress(0) == 0)
            #expect(timing.progress(1) == 1)
            var last = 0.0
            for i in 1...20 {
                let p = timing.progress(Double(i) / 20)
                #expect(p >= last - 1e-9)
                last = p
            }
        }
        #expect(GlyphStep.Timing.easeOut.progress(0.3) > 0.5)
    }

    @Test func theLatentBrainIsAFaintOutlineWithADozingVirion() {
        let s = GlyphMoments.latent
        #expect(s.morph == 1)
        #expect(s.folds == 0)
        #expect(s.fill == 0)
        #expect(s.bodyAlpha < 0.6)
        #expect(s.virions[0].alpha < 1)
    }

    @Test func anEarlyEndIntoABreakSkipsThePop() {
        let steps = GlyphMoments.breakBegins(from: brain(fill: 0.4), completed: false)
        #expect(!steps.contains(where: { $0.state.scale > 1 }))
        #expect(!steps.contains(where: { $0.state.fill == 1 }))
    }

    @Test func framesDrawSomething() throws {
        for (name, steps) in allMoments {
            let total = GlyphMoments.duration(steps)
            for i in 0...6 {
                let s = GlyphMoments.frame(steps, at: total * Double(i) / 6)
                let image = try #require(FocusGlyph.bitmap(s, pointSize: 18, scale: 2), "\(name)")
                #expect(inkedPixels(image) > 20, "\(name) frame \(i) is blank")
            }
        }
    }

    @Test func theRestingParticleDrawsAsBefore() throws {
        // The virion fields at their defaults change nothing about the old
        // particle and brain.
        var old = GlyphState.particle
        old.virions = Array(repeating: Virion(), count: Virion.count)
        let a = try #require(FocusGlyph.bitmap(.particle, pointSize: 18, scale: 2))
        let b = try #require(FocusGlyph.bitmap(old, pointSize: 18, scale: 2))
        #expect(inkedPixels(a) == inkedPixels(b))
        #expect(inkedPixels(a) > 100)
    }

    private func inkedPixels(_ image: CGImage) -> Int {
        guard let data = image.dataProvider?.data, let bytes = CFDataGetBytePtr(data) else { return 0 }
        let stride = image.bytesPerRow
        var count = 0
        for y in 0..<image.height {
            for x in 0..<image.width where bytes[y * stride + x * 4 + 3] > 40 { count += 1 }
        }
        return count
    }
}
