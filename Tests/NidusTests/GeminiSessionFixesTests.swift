import Foundation
import Testing
@testable import Nidus

/// The 0.8.4 fixes from the outside review of 0.8.3: sessions, blocking and
/// history saving.
@MainActor
struct UntilWithoutASetupTests {
    @Test func anUntilLengthIsAFixedEndWithoutASetupToo() throws {
        let model = NidusModel()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        model.untilTarget = now.addingTimeInterval(40 * 60)
        let request = model.popoverRequest(now: now)
        #expect(request.hasFixedEnd, "a pause or sleep must not carry it past the time, and no break follows")
        let resolved = try #require(request.resolved(with: model.startDefaults, length: { (40, false) }))
        #expect(resolved.plan.fixedEnd && resolved.plan.breakLength == 0)
    }

    @Test func anUntilTypedAfterTheGoalIsAFixedEndWithoutASetup() {
        let model = NidusModel()
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        model.goalDraft = "Aims until 11:59pm"
        #expect(model.popoverRequest(now: now).hasFixedEnd)
    }

    @Test func anOrdinaryLengthIsNot() {
        let model = NidusModel()
        model.goalDraft = "Aims for 40m"
        #expect(!model.popoverRequest().hasFixedEnd)
        model.goalDraft = "Aims"
        #expect(!model.popoverRequest().hasFixedEnd)
    }
}

@MainActor
struct PausedFixedEndTests {
    @Test func aPausedFixedEndThatPassedWhileClosedEndsAtItsTimeNotAtRelaunch() throws {
        let h = Harness()
        let start = h.clock.now
        var meeting = plan(30)
        meeting.fixedEnd = true
        h.engine.start(meeting)
        h.clock.advance(10 * minute)
        h.engine.pause()
        h.clock.advance(3 * 24 * 60 * minute)
        let (engine, events) = h.relaunch()
        engine.tick()
        guard case .ended(let reason, let final)? = events.all.last else { Issue.record("not ended"); return }
        #expect(reason == .completed)
        #expect(final.endedAt == start.addingTimeInterval(30 * minute), "not three days later")
    }

    @Test func aRelaunchRemembersWhetherASessionOrBreakWasSaved() {
        let h = Harness()
        h.engine.start(plan(30))
        let (withSession, _) = h.relaunch()
        #expect(withSession.restoredSessionOrBreak)
        let empty = Harness()
        let (none, _) = empty.relaunch()
        #expect(!none.restoredSessionOrBreak)
    }
}

struct LoopbackAllowTests {
    @Test(arguments: ["http://localhost:3000/", "http://127.0.0.1:8765/projects", "http://[::1]:8080/", "http://app.localhost/"])
    func anAllowListNeverBlocksThisMacsOwnPages(_ url: String) {
        let rule = WebsiteRule(mode: .allow, domains: ["github.com"])
        #expect(!rule.blocks(url))
    }

    @Test func otherPagesAreStillBlockedAndABlockListIsUnchanged() {
        #expect(WebsiteRule(mode: .allow, domains: ["github.com"]).blocks("https://reddit.com/"))
        #expect(!WebsiteRule(mode: .allow, domains: ["github.com"]).blocks("https://github.com/x"))
        #expect(!WebsiteRule(mode: .block, domains: ["reddit.com"]).blocks("http://localhost:3000/"))
        #expect(!DomainMatcher.isLoopback("http://localhost.example.com/"))
        #expect(!DomainMatcher.isLoopback("http://127.0.0.1.example.com/"))
    }
}

struct SnoozeKeyTests {
    @Test func aSnoozeLiftsAnOlderRuleThatKeptWWW() {
        #expect(NidusModel.snoozeKey("reddit.com", in: ["www.reddit.com"]) == "www.reddit.com")
        #expect(NidusModel.snoozeKey("reddit.com", in: ["reddit.com", "www.reddit.com"]) == "reddit.com")
        #expect(NidusModel.snoozeKey("youtube.com/shorts", in: ["youtube.com/shorts"]) == "youtube.com/shorts")
        #expect(NidusModel.snoozeKey("x.com", in: []) == "x.com")
    }
}

struct HistoryWriterCoalescingTests {
    private final class Removed: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [[URL]] = []
        func append(_ urls: [URL]) { lock.withLock { all.append(urls) } }
        var lists: [[URL]] { lock.withLock { all } }
    }

    @Test func aNewerWriteKeepsTheFilesAnEarlierOneWasToRemove() {
        let started = DispatchSemaphore(value: 0)
        let release = DispatchSemaphore(value: 0)
        let removed = Removed()
        let writer = HistoryFileWriter { mutation in
            if removed.lists.isEmpty {
                started.signal()
                #expect(release.wait(timeout: .now() + 5) == .success)
            }
            if case .write(_, let urls) = mutation { removed.append(urls) }
        }
        let pending = URL(fileURLWithPath: "/tmp/history.pending-1.json")
        writer.enqueue(.write([]))
        #expect(started.wait(timeout: .now() + 5) == .success)
        writer.enqueue(.write([], thenRemove: [pending]))
        writer.enqueue(.write([]))
        release.signal()
        writer.flush()
        #expect(removed.lists == [[], [pending]], "the kept-aside file still goes once the write lands")
    }
}
