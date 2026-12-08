//
//  FocusFilter.swift
//  Nidus
//
//  A Focus filter: in System Settings > Focus > (a Focus) > Focus Filters the
//  user adds Nidus and picks a setup, or turns on "Use what Nidus has ticked".
//  Turning that macOS Focus on starts the setup, or what the popover has
//  ticked (open-ended: it runs until the Focus turns off); turning it off ends
//  the session the filter started, the break that follows it and the session
//  that follows that break, and nothing else. The system calls the same intent
//  both times: on with the parameters that were configured, off with them back
//  at their defaults (no setup, the switch off; Apple's "Defining your app's
//  Focus filter" lists a Bool coming back as false), so both at their defaults
//  means off.
//
//  It goes through the same guarded start as the Shortcuts actions
//  (FocusOutside.swift), so it answers to the rules of a nidus:// link, strict
//  mode first. Nothing is replaced: if a session or a break is already on,
//  turning the Focus on does nothing. That is also what makes a loop safe. A
//  setup whose start Shortcut turns on a Focus whose filter starts the same
//  setup meets a session that is already running, and stops there.
//
//  What the filter started is remembered as the session's start time, in
//  UserDefaults, so it survives Nidus quitting and opening again mid-session.
//  When that session runs into a break the note says so, and when the break
//  hands over to the next session the note moves to it (`follow`), so a
//  relaunch in between keeps the chain. Turning the Focus off ends the session
//  only if it is still that session (or its follow-on) and not strict. A
//  strict session, one you started yourself, or one a later activation started
//  is left alone. The key is cleared whenever it no longer matches. Like any Shortcut or JSON start, this start never raises
//  the browser permission prompt: nobody may be at the screen.
//
//  The intent shows up in Focus settings only if Scripts/appintents-metadata.sh
//  has put Metadata.appintents into the app bundle (see FocusIntents.swift).
//

import AppIntents
import Foundation
import os

// MARK: - Decisions

/// What the Focus turning on or off should do, apart from doing it.
enum FocusFilterDecision {
    enum Activation: Equatable, Sendable { case start, ignore }
    enum Deactivation: Equatable, Sendable { case end, leave }

    /// Start only into silence. Anything already on, a break included, stays.
    static func onActivate(sessionRunning: Bool, onBreak: Bool) -> Activation {
        sessionRunning || onBreak ? .ignore : .start
    }

    /// End only the session the filter started: the same start time as the
    /// one remembered, and not strict.
    static func onDeactivate(currentStartedAt: Date?, currentStrict: Bool, storedStartedAt: Date?) -> Deactivation {
        guard let currentStartedAt, let storedStartedAt, !currentStrict,
              currentStartedAt.timeIntervalSinceReferenceDate == storedStartedAt.timeIntervalSinceReferenceDate
        else { return .leave }
        return .end
    }
}

// MARK: - The remembered start

/// The start time of the session the Focus filter started, if one is running.
/// Stored as seconds so a Date comes back exactly as it went in.
struct FocusFilterMarker {
    static let key = "local.sam.nidus.focusFilter.startedAt"
    static let breakKey = "local.sam.nidus.focusFilter.onBreak"

    var defaults: UserDefaults = .standard

    var startedAt: Date? {
        get { (defaults.object(forKey: Self.key) as? Double).map(Date.init(timeIntervalSinceReferenceDate:)) }
        nonmutating set {
            if let newValue {
                defaults.set(newValue.timeIntervalSinceReferenceDate, forKey: Self.key)
            } else {
                defaults.removeObject(forKey: Self.key)
            }
        }
    }

    /// The session at `startedAt` ran into its break, which is on now.
    var onBreak: Bool {
        get { defaults.bool(forKey: Self.breakKey) }
        nonmutating set {
            if newValue { defaults.set(true, forKey: Self.breakKey) } else { defaults.removeObject(forKey: Self.breakKey) }
        }
    }

    func clear() {
        startedAt = nil
        onBreak = false
    }
}

// MARK: - Doing it

/// A model the filter can drive: the commands any outside start uses, and
/// when the session began.
@MainActor
protocol FocusFilterTarget: FocusCommandTarget {
    var sessionStartedAt: Date? { get }
    /// Whether a start that says nothing about strict would be strict
    /// (Settings' Strict mode).
    var startsStrict: Bool { get }
}

extension NidusModel: FocusFilterTarget {
    var sessionStartedAt: Date? { engine?.session?.startedAt }
    var startsStrict: Bool { strictMode }
}

/// What the filter did, for the tests and the log; the system shows nothing.
enum FocusFilterOutcome: Equatable, Sendable {
    case started
    /// Something was already on; nothing changed.
    case keptWhatWasOn
    case ended
    /// Off, and the session isn't the filter's (or is strict): left running.
    case leftRunning
    /// Off, and nothing of the filter's was running.
    case nothingToEnd
}

@MainActor
enum FocusFilter {
    /// The Focus turned on with this setup, or with nil: what the popover
    /// has ticked, open-ended (it runs until the Focus turns off) with no
    /// break. A strict start keeps the popover's length instead: an
    /// open-ended strict session could only end when the Focus does, and the
    /// filter never ends a strict one.
    @discardableResult
    static func activate(setupID: String?, on target: some FocusFilterTarget,
                         marker: FocusFilterMarker = FocusFilterMarker()) throws -> FocusFilterOutcome {
        let status = target.commandStatus
        guard FocusFilterDecision.onActivate(sessionRunning: status.isOn, onBreak: status.state == .onBreak) == .start else {
            // Not ours to keep a note of, unless it is the very session we
            // started or the break that follows it.
            let ours = marker.onBreak ? status.state == .onBreak : marker.startedAt == target.sessionStartedAt
            if !ours { marker.clear() }
            return .keptWhatWasOn
        }
        let resolved: (request: SessionRequest, setup: FocusSetup?, unmatched: [String])
        switch target.outsideRequest(NidusLink.Start(preset: setupID)) {
        case .success(let found): resolved = found
        case .failure(.noMatchingCategory): throw FocusIntentError.categoryNotFound
        case .failure: throw FocusIntentError.setupNotFound
        }
        var request = resolved.request
        request.asksBrowserAccess = false
        if setupID == nil {
            if !(request.strict ?? target.startsStrict) { request.minutes = 0 }
            request.breakMinutes = 0
        }
        switch target.startFromOutside(request) {
        case .started:
            marker.clear()
            marker.startedAt = target.sessionStartedAt
            return .started
        case .busy:
            return .keptWhatWasOn
        case .nothingToBlock: throw FocusIntentError.nothingToBlock
        case .notReady: throw FocusIntentError.notReady
        }
    }

    /// The Focus turned off.
    @discardableResult
    static func deactivate(on target: some FocusFilterTarget,
                           marker: FocusFilterMarker = FocusFilterMarker()) -> FocusFilterOutcome {
        let stored = marker.startedAt
        let afterOurs = marker.onBreak
        defer { marker.clear() }
        guard stored != nil else { return .nothingToEnd }
        // The break after the filter's session: ending it means nothing
        // starts after it.
        if afterOurs {
            guard target.commandStatus.state == .onBreak else { return .leftRunning }
            target.endFromOutside()
            return .ended
        }
        let decision = FocusFilterDecision.onDeactivate(
            currentStartedAt: target.sessionStartedAt, currentStrict: target.commandStatus.isStrict,
            storedStartedAt: stored)
        guard decision == .end else { return .leftRunning }
        target.endFromOutside()
        return .ended
    }

    /// Keeps the note on the filter's chain as the session moves on: the
    /// filter's session ran into its break, the break handed over to the next
    /// session (a continuation), or the break ended with nothing after it.
    /// Called with every session event; it only ever touches a note that
    /// exists, and a session the user starts by hand is never a continuation.
    static func follow(_ event: SessionEvent, sessionStartedAt: Date?, sessionIsContinuation: Bool,
                       onBreak: Bool, marker: FocusFilterMarker = FocusFilterMarker()) {
        guard let stored = marker.startedAt else { return }
        switch event {
        case .ended(_, let final):
            if onBreak, final.startedAt.timeIntervalSinceReferenceDate == stored.timeIntervalSinceReferenceDate {
                marker.onBreak = true
            }
        case .started:
            guard marker.onBreak else { return }
            if sessionIsContinuation, let sessionStartedAt {
                marker.onBreak = false
                marker.startedAt = sessionStartedAt
            } else {
                marker.clear()
            }
        case .breakEnded:
            if marker.onBreak { marker.clear() }
        default:
            break
        }
    }
}

// MARK: - The filter

/// "Nidus" in a Focus's filters: the setup to start while that Focus is on.
struct FocusFilterIntent: SetFocusFilterIntent {
    static let title: LocalizedStringResource = "Start a Nidus setup"
    static let description = IntentDescription(
        "Starts a Nidus setup, or what Nidus has ticked, while this Focus is on. What Nidus has ticked runs until the Focus turns off. Turning the Focus off ends that session, the break after it and the session after that break. Nothing changes if a session or a break is already on, and a strict session is never ended.")

    @Parameter(title: "Setup", description: "The setup to start while this Focus is on.")
    var setup: FocusSetupEntity?

    @Parameter(title: "Use what Nidus has ticked",
               description: "Start what the Nidus popover has ticked, until this Focus turns off. A setup picked above wins.",
               default: false)
    var usesPopover: Bool

    static var parameterSummary: some ParameterSummary {
        Summary("Start \(\.$setup)") {
            \.$usesPopover
        }
    }

    var displayRepresentation: DisplayRepresentation {
        if let setup { return DisplayRepresentation(title: "Start \(setup.name)") }
        if usesPopover { return DisplayRepresentation(title: "Start what Nidus has ticked") }
        return DisplayRepresentation(title: "Nidus")
    }

    /// One line per call. macOS 26.5 is reported to have stopped calling
    /// filters' perform() (Apple Developer Forums thread 826766): the log
    /// shows whether it was called at all. No setup names: they are the
    /// user's own words.
    private static let logger = Logger(subsystem: "local.sam.nidus", category: "focusFilter")

    @MainActor
    func perform() async throws -> some IntentResult {
        let choice = FocusFilterChoice(setupID: setup?.id, usesPopover: usesPopover)
        let model: NidusModel
        do {
            model = try await NidusModel.forIntent()
        } catch {
            Self.logger.notice("Focus filter \(choice.logName, privacy: .public): Nidus not ready")
            throw error
        }
        do {
            let outcome: FocusFilterOutcome
            switch choice {
            case .off: outcome = FocusFilter.deactivate(on: model)
            case .setup(let id): outcome = try FocusFilter.activate(setupID: id, on: model)
            case .popover: outcome = try FocusFilter.activate(setupID: nil, on: model)
            }
            Self.logger.notice("Focus filter \(choice.logName, privacy: .public): \(String(describing: outcome), privacy: .public)")
        } catch {
            Self.logger.notice("Focus filter \(choice.logName, privacy: .public): failed, \(String(describing: error), privacy: .public)")
            throw error
        }
        return .result()
    }
}

/// What a call of the filter asks for. On when a setup is picked or the
/// switch is on, the setup first; both at their defaults is the Focus
/// turning off.
enum FocusFilterChoice: Equatable, Sendable {
    case off
    case setup(String)
    case popover

    init(setupID: String?, usesPopover: Bool) {
        if let setupID { self = .setup(setupID) } else if usesPopover { self = .popover } else { self = .off }
    }

    var logName: String {
        switch self {
        case .off: "off"
        case .setup: "on, setup"
        case .popover: "on, what Nidus has ticked"
        }
    }
}
