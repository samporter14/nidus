//
//  GlyphMoments.swift
//  Nidus
//
//  The menu bar glyph's three virus moments, each played once:
//
//  - Start: the resting particle shrinks into a small virion up top, the
//    brain grows in below it, the virion lands on it and slips inside, and
//    the filling begins.
//  - Finish: the brain fills, pops, and bursts into five virions; four fly
//    off and one comes back to the middle and grows into the resting
//    particle.
//  - Break: the brain fills and pops, then empties as a virion surfaces in
//    it; the brain dims to an outline and the virion dozes inside it,
//    latent, for the whole break. When the break ends it wakes with a hop:
//    it slips back in as the next session starts, or the brain unfolds back
//    into the particle if nothing follows.
//
//  The art is drawn for the 18 pt status item: a virion is a ring and a core,
//  about 4 pt across, with no tail or spikes to blur. Nothing loops; under
//  Reduce Motion the menu bar shows the resting states without the moments.
//
//  Each moment is a list of steps the glyph view plays in order: a state and
//  how long to take to reach it. A step of 0 seconds sets a state at once,
//  where nothing it changes is visible.
//

import Foundation

struct GlyphStep: Equatable, Sendable {
    enum Timing: Equatable, Sendable {
        /// The glyph's usual ease in and out.
        case ease
        /// Quick away, soft landing: for a landing or a burst.
        case easeOut
        case linear
    }

    var state: GlyphState
    var duration: Double
    var timing: Timing = .ease

    init(_ state: GlyphState, _ duration: Double, _ timing: Timing = .ease) {
        self.state = state
        self.duration = duration
        self.timing = timing
    }
}

enum GlyphMoments {
    /// The break's resting state: a faint brain outline with one virion
    /// dozing inside.
    static let latent: GlyphState = with(.brain) {
        $0.bodyAlpha = 0.45
        $0.folds = 0
        $0.virions[0] = Virion(x: 12.2, y: 12.6, scale: 0.95, alpha: 0.6)
    }

    /// The latent virion and its brain, whatever the brain's fill: a break is
    /// showing (or a wake has not finished).
    static func isLatent(_ state: GlyphState) -> Bool {
        state.morph >= 1 && state.folds < 0.5 && state.virions[0].isShown
    }

    // MARK: Start

    /// The particle becomes the brain by way of a virion landing on it. Ends
    /// at the empty brain; the session's fill takes over from there.
    static let start: [GlyphStep] = {
        let perch = (x: 13.4, y: 3.05)
        // The particle, with an invisible virion as big as it in the middle,
        // so the two cross-fade as they shrink to the perch together.
        let from = with(.particle) { $0.virions[0] = Virion(x: 12, y: 12, scale: Virion.particleScale, alpha: 0) }
        let perched = with(.particle) {
            $0.bodyScale = 0.28
            $0.bodyX = perch.x - 12
            $0.bodyY = perch.y - 12
            $0.bodyAlpha = 0
            $0.virions[0] = Virion(x: perch.x, y: perch.y, scale: 1, alpha: 1)
        }
        // Unseen: the body turns into a small brain, set low to leave room.
        let small = with(perched) {
            $0.morph = 1
            $0.detail = 0
            $0.bodyScale = 0.6
            $0.bodyX = 0
            $0.bodyY = 3.2
        }
        let grown = with(small) {
            $0.bodyScale = 0.8
            $0.bodyY = 2.2
            $0.bodyAlpha = 1
        }
        let landed = with(grown) { $0.virions[0] = Virion(x: 13.4, y: 5.2, scale: 1, alpha: 1) }
        let inside = with(landed) {
            $0.detail = 1
            $0.bodyScale = 1
            $0.bodyY = 0
            $0.virions[0] = Virion(x: 12.6, y: 10.5, scale: 0.35, alpha: 0)
        }
        return [
            GlyphStep(from, 0),
            GlyphStep(perched, 0.38),
            GlyphStep(small, 0),
            GlyphStep(grown, 0.32),
            GlyphStep(landed, 0.24, .easeOut),
            GlyphStep(inside, 0.5),
            GlyphStep(.brain, 0),
        ]
    }()

    // MARK: Finish

    /// From the brain as it stands (`current`): fill, pop, burst, and one
    /// virion grows back into the resting particle.
    static func finish(from current: GlyphState) -> [GlyphStep] {
        let full = topUp(current)
        let burstFrom = with(full) {
            for i in 0..<Virion.count { $0.virions[i] = Virion(x: 12, y: 11.5, scale: 0.4, alpha: 0) }
        }
        let burst = with(full) {
            $0.bodyAlpha = 0
            $0.bodyScale = 1.2
            for i in 0..<Virion.count { $0.virions[i] = ring(i, radius: 7.3, scale: 1, alpha: 1) }
        }
        let scattered = with(burst) {
            for i in 1..<Virion.count { $0.virions[i] = ring(i, radius: 9.2, scale: 0.7, alpha: 0) }
            $0.virions[0] = Virion(x: 12, y: 12, scale: 1.15, alpha: 1)
        }
        // Unseen: the body becomes a tiny particle under the last virion.
        let seed = with(scattered) {
            $0.morph = 0
            $0.detail = 0
            $0.fill = 0
            $0.folds = 1
            $0.bodyScale = 1.15 / Virion.particleScale
            for i in 1..<Virion.count { $0.virions[i] = Virion() }
        }
        let grown = with(.particle) { $0.virions[0] = Virion(x: 12, y: 12, scale: Virion.particleScale, alpha: 0) }
        return popSteps(from: current, full: full) + [
            GlyphStep(burstFrom, 0),
            GlyphStep(burst, 0.42, .easeOut),
            GlyphStep(scattered, 0.5),
            GlyphStep(seed, 0),
            GlyphStep(grown, 0.5),
            GlyphStep(.particle, 0),
        ]
    }

    // MARK: Break

    /// A completed session into a break: fill, pop, then the virion goes
    /// latent. An early end into a break skips the fill and pop.
    static func breakBegins(from current: GlyphState, completed: Bool) -> [GlyphStep] {
        var base = current
        base.alpha = 1
        base.offsetX = 0
        base.scale = 1
        let full = completed ? topUp(current) : base
        let surfacing = with(full) { $0.virions[0] = Virion(x: 12.2, y: 11.4, scale: 0.4, alpha: 0) }
        let surfaced = with(.brain) {
            $0.folds = 0.3
            $0.virions[0] = Virion(x: 12.2, y: 11.4, scale: 1, alpha: 1)
        }
        return (completed ? popSteps(from: current, full: full) : [GlyphStep(base, 0.2)]) + [
            GlyphStep(surfacing, 0),
            GlyphStep(surfaced, 0.55),
            GlyphStep(latent, 0.7),
        ]
    }

    /// The break is over and nothing follows: the virion wakes, and the brain
    /// unfolds back into the particle as the virion grows into it.
    static let wake: [GlyphStep] = hop() + [
        GlyphStep(with(.particle) { $0.virions[0] = Virion(x: 12, y: 12, scale: Virion.particleScale, alpha: 0) }, 0.7),
        GlyphStep(.particle, 0),
    ]

    /// The break is over and a session starts: the virion wakes and slips
    /// back in, and the brain brightens, empty, ready to fill.
    static let wakeIntoSession: [GlyphStep] = hop() + [
        GlyphStep(with(.brain) { $0.virions[0] = Virion(x: 12.2, y: 12, scale: 0.35, alpha: 0) }, 0.45),
        GlyphStep(.brain, 0),
    ]

    /// How long a moment takes.
    static func duration(_ steps: [GlyphStep]) -> Double {
        steps.reduce(0) { $0 + $1.duration }
    }

    // MARK: Frames

    /// The state on screen `time` seconds into a moment that starts from its
    /// first step, as the glyph view's animations would draw it: for the
    /// render harness and the tests.
    static func frame(_ steps: [GlyphStep], at time: Double) -> GlyphState {
        guard var current = steps.first?.state else { return .particle }
        var t = time
        for step in steps.dropFirst() {
            if step.duration <= 0 { current = step.state; continue }
            if t <= step.duration { return current.interpolated(to: step.state, step.timing.progress(t / step.duration)) }
            t -= step.duration
            current = step.state
        }
        return current
    }

    // MARK: Parts

    private static func hop() -> [GlyphStep] {
        let awake = with(latent) {
            $0.bodyAlpha = 0.6
            $0.virions[0] = Virion(x: 12.2, y: 10.6, scale: 1, alpha: 1)
        }
        let down = with(awake) { $0.virions[0].y = 12.2 }
        return [GlyphStep(awake, 0.22, .easeOut), GlyphStep(down, 0.2)]
    }

    /// The brain filled to the top, as it was otherwise.
    private static func topUp(_ current: GlyphState) -> GlyphState {
        with(current) {
            $0.fill = 1
            $0.alpha = 1
            $0.offsetX = 0
            $0.scale = 1
        }
    }

    private static func popSteps(from current: GlyphState, full: GlyphState) -> [GlyphStep] {
        [GlyphStep(full, 0.4), GlyphStep(with(full) { $0.scale = 1.1 }, 0.18), GlyphStep(full, 0.16)]
    }

    /// The `i`th of five places on a circle about the centre, from the top.
    private static func ring(_ i: Int, radius: Double, scale: Double, alpha: Double) -> Virion {
        let a = (-90 + 72 * Double(i)) * .pi / 180
        return Virion(x: 12 + radius * cos(a), y: 12 + radius * sin(a), scale: scale, alpha: alpha)
    }

    private static func with(_ state: GlyphState, _ change: (inout GlyphState) -> Void) -> GlyphState {
        var s = state
        change(&s)
        return s
    }
}

extension GlyphStep.Timing {
    /// The eased progress at linear progress `x`: the same cubic curves the
    /// glyph view hands Core Animation.
    func progress(_ x: Double) -> Double {
        switch self {
        case .ease: Self.cubic(x, 0.65, 0, 0.35, 1)
        case .easeOut: Self.cubic(x, 0.2, 0.8, 0.3, 1)
        case .linear: min(1, max(0, x))
        }
    }

    private static func cubic(_ x: Double, _ x1: Double, _ y1: Double, _ x2: Double, _ y2: Double) -> Double {
        if x <= 0 { return 0 }
        if x >= 1 { return 1 }
        var lo = 0.0, hi = 1.0, t = x
        for _ in 0..<40 {
            t = (lo + hi) / 2
            let u = 1 - t
            if 3 * u * u * t * x1 + 3 * u * t * t * x2 + t * t * t < x { lo = t } else { hi = t }
        }
        let u = 1 - t
        return 3 * u * u * t * y1 + 3 * u * t * t * y2 + t * t * t
    }
}

extension GlyphState {
    /// Every value part of the way to `other`'s.
    func interpolated(to other: GlyphState, _ t: Double) -> GlyphState {
        func mix(_ a: Double, _ b: Double) -> Double { a + (b - a) * t }
        var s = self
        s.morph = mix(morph, other.morph)
        s.fill = mix(fill, other.fill)
        s.detail = mix(detail, other.detail)
        s.alpha = mix(alpha, other.alpha)
        s.offsetX = mix(offsetX, other.offsetX)
        s.scale = mix(scale, other.scale)
        s.bodyAlpha = mix(bodyAlpha, other.bodyAlpha)
        s.bodyScale = mix(bodyScale, other.bodyScale)
        s.bodyX = mix(bodyX, other.bodyX)
        s.bodyY = mix(bodyY, other.bodyY)
        s.folds = mix(folds, other.folds)
        s.virions = zip(virions, other.virions).map { a, b in
            Virion(x: mix(a.x, b.x), y: mix(a.y, b.y), scale: mix(a.scale, b.scale), alpha: mix(a.alpha, b.alpha))
        }
        return s
    }
}
