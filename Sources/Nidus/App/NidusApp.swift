//
//  NidusApp.swift
//  Nidus
//
//  Launch: one Nidus at a time, living in the menu bar (no Dock icon, no
//  main window). The app delegate makes the host and the model, answers
//  nidus:// links, and opens at login.
//

import AppKit
import OSLog
import ServiceManagement
import SwiftUI

@main
enum NidusMain {
    static func main() {
        // launchd's strict-session watcher (StrictKeepAlive.swift): no menu
        // bar item, no window, and never in charge of a session.
        if CommandLine.arguments.contains(StrictGuard.watcherFlag) {
            MainActor.assumeIsolated { KeepAliveWatcher.run() }
        }
        let app = NSApplication.shared
        let delegate = AppDelegate()
        app.delegate = delegate
        app.setActivationPolicy(.accessory)
        app.run()
    }
}

@MainActor
final class AppDelegate: NSObject, NSApplicationDelegate {
    private var settings: SettingsWindowController?
    private var host: NidusHost?
    private(set) var model: NidusModel?
    private var signalSources: [DispatchSourceSignal] = []
    /// Logging out, restarting or shutting down: a strict session doesn't
    /// hold that up.
    private var systemIsEnding = false
    private var powerOffObserver: NSObjectProtocol?
    /// Links that arrived before the model was ready.
    private var pendingURLs: [URL] = []

    func applicationDidFinishLaunching(_ notification: Notification) {
        if !Demo.isActive, handOffToRunningCopy() { return }
        #if NIDUS_RENDERS
        if RenderSurfaces.isActive { return RenderSurfaces.run() }
        if CaptureSurfaces.isActive { return CaptureSurfaces.run() }
        #endif

        let settings = SettingsWindowController()
        let host = NidusHost(settings: settings)
        let model = NidusModel()
        model.harnessScenario = Demo.scenario
        settings.model = model
        model.activate(host: host)
        self.settings = settings
        self.host = host
        self.model = model
        // Shortcuts actions (FocusIntents.swift) reach the app through this.
        if !Demo.isActive { NidusModel.running = model }
        connectBrickFileIfRequested(model: model, host: host)

        LoginItem.registerOnFirstLaunch()
        watchForTerminate()
        pendingURLs.forEach(model.handle)
        pendingURLs = []
        Demo.openRequestedSurfaces(model: model, settings: settings)
    }

    /// A live strict session refuses to quit, however the quit was asked
    /// for, except as the Mac logs out or shuts down, or for an update
    /// (StrictGuard). A copy with no model yet (one handing off to another,
    /// a render, a demo) always quits.
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let model, !Demo.isActive, let directory = model.containerDirectory else { return .terminateNow }
        let updating = UpdatePermit.isFresh(in: directory)
        if StrictGuard.vetoesQuit(liveStrict: model.isStrictSessionLive, systemIsEnding: systemIsEnding,
                                  updatePermitted: updating) {
            Logger(subsystem: "local.sam.nidus", category: "app").notice("Refused to quit during a strict session")
            model.presentStrictQuitRefusedHUD()
            return .terminateCancel
        }
        return .terminateNow
    }

    func applicationWillTerminate(_ notification: Notification) {
        // Saves first, so nothing in the teardown can keep them from disk.
        model?.flushPendingSaves()
        model?.deactivate()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        guard let model else { return pendingURLs.append(contentsOf: urls) }
        urls.forEach(model.handle)
    }

    /// One-time local setup for a file created by Shortcuts. Make and test the
    /// security-scoped bookmark in Nidus itself before changing its preference.
    private func connectBrickFileIfRequested(model: NidusModel, host: NidusHost) {
        let arguments = ProcessInfo.processInfo.arguments
        let flags = arguments.indices.filter { arguments[$0] == "--connect-brick-file" }
        guard !flags.isEmpty else { return }

        func report(_ message: String, success: Bool = false) {
            let line = "Nidus brick file connection \(success ? "succeeded" : "failed"): \(message)\n"
            FileHandle.standardOutput.write(Data(line.utf8))
            if !success { host.log.error("Brick file connection failed: \(message, privacy: .public)") }
        }

        guard !Demo.isActive else { report("unavailable in demo mode"); return }
        guard flags.count == 1, flags[0] + 1 < arguments.count,
              arguments[flags[0] + 1].hasPrefix("/") else {
            report("expected one absolute file path after --connect-brick-file")
            return
        }
        let url = URL(fileURLWithPath: arguments[flags[0] + 1]).standardizedFileURL
        guard let initial = BrickFileReader.readFile(at: url).data,
              let signal = BrickSignal.parse(initial), signal.hasValidStructure else {
            report("file must be a readable regular JSON request of at most 4 KB")
            return
        }
        guard let bookmark = try? url.bookmarkData(options: .withSecurityScope,
                                                   includingResourceValuesForKeys: nil, relativeTo: nil),
              let verified = BrickFileReader.read(bookmark: bookmark).data,
              let verifiedSignal = BrickSignal.parse(verified), verifiedSignal.hasValidStructure else {
            report("Nidus could not create and read its own file bookmark")
            return
        }
        model.brickFileBookmark = bookmark
        model.brickEnabled = true
        _ = UserDefaults.standard.synchronize()
        report("bookmark verified and companion enabled", success: true)
    }

    /// Opening Nidus again, from Finder or Spotlight, opens its popover.
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        model?.showPopover()
        return false
    }

    /// Another copy is running (an older one, say, from elsewhere): leave it
    /// in charge, since two would block twice.
    private func handOffToRunningCopy() -> Bool {
        let me = NSRunningApplication.current
        let others = NSRunningApplication.runningApplications(withBundleIdentifier: Bundle.main.bundleIdentifier ?? "")
            .filter { $0.processIdentifier != me.processIdentifier }
            // The strict-session watcher is this same executable, but no copy
            // in charge: the app it opens must not hand off to it.
            .filter { !KeepAliveWatcher.isWatcher($0.processIdentifier) }
        guard !others.isEmpty else { return false }
        Logger(subsystem: "local.sam.nidus", category: "app").info("Another Nidus is running; quitting this one")
        NSApp.terminate(nil)
        return true
    }

    /// `kill` or an update's installer: quit as ⌘Q does, so the session is
    /// saved and the menu bar item goes, and a strict session can refuse
    /// (applicationShouldTerminate). SIGINT and SIGHUP are taken the same
    /// way, so none of them ends a strict session behind its back.
    private func watchForTerminate() {
        for number in [SIGTERM, SIGINT, SIGHUP] {
            signal(number, SIG_IGN)
            let source = DispatchSource.makeSignalSource(signal: number, queue: .main)
            source.setEventHandler { NSApp.terminate(nil) }
            source.resume()
            signalSources.append(source)
        }
        powerOffObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.willPowerOffNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.systemIsEnding = true
                // The Mac may not wait for a quit: save what is queued now.
                self?.model?.flushPendingSaves()
            }
        }
    }
}

extension NidusModel {
    func showPopover() { menuBarItem?.showPopover() }
    /// See FocusController.flushPendingSaves.
    func flushPendingSaves() { controller?.flushPendingSaves() }
}

/// The popover under the menu bar item: a small place to start a session,
/// and today at a glance under it.
struct NidusPopover: View {
    @ObservedObject var model: NidusModel
    /// Opens the Focus piece's More section (the render harness).
    var moreOpen = false

    var body: some View {
        VStack(spacing: 0) {
            FocusWidget(model: model, moreOpen: moreOpen)
                .padding(.horizontal, 20)
                .padding(.top, 16)
                .padding(.bottom, 16)
            Rectangle().fill(Solanum.hairline).frame(height: 1)
            TodayPopoverPiece(model: model)
                .padding(.horizontal, 20)
                .padding(.top, 12)
                .padding(.bottom, 16)
        }
        .frame(width: 440)
        .fixedSize(horizontal: false, vertical: true)
    }
}

// MARK: - Open at login

enum LoginItem {
    private static let key = "loginItemOffered"

    /// Once: a blocker that isn't running blocks nothing. Settings can turn
    /// it off, and macOS shows it under Login Items.
    static func registerOnFirstLaunch() {
        guard !Demo.isActive, !UserDefaults.standard.bool(forKey: key) else { return }
        UserDefaults.standard.set(true, forKey: key)
        try? SMAppService.mainApp.register()
    }

    static var isOn: Bool { SMAppService.mainApp.status == .enabled }

    static func set(_ on: Bool) {
        if on { try? SMAppService.mainApp.register() } else { try? SMAppService.mainApp.unregister() }
    }
}

// MARK: - Demo

/// `Nidus --demo <scenario> [--open popover|settings|stats|activity]`: opens in a
/// state for screenshots, with a sample session that blocks nothing, its own
/// settings and a throwaway folder. Launch it with `open -n` beside a real
/// copy. Scenarios are NidusModel.harnessScenario's.
enum Demo {
    private static let arguments = ProcessInfo.processInfo.arguments

    private static func value(after flag: String) -> String? {
        guard let index = arguments.firstIndex(of: flag), index + 1 < arguments.count else { return nil }
        return arguments[index + 1]
    }

    /// Debug builds only: the app that ships ignores --demo.
    #if NIDUS_RENDERS
    static let scenario = value(after: "--demo")
    #else
    static let scenario: String? = nil
    #endif
    static var isActive: Bool { scenario != nil || RenderSurfaces.isActive || CaptureSurfaces.isActive }

    @MainActor
    static func openRequestedSurfaces(model: NidusModel, settings: SettingsWindowController) {
        guard isActive, let what = value(after: "--open") else { return }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(0.8))
            switch what {
            case "popover": model.showPopover()
            case "settings": settings.show()
            case "activity": model.openActivity()
            case "stats": settings.show(page: "stats", title: "Stats")
            default: settings.show(page: what, title: what)
            }
        }
    }
}
