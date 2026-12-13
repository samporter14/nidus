//
//  FocusSettings.swift
//  Nidus
//
//  Settings: the General and Blocking tabs, and the pages pushed inside them,
//  one per category and Apps to open. The other tabs (Setups, Schedules,
//  Stats, About) have files of their own; SettingsTabs.swift says which page
//  is in which tab. Built from the rows in Kit.swift: a grouped form, as
//  System Settings.
//

import AppKit
import Combine
import SwiftUI
import UniformTypeIdentifiers

extension NidusModel {
    /// What a tab shows before anything is pushed on it: its own page. The
    /// tabs that have one page id (Setups, Schedules, Stats) are served by
    /// `makeSettingsPage`; a tab whose page is nil is left out of the window.
    func settingsRoot(for tab: SettingsTab) -> AnyView? {
        switch tab {
        case .general: return AnyView(FocusGeneralPage(model: self))
        case .blocking: return AnyView(FocusBlockingPage(model: self))
        case .about: return AnyView(FocusAboutPage(model: self))
        case .setups, .schedules, .activity, .stats: return makeSettingsPage(id: tab.pageID)
        }
    }

    /// A page by id: the three tabs that are one page each, and the pages
    /// pushed inside the others. nil for a page that is gone.
    func makeSettingsPage(id: String) -> AnyView? {
        if let page = makeSchedulesPage(id: id) { return page }
        if let page = makeProjectsPage(id: id) { return page }
        if id == Self.activitySearchPageID { return AnyView(ActivitySearchPage(model: self)) }
        if id == Self.workReviewPageID { return AnyView(ActivityWorkReviewPage(model: self)) }
        if let key = Self.activityDay(fromPageID: id), let day = ActivitySearch.date(ofDay: key, calendar: .current) {
            return AnyView(FocusActivityPage(model: self, initialDay: day))
        }
        if id.hasPrefix("activity:"), let sessionID = UUID(uuidString: String(id.dropFirst("activity:".count))) {
            return AnyView(FocusActivityPage(model: self, initialSessionID: sessionID))
        }
        switch id {
        case SettingsTab.activity.pageID: return AnyView(FocusActivityPage(model: self))
        case SettingsTab.stats.pageID: return AnyView(FocusStatsPage(model: self))
        case Self.launchAppsPageID: return AnyView(FocusLaunchAppsPage(model: self))
        case Self.inboxPageID: return AnyView(FocusInboxPage(model: self))
        case _ where id.hasPrefix("setup"): return makeSetupsPage(id: id)
        case _ where id.hasPrefix(Self.sequencePagePrefix): return makeSequencePage(id: id)
        default: break
        }
        if id == Self.activityOverridesPageID { return AnyView(ActivityOverridesPage(model: self)) }
        if id == Self.workPageID { return AnyView(FocusCategoryPage(model: self, categoryID: ActivityCategorizer.workID, isWork: true)) }
        guard id.hasPrefix(Self.categoryPagePrefix) else { return nil }
        let categoryID = String(id.dropFirst(Self.categoryPagePrefix.count))
        guard categories.contains(where: { $0.id == categoryID }) else { return nil }
        return AnyView(FocusCategoryPage(model: self, categoryID: categoryID))
    }

    nonisolated static let categoryPagePrefix = "category:"
    nonisolated static let launchAppsPageID = "launch-apps"
    /// Inside the category pages' prefix, so it opens in the Blocking tab.
    nonisolated static let workPageID = categoryPagePrefix + ActivityCategorizer.workID
    /// Also inside the prefix. No category id is this (they are UUIDs or the
    /// preset words).
    nonisolated static let activityOverridesPageID = categoryPagePrefix + "activity-categories"

    /// Work's page or a category's, by its Activity group id.
    func openActivityGroupPage(_ id: String) {
        if id == ActivityCategorizer.workID {
            host?.workspace.openSettingsPage(Self.workPageID, title: workGroup.name)
        } else if let category = categories.first(where: { $0.id == id }) {
            openCategoryPage(category)
        }
    }

    func openCategoryPage(_ category: FocusCategory) {
        host?.workspace.openSettingsPage(Self.categoryPagePrefix + category.id, title: category.name)
    }

    func addCategory() {
        let category = FocusCategory(id: UUID().uuidString, name: "New category", symbol: "square.grid.2x2",
                                     apps: [], websites: [])
        categories.append(category)
        openCategoryPage(category)
    }

    func updateCategory(_ id: String, _ change: (inout FocusCategory) -> Void) {
        var all = categories
        guard let index = all.firstIndex(where: { $0.id == id }) else { return }
        change(&all[index])
        categories = all
    }

    func deleteCategory(_ id: String) {
        categories.removeAll { $0.id == id }
        selectedCategoryIDs.removeAll { $0 == id }
        pruneActivityOverrides(of: id)
        recountAwayLabels(from: id, to: nil)
        host?.workspace.goBackInSettings()
    }

    func addPresetCategory(_ id: String) {
        guard let preset = FocusCategory.suggested(in: categories).first(where: { $0.id == id }) else { return }
        categories.append(preset)
    }

    /// The confirmation names the full built-in list. Saved choices follow
    /// the merged category; the running session keeps its frozen plan.
    func mergeCategory(_ id: String) {
        guard let category = categories.first(where: { $0.id == id }),
              let target = category.mergeTarget(in: categories) else { return }
        func remap(_ ids: [String]) -> [String] {
            var seen = Set<String>()
            return ids.map { $0 == id ? target.id : $0 }.filter { seen.insert($0).inserted }
        }
        selectedCategoryIDs = remap(selectedCategoryIDs)
        setups = setups.map { setup in
            var updated = setup
            updated.categoryIDs = remap(setup.categoryIDs)
            return updated
        }
        schedules = schedules.map { schedule in
            var updated = schedule
            updated.categoryIDs = remap(schedule.categoryIDs)
            return updated
        }
        var overrides = activityOverrides
        overrides.moveCategory(id, to: target.id)
        if overrides != activityOverrides { activityOverrides = overrides }
        recountAwayLabels(from: id, to: target.id)
        categories.removeAll { $0.id == id }
        host?.workspace.goBackInSettings()
    }

    /// A deleted category's "Count as" choices go with it.
    private func pruneActivityOverrides(of id: String) {
        var overrides = activityOverrides
        overrides.removeCategory(id)
        if overrides != activityOverrides { activityOverrides = overrides }
    }

    /// Time away labelled into a category that is gone follows it.
    private func recountAwayLabels(from id: String, to target: String?) {
        let labels = AwayLabel.recounting(awayLabels, from: id, to: target)
        if labels != awayLabels { awayLabels = labels }
    }
}

// MARK: - General

/// The Get started guide (until the first session), then what is set once and
/// left: sessions, the menu bar and login, and what happens when a session
/// starts. What is blocked is the Blocking tab's.
struct FocusGeneralPage: View {
    @ObservedObject var model: NidusModel

    @State private var opensAtLogin = LoginItem.isOn

    var body: some View {
        NidusSettingsPane(jumpPage: SettingsTab.general.pageID) {
            if model.showsGettingStarted { gettingStarted }
            sessions
            // Only once breaks are on: with none there is nothing to set.
            if model.breakMinutes > 0 { breakRules }
            menuBarAndLogin
            whenASessionStarts.id("focus-shortcuts")
            inboxSection
            BrickSettingsSection(model: model).id("brick")
        }
    }

    private var gettingStarted: some View {
        NidusSettingsSection {
            settingsSectionHeader("Get started", detail: "Where Nidus lives, and how to begin.")
        } content: {
            NidusSettingsCard {
                FocusStepRow(
                    title: "Start from the menu bar",
                    detail: Text("Click \(FocusWelcomeCard.inlineGlyph) in the menu bar, type what you're working on, then press Start. Right-click it for a quick menu. If you use a menu bar manager, check it isn't hiding the icon.")
                ) {
                    CategoryTile(image: FocusWelcomeCard.glyph)
                }
                FocusStepRow(
                    title: "Choose what to block",
                    detail: Text("Pick categories in Blocking, or make your own. The first time Nidus reaches a browser, macOS asks whether Nidus may control it.")
                ) {
                    CategoryTile(symbol: "nosign")
                }
                NidusControlRow(title: "This guide goes after your first session") {
                    Button("Hide now", action: model.hideGettingStarted)
                        .buttonStyle(.bordered)
                }
            }
        }
    }

    private var sessions: some View {
        NidusSettingsSection {
            settingsSectionHeader("Sessions")
        } content: {
            NidusSettingsCard {
                NidusGroupedPickerRow(title: "Session length",
                                        subtitle: "What a new session starts with. You can add time while it runs.") {
                    Picker("Session length", selection: model.binding(\.durationMinutes)) {
                        // A length typed into the popover's "Custom…" is
                        // listed too, so the picker never shows a blank.
                        ForEach(model.durationChoicesIncludingCurrent, id: \.self) { minutes in
                            Text(FocusFormat.duration(minutes: minutes)).tag(minutes)
                        }
                    }
                }
                .id("session-length")
                NidusGroupedPickerRow(title: "Break after a session",
                                        subtitle: "When a session runs its full length, a break starts. When the break ends, the next session starts with the same goal.") {
                    Picker("Break after a session", selection: model.binding(\.breakMinutes)) {
                        ForEach(NidusModel.breakChoices, id: \.self) { minutes in
                            Text(minutes == 0 ? "No break" : FocusFormat.duration(minutes: minutes)).tag(minutes)
                        }
                    }
                }
                .id("break")
                NidusToggleRow(title: "Strict mode",
                                 subtitle: "No snooze or pause during a session, and ending one early means typing \u{201C}stop early\u{201D} in the popover. Applies to sessions you start from now on.",
                                 isOn: model.binding(\.strictMode))
                    .id("strict")
            }
        }
    }

    /// What stays blocked while a break runs, and a note to self. Nothing by
    /// default: a break blocks nothing unless chosen here.
    private var breakRules: some View {
        NidusSettingsSection {
            settingsSectionHeader("During a break",
                                  detail: "What stays blocked while a break runs, and a note to yourself. Nothing is blocked unless you choose it.")
        } content: {
            NidusSettingsCard {
                BreakRulesEditor(rules: model.defaultBreakRulesBinding, categories: model.categories)
            }
        }
    }

    private var menuBarAndLogin: some View {
        NidusSettingsSection {
            settingsSectionHeader("Menu bar and login")
        } content: {
            NidusSettingsCard {
                NidusGroupedPickerRow(title: "Menu bar during a session",
                                        subtitle: model.menuBarStyle.subtitle) {
                    Picker("Menu bar during a session", selection: model.binding(\.menuBarStyle)) {
                        ForEach(MenuBarStyle.allCases) { style in
                            Text(style.label).tag(style)
                        }
                    }
                }
                .id("menu-bar-time")
                NidusToggleRow(title: "Botanical stamps beside Today",
                                 subtitle: "A small leaf or flower for each of the past seven days with a recorded session. Hidden when session history is off.",
                                 isOn: model.binding(\.showsBotanicalStamps))
                    .id("botanical-stamps")
                NidusToggleRow(title: "Open at login",
                                 subtitle: "A session left running carries on after a restart.",
                                 isOn: Binding(get: { opensAtLogin },
                                               set: { LoginItem.set($0); opensAtLogin = LoginItem.isOn }))
                    .id("login")
                OpenNidusShortcutRows(model: model).id("open-shortcut")
            }
        }
    }

    private var whenASessionStarts: some View {
        NidusSettingsSection {
            settingsSectionHeader("When a session starts",
                                  detail: "Open what you work in, and quiet the rest of your Mac.")
        } content: {
            NidusSettingsCard {
                NidusSettingsPageLink("Apps to open", subtitle: launchSummary, page: NidusModel.launchAppsPageID) {
                    CategoryTile(symbol: "macwindow.on.rectangle")
                }
            }
            if FocusShortcuts.isAvailable {
                NidusSettingsCard {
                    FocusShortcutRows(model: model)
                }
            }
        }
    }

    var launchSummary: String {
        let names = model.launchApps.map(\.name)
        switch names.count {
        case 0: return "None"
        case 1, 2: return names.joined(separator: ", ")
        default: return "\(names[0]), \(names[1]) and \(names.count - 2) more"
        }
    }
}

// MARK: - Blocking

/// How blocking behaves, then the categories it draws on and the browsers it
/// reaches. The first group has no heading: the tab already says what it is.
struct FocusBlockingPage: View {
    @ObservedObject var model: NidusModel
    @State private var showsSuggested = false

    init(model: NidusModel, showsSuggested: Bool = false) {
        self.model = model
        _showsSuggested = State(initialValue: showsSuggested)
    }

    var body: some View {
        NidusSettingsPane(jumpPage: SettingsTab.blocking.pageID) {
            behaviour
            categories.id("categories")
            browsers.id("browsers")
        }
    }

    private var behaviour: some View {
        NidusSettingsCard {
            NidusGroupedPickerRow(title: "What to block",
                                    subtitle: "Block the categories you pick, or block everything except them.") {
                Picker("What to block", selection: model.binding(\.mode)) {
                    Text("Block list").tag(SessionPlan.Mode.block)
                    Text("Allow list").tag(SessionPlan.Mode.allow)
                }
                .pickerStyle(.segmented)
            }
            .id("block-mode")
            NidusGroupedPickerRow(title: "When a blocked app opens",
                                    subtitle: "Quitting asks the app to close normally, so it can save your work.") {
                Picker("When a blocked app opens", selection: model.binding(\.hidesInsteadOfQuitting)) {
                    Text("Quit it").tag(false)
                    Text("Hide it").tag(true)
                }
                .pickerStyle(.segmented)
            }
            .id("blocked-app")
            NidusGroupedPickerRow(title: "Snooze length",
                                    subtitle: "How long Snooze lets one app or website through.") {
                Picker("Snooze length", selection: model.binding(\.snoozeMinutes)) {
                    ForEach(NidusModel.snoozeChoices, id: \.self) { minutes in
                        Text(FocusFormat.duration(minutes: minutes)).tag(minutes)
                    }
                }
            }
            .disabled(model.strictMode)
            .id("snooze")
            NidusGroupedPickerRow(title: "Before a snooze",
                                    subtitle: "A short wait gets you past the impulse.") {
                Picker("Before a snooze", selection: model.binding(\.snoozeWaitSeconds)) {
                    ForEach(SnoozeWait.choices, id: \.self) { seconds in
                        Text(SnoozeWait.choiceLabel(seconds)).tag(seconds)
                    }
                }
            }
            .disabled(model.strictMode)
            NidusToggleRow(title: "Reopen quit apps",
                             subtitle: "When a session ends, opens the apps it quit, in the background.",
                             isOn: model.binding(\.reopensQuitApps))
                .id("reopen")
        }
    }

    private var categories: some View {
        NidusSettingsSection {
            settingsSectionHeader("Categories", detail: "Pick one or more when you start a session.")
        } content: {
            NidusSettingsCard {
                ForEach(model.categories) { category in
                    NidusSettingsPageLink(
                        category.name,
                        subtitle: category.coverageSummary,
                        page: NidusModel.categoryPagePrefix + category.id
                    ) {
                        CategoryTile(symbol: category.symbol)
                    }
                }
                NidusControlRow(title: "New category") {
                    Button("Add", action: model.addCategory)
                        .buttonStyle(.bordered)
                }
            }
            NidusSettingsCard {
                NidusSettingsPageLink(
                    model.workGroup.name,
                    subtitle: "For counting time in Activity. Never blocked. " + model.workGroup.coverageSummary,
                    page: NidusModel.workPageID
                ) {
                    CategoryTile(symbol: model.workGroup.symbol)
                }
                NidusSettingsPageLink(
                    "Activity categories",
                    subtitle: model.activityOverrides.isEmpty
                        ? "Count an app or website differently in Activity."
                        : "\(model.activityOverrides.items.count) counted differently. Never changes what is blocked.",
                    page: NidusModel.activityOverridesPageID
                ) {
                    CategoryTile(symbol: "arrow.triangle.branch")
                }
            }
            if !FocusCategory.suggested(in: model.categories).isEmpty {
                DisclosureGroup("Suggested categories", isExpanded: $showsSuggested) {
                    if showsSuggested {
                        ForEach(FocusCategory.suggested(in: model.categories)) { category in
                            HStack(spacing: 10) {
                                CategoryTile(symbol: category.symbol)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(category.name)
                                    Text(category.coverageSummary)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                                Spacer(minLength: 8)
                                Button("Add") { model.addPresetCategory(category.id) }
                                    .buttonStyle(.bordered)
                                    .help("Add \(category.name). It stays unselected until you choose it for a session.")
                                    .accessibilityLabel("Add \(category.name) category")
                            }
                        }
                        Text("Added categories stay unselected. AI chat and work reference sites are never selected for you.")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
        }
    }

    private var browsers: some View {
        NidusSettingsSection {
            settingsSectionHeader("Browsers",
                                  detail: "Blocked websites are redirected in these browsers. Nidus needs permission to control each one.")
        } content: {
            NidusSettingsCard {
                ForEach(BrowserProfile.known.filter(\.isInstalled), id: \.bundleID) { browser in
                    BrowserAccessRow(model: model, browser: browser)
                }
            }
        }
    }
}

/// A category's tile: its symbol in ink on clay. One colour for every
/// category keeps the list calm.
struct CategoryTile: View {
    let image: Image

    init(symbol: String) { image = Image(systemName: symbol) }
    init(image: Image) { self.image = image }

    var body: some View {
        SettingsTile(image: image, size: NidusSettingsPageLink<EmptyView>.tileSize)
    }
}

/// One step of the Get started guide, laid out like a page link without the
/// chevron: a tile, a title, and a line under it.
struct FocusStepRow<Tile: View>: View {
    let title: String
    let detail: Text
    @ViewBuilder let tile: () -> Tile

    var body: some View {
        HStack(alignment: .center, spacing: NidusSpacing.md) {
            tile()
                .frame(width: NidusSettingsPageLink<EmptyView>.tileSize,
                       height: NidusSettingsPageLink<EmptyView>.tileSize)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Text(verbatim: title)
                detail
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .layoutPriority(1)
            Spacer(minLength: 0)
        }
        .accessibilityElement(children: .combine)
    }
}

// MARK: - Browser access

extension BrowserProfile {
    var isInstalled: Bool {
        NSWorkspace.shared.urlForApplication(withBundleIdentifier: bundleID) != nil
    }

    /// "Chrome" rather than "Google Chrome", where space is short.
    var shortName: String { name.replacingOccurrences(of: "Google ", with: "") }
}

/// One browser's Automation permission, and the one action that fixes it.
struct BrowserAccessRow: View {
    @ObservedObject var model: NidusModel
    let browser: BrowserProfile
    @State private var status: Status = .unknown
    @State private var isAsking = false

    enum Status: Equatable {
        case unknown, notRunning, allowed, notAsked, denied
    }

    var body: some View {
        NidusControlRow(title: browser.name) {
            HStack(spacing: NidusSpacing.sm) {
                Text(label)
                    .foregroundStyle(.secondary)
                switch status {
                case .notAsked:
                    Button("Allow…", action: ask)
                        .buttonStyle(.bordered)
                        .disabled(isAsking)
                case .denied:
                    Button("Open System Settings…", action: openAutomationSettings)
                        .buttonStyle(.bordered)
                default:
                    EmptyView()
                }
            }
        }
        .onAppear(perform: refresh)
        .onReceive(model.controller?.$browserAccess.eraseToAnyPublisher() ?? Empty().eraseToAnyPublisher()) { _ in
            refresh()
        }
    }

    private var label: String {
        switch status {
        case .unknown: return ""
        case .notRunning: return "Open it to check"
        case .allowed: return "Allowed"
        case .notAsked: return "Not allowed yet"
        case .denied: return "Not allowed"
        }
    }

    /// Asks macOS off the main thread: even without a prompt the answer can
    /// wait on a busy browser, and Settings (or a render) must not freeze for it.
    private func refresh() {
        guard let target = AppleEventTarget(runningBundleID: browser.bundleID) else {
            status = .notRunning
            return
        }
        Task.detached(priority: .utility) {
            let answer = target.automationPermission(ask: false)
            await MainActor.run { status = Self.status(for: answer) }
        }
    }

    nonisolated static func status(for answer: AppleEventError?) -> Status {
        switch answer {
        case nil: return .allowed
        case .needsConsent: return .notAsked
        case .notPermitted: return .denied
        case .notRunning: return .notRunning
        default: return .unknown
        }
    }

    private func ask() {
        isAsking = true
        model.askBrowserAccess(browser) {
            isAsking = false
            refresh()
        }
    }

    private func openAutomationSettings() { model.openAutomationSettings() }
}

// MARK: - A category's page

struct FocusCategoryPage: View {
    @ObservedObject var model: NidusModel
    let categoryID: String
    /// Work counts time in Activity and is never blocked, so the controls
    /// that only matter for blocking are left out.
    var isWork = false
    @State private var newWebsite = ""
    @State private var confirmsMerge = false

    private var category: FocusCategory? {
        isWork ? model.workGroup : model.categories.first { $0.id == categoryID }
    }

    private func update(_ change: (inout FocusCategory) -> Void) {
        if isWork { model.updateWorkGroup(change) } else { model.updateCategory(categoryID, change) }
    }

    var body: some View {
        NidusSettingsPage {
            if let category {
                if isWork {
                    Text("Work is for counting time. It is never blocked and never offered when you start a session.")
                        .font(.solanum(.label, weight: .regular))
                        .foregroundStyle(Solanum.inkMuted)
                }
                NidusSettingsCard {
                    NidusControlRow(title: "Name") {
                        TextField("Name", text: nameBinding)
                            .textFieldStyle(.roundedBorder)
                            .frame(width: 200)
                            .labelsHidden()
                    }
                    NidusControlRow(title: "Symbol") {
                        NidusSymbolPicker(selection: symbolBinding)
                    }
                    if !isWork {
                        // Work is always drawn in work's own colour.
                        NidusControlRow(title: "Colour", infoTip: CategoryColourPicker.hint) {
                            CategoryColourPicker(selection: colourBinding)
                        }
                        NidusControlRow(title: "Counts as",
                                        infoTip: "How Activity reads time here. Work counts as work, Neutral is never drift, Distracting is what drift and the hour grid flag. It doesn't change what a session blocks.") {
                            Picker("Counts as", selection: roleBinding) {
                                ForEach(FocusCategory.Role.allCases, id: \.self) { Text($0.title).tag($0) }
                            }
                            .labelsHidden()
                            .frame(width: 140)
                        }
                    }
                    NidusControlRow(title: "Daily target",
                                    infoTip: "How long a day in this category is aimed for. Activity and Today show your progress. It doesn't change what a session blocks.") {
                        Picker("Daily target", selection: targetBinding) {
                            Text("Off").tag(TimeInterval?.none)
                            Divider()
                            ForEach(CategoryTarget.choices(including: category.dailyTarget), id: \.self) { seconds in
                                Text(FocusFormat.duration(minutes: max(1, Int(seconds / 60)))).tag(TimeInterval?.some(seconds))
                            }
                        }
                        .labelsHidden()
                        .frame(width: 140)
                    }
                    // Work is time you want more of: a cap there reads as a
                    // limit on working. Kept visible only if one was set.
                    if !isWork || category.dailyAllowance != nil {
                        NidusControlRow(title: "Daily allowance",
                                        infoTip: "The most time a day you want here, like 30 minutes of news. When today reaches it, Nidus shows one gentle card. It doesn't block anything.") {
                            Picker("Daily allowance", selection: allowanceBinding) {
                                Text("Off").tag(TimeInterval?.none)
                                Divider()
                                ForEach(CategoryTarget.choices(including: category.dailyAllowance), id: \.self) { seconds in
                                    Text(FocusFormat.duration(minutes: max(1, Int(seconds / 60)))).tag(TimeInterval?.some(seconds))
                                }
                            }
                            .labelsHidden()
                            .frame(width: 140)
                        }
                    }
                }

                if !isWork, let target = category.mergeTarget(in: model.categories) {
                    NidusSettingsCard {
                        NidusControlRow(title: "Already covered by \(target.name)",
                                        infoTip: "Every app, website and exception here is in the built-in category.") {
                            Button("Merge…") { confirmsMerge = true }
                                .buttonStyle(.bordered)
                        }
                    }
                    .alert("Merge into \(target.name)?", isPresented: $confirmsMerge) {
                        Button("Merge") { model.mergeCategory(categoryID) }
                        Button("Cancel", role: .cancel) {}
                    } message: {
                        Text("Removes this duplicate. Your category choices, setups and schedules will use the full built-in \(target.name) list: \(target.summary). A running session keeps its current rules.")
                    }
                }

                NidusSettingsSection {
                    settingsSectionHeader("Apps")
                } content: {
                    NidusSettingsCard {
                        ForEach(category.apps) { app in
                            NidusControlRow(title: app.name) {
                                removeButton("Remove \(app.name)") {
                                    update { $0.apps.removeAll { $0.bundleID == app.bundleID } }
                                }
                            }
                        }
                        NidusControlRow(title: category.apps.isEmpty ? "No apps yet" : "Add more") {
                            Button("Choose apps…", action: chooseApps)
                                .buttonStyle(.bordered)
                        }
                    }
                }

                NidusSettingsSection {
                    VStack(alignment: .leading, spacing: 2) {
                        settingsSectionHeader("Websites")
                        Text(isWork
                             ? "Each one also covers its subdomains, so github.com includes gist.github.com. Add a path, like github.com/my-lab, to count only that part of it."
                             : "Each one also covers its subdomains, so youtube.com includes m.youtube.com. Add a path, like youtube.com/shorts, to block only that part of it.")
                            .font(.solanum(.label, weight: .regular))
                            .foregroundStyle(.secondary)
                    }
                } content: {
                    NidusSettingsCard {
                        ForEach(category.websites, id: \.self) { site in
                            NidusControlRow(title: site) {
                                removeButton("Remove \(site)") {
                                    update { $0.websites.removeAll { $0 == site } }
                                }
                            }
                        }
                        NidusControlRow(title: "Add a website") {
                            HStack(spacing: NidusSpacing.sm) {
                                TextField("example.com", text: $newWebsite)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 180)
                                    .labelsHidden()
                                    .onSubmit(addWebsite)
                                Button("Add", action: addWebsite)
                                    .buttonStyle(.bordered)
                                    .disabled(FocusCategory.domain(from: newWebsite) == nil)
                            }
                        }
                    }
                }

                // Only a category with websites has anything to make an exception to.
                if !category.websites.isEmpty {
                    WebsiteExceptionsEditor(exceptions: exceptionsBinding, websites: category.websites,
                                            sessionIsRunning: !isWork && model.isActive,
                                            blurb: isWork ? "Pages that do not count as Work although a website above covers them."
                                                          : WebsiteExceptionsEditor.defaultBlurb)
                }

                if !isWork {
                    NidusSettingsCard {
                        NidusControlRow(title: "Delete this category") {
                            Button("Delete", role: .destructive) { model.deleteCategory(categoryID) }
                                .buttonStyle(.bordered)
                        }
                    }
                }
            }
        }
    }

    private var nameBinding: Binding<String> {
        Binding(
            get: { category?.name ?? "" },
            set: { name in update { $0.name = name } }
        )
    }

    private var targetBinding: Binding<TimeInterval?> {
        Binding(get: { CategoryTarget.valid(category?.dailyTarget) },
                set: { seconds in update { $0.dailyTarget = CategoryTarget.valid(seconds) } })
    }

    private var allowanceBinding: Binding<TimeInterval?> {
        Binding(get: { CategoryTarget.valid(category?.dailyAllowance) },
                set: { seconds in update { $0.dailyAllowance = CategoryTarget.valid(seconds) } })
    }

    private var roleBinding: Binding<FocusCategory.Role> {
        Binding(get: { category?.role ?? .distracting },
                set: { role in update { $0.role = role } })
    }

    /// The category's chart hue: its saved one, else the one Activity gives it.
    private var colourBinding: Binding<Int> {
        Binding(get: {
                    if let saved = category?.color, (0..<Solanum.seriesCount).contains(saved) { return saved }
                    return CategoryPalette.slots(for: model.categories)[categoryID] ?? 0
                },
                set: { slot in update { $0.color = slot } })
    }

    private var symbolBinding: Binding<String> {
        Binding(get: { category?.symbol ?? "square.grid.2x2" },
                set: { symbol in update { $0.symbol = symbol } })
    }

    private var exceptionsBinding: Binding<[WebsiteException]> {
        Binding(
            get: { category?.websiteExceptions ?? [] },
            set: { exceptions in update { $0.websiteExceptions = exceptions } }
        )
    }

    private func removeButton(_ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: "minus.circle")
        }
        .buttonStyle(.borderless)
        .help(label)
        .accessibilityLabel(label)
    }

    private func addWebsite() {
        guard let domain = FocusCategory.domain(from: newWebsite) else { return }
        update { category in
            if !category.websites.contains(domain) { category.websites.append(domain) }
        }
        newWebsite = ""
    }

    private func chooseApps() {
        let apps = AppChooser.choose(title: isWork ? "Choose apps to count as Work" : "Choose apps to block")
        update { category in
            for app in apps where !category.apps.contains(where: { $0.bundleID == app.bundleID }) {
                category.apps.append(app)
            }
        }
    }
}

// MARK: - Apps to open

struct FocusLaunchAppsPage: View {
    @ObservedObject var model: NidusModel

    var body: some View {
        NidusSettingsPage {
            NidusSettingsSection {
                VStack(alignment: .leading, spacing: 2) {
                    settingsSectionHeader("Apps to open")
                    Text("Opened when a session starts, the first one in front. A session never blocks the apps it opened.")
                        .font(.solanum(.label, weight: .regular))
                        .foregroundStyle(.secondary)
                }
            } content: {
                NidusSettingsCard {
                    ForEach(model.launchApps) { app in
                        NidusControlRow(title: app.name) {
                            Button {
                                model.launchApps.removeAll { $0.bundleID == app.bundleID }
                            } label: {
                                Image(systemName: "minus.circle")
                            }
                            .buttonStyle(.borderless)
                            .help("Remove \(app.name)")
                            .accessibilityLabel("Remove \(app.name)")
                        }
                    }
                    NidusControlRow(title: model.launchApps.isEmpty ? "No apps yet" : "Add more") {
                        Button("Choose apps…") {
                            let chosen = AppChooser.choose(title: "Choose apps to open when a session starts")
                            var apps = model.launchApps
                            for app in chosen where !apps.contains(where: { $0.bundleID == app.bundleID }) { apps.append(app) }
                            model.launchApps = apps
                        }
                        .buttonStyle(.bordered)
                    }
                }
            }
        }
    }
}

/// The system Open panel, pointed at /Applications, returning apps.
enum AppChooser {
    @MainActor
    static func choose(title: String) -> [BlockedApp] {
        let panel = NSOpenPanel()
        panel.title = title
        panel.prompt = "Add"
        panel.allowedContentTypes = [.application]
        panel.allowsMultipleSelection = true
        panel.directoryURL = URL(fileURLWithPath: "/Applications")
        guard panel.runModal() == .OK else { return [] }
        return panel.urls.compactMap { url in
            guard let bundleID = Bundle(url: url)?.bundleIdentifier else { return nil }
            let name = FileManager.default.displayName(atPath: url.path)
            return BlockedApp(bundleID: bundleID, name: name.hasSuffix(".app") ? String(name.dropLast(4)) : name)
        }
    }
}

// MARK: - Apple Focus

/// Two shortcuts, run when a session starts and ends. macOS lets only
/// Shortcuts change a Focus mode, so this is the way to Do Not Disturb.
struct FocusShortcutRows: View {
    @ObservedObject var model: NidusModel
    @State private var names: [String] = []
    @State private var isAdding = false
    @State private var note: String?
    /// Opening the shortcuts and waiting for the user to add them; it stops
    /// with the page, so nothing polls Shortcuts after Settings is closed.
    @State private var addTask: Task<Void, Never>?

    var body: some View {
        Group { rows }
            .task { names = await FocusShortcuts.list() }
            .onDisappear {
                addTask?.cancel()
                addTask = nil
                isAdding = false
            }
    }

    @ViewBuilder private var rows: some View {
        NidusGroupedPickerRow(title: "Turn on a Focus",
                                subtitle: "A shortcut run when a session starts, with the Set Focus action. Add… below makes them for Apple's Focus modes.") {
            Picker("Turn on a Focus", selection: binding(\.startShortcut)) {
                Text("None").tag("")
                ForEach(options(including: model.startShortcut), id: \.self) { Text($0).tag($0) }
            }
        }
        NidusGroupedPickerRow(title: "Turn it off", subtitle: "A shortcut run when the session ends.") {
            Picker("Turn it off", selection: binding(\.endShortcut)) {
                Text("None").tag("")
                ForEach(options(including: model.endShortcut), id: \.self) { Text($0).tag($0) }
            }
        }
        NidusControlRow(title: note ?? "Use an Apple Focus",
                          infoTip: "Pick a Focus you have set up in System Settings. Nidus makes two one-step shortcuts, one to turn it on and one to turn it off, and chooses them above; Shortcuts asks before adding each. For a Focus you made yourself, make the shortcut with Set Focus in Shortcuts and choose it above.") {
            Menu(isAdding ? "Adding…" : "Add…") {
                ForEach(FocusShortcuts.appleFocuses) { focus in
                    Button(hasShortcuts(for: focus) ? "\(focus.name) (added)" : focus.name) { add(focus) }
                }
            }
            // Drawn like the pickers above it; the bordered menu style reads
            // dark on dark inside the settings form.
            .menuStyle(.borderlessButton)
            .fixedSize()
            .disabled(isAdding)
        }
    }

    private func hasShortcuts(for focus: FocusShortcuts.AppleFocus) -> Bool {
        names.contains(focus.onShortcut) && names.contains(focus.offShortcut)
    }

    /// The library's shortcuts, plus a chosen one that has since been renamed
    /// or deleted, so the picker never loses its selection silently.
    private func options(including chosen: String?) -> [String] {
        guard let chosen, !names.contains(chosen) else { return names }
        return [chosen] + names
    }

    private func binding(_ keyPath: ReferenceWritableKeyPath<NidusModel, String?>) -> Binding<String> {
        Binding(get: { model[keyPath: keyPath] ?? "" },
                set: { model[keyPath: keyPath] = $0.isEmpty ? nil : $0 })
    }

    /// Chooses a Focus's pair, making it first when it is not in the library.
    private func add(_ focus: FocusShortcuts.AppleFocus) {
        if hasShortcuts(for: focus) { return choose(focus) }
        guard let directory = model.host?.environment.containerDirectory.appendingPathComponent("Shortcuts") else { return }
        isAdding = true
        note = nil
        addTask = Task {
            do {
                for url in try await FocusShortcuts.makeShortcuts(for: focus, in: directory) {
                    guard !Task.isCancelled else { return }
                    NSWorkspace.shared.open(url)
                    try? await Task.sleep(for: .seconds(1.5))
                }
                // Wait for the user to add both in Shortcuts, then choose them.
                for _ in 0..<60 {
                    guard !Task.isCancelled else { return }
                    names = await FocusShortcuts.list()
                    if hasShortcuts(for: focus) { break }
                    try? await Task.sleep(for: .seconds(2))
                }
                if !Task.isCancelled, hasShortcuts(for: focus) { choose(focus) }
            } catch {
                note = "Shortcuts couldn't make them"
            }
            isAdding = false
        }
    }

    private func choose(_ focus: FocusShortcuts.AppleFocus) {
        model.startShortcut = focus.onShortcut
        model.endShortcut = focus.offShortcut
    }
}

// MARK: - Activity categories

/// The "Count as" choices, apart from blocking. Removing one puts the item
/// back under the category that lists it, if any.
struct ActivityOverridesPage: View {
    @ObservedObject var model: NidusModel

    private func groupName(_ group: ActivityGroup) -> String {
        switch group {
        case .work: return model.workGroup.name
        case .uncategorized: return ActivityCategorizer.uncategorizedName
        case .category(let id): return model.categories.first { $0.id == id }?.name ?? "A removed category"
        }
    }

    /// A coding project says so, since its name alone reads like a folder.
    static func subjectName(_ item: (subject: ActivityOverrides.Subject, entry: ActivityOverrides.Entry)) -> String {
        if case .project = item.subject { return "\(item.entry.name) (coding project)" }
        return item.entry.name
    }

    var body: some View {
        NidusSettingsPage {
            Text("Choose \"Count as\" on an app, website or coding project in Activity. It changes how time is counted, never what a session blocks.")
                .font(.solanum(.label, weight: .regular))
                .foregroundStyle(.secondary)
            let items = model.activityOverrides.items
            NidusSettingsCard {
                if items.isEmpty {
                    Text("Nothing is counted differently.")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                } else {
                    ForEach(items, id: \.subject) { item in
                        NidusControlRow(title: "\(Self.subjectName(item)) \u{2192} \(groupName(item.entry.group))") {
                            Button("Remove") { model.removeActivityOverride(item.subject) }
                                .buttonStyle(.bordered)
                        }
                    }
                }
            }
        }
    }
}
