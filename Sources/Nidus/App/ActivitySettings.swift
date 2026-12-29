import AppKit
import ApplicationServices
import SwiftUI
import UniformTypeIdentifiers

extension NidusModel.Key {
    static let activityTracking = "activityTrackingEnabled"
    static let activityExcluded = "activityExcludedApps"
    static let activityAllDay = "activityAllDayEnabled"
    /// On by default. Off: websites are kept as domains, with no page or
    /// window names and no addresses.
    static let activityTitles = "activityDocumentTitlesEnabled"
    static let activityIdleMinutes = "activityIdleMinutes"
    static let activityRetentionDays = "activityRetentionDays"
    static let activityPausedUntil = "activityPausedUntil"
    static let activityPrefersDial = "activityPrefersDial"
    static let activityRibbonCategory = "activityRibbonByCategory"
}

/// The choices Activity settings offers, in minutes and in days (0: forever).
enum ActivityChoices {
    static let idleMinutes = [2, 5, 10, 15, 30]
    static let retentionDays = [30, 90, 365, 0]
    static func retentionName(_ days: Int) -> String {
        switch days {
        case 0: return "Forever"
        case 365: return "1 year"
        default: return "\(days) days"
        }
    }
}

extension NidusModel {
    /// Sessions as Activity shows them, without excluded apps.
    var activitySessions: [SessionEntry] {
        let excluded = activityExcludedApps
        return (controller?.history.sessions ?? []).map { $0.hiding(excluded) }
    }

    /// Today for the popover: the day's record, today's sessions and the
    /// session running now. Reads what the recorder already holds.
    func todayOverview(now: Date = Date()) -> TodayOverview? {
        guard let controller else { return nil }
        let recorder = controller.activityRecorder
        var log = TodayOverview.todaysLog(recorder.today(), now: now)
        // The recorder is off in Demo mode, so show the day seeded on disk.
        if Demo.isActive, let seeded = recorder.store.load(day: ActivityDayLog.key(for: now, calendar: .current)) { log = seeded }
        var live: ActivityRibbon.Focus?
        var liveFocused: TimeInterval = 0
        if controller.engine.isRunning, let session = controller.engine.session, session.startedAt < now {
            live = ActivityRibbon.Focus(id: "live", sessionID: nil, start: session.startedAt, end: now,
                                        name: session.plan.goal.isEmpty ? "Focus" : session.plan.goal)
            // Pauses are already out of `elapsed`.
            liveFocused = controller.engine.elapsed ?? 0
        }
        guard let day = Calendar.current.dateInterval(of: .day, for: now) else { return nil }
        let excluded = activityExcludedApps
        let today = ActivityFocusDial.overlapping(controller.history.sessions, day: day).map { $0.hiding(excluded) }
        return TodayOverview(log: log.hiding(excluded), sessions: today, live: live, liveFocused: liveFocused,
                             tracking: tracksActivityAllDay, now: now,
                             categorizer: activityCategorizer)
    }

    /// Everything all-day tracking needs is on.
    var tracksActivityAllDay: Bool { recordsHistory && activityTrackingEnabled && activityAllDayEnabled }

    /// Something can count as Work: a listed app or website, or a "Count as".
    var workHasItems: Bool {
        let group = workGroup
        let overrides = activityOverrides
        return !group.apps.isEmpty || !group.websites.isEmpty
            || overrides.countsAnythingAsWork
    }

    var activityPrefersDial: Bool {
        get { preference(Key.activityPrefersDial, default: false) }
        set { setDisplayPreference(newValue, Key.activityPrefersDial) }
    }

    /// Whether the day's ribbon is colored by category rather than by app.
    var activityRibbonByCategory: Bool {
        get { preference(Key.activityRibbonCategory, default: false) }
        set { setDisplayPreference(newValue, Key.activityRibbonCategory) }
    }

    var activityTrackingEnabled: Bool {
        get { preference(Key.activityTracking, default: true) }
        set { setPreference(newValue, Key.activityTracking); applyActivitySettings() }
    }
    var activityExcludedApps: Set<String> {
        get { preference(Key.activityExcluded, default: Set<String>()) }
        set { setPreference(newValue, Key.activityExcluded); applyActivitySettings() }
    }
    /// Page, window and document names, and page addresses (without query
    /// or fragment). Off: websites are kept as domains only.
    var activityNamesEnabled: Bool {
        get { preference(Key.activityTitles, default: true) }
        set { setPreference(newValue, Key.activityTitles); applyActivitySettings() }
    }
    /// Only meaningful with Activity and history on.
    var activityAllDayEnabled: Bool {
        get { preference(Key.activityAllDay, default: true) }
        set { setPreference(newValue, Key.activityAllDay); applyActivitySettings() }
    }
    var activityIdleMinutes: Int {
        get { preference(Key.activityIdleMinutes, default: Int(ActivityRecorder.defaultIdleCutoff / 60)) }
        set { setPreference(newValue, Key.activityIdleMinutes); applyActivitySettings() }
    }
    var activityRetentionDays: Int {
        get { preference(Key.activityRetentionDays, default: ActivityRecorder.defaultRetentionDays) }
        set { setPreference(newValue, Key.activityRetentionDays); applyActivitySettings() }
    }
    var activityPausedUntil: Date? {
        get {
            let seconds = preference(Key.activityPausedUntil, default: 0.0)
            return seconds > 0 ? Date(timeIntervalSince1970: seconds) : nil
        }
        set {
            setPreference(newValue?.timeIntervalSince1970 ?? 0, Key.activityPausedUntil)
            applyActivitySettings()
        }
    }
    func applyActivitySettings() {
        controller?.activityTrackingEnabled = recordsHistory && activityTrackingEnabled
        controller?.activityDocumentTitlesEnabled = activityNamesEnabled
        controller?.activityExcludedApps = activityExcludedApps
        controller?.activityAllDayEnabled = activityAllDayEnabled
        controller?.activityIdleCutoff = TimeInterval(max(1, activityIdleMinutes) * 60)
        controller?.activityRetentionDays = max(0, activityRetentionDays)
        controller?.activityPausedUntil = activityPausedUntil
    }

    /// There is something to pause: Activity is collecting, now or at the
    /// next session.
    var canPauseActivity: Bool { recordsHistory && activityTrackingEnabled }
    /// When a pause still in force ends.
    var activityPauseEnd: Date? { activityPausedUntil.flatMap { $0 > Date() ? $0 : nil } }
    func pauseActivityForAnHour() { activityPausedUntil = Date().addingTimeInterval(3600) }
    func resumeActivity() { activityPausedUntil = nil }
    func openActivity(sessionID: UUID? = nil) {
        if let sessionID {
            host?.workspace.openSettingsPage("activity:" + sessionID.uuidString, title: "Session activity")
        } else {
            host?.workspace.openSettingsPage(ActivityDestination.overviewID, title: "Activity")
        }
    }
    func exportActivity() {
        let sessions = activitySessions
        let excluded = activityExcludedApps
        let recorder = controller?.activityRecorder
        let categorizer = activityCategorizer
        Task { @MainActor in
            var logs = await recorder?.store.loadAll() ?? []
            if let recorder, recorder.isRecording {
                let today = recorder.today()
                logs.removeAll { $0.day == today.day }
                logs.append(today)
            }
            guard !sessions.isEmpty || !logs.isEmpty else { return }
            // Building a year of rows takes a moment; the main actor keeps drawing meanwhile.
            let data = await Task.detached(priority: .userInitiated) {
                Data(ActivityExport.csv(logs: logs.map { $0.hiding(excluded) }, sessions: sessions, categorizer: categorizer).utf8)
            }.value
            saveExport(data)
        }
    }

    private func saveExport(_ data: Data) {
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.commaSeparatedText]
        panel.nameFieldStringValue = "Nidus activity \(Date().formatted(.iso8601.year().month().day())).csv"
        panel.message = "App, website and document durations."
        let write: @MainActor (NSApplication.ModalResponse) -> Void = { response in
            guard response == .OK, let url = panel.url else { return }
            Task { @MainActor in
                let failure = await Task.detached(priority: .userInitiated) { () -> Error? in
                    do { try data.write(to: url, options: .atomic); return nil } catch { return error }
                }.value
                if let failure { NSAlert(error: failure).runModal() }
            }
        }
        if let window = host?.workspace.settings.window, window.isVisible {
            panel.beginSheetModal(for: window, completionHandler: write)
        } else { write(panel.runModal()) }
    }
}

/// Recording, privacy, and reminders stay in Settings, with their existing Jump targets.
struct ActivityPreferencesPage: View {
    @ObservedObject var model: NidusModel
    @Environment(SettingsJump.self) private var settingsJump: SettingsJump?

    private func jumpRequest(_ anchor: String) -> UUID? {
        guard let destination = settingsJump?.destination, destination.page == SettingsTab.activity.pageID,
              destination.anchor == anchor else { return nil }
        return destination.request
    }

    var body: some View {
        NidusSettingsPage(jumpPage: SettingsTab.activity.pageID) {
            NidusSettingsCard {
                NidusControlRow(title: "Activity window", infoTip: "Explore your timeline, search past days and review what counted as work.") {
                    Button("Open Activity") { model.openActivity() }
                }
            }
            NidusSettingsCard { ActivityTrackingControls(model: model, openRequest: jumpRequest(ActivitySettingsAnchor.tracking)) }
                .id(ActivitySettingsAnchor.tracking)
            NidusSettingsCard { AwaySettingsSection(model: model, openRequest: jumpRequest(ActivitySettingsAnchor.timeAway)) }
                .id(ActivitySettingsAnchor.timeAway)
            EndOfDaySettingsSection(model: model)
                .id(ActivitySettingsAnchor.endOfDay)
        }
    }
}

/// Permission prompts happen only from a button.
struct ActivityTrackingControls: View {
    @ObservedObject var model: NidusModel
    /// A jump to this block: each new one opens it.
    var openRequest: UUID? = nil
    @State private var expanded = false
    @State private var accessibilityGranted = AXIsProcessTrusted()
    @State private var permissionNotice = ""
    @State private var confirmingClear = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if model.controller?.changesNotSaved == true {
                Label("Changes aren't saved. Nidus will keep trying.", systemImage: "exclamationmark.triangle")
                    .font(.callout).foregroundStyle(.secondary)
            }
            disclosure
        }
        .onChange(of: openRequest, initial: true) { _, request in if request != nil { expanded = true } }
    }

    private var disclosure: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 14) {
                Toggle("Track activity", isOn: model.binding(\.activityTrackingEnabled))
                if !model.recordsHistory {
                    Label("Session history is off, so nothing is being recorded.", systemImage: "pause.circle")
                        .font(.callout).foregroundStyle(.secondary)
                    Button("Open history settings") { model.openStats() }
                }
                if model.activityTrackingEnabled {
                    Toggle("Track all day", isOn: model.binding(\.activityAllDayEnabled))
                    if model.activityAllDayEnabled {
                        Picker("Stop counting after", selection: model.binding(\.activityIdleMinutes)) {
                            ForEach(ActivityChoices.idleMinutes, id: \.self) { minutes in
                                Text("\(minutes) minutes without input").tag(minutes)
                            }
                        }
                        Picker("Keep daily records for", selection: model.binding(\.activityRetentionDays)) {
                            ForEach(ActivityChoices.retentionDays, id: \.self) { days in
                                Text(ActivityChoices.retentionName(days)).tag(days)
                            }
                        }
                    }
                    Toggle("Keep page and window names", isOn: model.binding(\.activityNamesEnabled))
                    Text("Page, window and document names are kept, with page addresses for reopening (never their query or fragment). Off: websites are kept as domains only. Everything stays on this Mac.")
                        .font(.caption).foregroundStyle(.secondary)
                    CalendarActivitySettingsSection(model: model)
                    Divider()
                    HStack {
                        Label(accessibilityGranted ? "Window access is on" : "Window names need access",
                              systemImage: accessibilityGranted ? "checkmark.circle" : "lock")
                            .font(.callout)
                        Spacer()
                        Button(accessibilityGranted ? "Review access" : "Allow access") {
                            if !accessibilityGranted {
                                _ = model.controller?.requestActivityAccessibilityAccess()
                            }
                            if let url = URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility") {
                                NSWorkspace.shared.open(url)
                            }
                        }
                    }
                    ForEach(BrowserProfile.known.filter(\.isInstalled), id: \.bundleID) { browser in
                        HStack {
                            Text(browser.name).font(.callout)
                            Spacer()
                            Button("Allow website access") { request(browser) }
                        }
                    }
                    if !permissionNotice.isEmpty {
                        Text(permissionNotice).font(.caption).foregroundStyle(.secondary)
                    }
                    Divider()
                    HStack {
                        Text("Excluded apps").font(.callout.weight(.medium))
                        Spacer()
                        Button("Add app…", action: chooseExcludedApp)
                    }
                    ForEach(model.activityExcludedApps.sorted(), id: \.self) { bundleID in
                        HStack {
                            VStack(alignment: .leading, spacing: 1) {
                                Text(ActivityExclusion.listName(for: bundleID) { appName($0) }).font(.callout)
                                if let caption = ActivityExclusion.caption(for: bundleID) {
                                    Text(caption).font(.caption).foregroundStyle(.secondary)
                                }
                            }
                            Spacer()
                            Button("Remove") { model.activityExcludedApps.remove(bundleID) }
                        }
                    }
                    Text("An app with no bundle identifier can be excluded from its row in Activity \u{2192} Apps.")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Divider()
                HStack {
                    Button("Export activity…", action: model.exportActivity)
                    Button("Export lab log…") { model.exportLabLog() }
                        .help("Today as a Markdown lab log: sessions, categories, documents and time away.")
                    Spacer()
                    Button("Clear history…", role: .destructive) { confirmingClear = true }
                }
                .confirmationDialog("Clear your focus history?", isPresented: $confirmingClear) {
                    Button("Clear history", role: .destructive, action: model.clearHistory)
                } message: {
                    Text(FocusStatsPage.clearHistoryMessage)
                }
            }
            .padding(.top, 14)
        } label: {
            Label("Tracking", systemImage: "slider.horizontal.3")
                .font(.solanum(.title, weight: .medium))
        }
        .tint(FocusPalette.clay)
        .onReceive(NotificationCenter.default.publisher(for: NSApplication.didBecomeActiveNotification)) { _ in
            accessibilityGranted = AXIsProcessTrusted()
        }
    }

    private func request(_ browser: BrowserProfile) {
        guard AppleEventTarget(runningBundleID: browser.bundleID) != nil else {
            permissionNotice = "Open \(browser.name), then allow website access here."
            return
        }
        model.askBrowserAccess(browser) {
            let error = AppleEventTarget(runningBundleID: browser.bundleID)?.automationPermission(ask: false)
            permissionNotice = error == nil
                ? "\(browser.name) is ready for website recognition."
                : "Access is not available yet. Review Nidus under Privacy & Security → Automation."
        }
    }

    private func chooseExcludedApp() {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [.applicationBundle]
        panel.allowsMultipleSelection = true
        panel.canChooseDirectories = false
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        panel.message = "Choose apps to exclude from future activity tracking."
        guard panel.runModal() == .OK else { return }
        for url in panel.urls {
            if let id = Bundle(url: url)?.bundleIdentifier { model.activityExcludedApps.insert(id) }
        }
    }
    private func appName(_ id: String) -> String {
        guard let url = NSWorkspace.shared.urlForApplication(withBundleIdentifier: id) else { return id }
        return FileManager.default.displayName(atPath: url.path)
    }
}
