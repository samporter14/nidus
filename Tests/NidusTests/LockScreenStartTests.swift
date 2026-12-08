//
//  LockScreenStartTests.swift
//  NidusTests
//
//  0.8.1: nothing focuses behind the lock screen. A break that runs out while
//  the Mac is locked but awake waits for the unlock; a session that begins
//  behind the lock (schedule, Focus filter, Shortcut, relaunch) is paused
//  until the unlock, as one running at the lock is.
//

import Foundation
import Testing
@testable import Nidus

@MainActor
struct LockScreenStartTests {
    private func harness() -> (Harness, Locked) {
        let h = Harness()
        h.engine.breakLength = 5 * minute
        let locked = Locked()
        h.engine.isAway = { locked.value }
        return (h, locked)
    }

    final class Locked { var value = false }

    @Test func aBreakThatRunsOutBehindTheLockWaitsForTheUnlock() {
        let (h, locked) = harness()
        h.engine.start(plan(25))
        h.clock.advance(25 * minute)
        h.engine.tick()
        #expect(h.engine.isOnBreak)
        locked.value = true
        h.clock.advance(5 * minute + 10)
        h.engine.tick()
        #expect(h.engine.isOnBreak, "the break waits: nobody is there to start")
        #expect(h.engine.session == nil)
        // Unlocked within the grace: the next block starts then.
        locked.value = false
        h.engine.tick()
        #expect(h.engine.isRunning)
    }

    @Test func aLongLockAfterTheBreakDropsTheNextBlock() {
        let (h, locked) = harness()
        h.engine.start(plan(25))
        h.clock.advance(25 * minute)
        h.engine.tick()
        locked.value = true
        h.clock.advance(5 * minute)
        h.engine.tick()
        h.clock.advance(60 * minute)
        h.engine.tick()
        #expect(h.engine.isOnBreak)
        locked.value = false
        h.engine.tick()
        #expect(!h.engine.isOnBreak)
        #expect(h.engine.session == nil, "as after a closed lid")
        #expect(h.events.last == .breakEnded)
    }

    private func controller(_ dir: URL, clock: TestClock) -> FocusController {
        let controller = FocusController(directory: dir, now: { clock.now })
        controller.blocksNothing = true
        return controller
    }

    private let sitePlan = SessionPlan(goal: "", duration: 25 * 60, mode: .block, apps: [], websites: ["youtube.com"])

    @Test func aSessionStartedBehindTheLockWaitsForTheUnlock() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nidus-lock-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let clock = TestClock()
        let controller = controller(dir, clock: clock)
        controller.start()
        defer { controller.stop() }
        controller.screenDidLock()
        controller.start(sitePlan)
        #expect(controller.engine.isPaused, "nobody is there: it does not count down")
        clock.advance(10 * minute)
        controller.tick()
        #expect(controller.engine.remaining == 25 * minute)
        controller.screenDidUnlock()
        #expect(controller.engine.isRunning)
        #expect(controller.engine.remaining == 25 * minute)
    }

    @Test func aStartWithTheScreenUnlockedRuns() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nidus-lock-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let clock = TestClock()
        let controller = controller(dir, clock: clock)
        controller.start()
        defer { controller.stop() }
        controller.start(sitePlan)
        #expect(controller.engine.isRunning)
    }

    @Test func aRelaunchBehindTheLockPausesTheRestoredSession() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nidus-lock-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let clock = TestClock()
        let first = controller(dir, clock: clock)
        first.start()
        first.start(sitePlan)
        first.stop()

        let second = controller(dir, clock: clock)
        second.lockedAtLaunch = { true }
        second.start()
        defer { second.stop() }
        #expect(second.screenIsLocked)
        #expect(second.engine.isPaused)
        second.screenDidUnlock()
        #expect(second.engine.isRunning)
    }
}
