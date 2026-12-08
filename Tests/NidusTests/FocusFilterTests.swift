//
//  FocusFilterTests.swift
//  NidusTests
//
//  The Focus filter (FocusFilter.swift): when it starts and ends a session,
//  the remembered start, and the loop a Focus and a Shortcut could make,
//  against a fake session. Whether macOS calls the intent when a Focus turns
//  on or off is up to the system, and not tested here.
//

import Foundation
import Testing
@testable import Nidus

/// The fake session, plus the start time the filter remembers.
@MainActor
final class FakeFilterTarget: FocusFilterTarget {
    let inner = FakeFocusTarget()
    var sessionStartedAt: Date?
    private var clock = Date(timeIntervalSinceReferenceDate: 800_000_000)

    var startsStrict: Bool { get { inner.defaultStrict } set { inner.defaultStrict = newValue } }
    var commandStatus: FocusStatus { inner.commandStatus }
    var setups: [FocusSetup] { get { inner.setups } set { inner.setups = newValue } }
    var categories: [FocusCategory] { inner.categories }

    func startFromOutside(_ request: SessionRequest) -> OutsideStart {
        let result = inner.startFromOutside(request)
        if result == .started { clock.addTimeInterval(60); sessionStartedAt = clock }
        return result
    }

    func endFromOutside() -> OutsideEnd {
        let result = inner.endFromOutside()
        if result == .endsSession { sessionStartedAt = nil }
        return result
    }

    func extendSession(by seconds: TimeInterval) { inner.extendSession(by: seconds) }

    /// The user starts a session by hand, at a time of their own.
    func startByHand(at date: Date, strict: Bool = false) {
        inner.state = .running
        inner.isStrict = strict
        sessionStartedAt = date
    }
}

private func freshDefaults() -> (UserDefaults, String) {
    let name = "local.sam.nidus.tests.focusfilter.\(UUID().uuidString)"
    return (UserDefaults(suiteName: name)!, name)
}

// MARK: - Decisions

struct FocusFilterDecisionTests {
    private let t = Date(timeIntervalSinceReferenceDate: 1_000)

    @Test func activationStartsOnlyIntoSilence() {
        #expect(FocusFilterDecision.onActivate(sessionRunning: false, onBreak: false) == .start)
        #expect(FocusFilterDecision.onActivate(sessionRunning: true, onBreak: false) == .ignore)
        #expect(FocusFilterDecision.onActivate(sessionRunning: false, onBreak: true) == .ignore)
        #expect(FocusFilterDecision.onActivate(sessionRunning: true, onBreak: true) == .ignore)
    }

    @Test func deactivationEndsOnlyTheSameNonStrictSession() {
        #expect(FocusFilterDecision.onDeactivate(currentStartedAt: t, currentStrict: false, storedStartedAt: t) == .end)
        #expect(FocusFilterDecision.onDeactivate(currentStartedAt: t, currentStrict: true, storedStartedAt: t) == .leave)
        #expect(FocusFilterDecision.onDeactivate(currentStartedAt: t.addingTimeInterval(1), currentStrict: false, storedStartedAt: t) == .leave)
        #expect(FocusFilterDecision.onDeactivate(currentStartedAt: nil, currentStrict: false, storedStartedAt: t) == .leave)
        #expect(FocusFilterDecision.onDeactivate(currentStartedAt: t, currentStrict: false, storedStartedAt: nil) == .leave)
        #expect(FocusFilterDecision.onDeactivate(currentStartedAt: nil, currentStrict: false, storedStartedAt: nil) == .leave)
    }
}

// MARK: - The remembered start

struct FocusFilterMarkerTests {
    @Test func theStartTimeRoundTripsExactly() {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let marker = FocusFilterMarker(defaults: defaults)
        #expect(marker.startedAt == nil)
        let date = Date(timeIntervalSinceReferenceDate: 801_234_567.891_234)
        marker.startedAt = date
        // A second reader, as after a relaunch.
        #expect(FocusFilterMarker(defaults: defaults).startedAt == date)
        marker.startedAt = nil
        #expect(FocusFilterMarker(defaults: defaults).startedAt == nil)
        #expect(defaults.object(forKey: FocusFilterMarker.key) == nil)
    }
}

// MARK: - Turning a Focus on and off

@MainActor
struct FocusFilterRunTests {
    private func rig() -> (FakeFilterTarget, FocusFilterMarker, UserDefaults, String, String) {
        let (defaults, name) = freshDefaults()
        let target = FakeFilterTarget()
        var setup = FocusSetup(name: "Writing")
        setup.categoryIDs = ["social"]
        target.setups = [setup]
        return (target, FocusFilterMarker(defaults: defaults), defaults, name, setup.id.uuidString)
    }

    @Test func onStartsTheSetupWithoutAskingForBrowserAccessAndRemembersIt() throws {
        let (target, marker, defaults, name, id) = rig()
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(try FocusFilter.activate(setupID: id, on: target, marker: marker) == .started)
        #expect(target.inner.started.count == 1)
        #expect(target.inner.started.first?.asksBrowserAccess == false)
        #expect(marker.startedAt == target.sessionStartedAt)
        #expect(marker.startedAt != nil)
    }

    @Test func offEndsWhatTheFilterStarted() throws {
        let (target, marker, defaults, name, id) = rig()
        defer { defaults.removePersistentDomain(forName: name) }
        try FocusFilter.activate(setupID: id, on: target, marker: marker)
        #expect(FocusFilter.deactivate(on: target, marker: marker) == .ended)
        #expect(target.inner.state == .idle)
        #expect(marker.startedAt == nil)
    }

    @Test func offSurvivesARelaunch() throws {
        let (target, marker, defaults, name, id) = rig()
        defer { defaults.removePersistentDomain(forName: name) }
        try FocusFilter.activate(setupID: id, on: target, marker: marker)
        // The same session and the same defaults, a new reader.
        #expect(FocusFilter.deactivate(on: target, marker: FocusFilterMarker(defaults: defaults)) == .ended)
    }

    @Test func aSessionAlreadyOnIsNeverReplaced() throws {
        let (target, marker, defaults, name, id) = rig()
        defer { defaults.removePersistentDomain(forName: name) }
        target.startByHand(at: Date(timeIntervalSinceReferenceDate: 5))
        #expect(try FocusFilter.activate(setupID: id, on: target, marker: marker) == .keptWhatWasOn)
        #expect(target.inner.started.isEmpty)
        #expect(marker.startedAt == nil)
        // And turning the Focus off then leaves the user's own session be.
        #expect(FocusFilter.deactivate(on: target, marker: marker) == .nothingToEnd)
        #expect(target.inner.state == .running)
    }

    @Test func aBreakIsNotReplacedEither() throws {
        let (target, marker, defaults, name, id) = rig()
        defer { defaults.removePersistentDomain(forName: name) }
        target.inner.state = .onBreak
        #expect(try FocusFilter.activate(setupID: id, on: target, marker: marker) == .keptWhatWasOn)
        #expect(target.inner.started.isEmpty)
    }

    @Test func aStrictSessionIsNeverEnded() throws {
        let (target, marker, defaults, name, id) = rig()
        defer { defaults.removePersistentDomain(forName: name) }
        var strictSetup = FocusSetup(name: "Locked in")
        strictSetup.strict = true
        strictSetup.categoryIDs = ["social"]
        target.setups = [strictSetup]
        try FocusFilter.activate(setupID: strictSetup.id.uuidString, on: target, marker: marker)
        #expect(target.inner.isStrict)
        #expect(FocusFilter.deactivate(on: target, marker: marker) == .leftRunning)
        #expect(target.inner.state == .running)
        #expect(target.inner.endCalls == 0)
        #expect(marker.startedAt == nil)
    }

    @Test func aSessionTheUserStartedAfterwardsIsLeftAlone() throws {
        let (target, marker, defaults, name, id) = rig()
        defer { defaults.removePersistentDomain(forName: name) }
        try FocusFilter.activate(setupID: id, on: target, marker: marker)
        // The filter's session ends some other way; the user starts another.
        target.inner.state = .idle
        target.startByHand(at: Date(timeIntervalSinceReferenceDate: 900_000_000))
        #expect(FocusFilter.deactivate(on: target, marker: marker) == .leftRunning)
        #expect(target.inner.state == .running)
        #expect(marker.startedAt == nil)
    }

    @Test func aStaleNoteIsClearedWhenSomethingElseIsOn() throws {
        let (target, marker, defaults, name, id) = rig()
        defer { defaults.removePersistentDomain(forName: name) }
        marker.startedAt = Date(timeIntervalSinceReferenceDate: 42)
        target.startByHand(at: Date(timeIntervalSinceReferenceDate: 43))
        #expect(try FocusFilter.activate(setupID: id, on: target, marker: marker) == .keptWhatWasOn)
        #expect(marker.startedAt == nil)
    }

    @Test func aRepeatedOnKeepsTheNoteOfTheSessionItStarted() throws {
        let (target, marker, defaults, name, id) = rig()
        defer { defaults.removePersistentDomain(forName: name) }
        try FocusFilter.activate(setupID: id, on: target, marker: marker)
        let first = marker.startedAt
        #expect(try FocusFilter.activate(setupID: id, on: target, marker: marker) == .keptWhatWasOn)
        #expect(marker.startedAt == first)
        #expect(FocusFilter.deactivate(on: target, marker: marker) == .ended)
    }

    @Test func aDeletedSetupFailsInsteadOfStartingTheDefaults() {
        let (target, marker, defaults, name, _) = rig()
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(throws: FocusIntentError.setupNotFound) {
            try FocusFilter.activate(setupID: UUID().uuidString, on: target, marker: marker)
        }
        #expect(target.inner.started.isEmpty)
    }

    @Test func offWithNothingRememberedDoesNothing() {
        let (target, marker, defaults, name, _) = rig()
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(FocusFilter.deactivate(on: target, marker: marker) == .nothingToEnd)
        #expect(target.inner.endCalls == 0)
    }

    /// A setup whose start Shortcut turns on a Focus whose filter starts the
    /// same setup: the Focus turning on finds the session already running and
    /// does nothing, so the two cannot start each other forever.
    @Test func aSetupAndAFocusThatStartEachOtherSettleAfterOneStart() throws {
        let (target, marker, defaults, name, id) = rig()
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(try FocusFilter.activate(setupID: id, on: target, marker: marker) == .started)
        // The setup's start Shortcut turns the Focus on; its filter fires again.
        for _ in 0..<3 {
            #expect(try FocusFilter.activate(setupID: id, on: target, marker: marker) == .keptWhatWasOn)
        }
        #expect(target.inner.started.count == 1)
    }
}

// MARK: - 0.8.1: what Nidus has ticked, and the break and session after

extension FakeFilterTarget {
    /// The session ran its length into a break, as the engine reports it.
    func runIntoBreak(marker: FocusFilterMarker) {
        guard let startedAt = sessionStartedAt else { return }
        let final = SessionState(plan: plan(25), startedAt: startedAt, phase: .running(deadline: startedAt), budget: 1500)
        inner.state = .onBreak
        sessionStartedAt = nil
        FocusFilter.follow(.ended(.completed, final), sessionStartedAt: nil, sessionIsContinuation: false,
                           onBreak: true, marker: marker)
    }

    /// The break ran out and the next session began.
    func breakHandsOver(marker: FocusFilterMarker, at date: Date) {
        inner.state = .running
        sessionStartedAt = date
        FocusFilter.follow(.started, sessionStartedAt: date, sessionIsContinuation: true, onBreak: false, marker: marker)
    }
}

@MainActor
struct FocusFilterTickedTests {
    private func rig() -> (FakeFilterTarget, FocusFilterMarker, UserDefaults, String, String) {
        let (defaults, name) = freshDefaults()
        let target = FakeFilterTarget()
        var setup = FocusSetup(name: "Writing")
        setup.categoryIDs = ["video"]
        target.setups = [setup]
        return (target, FocusFilterMarker(defaults: defaults), defaults, name, setup.id.uuidString)
    }

    @Test func theChoiceIsOnWhenEitherIsSetAndTheSetupWins() {
        #expect(FocusFilterChoice(setupID: nil, usesPopover: false) == .off)
        #expect(FocusFilterChoice(setupID: nil, usesPopover: true) == .popover)
        #expect(FocusFilterChoice(setupID: "a", usesPopover: false) == .setup("a"))
        #expect(FocusFilterChoice(setupID: "a", usesPopover: true) == .setup("a"))
    }

    @Test func onWithTheTickedChoiceStartsOpenEndedAndRemembersIt() throws {
        let (target, marker, defaults, name, _) = rig()
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(try FocusFilter.activate(setupID: nil, on: target, marker: marker) == .started)
        let request = try #require(target.inner.started.first)
        #expect(request.minutes == 0, "until the Focus turns off")
        #expect(request.breakMinutes == 0)
        #expect(request.asksBrowserAccess == false)
        #expect(request.categoryIDs == nil, "the popover's ticks")
        #expect(target.inner.isOpenEnded)
        #expect(marker.startedAt == target.sessionStartedAt)
    }

    @Test func offEndsTheTickedSession() throws {
        let (target, marker, defaults, name, _) = rig()
        defer { defaults.removePersistentDomain(forName: name) }
        try FocusFilter.activate(setupID: nil, on: target, marker: marker)
        #expect(FocusFilter.deactivate(on: target, marker: marker) == .ended)
        #expect(target.inner.state == .idle)
        #expect(marker.startedAt == nil)
    }

    @Test func onDuringASessionOrABreakChangesNothing() throws {
        let (target, marker, defaults, name, _) = rig()
        defer { defaults.removePersistentDomain(forName: name) }
        target.startByHand(at: Date(timeIntervalSinceReferenceDate: 5))
        #expect(try FocusFilter.activate(setupID: nil, on: target, marker: marker) == .keptWhatWasOn)
        target.inner.state = .onBreak
        target.sessionStartedAt = nil
        #expect(try FocusFilter.activate(setupID: nil, on: target, marker: marker) == .keptWhatWasOn)
        #expect(target.inner.started.isEmpty)
        #expect(marker.startedAt == nil)
    }

    @Test func strictModeKeepsThePopoversLength() throws {
        let (target, marker, defaults, name, _) = rig()
        defer { defaults.removePersistentDomain(forName: name) }
        target.startsStrict = true
        try FocusFilter.activate(setupID: nil, on: target, marker: marker)
        let request = try #require(target.inner.started.first)
        #expect(request.minutes == nil, "the popover's length, not open-ended")
        #expect(target.inner.isStrict)
        #expect(!target.inner.isOpenEnded)
    }

    @Test func nothingTickedFailsLikeNothingToBlock() {
        let (target, marker, defaults, name, _) = rig()
        defer { defaults.removePersistentDomain(forName: name) }
        target.inner.defaultCategoryIDs = []
        #expect(throws: FocusIntentError.nothingToBlock) {
            try FocusFilter.activate(setupID: nil, on: target, marker: marker)
        }
        #expect(marker.startedAt == nil)
    }

    @Test func aSetupAndTheSwitchTogetherStartTheSetup() throws {
        let (target, marker, defaults, name, id) = rig()
        defer { defaults.removePersistentDomain(forName: name) }
        let choice = FocusFilterChoice(setupID: id, usesPopover: true)
        guard case .setup(let chosen) = choice else { Issue.record("the setup wins"); return }
        try FocusFilter.activate(setupID: chosen, on: target, marker: marker)
        let request = try #require(target.inner.started.first)
        #expect(request.categoryIDs == ["video"], "the setup's categories")
        #expect(request.minutes != 0)
    }

    @Test func offWithBothAtTheirDefaultsAndNoNoteDoesNothing() {
        let (target, marker, defaults, name, _) = rig()
        defer { defaults.removePersistentDomain(forName: name) }
        target.startByHand(at: Date(timeIntervalSinceReferenceDate: 5))
        #expect(FocusFilterChoice(setupID: nil, usesPopover: false) == .off)
        #expect(FocusFilter.deactivate(on: target, marker: marker) == .nothingToEnd)
        #expect(target.inner.endCalls == 0)
        #expect(target.inner.state == .running)
    }

    @Test func offDuringTheBreakEndsItAndNothingStartsAfter() throws {
        let (target, marker, defaults, name, id) = rig()
        defer { defaults.removePersistentDomain(forName: name) }
        try FocusFilter.activate(setupID: id, on: target, marker: marker)
        target.runIntoBreak(marker: marker)
        #expect(marker.onBreak)
        // A relaunch in the break: a new reader of the same note.
        #expect(FocusFilter.deactivate(on: target, marker: FocusFilterMarker(defaults: defaults)) == .ended)
        #expect(target.inner.state == .idle, "the break ended, so no session follows it")
        #expect(marker.startedAt == nil)
        #expect(!marker.onBreak)
    }

    @Test func offDuringTheFollowOnSessionEndsIt() throws {
        let (target, marker, defaults, name, id) = rig()
        defer { defaults.removePersistentDomain(forName: name) }
        try FocusFilter.activate(setupID: id, on: target, marker: marker)
        target.runIntoBreak(marker: marker)
        let next = Date(timeIntervalSinceReferenceDate: 900_000_000)
        target.breakHandsOver(marker: marker, at: next)
        #expect(marker.startedAt == next)
        #expect(!marker.onBreak)
        #expect(FocusFilter.deactivate(on: target, marker: marker) == .ended)
        #expect(target.inner.state == .idle)
    }

    @Test func aStrictFollowOnIsNotEnded() throws {
        let (target, marker, defaults, name, id) = rig()
        defer { defaults.removePersistentDomain(forName: name) }
        try FocusFilter.activate(setupID: id, on: target, marker: marker)
        target.runIntoBreak(marker: marker)
        target.breakHandsOver(marker: marker, at: Date(timeIntervalSinceReferenceDate: 900_000_000))
        target.inner.isStrict = true
        #expect(FocusFilter.deactivate(on: target, marker: marker) == .leftRunning)
        #expect(target.inner.state == .running)
    }

    @Test func aSessionStartedByHandAfterTheFiltersEndedIsLeftAlone() throws {
        let (target, marker, defaults, name, id) = rig()
        defer { defaults.removePersistentDomain(forName: name) }
        try FocusFilter.activate(setupID: id, on: target, marker: marker)
        target.runIntoBreak(marker: marker)
        // The user ends the break; later starts a session of their own.
        target.inner.state = .idle
        FocusFilter.follow(.breakEnded, sessionStartedAt: nil, sessionIsContinuation: false, onBreak: false, marker: marker)
        #expect(marker.startedAt == nil)
        target.startByHand(at: Date(timeIntervalSinceReferenceDate: 950_000_000))
        FocusFilter.follow(.started, sessionStartedAt: target.sessionStartedAt, sessionIsContinuation: false,
                           onBreak: false, marker: marker)
        #expect(FocusFilter.deactivate(on: target, marker: marker) == .nothingToEnd)
        #expect(target.inner.state == .running)
    }

    @Test func aBreakAfterSomeoneElsesSessionIsNotTheFilters() throws {
        let (target, marker, defaults, name, _) = rig()
        defer { defaults.removePersistentDomain(forName: name) }
        marker.startedAt = Date(timeIntervalSinceReferenceDate: 42)
        target.startByHand(at: Date(timeIntervalSinceReferenceDate: 43))
        target.runIntoBreak(marker: marker)
        #expect(!marker.onBreak, "only the filter's own session hands its note to the break")
    }
}

/// The note follows a real engine's session into its break and the next
/// session, and survives a relaunch in between.
@MainActor
struct FocusFilterEngineChainTests {
    @Test func theNoteFollowsTheEngineThroughABreakAndARelaunch() {
        let (defaults, name) = freshDefaults()
        defer { defaults.removePersistentDomain(forName: name) }
        let marker = FocusFilterMarker(defaults: defaults)
        let h = Harness()
        h.engine.breakLength = 5 * minute
        func wire(_ engine: SessionEngine) {
            engine.onEvent = { event in
                FocusFilter.follow(event, sessionStartedAt: engine.session?.startedAt,
                                   sessionIsContinuation: engine.session?.plan.isContinuation ?? false,
                                   onBreak: engine.isOnBreak, marker: marker)
            }
        }
        wire(h.engine)
        h.engine.start(plan(25))
        marker.startedAt = h.engine.session?.startedAt
        h.clock.advance(25 * minute)
        h.engine.tick()
        #expect(h.engine.isOnBreak)
        #expect(marker.onBreak)

        let (engine, _) = h.relaunch()
        engine.breakLength = 5 * minute
        wire(engine)
        h.clock.advance(5 * minute)
        engine.tick()
        #expect(engine.isRunning)
        #expect(marker.startedAt == engine.session?.startedAt, "the note moved to the follow-on session")
        #expect(!marker.onBreak)
    }
}

/// The filter's request for what Nidus has ticked, resolved the way the app
/// resolves every start (Settings and the popover's choices).
@MainActor
struct FocusFilterResolutionTests {
    private let category = FocusCategory(id: "social", name: "Social", symbol: "person.2", apps: [], websites: ["x.com"])

    private func defaults(ticked: [String], strict: Bool) -> StartDefaults {
        StartDefaults(mode: .block, selectedCategoryIDs: ticked, categories: [category], strict: strict,
                      defaultBreakLength: 5 * 60)
    }

    private func filterRequest(strict: Bool) throws -> SessionRequest {
        let (store, name) = (UserDefaults(suiteName: "local.sam.nidus.tests.ff.\(UUID().uuidString)")!, "")
        _ = name
        let target = FakeFilterTarget()
        target.startsStrict = strict
        try FocusFilter.activate(setupID: nil, on: target, marker: FocusFilterMarker(defaults: store))
        return try #require(target.inner.started.first)
    }

    @Test func itResolvesToAnOpenEndedPlanOfTheTicksWithNoBreak() throws {
        let request = try filterRequest(strict: false)
        let plan = try #require(request.resolved(with: defaults(ticked: ["social"], strict: false), length: { (25, false) })?.plan)
        #expect(plan.duration == nil, "open-ended")
        #expect(plan.breakLength == 0)
        #expect(plan.websites.contains("x.com"))
    }

    @Test func strictResolvesToThePopoversLength() throws {
        let request = try filterRequest(strict: true)
        let plan = try #require(request.resolved(with: defaults(ticked: ["social"], strict: true), length: { (25, false) })?.plan)
        #expect(plan.strict)
        #expect(plan.duration == 1500, "got \(String(describing: plan.duration))")
    }

    @Test func nothingTickedResolvesToNothing() throws {
        let request = try filterRequest(strict: false)
        #expect(request.resolved(with: defaults(ticked: [], strict: false), length: { (25, false) }) == nil)
    }
}
