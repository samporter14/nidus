import Testing
@testable import Nidus

struct ProtectionNoticeMemoryTests {
    @Test @MainActor func closedOrAlreadyBlockedBrowsersNeverInterrupt() {
        let candidates = ["org.mozilla.firefox", "app.zen-browser.zen", "com.apple.Safari"]
        #expect(UncoveredBrowsers.runningToOffer(candidates, running: [], blockedAsApp: { _ in false }).isEmpty)
        #expect(UncoveredBrowsers.runningToOffer(candidates, running: ["org.mozilla.firefox"],
                                                blockedAsApp: { _ in false }) == ["org.mozilla.firefox"])
        #expect(UncoveredBrowsers.runningToOffer(candidates, running: ["org.mozilla.firefox"],
                                                blockedAsApp: { _ in true }).isEmpty)
    }

    @Test func unchangedGapDoesNotInterruptAgain() {
        var memory = ProtectionNoticeMemory()
        let firefox = "unsupported:org.mozilla.firefox"
        #expect(memory.nextWarnings(for: [firefox]) == [firefox])
        memory.didPresent([firefox])
        #expect(memory.nextWarnings(for: [firefox]).isEmpty)
        #expect(memory.nextWarnings(for: [firefox]).isEmpty)
    }

    @Test func acknowledgementSurvivesRestartsButNewProblemDoesNotDisappear() {
        var memory = ProtectionNoticeMemory()
        let consent = "consent:com.google.Chrome"
        let denied = "denied:com.google.Chrome"
        memory.acknowledge([consent])
        var restarted = ProtectionNoticeMemory(acknowledged: memory.acknowledged)
        #expect(restarted.nextWarnings(for: [consent]).isEmpty)
        #expect(restarted.nextWarnings(for: [consent, denied]) == [denied])
    }

    @Test func unacknowledgedGapCanWarnAfterItActuallyResolved() {
        var memory = ProtectionNoticeMemory()
        let firefox = "unsupported:org.mozilla.firefox"
        memory.didPresent([firefox])
        #expect(memory.nextWarnings(for: []).isEmpty)
        #expect(memory.nextWarnings(for: [firefox]) == [firefox])
        memory.acknowledge([firefox])
        #expect(memory.nextWarnings(for: []).isEmpty)
        #expect(memory.nextWarnings(for: [firefox]).isEmpty)
    }

    @Test func anAcknowledgedPermissionGapThatClosedWarnsAgainWhenItComesBack() {
        var memory = ProtectionNoticeMemory()
        let consent = "consent:com.apple.Safari"
        #expect(memory.nextWarnings(for: [consent]) == [consent])
        memory.didPresent([consent])
        memory.acknowledge([consent])
        // Safari closed: not relevant, but nothing says the gap closed.
        #expect(memory.nextWarnings(for: []).isEmpty)
        #expect(memory.nextWarnings(for: [consent]).isEmpty, "still acknowledged")
        // Allowed, and Safari answers: the gap closed.
        #expect(memory.nextWarnings(for: [], resolved: [consent]).isEmpty)
        #expect(!memory.acknowledged.contains(consent))
        // Lost again months later: it warns.
        #expect(memory.nextWarnings(for: [consent]) == [consent])
    }

    @Test func aGapStillOpenIsNotResolvedByAnotherKind() {
        var memory = ProtectionNoticeMemory()
        let denied = "denied:com.apple.Safari"
        memory.acknowledge([denied])
        // A key reported as both open and closed stays open.
        #expect(memory.nextWarnings(for: [denied], resolved: [denied]).isEmpty)
        #expect(memory.acknowledged.contains(denied))
    }

    @Test func acknowledgementStorageIsBounded() {
        var memory = ProtectionNoticeMemory()
        memory.acknowledge((0..<200).map { "unsupported:browser.\($0)" })
        #expect(memory.acknowledged.count == ProtectionNoticeMemory.limit)
        #expect(memory.acknowledged.last == "unsupported:browser.199")
    }
}

struct BrowserReadFailureTests {
    @Test func threeFailedReadsInARowAndTheRunEndsOnAnAnswer() {
        let safari = "com.apple.Safari", chrome = "com.google.Chrome"
        var counts: [String: Int] = [:]
        counts = FocusController.countingReadFailures(counts, access: [safari: .timedOut, chrome: .needsConsent])
        counts = FocusController.countingReadFailures(counts, access: [safari: .failed(-1)])
        #expect(counts[safari] == 2 && counts[chrome] == nil, "a permission answer is not a failed read")
        counts = FocusController.countingReadFailures(counts, access: [safari: .timedOut])
        #expect(counts[safari] == FocusController.readFailuresBeforeNotAnswering)
        counts = FocusController.countingReadFailures(counts, access: [:])
        #expect(counts.isEmpty, "an answer ends the run")
    }

    @Test func aBrowserNotAnsweringIsNotCalledWatched() {
        var status = ProtectionStatus()
        status.watched = ["Chrome"]
        status.notAnswering = ["Safari"]
        #expect(!status.isComplete)
        #expect(status.line == "Safari isn\u{2019}t answering")
        status.notAnswering = ["Safari", "Chrome"]
        #expect(status.line == "Safari and Chrome aren\u{2019}t answering")
    }
}
