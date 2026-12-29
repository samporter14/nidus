//
//  NidusModel.swift
//  Nidus
//
//  The model: wires FocusController (Core/, no UI) to the app's surfaces
//  (the menu bar item and its popover, the cards, Settings) and keeps the
//  user's settings. Each surface lives in its own file.
//

import Combine
import SwiftUI

/// Blocks distracting apps and websites for a set time.
@MainActor
final class NidusModel: NSObject, ObservableObject {
    private(set) var host: NidusHost?
    /// Tests give the model a suite of its own, so it needs no host and never
    /// reads or writes the real preferences.
    var preferencesOverride: NidusHost.Preferences?
    private(set) var controller: FocusController?
    private var subscriptions: Set<AnyCancellable> = []
    private var menuBar: FocusMenuBar?
    var menuBarItem: FocusMenuBar? { menuBar }
    /// The last focus state written, so a write happens only on a change.
    fileprivate var lastPublishedFocus: FocusFile?
    /// One current result per surface, discarded when Settings closes.
    var historySummaryCache = HistorySummaryCache()
    /// The drift-to-block offer (DriftBlockSuggestion.swift), its last
    /// computation and the day digests it reads.
    @Published var driftSuggestion: DriftBlockSuggestion?
    /// The last Count as change, for its Undo (ActivityWorkReviewPage.swift):
    /// shown by the Sort card and Review Work until another change or Undo.
    @Published var countAsUndo: CountAsUndo?
    @Published var activityVisitUndo: ActivityVisitUndo?
    @Published var activityVisitRevision = 0
    var driftComputedAt: Date?
    let driftDigests = ActivityDigestCache()
    /// A widget only needs a few setup labels, not decoded workspaces per tick.
    var widgetSetupCache = WidgetSetupCache()
    /// Today for the widget, and when it was last worked out (WidgetBridge.swift).
    /// Not published: a save must not redraw Settings.
    var widgetToday: WidgetToday?
    var widgetTodayThrottle = WidgetTodayThrottle()
    var widgetTodayTask: Task<Void, Never>?
    /// The last look at today's allowances, and the one being worked out
    /// (AllowanceNudge.swift).
    var lastAllowanceCheck: Date?
    var allowanceTask: Task<Void, Never>?
    /// The same for the end-of-day card (EndOfDayCard.swift).
    var lastEndOfDayCheck: Date?
    var endOfDayTask: Task<Void, Never>?
    /// A gap that is to be asked about and is waiting for a strict session or
    /// another card to be over, and the card being prepared (AwayPrompt.swift).
    var pendingAwayGap: DateInterval?
    var awayCardTask: Task<Void, Never>?

    /// The goal typed into the popover, kept while it closes and opens.
    @Published var goalDraft = ""
    /// A prepared setup is held only until Start or Cancel, never in preferences.
    @Published var setupDraft: SetupComposerDraft?
    @Published var selectedResumeNoteID: UUID?
    @Published var composerFocusRequest = 0

    /// A time of day to work until ("until 3:30"), for the next Start only.
    /// Never saved: as a number of minutes it would be wrong tomorrow. A
    /// Start, or choosing any saved length, clears it; see FocusLength.swift.
    /// Whatever else offers an end time ("Until next meeting") sets this.
    @Published var untilTarget: Date? {
        // One end time at a time: a typed "until" replaces the meeting.
        didSet { if untilTarget != nil { meetings.isChosen = false } }
    }

    /// The popover's "Custom…" length draft: nil when not editing a custom length.
    @Published var customLengthDraft: CustomLengthDraft?

    /// Demo only (`--demo <scenario>`): a state to open in (`running`,
    /// `paused`, `open-ended`, `blocked`, `wrapup`), so every surface can be
    /// seen with a session. Its sample session blocks nothing. `welcome`
    /// shows the first-run card and guide.
    var harnessScenario: String?

    /// Demo only: open the popover on a strict session's end phrase.
    var harnessOpensStrictEnd: Bool { harnessScenario == "strict-end" }

    /// The welcome card waits a moment after activation; cancelled if Focus
    /// is switched off first.
    private var welcomeTask: Task<Void, Never>?
    /// Event-driven feedback; no presentation is retained between warnings.
    let protectionFeedback = ProtectionFeedback()
    /// A sequence's block ended and the next began in the same moment: the
    /// `.started` that follows must not take down the card for the first.
    private var nextBlockFollowedEnd = false
    /// The last recorded session with a goal, until "did you finish?" is
    /// answered or the next session starts. The menu bar asks too.
    private(set) var pendingFinish: (id: SessionEntry.ID, goal: String)?
    /// The resume notes (ResumeNotes.swift): made when the model activates,
    /// so a model that was never activated has none and keeps none.
    var resumeNotes: ResumeNoteStore?
    /// Why the last Resume did nothing, beside the note it was pressed on.
    @Published var resumeNotice: ResumeNotice?
    /// Opens the link a resume note carries, when it is resumed. Replaced in tests.
    var urlOpener: (URL) -> Bool = { NSWorkspace.shared.open($0) }
    /// Demo only: the question the wrap-up card is asking, or none.
    func setDemoQuestion(goal: String?) {
        guard Demo.isActive else { return }
        pendingFinish = goal.map { (id: UUID(), goal: $0) }
    }
    /// Listens for the moments Monday's recap may be offered (WeeklyRecapCard.swift).
    var recapWatcher: WeeklyRecapWatcher?
    /// What the cards remember: a snooze waiting out its pause, and the
    /// answer to "did you finish?" the wrap-up card is showing. FocusSurfaces.
    let cards = FocusCardState()
    /// Weekly schedules (FocusScheduler.swift) and the calendar's next meeting
    /// (FocusCalendar.swift). Neither does anything until `activate` starts it.
    let scheduler = FocusScheduler()
    let meetings = MeetingFinder()
    /// The distraction inbox (Core/FocusInbox.swift), opened in `activate`.
    /// Saving to it never touches a session.
    var inbox: FocusInbox?
    /// The capture panel and its global shortcut (FocusCapture.swift).
    let capture = CaptureCoordinator()
    /// The Open Nidus shortcut (OpenShortcut.swift): a hot key of its own.
    lazy var openHotKey = OpenShortcutCoordinator { [weak self] in self?.togglePopoverFromShortcut() }
    /// The Jump to field in Settings (SettingsJump.swift).
    lazy var settingsJump = SettingsJump { [weak self] page, title in
        self?.host?.workspace.openSettingsPage(page, title: title)
    }
    /// Opens an inbox item's address. Used only by that item's Open button;
    /// a test replaces it to see that nothing else opens anything.
    var inboxURLOpener: (URL) -> Void = { _ = NSWorkspace.shared.open($0) }
    /// Opt-in local request receiver; it never starts a session itself.
    let brickCompanion = BrickCompanion()
    var shownWindows: () -> [NSWindow] = { NSApp?.windows.filter(\.isVisible) ?? [] }
    @Published var brickOffer: BrickPendingOffer?
    @Published var brickFileName = ""
    @Published var brickFileStatus = "No file selected."

    // MARK: Lifecycle

    func activate(host: NidusHost) {
        clearPresentationCaches()
        widgetSetupCache.invalidate()
        self.host = host
        // Only the real history keeps sessions in Caches when its folder
        // can't be opened; a demo or render never touches that.
        let controller = FocusController(directory: host.environment.containerDirectory,
                                         historyFallback: Demo.isActive ? nil : FocusHistory.defaultFallbackDirectory)
        self.controller = controller
        // A demo or render draws sample sessions and breaks, some with rules
        // of their own: none of them may quit an app or ask a browser.
        controller.blocksNothing = Demo.isActive
        if !Demo.isActive { controller.lockedAtLaunch = FocusController.screenIsLockedNow }
        applyPresetUpdates()
        resumeNotes = ResumeNoteStore(url: host.environment.containerDirectory.appendingPathComponent(ResumeNoteStore.fileName))
        Self.removePlaqueLeftovers(directory: host.environment.containerDirectory, preferences: host.preferences)
        applySettings()
        startInbox(host: host)
        startOpenShortcut()

        controller.onBlocked = { [weak self] item in
            self?.presentBlockedHUD(for: item)
            self?.menuBar?.flinch()
        }
        controller.onSessionEvent = { [weak self] event in self?.sessionDidChange(event) }
        controller.onSnoozeEnding = { [weak self] item, end in self?.presentSnoozeEndingHUD(for: item, at: end) }
        controller.onBreakEnding = { [weak self] end, plan in self?.presentBreakEndingHUD(at: end, next: plan) }
        controller.onWorkspaceOpened = { [weak self] report, plan in self?.workspaceDidOpen(report, for: plan) }
        // Back at the Mac after time away: maybe ask what it was (AwayPrompt).
        controller.activityRecorder.onReturn = { [weak self] gap in self?.awayGapEnded(gap) }
        // A demo or a render opens no app, file, page or Shortcut on this Mac.
        if Demo.isActive {
            controller.opener = NullWorkspaceOpener()
            controller.appFinder = NullAppFinder()
        }
        // Views observe the model; forward the controller's once-a-second
        // clock and the preferences, so one object drives every surface.
        forwardChanges(of: controller)
        controller.$now
            // @Published sends before the value changes; wait a turn so
            // what the menu bar reads is the new second, as the views do.
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.menuBar?.sync()
                // Adding time moves the end without a session event; this
                // writes only when the end or the state changed.
                self?.publishFocus()
                // Returns at once unless a minute has passed and a
                // category has a daily allowance.
                self?.checkAllowances()
                self?.checkEndOfDay()
            }
            .store(in: &subscriptions)
        controller.$activityDayVersion
            .dropFirst()
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in
                self?.refreshWidgetToday()
                // The clock above stops between sessions; the day's record
                // is saved every couple of minutes while time is counted,
                // so allowances are looked at all day without a timer.
                self?.checkAllowances()
                self?.checkEndOfDay()
                self?.retryPendingAwayCard()
            }
            .store(in: &subscriptions)
        controller.$browserAccess
            .receive(on: DispatchQueue.main)
            .sink { [weak self] access in self?.browserAccessDidChange(access) }
            .store(in: &subscriptions)
        host.preferences.didChange
            .sink { [weak self] key in
                if key == Key.projects { self?.historySummaryCache.projectsDidChange() }
                if key == Key.setups { self?.widgetSetupCache.invalidate() }
                self?.applySettings()
                self?.publishWidget()
                self?.menuBar?.sync()
                self?.objectWillChange.send()
            }
            .store(in: &subscriptions)

        controller.start()
        protectionFeedback.start(model: self)
        // The update this copy came from is done; a strict session it
        // carried on is watched again.
        if !Demo.isActive { UpdatePermit.clear(in: host.environment.containerDirectory) }
        keepStrictSessionAlive()
        presentSessionFileProblemIfAny()
        brickCompanion.activate(self)
        restoreWidgetToday()
        publishFocus()
        refreshWidgetToday()
        startWeeklyRecap()

        let menuBar = FocusMenuBar(model: self)
        menuBar.start()
        self.menuBar = menuBar
        startSchedules()

        if let harnessScenario {
            #if NIDUS_RENDERS
            runHarnessScenario(harnessScenario)
            #endif
            _ = harnessScenario
        } else if !hasBeenWelcomed, !hasStartedASession {
            // Once, on a first install. Anyone updating has started a session.
            hasBeenWelcomed = true
            welcomeTask = Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(1.5))
                guard !Task.isCancelled else { return }
                self?.presentWelcomeHUD()
            }
        }
    }

    /// Once-per-launch tidy of what a removed feature left behind: the status
    /// file and settings of the old Plaque sharing. Does nothing when they are gone.
    static func removePlaqueLeftovers(directory: URL, preferences: NidusHost.Preferences) {
        try? FileManager.default.removeItem(at: directory.appendingPathComponent("plaque-focus.json"))
        preferences.removeValues(forKeys: ["plaqueFocus", "plaqueFocusText", "plaqueFocusRevision"])
    }

    func deactivate() {
        protectionFeedback.stop()
        brickCompanion.deactivate()
        dismissBrickOffer()
        publishFocus(quitting: true)
        // Everything activate() started is torn down here, before Nidus quits.
        stopSchedules()
        welcomeTask?.cancel()
        welcomeTask = nil
        stopWeeklyRecap()
        stopInbox()
        stopOpenShortcut()
        for id in [Self.welcomeHUDID, Self.browserHUDID, Self.snoozeHUDID, Self.snoozeWaitHUDID, Self.breakHUDID,
                   Self.workspaceHUDID, Self.stillPausedHUDID, Self.allowanceHUDID] { host?.hud.dismiss(id: id) }
        // Quitting puts blocked tabs back; demos and renders never touch
        // real browsers.
        controller?.stop(restoringTabs: !Demo.isActive)
        controller = nil
        menuBar?.stop()
        menuBar = nil
        subscriptions.removeAll()
        host?.hud.dismiss(id: Self.blockedHUDID)
        host = nil
        clearPresentationCaches()
        widgetSetupCache.invalidate()
        widgetTodayTask?.cancel()
        allowanceTask?.cancel()
        allowanceTask = nil
        endOfDayTask?.cancel()
        endOfDayTask = nil
        awayCardTask?.cancel()
        awayCardTask = nil
        pendingAwayGap = nil
        widgetToday = nil
        widgetTodayThrottle = WidgetTodayThrottle()
    }

    // MARK: Session commands

    var engine: SessionEngine? { controller?.engine }
    var isActive: Bool { engine?.session != nil }
    var isPaused: Bool { engine?.isPaused ?? false }

    /// Starts a session from the popover: its goal, length and categories.
    /// Return in the goal field, the Start button and the menu bar's Start
    /// all come here, and so all go through the guarded `startSession`.
    func startSession() {
        startProblem = nil
        let now = Date()
        let clause = GoalLengthClause.split(goalDraft, now: now)
        // An end time that is not the saved plan's (this start's "until", the
        // next meeting) is no plan to remember.
        var oneOff = setupDraft != nil || (clause == nil && (pendingUntil(now: now) != nil || endsAtNextMeeting))
        if case .until? = clause?.length { oneOff = true }
        // The popover's own categories and mode are what this Start uses.
        let plan = PlanSignature(minutes: clause?.minutes(now: now) ?? composerMinutes,
                                 categoryIDs: composerCategories.map(\.id), mode: composerMode)
        if startSession(popoverRequest(now: now)) {
            if !oneOff { notePlanStarted(plan, now: now) }
        } else if canStartNew {
            startProblem = controller == nil ? "Nidus is still starting. Try again in a moment."
                : "Choose a category with apps or websites in Blocking."
            showPopover()
        }
    }

    /// The request a Start from the popover makes. A length typed at the end
    /// of the goal ("Aims for 45m", "Aims until 3:30pm") is this Start's
    /// length, and the goal kept is without it (GoalLengthClause.swift). The
    /// saved length is not changed.
    func popoverRequest(now: Date = Date()) -> SessionRequest {
        makeComposerRequest(now: now)
    }

    /// Starts a session from anywhere: the popover, a nidus:// link, a
    /// Shortcuts action, a saved setup or a schedule. What the request leaves
    /// nil comes from the popover's current choices and Settings, except the
    /// goal: nil is none, so a half-typed goal is never taken. Returns
    /// false, starting nothing, while a session or break is already on, or
    /// when a block list session would block nothing.
    @discardableResult
    func startSession(_ request: SessionRequest) -> Bool {
        guard let controller, canStartNew else { return false }
        guard let resolved = resolveSession(request) else { return false }
        dismissBrickOffer()
        let plan = resolved.plan
        controller.start(plan)
        noteFixedEnd(request.hasFixedEnd || resolved.endsAtMeeting)
        rememberGoal(plan.goal)
        host?.feedback.play(.success)
        if request.asksBrowserAccess { askBrowsersNeedingConsent() }
        return true
    }

    /// Nothing is on: no session, no break (and so no sequence). The guard of
    /// every new start, a sequence's first block included.
    var canStartNew: Bool { !isActive && !isOnBreak }

    /// Feedback for a refused keyboard/menu start; no extra surface or timer.
    @Published var startProblem: String?

    /// The plan a request starts, from Settings and the popover's choices:
    /// what `startSession` commits to, and what each work block of a sequence
    /// is resolved to when the sequence starts. Starts nothing.
    func resolveSession(_ request: SessionRequest) -> ResolvedSession? {
        request.resolved(with: startDefaults) {
            let meeting = meetings.minutesToChosenMeeting()
            return (meeting ?? fallbackMinutes(for: request), meeting != nil)
        }
    }

    /// What a request leaves unsaid.
    var startDefaults: StartDefaults {
        StartDefaults(mode: mode, selectedCategoryIDs: selectedCategoryIDs, categories: categories,
                      reopensQuitApps: reopensQuitApps, launchApps: launchApps.map(\.bundleID),
                      startShortcut: startShortcut, endShortcut: endShortcut, strict: strictMode,
                      defaultBreakLength: TimeInterval(breakMinutes * 60),
                      defaultBreakRules: defaultBreakRules, projectName: { [self] in projectNameForPlan($0) })
    }

    /// Starts the last session again, from the wrap-up card.
    func startAgain() {
        guard let controller, let last = controller.engine.lastPlan else { return startSession() }
        controller.start(withCurrentProject(last))
        host?.feedback.play(.success)
        askBrowsersNeedingConsent()
    }

    /// The shortcut: ends a running session, or starts the last one again.
    /// A strict session is ended only from the popover, and a break's
    /// session starts at once.
    /// `fromLink`: a `nidus://toggle` link, which any web page can open. The
    /// last session starts again without its documents, pages, apps to open
    /// or Shortcuts, as a start link would (FocusOutside.swift).
    func toggleSession(fromLink: Bool = false) {
        guard let controller else { return }
        if isActive, isStrict {
            presentStrictHUD()
        } else if isActive {
            controller.end()
        } else if isOnBreak {
            skipBreak()
        } else if let last = controller.engine.lastPlan {
            controller.start(withCurrentProject(fromLink ? last.withoutSideEffects : last))
            host?.feedback.play(.success)
            if !fromLink { askBrowsersNeedingConsent() }
        } else if fromLink {
            startFromLink(NidusLink.Start())
        } else {
            startSession()
        }
    }

    /// Starts the next session now instead of finishing the break.
    func skipBreak() {
        controller?.skipBreak()
        host?.hud.dismiss(id: Self.breakHUDID)
        host?.feedback.play(.success)
    }

    /// Stops after the break: no session follows.
    func endBreak() {
        controller?.endBreak()
        host?.hud.dismiss(id: Self.breakHUDID)
    }

    /// "Did you finish?", from the wrap-up card or the menu bar. The card, if
    /// it is still up, turns into its confirmation and stays a few seconds
    /// to be read; the menu bar's items go with `pendingFinish`.
    func answerFinished(_ finished: Bool) {
        guard let pending = pendingFinish else { return }
        controller?.markFinished(pending.id, finished)
        pendingFinish = nil
        cards.finishAnswer = finished
        // With a next step to write the card makes room for its field and
        // stays long enough to type in it.
        let hasNextStep = cards.nextStep != nil
        host?.hud.refresh(id: Self.completedHUDID, duration: hasNextStep ? noteLinger : FinishReply.linger,
                          announcing: FinishReply.confirmation(finished) + (hasNextStep ? " What\u{2019}s the next step? Optional." : ""))
        if hasNextStep { host?.hud.remeasure(id: Self.completedHUDID) }
        host?.feedback.play(finished ? .success : .tick)
    }

    func togglePause() {
        isPaused ? controller?.resume() : controller?.pause()
    }

    /// +5 (or 15, or 30), from the popover and the menu: the same add as
    /// Shortcuts and the JSON command, so the 24-hour limit holds. The button
    /// is only there when there's an end to move.
    func addTime(minutes: Int = 5) { _ = addTimeFromOutside(minutes: minutes) }

    /// The popover's +5 button: 5 minutes, 15 with Option held. Right-click
    /// offers all of `addTimeSteps`.
    static let addTimeSteps = [5, 15, 30]
    nonisolated static func addTimeMinutes(optionHeld: Bool) -> Int { optionHeld ? 15 : 5 }

    /// Answers to recent JSON commands, so a retried one isn't done twice.
    var commandLedger: FocusCommandLedger { Self.ledger }
    private static let ledger = FocusCommandLedger()
    func endSession() { controller?.end() }

    /// Undo on the ended card: the same session again, if it is still allowed
    /// (the engine decides: within 5 seconds, nothing started since, not
    /// strict, not a completed end). The history entry its end wrote goes.
    @discardableResult
    func undoEnd() -> Bool {
        let undone = controller?.undoEnd() ?? false
        if !undone { cards.endUndoOffer() }
        return undone
    }

    func snooze(_ key: String) {
        controller?.snooze(key)
        host?.hud.dismiss(id: Self.blockedHUDID)
    }

    /// Tests only: gives a model that was never activated (activating needs a
    /// host, which writes real preferences) a controller to run a session on.
    func adoptForTesting(controller: FocusController) { self.controller = controller }

    func forwardChanges(of controller: FocusController) {
        controller.objectWillChange
            .sink { [weak self, weak controller] _ in
                guard let self else { return }
                if controller?.isTicking == true, Self.onlySettingsIsShowing(self.shownWindows()) { return }
                self.objectWillChange.send()
            }
            .store(in: &subscriptions)
    }

    /// Neither Settings nor Activity moves by the second. Redrawing an open page
    /// costs memory until its window closes: SwiftUI keeps an observation
    /// for the page's menus from every pass. So a plain second is passed on
    /// only when something else is up to show it. The status item's own
    /// window isn't one; the menu bar follows the clock by itself.
    static func onlySettingsIsShowing(_ windows: [NSWindow]) -> Bool {
        let others = windows.filter { !($0 is SettingsWindow) && !$0.className.contains("StatusBar") }
        return others.isEmpty && windows.contains { $0 is SettingsWindow }
    }

    func openSettings() { host?.workspace.openSettings() }

    /// Settings on a given tab, with nothing pushed on it, for what lives
    /// there: the Get started guide in General, the categories in Blocking.
    func openSettings(_ tab: SettingsTab) { host?.workspace.openSettingsPage(tab.pageID, title: tab.title) }

    /// A field that has just appeared takes keystrokes only while Nidus is
    /// the active app; the popover makes it so when it opens.
    /// Not for a render, which draws off-screen and must not take the
    /// keyboard from whatever is being typed in.
    func requestKeyboardFocus() { if !CaptureSurfaces.isActive, !RenderSurfaces.isActive { NSApp.activate() } }

#if NIDUS_RENDERS
    func runHarnessScenario(_ scenario: String) {
        guard let controller else { return }
        switch scenario {
        case "idle", "stats": return controller.end()
        case "activity-filled": controller.end(); return seedActivityPreview()
        case "stats-filled": controller.end(); return seedSampleHistory()
        case "recap": controller.end(); return presentSampleRecap()
        case "break":
            controller.end()
            let next = SessionPlan(goal: "Update Specific Aims", duration: 25 * 60, mode: .block, apps: [], websites: [])
            controller.engine.startBreak(plan: next, length: 5 * 60)
            presentBreakEndingHUD(at: Date().addingTimeInterval(12), next: next)
            return
        case "break-rules", "sequence-block", "sequence-break", "sequence-direct", "sequences":
            return runSequenceScenario(scenario)
        case "welcome": controller.end(); return presentWelcomeHUD()
        case "setups": controller.end(); return seedSampleSetups()
        case "brick-offer":
            controller.end()
            seedSampleSetups()
            brickEnabled = true
            let sample = BrickSignal(version: 1, id: UUID().uuidString,
                                     timestamp: ISO8601DateFormatter().string(from: Date()),
                                     event: BrickSignal.kind)
            brickCompanion.receive(sample)
            return
        case "inbox": controller.end(); return seedSampleInbox()
        case "projects": controller.end(); return seedSampleProjects()
        case "projects-quiet": controller.end(); return seedSampleProjects(notes: false)
        case "goals":
            controller.end()
            if recentGoals.isEmpty {
                recentGoals = ["Update Specific Aims", "Chapter three", "Revise Figure 3"]
            }
            return
        default: break
        }
        // The cards reuse a session the harness restored, so they can be
        // shown partway through one; everything else starts afresh.
        if controller.engine.session == nil || !["blocked", "wrapup"].contains(scenario) {
            controller.start(SessionPlan(goal: "Update Specific Aims",
                                         duration: scenario == "open-ended" ? nil : 25 * 60,
                                         mode: .block, apps: [], websites: [],
                                         strict: scenario.hasPrefix("strict")))
        }
        switch scenario {
        case "paused": controller.pause()
        case "ended-undo":
            // An early end, as it reads for the few seconds Undo is offered.
            controller.engine.recordBlock("youtube.com", name: "youtube.com")
            controller.end()
        case "still-paused":
            controller.pause()
            presentStillPausedHUD()
        case "blocked": presentBlockedHUD(for: .app(bundleID: "com.tinyspeck.slackmacgap", name: "Slack", quit: true))
        case "finish", "finish-yes", "finish-notyet", "finish-break", "finish-break-yes":
            // The card asking, then as it reads after Yes or Not yet; and the
            // same while a break follows.
            guard var final = controller.engine.session else { break }
            final.focusedTime = 25 * 60
            final.blocks = ["youtube.com": 3, "com.tinyspeck.slackmacgap": 1]
            if scenario.hasPrefix("finish-break") {
                controller.end()
                controller.engine.startBreak(plan: final.plan, length: 5 * 60)
            }
            pendingFinish = (id: UUID(), goal: final.plan.goal)
            presentWrapUpHUD(for: final, completed: true, askAbout: final.plan.goal)
            if scenario.hasSuffix("-yes") { answerFinished(true) }
            if scenario == "finish-notyet" { answerFinished(false) }
        case "finish-next", "finish-next-empty", "finish-next-notyet", "finish-next-off":
            presentSampleNextStep(scenario)
        case "wrapup", "streak":
            guard var final = controller.engine.session else { break }
            final.focusedTime = 25 * 60
            final.blocks = ["youtube.com": 3, "com.tinyspeck.slackmacgap": 1]
            presentWrapUpHUD(for: final, completed: true, streak: scenario == "streak" ? 12 : nil)
        case "browser":
            presentBrowserAccessHUD(for: .chrome, needsConsent: true)
        case "strict":
            presentBlockedHUD(for: .app(bundleID: "com.tinyspeck.slackmacgap", name: "Slack", quit: true))
        case "wrapup-saved":
            // Items put in during this session, then the card that counts them.
            guard var final = controller.engine.session else { break }
            seedSampleInbox()
            final.focusedTime = 25 * 60
            final.blocks = ["youtube.com": 3, "com.tinyspeck.slackmacgap": 1]
            presentWrapUpHUD(for: final, completed: true)
        case "finish-saved":
            // The same, with the question asked as well.
            guard var final = controller.engine.session else { break }
            seedSampleInbox()
            final.focusedTime = 25 * 60
            final.blocks = ["youtube.com": 3]
            pendingFinish = (id: UUID(), goal: final.plan.goal)
            presentWrapUpHUD(for: final, completed: true, askAbout: final.plan.goal)
        case "wrapup-break":
            guard var final = controller.engine.session else { break }
            final.focusedTime = 25 * 60
            final.blocks = ["youtube.com": 3, "com.tinyspeck.slackmacgap": 1]
            controller.end()
            controller.engine.startBreak(plan: final.plan, length: 5 * 60)
            presentWrapUpHUD(for: final, completed: true)
        case "wrapup-break-rules":
            // The card as a break with rules begins: what stays blocked and
            // until when, and the reminder.
            guard var final = controller.engine.session else { break }
            final.focusedTime = 25 * 60
            final.blocks = ["youtube.com": 3, "com.tinyspeck.slackmacgap": 1]
            final.plan.breakRules = Self.sampleBreakRules
            controller.end()
            controller.engine.startBreak(plan: final.plan, length: 5 * 60)
            presentWrapUpHUD(for: final, completed: true)
        case "snooze":
            controller.engine.recordBlock("youtube.com", name: "youtube.com")
            controller.snooze("youtube.com")
            if let end = controller.engine.session?.snoozes["youtube.com"] {
                presentSnoozeEndingHUD(for: "youtube.com", at: min(end, Date().addingTimeInterval(30)))
            }
        default: runCardScenario(scenario)
        }
    }
#endif

    // MARK: Session events

    func sessionDidChange(_ event: SessionEvent) {
        defer {
            publishFocus()
            keepStrictSessionAlive()
            protectionFeedback.refresh()
        }
        if isActive || isOnBreak { dismissBrickOffer() }
        dropSnoozeWaitIfMoot()
        // The Focus filter's note follows its session into the break and
        // the session after it, so turning the Focus off ends those too.
        if !Demo.isActive {
            FocusFilter.follow(event, sessionStartedAt: sessionStartedAt,
                               sessionIsContinuation: engine?.session?.plan.isContinuation ?? false,
                               onBreak: isOnBreak)
        }
        switch event {
        case .started:
            // After the start's own cards, so this one isn't swept away.
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(2))
                guard self?.isActive == true else { return }
                self?.offerToBlockUncoveredBrowsers()
            }
            // A sequence's next block that began the moment the last one
            // ended leaves that block's card, question and next step up.
            let straightAfterEnd = nextBlockFollowedEnd
            nextBlockFollowedEnd = false
            if !straightAfterEnd {
                pendingFinish = nil
                cards.nextStep = nil
                // Its question has no answer to take now.
                host?.hud.dismiss(id: Self.completedHUDID)
            }
            resumeNotice = nil
            cards.endUndoOffer()
            host?.hud.dismiss(id: Self.stillPausedHUDID)
            // A one-off belongs to the Start it was set for, however it came.
            untilTarget = nil
            customLengthDraft = nil
            setupDraft = nil
            selectedResumeNoteID = nil
            host?.hud.dismiss(id: Self.breakHUDID)
            // Last week's recap can wait; this session is now. A recap swept
            // away by the start was barely seen: it comes back at the next
            // quiet moment instead of being spent.
            if let host {
                let shown: String = preference(Key.weeklyRecapShown, default: "")
                let kept = WeeklyRecap.shownWeek(shown, afterStartDismissing: host.hud.isShowing(id: Self.recapHUDID))
                if kept != shown { setPreference(kept, Key.weeklyRecapShown) }
            }
            host?.hud.dismiss(id: Self.recapHUDID)
            // So can the end of the day: it goes unanswered, and comes back
            // once, later (EndOfDay.isDue).
            host?.hud.dismiss(id: Self.endOfDayHUDID)
            menuBar?.closePopover()
            menuBar?.sessionDidStart()
        case .ended(let reason, let final):
            endBreakAfterFixedEnd(final)
            host?.hud.dismiss(id: Self.snoozeHUDID)
            host?.hud.dismiss(id: Self.stillPausedHUDID)
            // The card can offer Undo only for an early end the engine will
            // still take back; it takes the offer away when the time is up.
            cards.endUndoOffer()
            if reason == .endedEarly, engine?.canUndoEnd == true { cards.offerUndo(for: SessionEngine.undoWindow) }
            if reason != .expiredWhileAway {
                // Ask only about a goal that was set and a session that was
                // recorded: the answer is kept with it.
                let entry = controller?.history.sessions.last(where: { $0.start == final.startedAt })
                pendingFinish = entry.flatMap { $0.goal.isEmpty ? nil : (id: $0.id, goal: $0.goal) }
                presentWrapUpHUD(for: final, completed: reason == .completed, streak: streakMilestone(for: final),
                                 askAbout: pendingFinish?.goal, nextStep: beginNextStep(for: final, entry: entry))
            }
            goalDraft = ""
            // A gap held back by a strict session can be asked about now.
            retryPendingAwayCard()
            // The next block is already running: the glyph stays a brain.
            nextBlockFollowedEnd = engine?.session != nil
            if !nextBlockFollowedEnd { menuBar?.sessionDidEnd(completed: reason == .completed) }
            // The end-of-day card waited for the session; this is the look
            // the end asks for (a card still up makes it wait for the next).
            checkEndOfDay(force: true)
        case .undone:
            // The same session is running again: its card, question and next
            // step are void (the entry they belong to is gone), and the menu
            // bar shows it running as at a start.
            cards.endUndoOffer()
            pendingFinish = nil
            cards.nextStep?.discard()
            cards.nextStep = nil
            nextBlockFollowedEnd = false
            goalDraft = ""
            host?.hud.dismiss(id: Self.completedHUDID)
            menuBar?.sessionDidStart()
            host?.feedback.play(.success)
        case .pauseLingering:
            presentStillPausedHUD()
        case .resumed:
            host?.hud.dismiss(id: Self.stillPausedHUDID)
            menuBar?.sync()
        case .paused:
            menuBar?.sync()
        case .breakEnded:
            menuBar?.breakDidEnd()
        default:
            break
        }
        objectWillChange.send()
    }

    // MARK: Reading the clock

    var remaining: TimeInterval { engine?.remaining ?? 0 }
    var isOnBreak: Bool { engine?.isOnBreak ?? false }
    /// The running session is strict: no snooze, no pause, ending early is
    /// gated in the popover.
    var isStrict: Bool { engine?.session?.plan.strict ?? false }
    var breakRemaining: TimeInterval { engine?.breakRemaining ?? 0 }
    /// 0 to 1, how much of the break is over.
    var breakProgress: Double {
        guard let pause = engine?.breakState, pause.length > 0 else { return 0 }
        return min(1, max(0, 1 - breakRemaining / pause.length))
    }
    /// What starts when the break ends.
    var nextGoal: String { engine?.breakState?.plan.goal ?? "" }
    var elapsed: TimeInterval { engine?.elapsed ?? 0 }
    var isOpenEnded: Bool { engine?.session?.plan.duration == nil }
    var goal: String { engine?.session?.plan.goal ?? "" }

    /// 0 to 1, how much of the session is done; open-ended sessions have none.
    var progress: Double {
        guard let session = engine?.session, session.plan.duration != nil, session.budget > 0 else { return 0 }
        return min(1, max(0, elapsed / session.budget))
    }

    /// The time the surfaces show: left for a timed session, elapsed for an
    /// open-ended one.
    var clockText: String {
        if isOnBreak { return FocusFormat.clock(breakRemaining) }
        return FocusFormat.clock(isOpenEnded ? elapsed : remaining)
    }
}

// MARK: - Settings

extension NidusModel {
    enum Key {
        static let categories = "categories"
        static let workGroup = "workGroup"
        static let activityOverrides = "activityOverrides"
        static let selection = "selectedCategories"
        static let durationMinutes = "durationMinutes"
        static let mode = "mode"
        static let appAction = "appAction"
        static let snoozeMinutes = "snoozeMinutes"
        static let reopensQuitApps = "reopensQuitApps"
        static let launchApps = "launchApps"
        static let startShortcut = "startShortcut"
        static let endShortcut = "endShortcut"
        static let recordsHistory = "recordsHistory"
        static let welcomed = "welcomed"
        static let menuBarShowsTime = "menuBarShowsTime"
        static let menuBarStyle = "menuBarStyle"
        static let showsBotanicalStamps = "showsBotanicalStamps"
        static let recentGoals = "recentGoals"
        static let strictMode = "strictMode"
        static let breakMinutes = "breakMinutes"
        static let hidesGettingStarted = "hidesGettingStarted"
        static let presetUpdatesVersion = "presetUpdatesVersion"
    }

    /// 0 means open-ended.
    static let durationChoices = [15, 25, 45, 60, 90, 0]
    static let snoozeChoices = [1, 3, 5, 10]
    /// 0 means no break.
    static let breakChoices = [0, 5, 10, 15]

    private var preferences: NidusHost.Preferences? { preferencesOverride ?? host?.preferences }

    func preference<Value: Codable>(_ key: String, default value: Value) -> Value {
        preferences?.value(forKey: key, default: value) ?? value
    }

    /// A saved list, keeping every element that still decodes. For every
    /// list of things the user made (setups, schedules, projects, sequences).
    func preferenceList<Element: Codable>(_ key: String, default value: [Element] = []) -> [Element] {
        preferences?.list(forKey: key, default: value) ?? value
    }

    /// A view switch only needs to redraw the UI, without reapplying recorder settings.
    func setDisplayPreference<Value: Codable>(_ value: Value, _ key: String) {
        preferences?.setValueQuietly(value, forKey: key)
        objectWillChange.send()
    }

    func setPreference<Value: Codable>(_ value: Value, _ key: String) {
        preferences?.setValue(value, forKey: key)
        objectWillChange.send()
    }

    /// Every category with its chart colour written down (CategoryPalette):
    /// a save keeps the colours the list already showed, so adding,
    /// removing or reordering categories never repaints the others.
    var categories: [FocusCategory] {
        get { CategoryPalette.fillingColors(of: preferenceList(Key.categories, default: FocusCategory.presets)) }
        set { setPreference(CategoryPalette.fillingColors(of: newValue, keeping: categories), Key.categories) }
    }

    /// What counts as Work in Activity. Kept apart from `categories` so no
    /// code that builds a session, a setup or the composer's list can reach
    /// it: it is never blocked or offered. An older preferences file has none
    /// and gets the empty group.
    var workGroup: FocusCategory {
        get {
            var group = preference(Key.workGroup, default: FocusCategory.workSeed)
            group.id = ActivityCategorizer.workID
            return group
        }
        set { setPreference(newValue, Key.workGroup) }
    }

    func updateWorkGroup(_ change: (inout FocusCategory) -> Void) {
        var group = workGroup
        change(&group)
        workGroup = group
    }

    /// "Count as" choices, kept apart from the blocking lists. An older
    /// preferences file has none, and a damaged one reads as none.
    var activityOverrides: ActivityOverrides {
        get { preference(Key.activityOverrides, default: ActivityOverrides()) }
        set { setPreference(newValue, Key.activityOverrides) }
    }

    /// The categorizer for the groups and overrides as they are now.
    var activityCategorizer: ActivityCategorizer {
        ActivityCategorizer(categories: categories, work: workGroup, overrides: activityOverrides, awayLabels: awayLabels)
    }

    /// Where an app, website or coding project counts now. Pass the page's
    /// `url` when there is one: it is read in preference to `site`.
    func activityAssignment(appID: String?, site: String?, url: String? = nil, project: String? = nil) -> ActivityGroup {
        activityCategorizer.group(appID: appID, site: site, url: url, title: project)
    }

    /// Makes an app or website count as Work, a category or Uncategorized in
    /// Activity. It stores an override and nothing else: no category, no
    /// Work list and no blocking plan changes. A category that does not exist
    /// changes nothing.
    func countActivity(appID: String?, appName: String? = nil, site: String?, url: String? = nil,
                       as target: ActivityGroup) {
        if case .category(let id) = target, id != ActivityCategorizer.workID, !categories.contains(where: { $0.id == id }) {
            return
        }
        var overrides = activityOverrides
        let name = appName ?? appID.flatMap(Self.installedAppName)
        let subject = ActivityOverrides.subject(appID: appID, site: site, url: url)
        let previous = subject.flatMap { overrides[$0] }
        guard overrides.set(target, appID: appID, appName: name, site: site, url: url) else { return }
        activityOverrides = overrides
        if let subject {
            countAsUndo = CountAsUndo(subject: subject, previous: previous,
                                      name: overrides[subject]?.name ?? name ?? subject.key, group: target)
        }
    }

    /// The same for a subject the Sort card names directly: a whole domain or
    /// a bucket of browser pages.
    func countActivity(subject: ActivityOverrides.Subject, name: String, as target: ActivityGroup) {
        if case .category(let id) = target, id != ActivityCategorizer.workID, !categories.contains(where: { $0.id == id }) {
            return
        }
        var overrides = activityOverrides
        let previous = overrides[subject]
        overrides.set(target, subject: subject, name: name)
        activityOverrides = overrides
        countAsUndo = CountAsUndo(subject: subject, previous: previous, name: name, group: target)
    }

    func removeActivityOverride(_ subject: ActivityOverrides.Subject) {
        var overrides = activityOverrides
        overrides.remove(subject)
        activityOverrides = overrides
    }

    private static func installedAppName(_ bundleID: String) -> String? {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID).map {
            let name = FileManager.default.displayName(atPath: $0.path)
            return name.hasSuffix(".app") ? String(name.dropLast(4)) : name
        }
    }

    var selectedCategoryIDs: [String] {
        get { preference(Key.selection, default: FocusCategory.defaultSelection) }
        set { setPreference(newValue, Key.selection) }
    }

    var selectedCategories: [FocusCategory] {
        categories.filter { selectedCategoryIDs.contains($0.id) }
    }

    var durationMinutes: Int {
        get { preference(Key.durationMinutes, default: 25) }
        set {
            setPreference(newValue, Key.durationMinutes)
            // Another length was chosen, here or in Settings.
            untilTarget = nil
        }
    }

    var defaultDuration: TimeInterval? {
        durationMinutes == 0 ? nil : TimeInterval(durationMinutes * 60)
    }

    var mode: SessionPlan.Mode {
        get { SessionPlan.Mode(rawValue: preference(Key.mode, default: "block")) ?? .block }
        set { setPreference(newValue.rawValue, Key.mode) }
    }

    var hidesInsteadOfQuitting: Bool {
        get { preference(Key.appAction, default: "quit") == "hide" }
        set { setPreference(newValue ? "hide" : "quit", Key.appAction) }
    }

    var snoozeMinutes: Int {
        get { preference(Key.snoozeMinutes, default: 3) }
        set { setPreference(newValue, Key.snoozeMinutes) }
    }

    var reopensQuitApps: Bool {
        get { preference(Key.reopensQuitApps, default: false) }
        set { setPreference(newValue, Key.reopensQuitApps) }
    }

    /// Opened when a session starts, and never blocked by it.
    var launchApps: [BlockedApp] {
        get { preference(Key.launchApps, default: [BlockedApp]()) }
        set { setPreference(newValue, Key.launchApps) }
    }

    /// Shortcut names; empty means none.
    var startShortcut: String? {
        get { let v = preference(Key.startShortcut, default: ""); return v.isEmpty ? nil : v }
        set { setPreference(newValue ?? "", Key.startShortcut) }
    }

    var endShortcut: String? {
        get { let v = preference(Key.endShortcut, default: ""); return v.isEmpty ? nil : v }
        set { setPreference(newValue ?? "", Key.endShortcut) }
    }

    var recordsHistory: Bool {
        get { preference(Key.recordsHistory, default: true) }
        set { setPreference(newValue, Key.recordsHistory) }
    }

    /// Sessions started from now on are strict. Off by default.
    var strictMode: Bool {
        get { preference(Key.strictMode, default: false) }
        set { setPreference(newValue, Key.strictMode) }
    }

    /// Minutes of break after a session that runs its full length; 0 for none.
    var breakMinutes: Int {
        get { preference(Key.breakMinutes, default: 0) }
        set { setPreference(newValue, Key.breakMinutes) }
    }

    /// What the menu bar shows during a session: the filling brain (the
    /// default), the brain with the time beside it, or the flip clock.
    /// Before 0.8.2 there was only the time switch; a Mac that turned it on
    /// and never chose a style reads Brain and time.
    var menuBarStyle: MenuBarStyle {
        get {
            let raw = preference(Key.menuBarStyle, default: "")
            if let style = MenuBarStyle(rawValue: raw) { return style }
            return preference(Key.menuBarShowsTime, default: false) ? .brainAndTime : .brain
        }
        set {
            setPreference(newValue.rawValue, Key.menuBarStyle)
            // Kept in step, so an older Nidus reading these settings shows
            // the time when it should.
            setPreference(newValue == .brainAndTime, Key.menuBarShowsTime)
            menuBar?.sync()
        }
    }

    /// The time left beside the menu bar glyph while a session runs: true
    /// for Brain and time. Off by default: the filling brain is the clock.
    var menuBarShowsTime: Bool {
        get { menuBarStyle == .brainAndTime }
        set {
            if newValue { menuBarStyle = .brainAndTime } else if menuBarStyle == .brainAndTime { menuBarStyle = .brain }
        }
    }

    /// Optional, static marks for the past seven days. Uses recorded history
    /// only; turning history off also hides the marks.
    var showsBotanicalStamps: Bool {
        get { preference(Key.showsBotanicalStamps, default: false) }
        set { setPreference(newValue, Key.showsBotanicalStamps) }
    }

    /// The last few goals, newest first, offered in the goal field. Kept only
    /// while sessions are recorded, and cleared with the history.
    var recentGoals: [String] {
        get { preference(Key.recentGoals, default: [String]()) }
        set { setPreference(newValue, Key.recentGoals) }
    }

    static let recentGoalLimit = 5

    func rememberGoal(_ goal: String) {
        let goal = goal.trimmingCharacters(in: .whitespacesAndNewlines)
        guard recordsHistory, !goal.isEmpty else { return }
        var goals = recentGoals.filter { $0.caseInsensitiveCompare(goal) != .orderedSame }
        goals.insert(goal, at: 0)
        recentGoals = Array(goals.prefix(Self.recentGoalLimit))
    }

    /// Set once the first-run card has been shown.
    var hasBeenWelcomed: Bool {
        get { preference(Key.welcomed, default: false) }
        set { setPreference(newValue, Key.welcomed) }
    }

    /// A session was ever started here: one is saved as the last, or the
    /// history has one.
    var hasStartedASession: Bool {
        guard let controller else { return false }
        return controller.engine.lastPlan != nil || !controller.history.sessions.isEmpty
    }

    /// The Get started guide at the top of Settings: until the first session
    /// starts, or until it is closed.
    var showsGettingStarted: Bool {
        if harnessScenario == "welcome" { return true }
        return !preference(Key.hidesGettingStarted, default: false) && !hasStartedASession
    }

    func hideGettingStarted() { setPreference(true, Key.hidesGettingStarted) }

    func isSelected(_ category: FocusCategory) -> Bool {
        selectedCategoryIDs.contains(category.id)
    }

    func toggleSelection(_ category: FocusCategory) {
        var ids = selectedCategoryIDs
        if let index = ids.firstIndex(of: category.id) { ids.remove(at: index) } else { ids.append(category.id) }
        selectedCategoryIDs = ids
    }

    /// "Social, Video", or a count once the names stop fitting.
    var selectionSummary: String {
        let names = selectedCategories.map(\.name)
        switch names.count {
        case 0: return "Nothing selected"
        case 1, 2: return names.joined(separator: ", ")
        default: return "\(names.count) categories"
        }
    }

    func binding<Value>(_ keyPath: ReferenceWritableKeyPath<NidusModel, Value>) -> Binding<Value> {
        Binding(get: { self[keyPath: keyPath] }, set: { self[keyPath: keyPath] = $0 })
    }

    /// New sites in the preset categories reach a copy saved earlier, once
    /// per version (see `PresetUpdates`). A fresh install already has them.
    private func applyPresetUpdates() {
        let saved = preference(Key.presetUpdatesVersion, default: 0)
        guard saved < PresetUpdates.currentVersion else { return }
        let before = categories
        let after = PresetUpdates.applying(to: before, since: saved)
        if after != before { categories = after }
        setPreference(PresetUpdates.currentVersion, Key.presetUpdatesVersion)
    }

    private func applySettings() {
        controller?.appAction = hidesInsteadOfQuitting ? .hide : .terminate
        controller?.snoozeLength = TimeInterval(snoozeMinutes * 60)
        controller?.recordsHistory = recordsHistory
        applyActivitySettings()
        controller?.breakLength = TimeInterval(breakMinutes * 60)
    }

    /// Recount only when history or its calendar day changes, not each tick.
    var stats: FocusStats {
        historySummaryCache.stats(version: controller?.historyVersion ?? 0, excluded: activityExcludedApps,
                                  sessions: controller?.history.sessions ?? [])
    }

    var botanicalWeek: FocusBotanicalWeek? {
        guard showsBotanicalStamps, recordsHistory else { return nil }
        let week = historySummaryCache.botanicalWeek(version: controller?.historyVersion ?? 0,
                                                     sessions: controller?.history.sessions ?? [])
        return week.isEmpty ? nil : week
    }

    /// Settings releases its view trees on close; release their aggregates
    /// too, including any recent/unfinished session values they reference.
    func clearPresentationCaches() {
        historySummaryCache = HistorySummaryCache()
    }

    /// The history, the goals remembered from it, and the resume notes (which
    /// are written after sessions and quote them). Projects themselves stay;
    /// what was counted toward them was worked out from the history and goes
    /// with it.
    func clearHistory() {
        activityVisitUndo = nil
        let left = controller?.clearHistory() ?? []
        recentGoals = []
        clearPlanStarts()
        driftSuggestion = nil
        driftComputedAt = nil
        resumeNotes?.clear()
        cards.nextStep = nil
        resumeNotice = nil
        objectWillChange.send()
        if !left.isEmpty { Self.sayWhatClearLeft(left) }
    }

    /// Clear history promises everything is gone: when a copy could not be
    /// removed, say which, so it can be removed by hand.
    private static func sayWhatClearLeft(_ files: [URL]) {
        let alert = NSAlert()
        alert.messageText = "Some records could not be removed"
        alert.informativeText = "Nidus cleared your history, but could not remove "
            + (files.count == 1 ? "this file" : "these files")
            + ". They may still hold activity and document names:\n\n"
            + files.map(\.path).joined(separator: "\n")
        alert.addButton(withTitle: "OK")
        alert.runModal()
    }

    /// The streak the session that just ended carried on, if it was the
    /// day's first and was recorded.
    private func streakMilestone(for final: SessionState) -> Int? {
        guard let sessions = controller?.history.sessions,
              let entry = sessions.last(where: { $0.start == final.startedAt }) else { return nil }
        return FocusStats.streakMilestone(for: entry, in: sessions)
    }

    // MARK: Browsers

    /// Permission changes update the same acknowledged protection feedback.
    private func browserAccessDidChange(_ access: [String: AppleEventError]) {
        for browser in BrowserProfile.known {
            let state = access[browser.bundleID].map { "\($0)" } ?? "ok or not running"
            host?.log.notice("Browser \(browser.bundleID, privacy: .public): \(state, privacy: .public)")
        }
        protectionFeedback.refresh()
    }

    /// Starting a session is a click, so it is the moment to ask macOS, once,
    /// for each open browser Nidus has never been allowed or refused: until
    /// then, websites in it can't be blocked. The prompts come from macOS,
    /// one at a time, off the main thread.
    func askBrowsersNeedingConsent() {
        let log = host?.log
        Task.detached(priority: .userInitiated) {
            for browser in BrowserProfile.known {
                guard let target = AppleEventTarget(runningBundleID: browser.bundleID),
                      target.automationPermission(ask: false) == .needsConsent else { continue }
                log?.notice("Asking macOS to let Nidus control \(browser.bundleID, privacy: .public)")
                let answer = target.automationPermission(ask: true)
                log?.notice("\(browser.bundleID, privacy: .public) answered: \(answer.map { "\($0)" } ?? "allowed", privacy: .public)")
            }
        }
    }

    /// Raises macOS's Automation prompt for one browser. It blocks until
    /// answered, so it is asked off the main thread, and only ever from a
    /// click: the Allow button in Settings or on the card.
    func askBrowserAccess(_ browser: BrowserProfile, then done: @escaping @MainActor () -> Void = {}) {
        guard let target = AppleEventTarget(runningBundleID: browser.bundleID) else { return done() }
        Task.detached(priority: .userInitiated) {
            _ = target.automationPermission(ask: true)
            await MainActor.run { done() }
        }
    }

    /// System Settings, Privacy & Security, Automation.
    func openAutomationSettings() {
        guard let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Automation") else { return }
        NSWorkspace.shared.open(url)
    }

    func openStats() { openSettings(.stats) }
}

// MARK: - Formatting

enum FocusFormat {
    /// "18:42", or "1:05:00" past an hour.
    static func clock(_ seconds: TimeInterval) -> String {
        let total = max(0, Int(seconds.rounded(.up)))
        let hours = total / 3600, minutes = total / 60 % 60, secs = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, secs)
            : String(format: "%02d:%02d", minutes, secs)
    }

    /// "25 min", "1 hr 30 min", "Open-ended".
    static func duration(minutes: Int) -> String {
        guard minutes > 0 else { return "Open-ended" }
        let hours = minutes / 60, rest = minutes % 60
        switch (hours, rest) {
        case (0, _): return "\(rest) min"
        case (_, 0): return "\(hours) hr"
        default: return "\(hours) hr \(rest) min"
        }
    }

    /// "18 min left", where space is short.
    static func short(_ seconds: TimeInterval) -> String {
        "\(max(1, Int((seconds / 60).rounded(.up)))) min left"
    }

    /// "18 minutes left", for accessibility.
    static func spoken(_ seconds: TimeInterval) -> String {
        let minutes = max(1, Int((seconds / 60).rounded(.up)))
        return "\(minutes) \(minutes == 1 ? "minute" : "minutes") left"
    }
}

// MARK: - Telling other apps

extension NidusModel {
    /// Writes `focus.json` beside the session and says so on this Mac
    /// (`local.sam.nidus.focus`), for other Solanum apps: Bench holds its
    /// "Finished" cards while a session runs. Only whether one runs and until
    /// when; never the goal, activity, or what is blocked. System lock/sleep
    /// pauses publish away so Capsid keeps holding cards; manual pauses and
    /// breaks release them. Demos and captures publish nothing.
    func publishFocus(quitting: Bool = false) {
        publishWidget(quitting: quitting)
        guard !Demo.isActive, let host else { return }
        let state = FocusFile.snapshot(session: engine?.session, quitting: quitting)
        guard state != lastPublishedFocus else { return }
        lastPublishedFocus = state
        let url = host.environment.containerDirectory.appendingPathComponent("focus.json")
        if let data = try? JSONEncoder().encode(state) { try? data.write(to: url, options: .atomic) }
        DistributedNotificationCenter.default().postNotificationName(
            Notification.Name("local.sam.nidus.focus"), object: nil, userInfo: nil, deliverImmediately: true)
    }
}

/// A session to start. Anything nil is taken from the popover's current
/// choices (length, categories) and Settings (mode, strict); a nil goal is
/// no goal.
struct SessionRequest: Equatable, Sendable {
    var goal: String?
    /// 0 means open-ended.
    var minutes: Int?
    /// FocusCategory ids.
    var categoryIDs: [String]?
    var mode: SessionPlan.Mode?
    var strict: Bool?
    /// Whether starting may raise macOS's prompt for browser control. It is
    /// asked only after a click; a start nobody clicked (a schedule) must not.
    var asksBrowserAccess = true
    /// The end is a time set outside the session (a schedule's end, a
    /// meeting's start). No break follows it: the next session would run a
    /// full length again, past the time it was meant to stop at.
    var hasFixedEnd = false

    // 0.4. Each nil (or empty) is what 0.3 did: Settings' value, or nothing.

    /// The setup it is started from, and the project it counts toward.
    var setupID: UUID?
    var projectID: UUID?
    /// Apps opened at the start, by bundle identifier. nil: Settings' list.
    var launchApps: [String]?
    /// Shortcut names. nil: Settings'; "" for none even when Settings has one.
    var startShortcut: String?
    var endShortcut: String?
    /// Minutes of break after it. nil: Settings'; 0 for none.
    var breakMinutes: Int?
    /// What stays blocked during that break. nil: Settings' default rules.
    var breakRules: BreakRules?
    /// Exceptions on top of the chosen categories' own. Block mode only.
    var websiteExceptions: [WebsiteException] = []
    /// Documents, folders and pages to open at the start.
    var resources: [WorkspaceResource] = []
    /// Set by a sequence for its work blocks.
    var sequenceStep: SequenceStepRef?
}

/// What `focus.json` holds.
struct FocusFile: Codable, Equatable {
    var version: Int
    var focusing: Bool
    /// Seconds since 1970; nil for an open-ended session or when not focusing.
    var until: Double?
    /// A lock/sleep pause keeps the session's blocking in force. Capsid
    /// already understands this optional v1 field; old consumers ignore it.
    var away: Bool? = nil

    static func snapshot(session: SessionState?, quitting: Bool = false) -> FocusFile {
        guard !quitting, let session else { return FocusFile(version: 1, focusing: false) }
        switch session.phase {
        case .running(let deadline):
            return FocusFile(version: 1, focusing: true,
                             until: session.plan.duration == nil ? nil : deadline.timeIntervalSince1970.rounded())
        case .paused(_, let bySleep):
            return FocusFile(version: 1, focusing: false, away: bySleep ? true : nil)
        }
    }
}
