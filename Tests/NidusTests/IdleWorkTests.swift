//
//  IdleWorkTests.swift
//  NidusTests
//
//  0.8.1: a paused session doesn't rewrite session.json every 15 s, and
//  nothing is swept behind the lock screen; the unlock sweeps at once.
//

import Foundation
import Synchronization
import Testing
@testable import Nidus

@MainActor
struct IdleWorkTests {
    private final class CountingStore: SessionStore {
        var saves = 0
        func load() -> SessionRecord? { nil }
        func save(_ record: SessionRecord) { saves += 1 }
    }

    private let plan = SessionPlan(goal: "", duration: 60 * 60, mode: .block, apps: [], websites: ["youtube.com"])

    @Test func aPausedSessionWritesNothingAtACheckpoint() {
        let store = CountingStore()
        final class Clock { var now = Date(timeIntervalSinceReferenceDate: 800_000_000) }
        let clock = Clock()
        let engine = SessionEngine(store: store, now: { clock.now })
        engine.start(plan)
        clock.now += 60
        engine.checkpoint()
        let afterRunning = store.saves
        engine.pause()
        let afterPause = store.saves
        #expect(afterPause > afterRunning, "pausing is saved")
        clock.now += 15
        engine.checkpoint()
        clock.now += 15
        engine.checkpoint()
        #expect(store.saves == afterPause, "the clock hasn't moved: nothing to write")
        engine.resume()
        clock.now += 15
        let afterResume = store.saves
        engine.checkpoint()
        #expect(store.saves == afterResume + 1, "running again: written")
    }

    @Test func nothingIsSweptBehindTheLockScreenAndTheUnlockSweeps() async {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nidus-idle-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        final class Clock { var now = Date(timeIntervalSinceReferenceDate: 800_000_000) }
        let clock = Clock()
        let controller = FocusController(directory: dir, now: { clock.now })
        let sweeps = Mutex(0)
        controller.sweepWork = { _, _, _, _ in sweeps.withLock { $0 += 1 }; return ([], [:]) }
        controller.start()
        defer { controller.stop() }
        controller.start(plan)
        func settle() async { for _ in 0..<30 { try? await Task.sleep(for: .milliseconds(10)) } }
        // The start's own sweep, landed, before the lock.
        for _ in 0..<200 where sweeps.withLock({ $0 }) == 0 { try? await Task.sleep(for: .milliseconds(10)) }
        await settle()
        controller.screenDidLock()
        await settle()
        let locked = sweeps.withLock { $0 }
        for _ in 0..<12 {
            clock.now += 1
            controller.tick()
        }
        await settle()
        #expect(sweeps.withLock { $0 } == locked, "no sweeps while locked")
        controller.screenDidUnlock()
        for _ in 0..<200 where sweeps.withLock({ $0 }) == locked { try? await Task.sleep(for: .milliseconds(10)) }
        await settle()
        #expect(sweeps.withLock { $0 } == locked + 1, "the unlock sweeps")
    }
}

@MainActor
struct QuitCountTests {
    @Test func oneLaunchSeenTwiceIsOneQuit() {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nidus-quit-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: dir) }
        let controller = FocusController(directory: dir)
        controller.sweepWork = { _, _, _, _ in ([], [:]) }
        controller.start()
        defer { controller.stop() }
        controller.start(SessionPlan(goal: "", duration: 25 * 60, mode: .block, apps: ["com.example.game"], websites: []))
        // didLaunch, then didActivate, for the same launch.
        controller.appWasBlocked(bundleID: "com.example.game", name: "Game", quit: true)
        controller.appWasBlocked(bundleID: "com.example.game", name: "Game", quit: true)
        #expect(controller.engine.session?.quitCounts["com.example.game"] == 1)
        #expect(controller.engine.session?.blocks["com.example.game"] == 1)
    }
}

@Suite("Activity: apps with no bundle identifier")
struct NoBundleIdentifierTests {
    @Test func aBundleIdentifierIsUsedWhenThereIsOne() {
        let found = ActivityFrontApp.identity(bundleID: "com.apple.Safari", executable: URL(fileURLWithPath: "/x/Safari"),
                                              localizedName: "Safari")
        #expect(found?.id == "com.apple.Safari" && found?.name == "Safari")
    }

    @Test func anAppWithoutOneIsRecordedByItsExecutable() {
        let found = ActivityFrontApp.identity(bundleID: nil, executable: URL(fileURLWithPath: "/opt/homebrew/bin/python3.12"),
                                              localizedName: "Python")
        #expect(found?.id == "exec:python3.12")
        #expect(found?.name == "Python")
        let unnamed = ActivityFrontApp.identity(bundleID: "", executable: URL(fileURLWithPath: "/usr/local/bin/viewer"),
                                                localizedName: nil)
        #expect(unnamed?.id == "exec:viewer" && unnamed?.name == "viewer")
    }

    @Test func withNeitherNothingIsRecorded() {
        #expect(ActivityFrontApp.identity(bundleID: nil, executable: nil, localizedName: "Ghost") == nil)
    }
}
