//
//  FocusMenuBar.swift
//  Nidus
//
//  The menu bar item, Nidus's home: the resting particle becomes the brain
//  when a session starts (a virion lands on it and slips in), the brain
//  fills as it runs and bursts into virions when it finishes. Through a
//  break a virion dozes in a faint brain and wakes when the break ends
//  (GlyphMoments.swift). A click opens the popover (set up, start, pause, end); a right-click
//  or Control-click opens a short menu. Created in activate(host:), removed
//  in deactivate().
//
//  The time left can show beside it, as a setting. The digits are the
//  button's own title, so AppKit draws them in the menu bar's font, colour
//  and highlight, on the clock's baseline. The glyph sits over a blank image
//  of its size, in the rect AppKit gives that image.
//
//  Or, as a setting, a flip clock in place of the brain (FlipClock.swift):
//  the minutes on small tiles, drawn as the button's own template image.
//  The glyph hides while it shows and does nothing each second; the image
//  changes only when the minute does, with one short flip.
//

import AppKit
import QuartzCore
import SwiftUI

@MainActor
final class FocusMenuBar: NSObject, NSMenuDelegate {
    private weak var model: NidusModel?
    private var item: NSStatusItem?
    private var glyph: FocusGlyphView?
    /// True while a start or end sequence is playing; clock ticks wait.
    private var isTransitioning = false
    private var frameObserver: NSObjectProtocol?
    private let presentation = FocusPopoverPresentation()
    private var popover: NSPopover? { presentation.popover }
    private let menu = NSMenu()
    /// The flip clock on show, or nil while the glyph is.
    private var flipFace: FlipClockFace?
    /// Steps through a flip's frames; nil between flips.
    private var flipTimer: Timer?
    private var flipFrames: [NSImage] = []
    private var flipFrameIndex = 0

    static let glyphSize: CGFloat = 18
    /// Holds the glyph's place, so the title lays out beside it.
    private static let placeholder: NSImage = {
        let image = NSImage(size: NSSize(width: glyphSize, height: glyphSize))
        image.isTemplate = true
        return image
    }()

    init(model: NidusModel) {
        self.model = model
    }

    // MARK: Lifecycle

    func start() {
        guard item == nil else { return }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.squareLength)
        item.autosaveName = "nidus"
        if let button = item.button {
            button.target = self
            button.action = #selector(clicked(_:))
            button.sendAction(on: [.leftMouseUp, .rightMouseUp])
            button.image = Self.placeholder
            button.imagePosition = .imageOnly
            button.toolTip = "Nidus"
            button.setAccessibilityLabel("Nidus")
            let glyph = FocusGlyphView(size: Self.glyphSize)
            button.addSubview(glyph)
            glyph.show(steadyState(), duration: 0)
            self.glyph = glyph
            // The button resizes when the title comes and goes; the glyph
            // follows its image rect.
            button.postsFrameChangedNotifications = true
            frameObserver = NotificationCenter.default.addObserver(
                forName: NSView.frameDidChangeNotification, object: button, queue: .main
            ) { [weak self] _ in
                MainActor.assumeIsolated { self?.placeGlyph() }
            }
        }
        menu.delegate = self
        self.item = item
        updateTime()
        placeGlyph()
    }

    func stop() {
        endFlip()
        presentation.close()
        if let frameObserver { NotificationCenter.default.removeObserver(frameObserver) }
        frameObserver = nil
        glyph = nil
        if let item { NSStatusBar.system.removeStatusItem(item) }
        item = nil
    }

    // MARK: Session events

    func sessionDidStart() {
        updateTime()
        guard let glyph else { return }
        // The flip clock has flipped its tiles in; the hidden glyph just
        // takes the brain, so the end of the session plays as it always has.
        if flipFace != nil { return glyph.show(steadyState(), duration: 0) }
        if reducesMotion { return glyph.show(steadyState(), duration: 0.2) }
        // Out of a break the virion is already in the brain: it wakes and
        // slips back in. Otherwise it lands from the particle.
        play(GlyphMoments.isLatent(glyph.state) ? GlyphMoments.wakeIntoSession : GlyphMoments.start)
    }

    func sessionDidEnd(completed: Bool) {
        updateTime()
        guard let glyph else { return }
        if flipFace != nil { return glyph.show(steadyState(), duration: 0) }
        if reducesMotion { return glyph.show(steadyState(), duration: 0.2) }
        if model?.isOnBreak == true {
            return play(GlyphMoments.breakBegins(from: glyph.state, completed: completed))
        }
        if completed { return play(GlyphMoments.finish(from: glyph.state)) }
        // Ended early: the brain empties and unfolds back into the particle.
        var s = glyph.state
        s.alpha = 1
        s.offsetX = 0
        s.detail = 0
        s.fill = 0
        play([GlyphStep(s, 0.3), GlyphStep(.particle, 0.8)])
    }

    /// The break is over and no session follows: the dozing virion wakes.
    func breakDidEnd() {
        updateTime()
        guard let glyph, flipFace == nil, !reducesMotion, GlyphMoments.isLatent(glyph.state) else { return sync() }
        play(GlyphMoments.wake)
    }

    private func play(_ moment: [GlyphStep]) {
        guard let glyph else { return }
        isTransitioning = true
        glyph.play(moment) { [weak self] in
            self?.isTransitioning = false
            self?.sync()
        }
    }

    /// A tick of the clock, a pause or a resume: glide to what the glyph
    /// should show now. The fill moves over the whole second, linearly, so it
    /// rises continuously rather than in steps.
    func sync() {
        updateTime()
        guard let glyph, !isTransitioning else { return }
        // The flip clock stands in for the glyph: nothing to animate, and
        // the hidden glyph is left alone until the clock goes.
        if flipFace != nil { return }
        let target = steadyState()
        guard target != glyph.state else { return }
        if reducesMotion { return glyph.show(target, duration: 0) }
        // Only the fill moving: glide over the second. Anything else (a
        // pause, a resume, the brain or virion changing) eases quickly.
        var fillOnly = target
        fillOnly.fill = glyph.state.fill
        if fillOnly != glyph.state {
            glyph.show(target, duration: 0.3)
        } else {
            glyph.show(target, duration: 1, timing: CAMediaTimingFunction(name: .linear))
        }
    }

    /// Something was just blocked: the brain flinches once.
    func flinch() {
        guard let glyph, !isTransitioning, flipFace == nil, glyph.state.morph >= 1, !reducesMotion,
              !GlyphMoments.isLatent(glyph.state) else { return }
        glyph.flinch()
    }

    // MARK: Time left

    /// Shows or updates the time beside the glyph, or takes it away: only
    /// while a session runs, and only when the setting is on.
    private func updateTime() {
        guard let item, let button = item.button, let model else { return }
        if model.menuBarStyle == .flipClock && (model.isActive || model.isOnBreak) {
            return showFlipClock(model.flipClockFace, spoken: model.menuBarStatus.spoken, in: item, button)
        }
        if flipFace != nil { hideFlipClock(item, button) }
        let status = model.menuBarShowsTime && (model.isActive || model.isOnBreak) ? model.menuBarStatus : nil
        let text = status?.text ?? ""
        if text.isEmpty {
            guard button.imagePosition != .imageOnly else { return }
            button.attributedTitle = NSAttributedString()
            button.imagePosition = .imageOnly
            item.length = NSStatusItem.squareLength
            button.setAccessibilityValue(nil)
        } else {
            let font = NSFont.monospacedDigitSystemFont(ofSize: NSFont.menuBarFont(ofSize: 0).pointSize, weight: .regular)
            var attributes: [NSAttributedString.Key: Any] = [.font: font]
            // Paused, the digits dim with the brain; a break's are quiet too.
            if model.isPaused || model.isOnBreak { attributes[.foregroundColor] = NSColor.secondaryLabelColor }
            let title = NSAttributedString(string: text, attributes: attributes)
            // What VoiceOver says is kept current on its own: it can change
            // when the title doesn't.
            setSpoken(status?.spoken, on: button)
            guard button.attributedTitle != title || button.imagePosition != .imageLeading else { return }
            button.attributedTitle = title
            button.imagePosition = .imageLeading
            item.length = NSStatusItem.variableLength
            button.setAccessibilityValue(status?.spoken)
        }
        placeGlyph()
    }

    // MARK: Flip clock

    /// Shows the face, flipping the digits that changed. A tick that reads
    /// the same returns before drawing anything, but not before what
    /// VoiceOver says is brought up to date: the tiles show whole minutes
    /// (25:00 and 24:01 both read 25), the spoken value the clock.
    private func showFlipClock(_ face: FlipClockFace, spoken: String, in item: NSStatusItem, _ button: NSStatusBarButton) {
        setSpoken(spoken, on: button)
        guard face != flipFace else { return }
        let old = flipFace
        let firstShow = old == nil
        flipFace = face
        if firstShow {
            glyph?.isHidden = true
            button.attributedTitle = NSAttributedString()
            button.imagePosition = .imageOnly
            item.length = NSStatusItem.variableLength
        }
        endFlip()
        // Only the digits flip; a pause or a break dims without one.
        let digitsChanged = old.map { $0.digits != face.digits || $0.prefix != face.prefix || $0.showsUnit != face.showsUnit } ?? true
        let frames = digitsChanged && !reducesMotion ? FlipClockArt.flipFrames(from: old, to: face) : []
        guard !frames.isEmpty else {
            button.image = FlipClockArt.image(face)
            return
        }
        flipFrames = frames
        flipFrameIndex = 0
        button.image = frames[0]
        let timer = Timer(timeInterval: FlipClockArt.flipDuration / Double(frames.count), repeats: true) { [weak self] _ in
            MainActor.assumeIsolated { self?.stepFlip() }
        }
        RunLoop.main.add(timer, forMode: .common)
        flipTimer = timer
    }

    /// The next frame of a flip; the settled face after the last.
    private func stepFlip() {
        guard let button = item?.button else { return endFlip() }
        flipFrameIndex += 1
        if flipFrameIndex < flipFrames.count {
            button.image = flipFrames[flipFrameIndex]
        } else {
            endFlip()
            if let flipFace { button.image = FlipClockArt.image(flipFace) }
        }
    }

    /// Back to the glyph: the session or break is over, or the setting
    /// changed.
    private func hideFlipClock(_ item: NSStatusItem, _ button: NSStatusBarButton) {
        endFlip()
        flipFace = nil
        button.image = Self.placeholder
        button.imagePosition = .imageOnly
        button.attributedTitle = NSAttributedString()
        item.length = NSStatusItem.squareLength
        button.setAccessibilityValue(nil)
        glyph?.isHidden = false
    }

    /// Sets the spoken value only when it changed.
    private func setSpoken(_ spoken: String?, on button: NSStatusBarButton) {
        guard (button.accessibilityValue() as? String) != spoken else { return }
        button.setAccessibilityValue(spoken)
    }

    private func endFlip() {
        flipTimer?.invalidate()
        flipTimer = nil
        flipFrames = []
        flipFrameIndex = 0
    }

    /// Puts the glyph where AppKit put the blank image it stands in for.
    private func placeGlyph() {
        guard let button = item?.button, let glyph else { return }
        let rect = button.cell?.imageRect(forBounds: button.bounds) ?? button.bounds
        let size = Self.glyphSize
        let frame = NSRect(x: rect.midX - size / 2, y: rect.midY - size / 2, width: size, height: size)
        if glyph.frame != frame { glyph.frame = frame }
    }

    // MARK: Glyph state

    /// What the glyph shows when nothing is animating.
    private func steadyState() -> GlyphState {
        guard let model else { return .particle }
        if !model.isActive { return model.isOnBreak ? GlyphMoments.latent : .particle }
        var s = GlyphState.brain
        s.fill = model.isOpenEnded ? 0 : model.progress
        s.alpha = model.isPaused ? 0.4 : 1
        return s
    }

    private var reducesMotion: Bool {
        NSWorkspace.shared.accessibilityDisplayShouldReduceMotion
    }

    // MARK: Popover

    @objc private func clicked(_ sender: NSStatusBarButton) {
        let event = NSApp.currentEvent
        if event?.type == .rightMouseUp || event?.modifierFlags.contains(.control) == true {
            showMenu()
        } else {
            togglePopover()
        }
    }

    func togglePopover() {
        if let popover, popover.isShown {
            popover.performClose(nil)
        } else {
            showPopover()
        }
    }

    func showPopover() {
        guard let model, let button = item?.button else { return }
        let popover = presentation.prepare(model: model)
        // A menu bar app is not active until it is asked to be; without this
        // the goal field shows a caret but takes no typing.
        if !CaptureSurfaces.isActive { NSApp.activate() }
        popover.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        popover.contentViewController?.view.window?.makeKey()
    }

    /// The popover's window, for `--capture-surfaces`.
    var popoverWindowNumber: Int? { popover?.contentViewController?.view.window?.windowNumber }

    func closePopover() {
        popover?.performClose(nil)
    }

    private func showMenu() {
        guard let item, let button = item.button else { return }
        popover?.performClose(nil)
        menu.popUp(positioning: nil, at: NSPoint(x: 0, y: button.bounds.height + 4), in: button)
    }

    // MARK: Menu

    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        guard let model else { return }
        if model.isActive {
            let header = NSMenuItem()
            header.view = NSHostingView(rootView: FocusMenuHeader(model: model))
            menu.addItem(header)
            if let protection = model.protectionStatus {
                let line = action(protection.line, #selector(showProtectionFixes))
                line.image = NSImage(systemSymbolName: protection.isComplete ? "checkmark.shield" : "exclamationmark.shield",
                                     accessibilityDescription: nil)
                menu.addItem(line)
            }
            menu.addItem(.separator())
            if !model.isStrict {
                menu.addItem(action(model.isPaused ? "Resume" : "Pause", #selector(togglePause)))
            }
            if !model.isOpenEnded {
                menu.addItem(action("Add 5 minutes", #selector(addTime)))
                // Hold Option and the item reads "Add 15 minutes".
                let fifteen = action("Add 15 minutes", #selector(addFifteenMinutes))
                fifteen.isAlternate = true
                fifteen.keyEquivalentModifierMask = .option
                menu.addItem(fifteen)
            }
            menu.addItem(.separator())
            if model.isStrict {
                // Ending early takes the phrase, which only the popover asks for.
                let note = NSMenuItem(title: "Strict: end early from the popover", action: nil, keyEquivalent: "")
                note.isEnabled = false
                menu.addItem(note)
            } else {
                menu.addItem(action(model.runningSequence == nil ? "End session" : "End sequence", #selector(endSession)))
            }
        } else if model.isOnBreak {
            let header = NSMenuItem()
            header.view = NSHostingView(rootView: FocusMenuHeader(model: model))
            menu.addItem(header)
            menu.addItem(.separator())
            if let blocked = model.breakBlockedLine() {
                let note = NSMenuItem(title: blocked, action: nil, keyEquivalent: "")
                note.isEnabled = false
                menu.addItem(note)
            }
            let inSequence = model.runningSequence != nil
            menu.addItem(action(inSequence ? "Start next block now" : "Start next session now", #selector(skipBreak)))
            menu.addItem(action(inSequence ? "End sequence" : "End break", #selector(endBreak)))
        } else {
            if let pending = model.pendingFinish {
                // Asked on the wrap-up card too; here until answered or the
                // next session starts.
                let ask = NSMenuItem(title: "Did you finish \u{201C}\(pending.goal)\u{201D}?", action: nil, keyEquivalent: "")
                ask.isEnabled = false
                menu.addItem(ask)
                menu.addItem(action("Yes, finished", #selector(answeredYes)))
                menu.addItem(action("Not yet", #selector(answeredNo)))
                menu.addItem(.separator())
            } else if model.canAddNextStep {
                // The card's next-step field, reached from the keyboard.
                menu.addItem(action("Add a next step\u{2026}", #selector(addNextStep)))
                menu.addItem(.separator())
            }
            let start = action("Start focus", #selector(startSession))
            let setups = model.setupMenuItems()
            let sequences = model.sequenceMenuItems()
            // With setups or sequences listed beside it, Start focus takes an
            // icon too, so the group's titles line up.
            if !setups.isEmpty || !sequences.isEmpty { start.image = FocusSetupsMenu.symbolImage("play") }
            let plan = "\(model.lengthLabel) · \(model.selectionSummary)"
            if #available(macOS 14.4, *) {
                start.subtitle = plan
                menu.addItem(start)
            } else {
                menu.addItem(start)
                let detail = NSMenuItem(title: plan, action: nil, keyEquivalent: "")
                detail.isEnabled = false
                menu.addItem(detail)
            }
            setups.forEach(menu.addItem)
            sequences.forEach(menu.addItem)
            menu.addItem(.separator())
            menu.addItem(action("Activity…", #selector(openActivity)))
            if let end = model.activityPauseEnd {
                let resume = action("Resume tracking", #selector(resumeActivity))
                if #available(macOS 14.4, *) { resume.subtitle = "Paused until " + end.formatted(date: .omitted, time: .shortened) }
                menu.addItem(resume)
            } else if model.canPauseActivity {
                menu.addItem(action("Pause tracking for an hour", #selector(pauseActivity)))
            }
            menu.addItem(action("Stats…", #selector(openStats)))
            menu.addItem(action("Nidus settings…", #selector(openSettings)))
        }
        // Quitting would end a strict session, so it waits for the end.
        if !model.isStrict {
            menu.addItem(.separator())
            menu.addItem(action("Quit Nidus", #selector(quit)))
        }
    }

    private func action(_ title: String, _ selector: Selector) -> NSMenuItem {
        let item = NSMenuItem(title: title, action: selector, keyEquivalent: "")
        item.target = self
        return item
    }

    @objc private func startSession() { model?.startSession() }
    @objc private func togglePause() { model?.togglePause() }
    @objc private func addTime() { model?.addTime() }
    @objc private func addFifteenMinutes() { model?.addTime(minutes: 15) }
    @objc private func endSession() { model?.endSession() }
    @objc private func skipBreak() { model?.skipBreak() }
    @objc private func answeredYes() { model?.answerFinished(true) }
    @objc private func answeredNo() { model?.answerFinished(false) }
    @objc private func addNextStep() { model?.focusNextStep() }
    @objc private func endBreak() { model?.endBreak() }
    @objc private func showProtectionFixes() { model?.openProtectionFixes() }
    @objc private func openSettings() { model?.openSettings() }
    @objc private func openActivity() { model?.openActivity() }
    @objc private func pauseActivity() { model?.pauseActivityForAnHour() }
    @objc private func resumeActivity() { model?.resumeActivity() }
    @objc private func openStats() { model?.openStats() }
    @objc private func quit() { NSApp.terminate(nil) }
}

/// The running session at the top of the menu: goal, countdown, progress.
/// It ticks while the menu is open because the model publishes every second
/// of a session.
struct FocusMenuHeader: View {
    @ObservedObject var model: NidusModel

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(verbatim: title)
                .font(.solanum(.body, weight: .medium))
                .lineLimit(1)
            Text(verbatim: model.clockText)
                .font(.system(size: 28, weight: .light))
                .monospacedDigit()
                .foregroundStyle(model.isPaused || model.isOnBreak ? .secondary : .primary)
            if model.isOnBreak || !model.isOpenEnded {
                GeometryReader { proxy in
                    ZStack(alignment: .leading) {
                        Capsule().fill(.quaternary)
                        Capsule().fill(model.isPaused || model.isOnBreak ? AnyShapeStyle(.tertiary) : AnyShapeStyle(FocusPalette.clay))
                            .frame(width: max(3, proxy.size.width * (model.isOnBreak ? model.breakProgress : model.progress)))
                    }
                }
                .frame(height: 3)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .frame(width: 240, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private var title: String {
        if model.isOnBreak { return model.nextGoal.isEmpty ? "Break" : "Break, then \(model.nextGoal)" }
        return model.goal.isEmpty ? (model.isPaused ? "Paused" : "Focusing") : model.goal
    }
}

// MARK: - What the menu bar reads

/// The menu bar's time beside the glyph and what VoiceOver says for it.
struct MenuBarStatus: Equatable {
    var text: String
    var spoken: String

    /// A block of a sequence reads "2/3 \u{00B7} 18:40" (its number among the
    /// work blocks, then the clock); a break, an ordinary session and an
    /// open-ended block read the clock alone, as before. A paused session
    /// says so first: the dimmed digits are the only other sign of it.
    static func make(clock: String, onBreak: Bool, openEnded: Bool, remaining: TimeInterval,
                     block: (number: Int, of: Int)?, paused: Bool = false) -> MenuBarStatus {
        if onBreak { return MenuBarStatus(text: clock, spoken: "\(clock) of break left") }
        var status: MenuBarStatus
        if openEnded {
            status = MenuBarStatus(text: clock, spoken: "\(clock) focused")
        } else if let block {
            status = MenuBarStatus(text: "\(block.number)/\(block.of) \u{00B7} \(clock)",
                                   spoken: "Block \(block.number) of \(block.of), \(FocusFormat.spoken(remaining))")
        } else {
            status = MenuBarStatus(text: clock, spoken: "\(clock) left")
        }
        if paused { status.spoken = "Paused, " + status.spoken }
        return status
    }
}

extension NidusModel {
    var menuBarStatus: MenuBarStatus {
        let run = isOnBreak ? nil : runningSequence
        return MenuBarStatus.make(clock: clockText, onBreak: isOnBreak, openEnded: isOpenEnded, remaining: remaining,
                                  block: run.map { ($0.blockNumber, $0.workCount) }, paused: isPaused)
    }
}
