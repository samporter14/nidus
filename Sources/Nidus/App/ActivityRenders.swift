#if NIDUS_RENDERS  // debug builds only: not in the app that ships (Package.swift)

import AppKit
import SwiftUI

/// Fictional sessions used only in an isolated render/demo environment.
@MainActor
extension NidusModel {
    func seedActivityPreview() {
        guard Demo.isActive, let history = controller?.history else { return }
        history.clear()
        activityTrackingEnabled = true
        seedActivityGroups()
        let calendar = Calendar.current
        let project = UUID(uuidString: "B29523E0-0880-4541-B1BF-B7204B948CC0")!
        let grant = UUID(uuidString: "F8C4C904-1DB8-4929-9A1E-47C9399D21D1")!
        for day in (0..<35).reversed() where day % 7 != 5 {
            let date = calendar.date(byAdding: .day, value: -day, to: calendar.startOfDay(for: Date()))!
            let start = min(date.addingTimeInterval(9 * 3600), Date().addingTimeInterval(-7200))
            let factor = Double(1 + day % 3) / 2
            let rows: [FocusActivity] = [
                .init(appID: "com.anthropic.operon", appName: "Claude Science", title: "Interpreting the pilot results", seconds: 19 * 60 * factor),
                .init(appID: "com.apple.Safari", appName: "Safari", site: "Google Docs", title: "Manuscript · Discussion", seconds: 49 * 60 * factor),
                .init(appID: "com.microsoft.Word", appName: "Microsoft Word", title: "Specific Aims", seconds: 22 * 60 * factor),
                .init(appID: "local.sam.bench", appName: "Capsid", seconds: 10 * 60 * factor)
            ]
            let total = rows.reduce(0) { $0 + $1.seconds }
            var entry = SessionEntry(start: start, end: start.addingTimeInterval(total + 180), focused: total + 180,
                                     planned: total + 180, outcome: .completed,
                                     goal: day % 2 == 0 ? "Make the discussion clearer" : "Refine the central hypothesis",
                                     finished: true, projectID: day % 2 == 0 ? project : grant,
                                     projectName: day % 2 == 0 ? "Manuscript" : "Grant renewal")
            entry.activity = rows
            var cursor = start
            entry.activitySegments = rows.map { row in
                let segment = FocusActivitySegment(start: cursor, end: cursor.addingTimeInterval(row.seconds),
                                                   appID: row.appID, appName: row.appName,
                                                   site: row.site, title: row.title)
                cursor = segment.end
                return segment
            }
            entry.activityTimelineTruncated = false
            for row in rows {
                entry.foreground[row.appID, default: 0] += row.seconds
                entry.names[row.appID] = row.appName
            }
            history.append(entry)
            seedDailyRecord(on: date, session: entry, sites: day % 3)
        }
        controller?.activityRecorder.store.flush()
        controller?.bumpActivityDayVersion()
        objectWillChange.send()
    }

    /// Fictional groups to count the seeded day under: what Work holds, and
    /// the categories in the order they are listed. Demo only.
    private func seedActivityGroups() {
        var work = FocusCategory.workSeed
        work.apps = [BlockedApp(bundleID: "com.microsoft.Word", name: "Microsoft Word"),
                     BlockedApp(bundleID: "com.adobe.illustrator", name: "Adobe Illustrator"),
                     BlockedApp(bundleID: "local.sam.bench", name: "Capsid"),
                     BlockedApp(bundleID: "com.anthropic.operon", name: "Claude Science")]
        work.websites = ["docs.google.com", "nature.com", "pubmed.ncbi.nlm.nih.gov", "biorxiv.org", "uniprot.org"]
        workGroup = work
        let ai = PresetUpdates.suggestedCategories.first { $0.id == "ai-chat" }
        let presets = FocusCategory.presets
        categories = ([ai] + ["social", "messaging", "mail"].map { id in presets.first { $0.id == id } }).compactMap { $0 }
    }

    /// A fictional day around that fictional session: a morning, lunch away,
    /// an afternoon. Goes only into the render's throwaway folder.
    private func seedDailyRecord(on date: Date, session: SessionEntry, sites: Int) {
        guard let recorder = controller?.activityRecorder else { return }
        let word = ("com.microsoft.Word", "Microsoft Word"), safari = ("com.apple.Safari", "Safari")
        let chrome = ("com.google.Chrome", "Google Chrome"), mail = ("com.apple.mail", "Mail"), capsid = ("local.sam.bench", "Capsid")
        let slack = ("com.tinyspeck.slackmacgap", "Slack"), messages = ("com.apple.MobileSMS", "Messages")
        let illustrator = ("com.adobe.illustrator", "Adobe Illustrator")
        let domains = ["nature.com", "pubmed.ncbi.nlm.nih.gov", "biorxiv.org", "uniprot.org"]
        var log = ActivityDayLog(day: ActivityDayLog.key(for: date, calendar: .current))
        var run = 0
        // Today is squeezed into the hours that have passed, so a render in
        // the morning still shows a whole day's mix.
        let sinceMidnight = Date().timeIntervalSince(Calendar.current.startOfDay(for: Date())) / 3600
        let squeeze = Calendar.current.isDateInToday(date) ? min(1, max(0.2, (sinceMidnight - 0.5) / 19)) : 1
        func add(_ hour: Double, _ minutes: Double, _ app: (String, String), site: String? = nil, title: String? = nil) {
            let start = date.addingTimeInterval(hour * squeeze * 3600)
            let end = min(start.addingTimeInterval(minutes * squeeze * 60), Date())
            guard end > start else { return }
            // Only the surrounding demo activities are squeezed into the hours
            // so far. They cannot also be in front during the seeded session.
            let pieces = [(start, min(end, session.start)), (max(start, session.end), end)]
            for (left, right) in pieces where left < right {
                run += 1
                log.add(FocusActivitySegment(start: left, end: right, appID: app.0, appName: app.1,
                                             site: site, title: title, continuity: run))
            }
        }
        add(8.4, 22, mail)
        for row in session.activitySegments ?? [] {
            log.add(FocusActivitySegment(start: row.start, end: row.end, appID: row.appID, appName: row.appName,
                                         site: row.site, title: row.title, continuity: run))
        }
        add(11.2, 34, chrome, site: domains[sites], title: "A fictional review article")
        add(11.8, 18, safari, site: domains[(sites + 1) % 4])
        add(12.15, 14, slack)
        add(12.45, 26, chrome, site: "claude.ai", title: "A fictional chat")
        add(13.3, 46, word, title: "Specific Aims")
        add(14.1, 24, chrome, site: domains[(sites + 2) % 4])
        add(14.5, 40, capsid)
        add(15.3, 28, mail)
        add(15.8, 62, word, title: "Manuscript · Results")
        add(17.0, 21, safari, site: domains[3])
        add(17.4, 32, illustrator, title: "Figure 2 layout")
        add(18.0, 18, safari, site: "reddit.com")
        add(18.35, 12, messages)
        log.stretches.sort { $0.start < $1.start }
        recorder.store.enqueue(.write(log))
    }

    /// A fictional, fragmented today: about a thousand stretches, most of
    /// them under half a minute (page changes in a browser, glances at chat
    /// and mail between longer runs of writing), the way a real day with
    /// page names on looks. For the ribbon renders; replaces the seeded today.
    @discardableResult
    func seedFragmentedDay() -> Int {
        guard Demo.isActive, let recorder = controller?.activityRecorder else { return 0 }
        let date = Calendar.current.startOfDay(for: Date())
        var log = ActivityDayLog(day: ActivityDayLog.key(for: date, calendar: .current))
        let sinceMidnight = Date().timeIntervalSince(date) / 3600
        let squeeze = min(1, max(0.2, (sinceMidnight - 0.5) / 19))
        let word = ("com.microsoft.Word", "Microsoft Word"), safari = ("com.apple.Safari", "Safari")
        let chrome = ("com.google.Chrome", "Google Chrome"), mail = ("com.apple.mail", "Mail")
        let slack = ("com.tinyspeck.slackmacgap", "Slack"), messages = ("com.apple.MobileSMS", "Messages")
        let science = ("com.anthropic.operon", "Claude Science")
        let sites = ["nature.com", "pubmed.ncbi.nlm.nih.gov", "biorxiv.org", "uniprot.org", "claude.ai", "reddit.com"]
        // A fixed sequence, so every render draws the same day.
        var seed: UInt64 = 0x5EED
        func roll(_ n: Int) -> Int {
            seed = seed &* 6364136223846793005 &+ 1442695040888963407
            return Int((seed >> 33) % UInt64(n))
        }
        var clock = 8.5 * 3600.0
        let end = 18.5 * 3600.0
        var count = 0
        while clock < end {
            let pick = roll(100)
            let app: (String, String)
            var site: String? = nil, title: String? = nil
            let seconds: Double
            switch pick {
            case 0..<30:
                app = word; title = ["Specific Aims", "Manuscript · Results", "Manuscript · Discussion"][roll(3)]
                seconds = Double(15 + roll(90))
            case 30..<55:
                app = roll(2) == 0 ? safari : chrome; site = sites[roll(sites.count)]
                title = "A fictional page \(roll(40))"; seconds = Double(3 + roll(40))
            case 55..<70: app = slack; seconds = Double(2 + roll(18))
            case 70..<80: app = messages; seconds = Double(2 + roll(12))
            case 80..<90: app = mail; seconds = Double(4 + roll(30))
            default: app = science; title = "Interpreting the pilot results"; seconds = Double(20 + roll(100))
            }
            let start = date.addingTimeInterval(clock * squeeze)
            let stop = min(date.addingTimeInterval(min(clock + seconds, end) * squeeze), Date())
            clock += seconds
            guard stop > start else { continue }
            count += 1
            log.add(FocusActivitySegment(start: start, end: stop, appID: app.0, appName: app.1, site: site, title: title,
                                         continuity: count))
        }
        recorder.store.enqueue(.write(log))
        recorder.store.flush()
        controller?.bumpActivityDayVersion()
        objectWillChange.send()
        return count
    }

    /// A fictional coding day for today, for the projects render: one
    /// project in Xcode and a terminal, another in VS Code. Replaces the
    /// seeded today, so it runs after every other Activity render.
    func seedCodingDay() {
        guard Demo.isActive, let recorder = controller?.activityRecorder else { return }
        let xcode = (ActivityProjectTitle.xcodeID, "Xcode"), terminal = (ActivityProjectTitle.terminalID, "Terminal")
        let code = ("com.microsoft.VSCode", "Visual Studio Code"), safari = ("com.apple.Safari", "Safari")
        let word = ("com.microsoft.Word", "Microsoft Word")
        let date = Calendar.current.startOfDay(for: Date())
        var log = ActivityDayLog(day: ActivityDayLog.key(for: date, calendar: .current))
        let sinceMidnight = Date().timeIntervalSince(date) / 3600
        let squeeze = min(1, max(0.2, (sinceMidnight - 0.5) / 19))
        var run = 0
        func add(_ hour: Double, _ minutes: Double, _ app: (String, String), site: String? = nil, title: String? = nil) {
            let start = date.addingTimeInterval(hour * squeeze * 3600)
            let end = min(start.addingTimeInterval(minutes * squeeze * 60), Date())
            guard end > start else { return }
            run += 1
            log.add(FocusActivitySegment(start: start, end: end, appID: app.0, appName: app.1, site: site, title: title, continuity: run))
        }
        add(8.5, 70, xcode, title: "Plate Reader")
        add(9.7, 20, terminal, title: "Plate Reader")
        add(10.1, 25, safari, site: "developer.apple.com", title: "A fictional API page")
        add(10.6, 55, code, title: "analysis-scripts")
        add(11.6, 15, terminal, title: "analysis-scripts")
        add(13.0, 40, word, title: "Specific Aims")
        add(13.8, 65, xcode, title: "Plate Reader")
        add(15.0, 35, code, title: "lab-website")
        add(15.7, 12, terminal)
        recorder.store.enqueue(.write(log))
        recorder.store.flush()
        controller?.bumpActivityDayVersion()
        objectWillChange.send()
    }
}

extension RenderSurfaces {
    static func renderActivity(model: NidusModel, settings: SettingsWindowController, in directory: URL) async {
        if ProcessInfo.processInfo.arguments.contains("--insights-only") {
            guard Demo.isActive else { return }
            model.seedActivityPreview()
            model.activityPrefersDial = true
            await shoot(FocusActivityPage(model: model), width: 710, height: 1140, name: "focus-dial", in: directory,
                        settle: .milliseconds(1300))
            await shoot(ActivityWorkReviewPage(model: model), width: 656, height: 810, name: "review-work", in: directory)
            let key = ActivityDayLog.key(for: Date(), calendar: .current)
            if let log = model.controller?.activityRecorder.store.load(day: key) {
                let records = log.stretches.map { ActivityVisitRecord(day: key, stretch: $0) }
                let rules = model.activityCategorizer
                let total = ActivityWorkReview.workSeconds(log.stretches.map { ActivityWorkReview.Item($0) }, using: rules)
                let example = records.first { ActivityWorkReview.isWork(rules.category(for: $0.stretch), using: rules) }
                let input = ActivityVisitSelection(records, initial: example?.id, work: total, scope: "day")
                await shoot(ActivityVisitEditor(model: model, source: input).background(Color(nsColor: .windowBackgroundColor)),
                            width: 536, height: 548, name: "just-this-visit", in: directory)
            }
            await shoot(NidusSettingsPage { FocusSweetSpotsCard(model: model) }, width: 590, height: 432,
                        name: "sweet-spots", in: directory)
            model.setDisplayPreference(true, NidusModel.Key.popoverFocusDial)
            await shoot(NidusPopover(model: model).background(Color(nsColor: .windowBackgroundColor)),
                        width: 440, name: "popover-dial", in: directory, settle: .milliseconds(1250))
            return
        }
        await shoot(FocusActivityPage(model: model), width: 640, height: 900, name: "activity-empty", in: directory)
        model.seedActivityPreview()
        await shoot(FocusActivityPage(model: model), width: 640, height: 1500, name: "activity-overview", in: directory)
        // Categories: the tab, a filtered list, and the day's ribbon by category.
        await shoot(FocusActivityPage(model: model, initialPeriod: .week, initialListKind: .categories), width: 640, height: 1500,
                    name: "activity-categories", in: directory)
        await shoot(FocusActivityPage(model: model, initialPeriod: .week, initialCategoryFilter: "messaging"), width: 640, height: 1500,
                    name: "activity-filtered", in: directory)
        model.activityRibbonByCategory = true
        await shoot(FocusActivityPage(model: model), width: 640, height: 1500, name: "activity-ribbon-category", in: directory)
        model.activityRibbonByCategory = false
        await shoot(FocusActivityPage(model: model, initialPeriod: .month), width: 640, height: 1500,
                    name: "activity-month", in: directory)
        await shoot(FocusActivityPage(model: model, initialPeriod: .week), width: 640, height: 1500,
                    name: "activity-week", in: directory)
        if let entry = model.activitySessions.last {
            await shoot(ActivitySessionRecap(entry: entry), width: 520, height: 680,
                        name: "activity-recap", in: directory)
        }
        // Sort uncategorized: fictional items, one card on its own.
        let unsorted: [ActivityUncategorizedItem] = [
            .init(subject: .app("com.example.notebook"), name: "Lab Notebook", appID: "com.example.notebook",
                  appName: "Lab Notebook", seconds: 2.4 * 3600),
            .init(subject: .site("benchling.com"), name: "benchling.com", appID: "com.google.Chrome",
                  appName: "Google Chrome", site: "benchling.com", seconds: 1.1 * 3600),
            .init(subject: .app("com.GraphPad.Prism"), name: "Prism", appID: "com.GraphPad.Prism",
                  appName: "Prism", seconds: 48 * 60),
            .init(subject: .site("neb.com"), name: "neb.com", appID: "com.apple.Safari",
                  appName: "Safari", site: "neb.com", seconds: 21 * 60),
            .init(subject: .site("target.com"), name: "target.com", appID: "com.apple.Safari",
                  appName: "Safari", site: "target.com", seconds: 17 * 60),
            .init(subject: .app("com.apple.finder"), name: "Finder", appID: "com.apple.finder",
                  appName: "Finder", seconds: 6 * 60),
            .init(subject: .app("com.apple.systempreferences"), name: "System Settings",
                  appID: "com.apple.systempreferences", appName: "System Settings", seconds: 4 * 60),
        ]
        await shoot(NidusSettingsPage { ActivitySortCard(model: model, items: unsorted) }, width: 640, height: 420,
                    name: "activity-sort-uncategorized", in: directory)
        await shootWindow(settings, page: ActivityDestination.overviewID, name: "activity-window", in: directory)
        await shootWindow(settings, page: NidusModel.activitySearchPageID, name: "activity-search", in: directory)
        await shootWindow(settings, page: NidusModel.workReviewPageID, name: "activity-review", in: directory)
        await shootWindow(settings, page: "activity", name: "activity-preferences", in: directory)
        await renderCategoryTargets(model: model, in: directory)
        await renderActivityTrends(model: model, in: directory)
        // Coding time by project (0.7.1): last, as it replaces the seeded today.
        model.seedCodingDay()
        await shoot(FocusActivityPage(model: model, initialListKind: .documents), width: 640, height: 2900,
                    name: "activity-projects", in: directory)
        await shoot(FocusActivityPage(model: model, initialListKind: .apps), width: 640, height: 2900,
                    name: "activity-projects-apps", in: directory)
        // Allowances and Count as on a project (0.7.2): after everything else.
        await renderAllowances(model: model, in: directory)
        // The calendar band, time away on the ribbon and its list (0.8): fictional values only.
        await renderCalendarActivity(model: model, in: directory)
        // Why it counts where it does (0.8.1): the Count as menu's lines,
        // drawn as a menu draws them (a real menu can't be drawn offscreen).
        await shoot(CountAsMenuPicture(model: model, items: [
            ActivityCountTarget(appID: "com.apple.Safari", appName: "Safari", site: "nature.com", url: nil)!,
            ActivityCountTarget(appID: "com.microsoft.Word", appName: "Microsoft Word", site: nil, url: nil)!,
            ActivityCountTarget(appID: "com.tinyspeck.slackmacgap", appName: "Slack", site: nil, url: nil)!,
        ]), width: 760, height: 330, name: "countas-why", in: directory)
        // A fragmented day (0.8.1), by app and by category: last, as it replaces today.
        print("FRAGMENTED stretches: \(model.seedFragmentedDay())")
        model.activityRibbonByCategory = false
        await shoot(FocusActivityPage(model: model), width: 640, height: 900, name: "activity-fragmented", in: directory)
        model.activityRibbonByCategory = true
        await shoot(FocusActivityPage(model: model), width: 640, height: 900, name: "activity-fragmented-category", in: directory)
        model.activityRibbonByCategory = false
    }
}

extension RenderSurfaces {
    /// The Trends card: a month and a quarter over ninety fictional days, a
    /// history only eighteen days long, and none at all.
    static func renderActivityTrends(model: NidusModel, in directory: URL) async {
        let calendar = Calendar.current
        let categorizer = ActivityCategorizer(categories: model.categories, work: model.workGroup)
        let today = calendar.startOfDay(for: Date())
        let ids = [ActivityCategorizer.workID] + model.categories.map(\.id) + [ActivityCategorizer.uncategorizedID]
        func history(days: Int) -> [String: [String: TimeInterval]] {
            var result: [String: [String: TimeInterval]] = [:]
            for back in 0..<days {
                guard let date = calendar.date(byAdding: .day, value: -back, to: today) else { continue }
                let weekend = calendar.isDateInWeekend(date)
                let drift = 1 + 0.25 * sin(Double(back) / 9)
                var row: [String: TimeInterval] = [:]
                for (offset, id) in ids.enumerated() {
                    let base = offset == 0 ? (weekend ? 0.8 : 4.6) : 1.4 / Double(offset + 1)
                    let wave = 1 + 0.35 * sin(Double(back) / 4 + Double(offset) * 1.7)
                    // Work swells over the quarter while the social categories ease off.
                    let slope = offset == 0 ? 1 - Double(back) / 400 : 1 + Double(back) / 300
                    row[id] = 3600 * max(0, base * wave * slope * drift * (weekend && offset > 0 ? 1.3 : 1))
                }
                result[ActivityDayLog.key(for: date, calendar: calendar)] = row
            }
            return result
        }
        func card(_ byDay: [String: [String: TimeInterval]], _ span: ActivityTrend.Span) -> some View {
            let trends = ActivityTrends(ending: today, byDay: byDay, categorizer: categorizer, calendar: calendar)
            return NidusSettingsPage {
                NidusSettingsSection {
                    settingsSectionHeader("Trends")
                } content: {
                    ActivityTrendChart(trends: trends, calendar: calendar, span: span).padding(.vertical, 8)
                }
            }
        }
        await shoot(card(history(days: 90), .month), width: 640, height: 330, name: "activity-trend-month", in: directory)
        await shoot(card(history(days: 90), .quarter), width: 640, height: 330, name: "activity-trend-quarter", in: directory)
        await shoot(card(history(days: 18), .quarter), width: 640, height: 330, name: "activity-trend-short", in: directory)
        await shoot(card([:], .month), width: 640, height: 330, name: "activity-trend-empty", in: directory)
    }
}

extension RenderSurfaces {
    /// The popover's two pieces, each state, in light and dark. Empty and off
    /// come first: they need a day with nothing counted.
    /// The real popover, shown from a window off-screen, ten times over a
    /// seeded day, printing the footprint after each step. Nothing takes the
    /// keyboard. The first second after any window appears includes about
    /// 65 MB of graphics memory macOS frees by itself, so `--measure-hold`
    /// stays open long enough to read the steady number. `--measure-settings`
    /// opens and closes Activity instead.
    static func measurePopover(model: NidusModel, settings: SettingsWindowController) async {
        let arguments = ProcessInfo.processInfo.arguments
        model.seedActivityPreview()
        model.runHarnessScenario("idle")
        func report(_ step: String) {
            var info = task_vm_info_data_t()
            var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
            let result = withUnsafeMutablePointer(to: &info) {
                $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                    task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
                }
            }
            guard result == KERN_SUCCESS else { return }
            let megabytes = { (bytes: UInt64) in Double(bytes) / 1_048_576 }
            print(String(format: "MEMORY %@: %.1f MB, peak %.1f MB", step, megabytes(info.phys_footprint),
                         megabytes(UInt64(info.ledger_phys_footprint_peak))))
        }
        try? await Task.sleep(for: .seconds(1))
        report("before")
        if arguments.contains("--measure-settings") {
            let window = settings.showOffscreen(page: "activity", title: "Activity")
            try? await Task.sleep(for: .seconds(3))
            report("Activity open")
            window?.close()
            try? await Task.sleep(for: .seconds(1))
            report("Activity closed 1s")
            try? await Task.sleep(for: .seconds(3))
            report("Activity closed 4s")
            return
        }
        let anchor = NSWindow(contentRect: NSRect(x: -4000, y: -4000, width: 40, height: 40),
                              styleMask: [.borderless], backing: .buffered, defer: false)
        anchor.isReleasedWhenClosed = false
        anchor.orderBack(nil)
        let presentation = FocusPopoverPresentation()
        for cycle in 1...10 {
            let popover = presentation.prepare(model: model)
            if let view = anchor.contentView { popover.show(relativeTo: view.bounds, of: view, preferredEdge: .minY) }
            try? await Task.sleep(for: .milliseconds(500))
            report("cycle \(cycle) open")
            if cycle == 1, arguments.contains("--measure-hold") {
                for second in 1...14 {
                    try? await Task.sleep(for: .seconds(1))
                    report("held \(second)s")
                }
            }
            presentation.close()
            try? await Task.sleep(for: .milliseconds(500))
            report("cycle \(cycle) closed")
        }
        anchor.close()
        try? await Task.sleep(for: .seconds(4))
        report("settled")
    }

    static func renderPopoverSurfaces(model: NidusModel, in directory: URL) async {
        // The offscreen window has no popover material, so each theme gets
        // its window color behind the popover.
        func popover(moreOpen: Bool = false) -> some View {
            NidusPopover(model: model, moreOpen: moreOpen).background(Color(nsColor: .windowBackgroundColor))
        }
        model.runHarnessScenario("idle")
        model.goalDraft = ""
        await shoot(popover(), width: 440, name: "idle-empty", in: directory)
        model.activityTrackingEnabled = false
        await shoot(popover(), width: 440, name: "idle-off", in: directory)
        model.activityTrackingEnabled = true
        model.seedActivityPreview()
        await shoot(popover(), width: 440, name: "idle-data", in: directory)
        await shoot(popover(), width: 400, name: "idle-data-400", in: directory)
        await shoot(popover(moreOpen: true), width: 440, name: "idle-more-open", in: directory)
        // Every category ticked, then two with long names of your own (0.8.1
        // review): the blocks line stays inside the popover, ending in "…".
        let ticked = model.selectedCategoryIDs, savedCategories = model.categories
        model.selectedCategoryIDs = model.categories.map(\.id)
        await shoot(popover(), width: 440, name: "idle-every-category", in: directory)
        var long = savedCategories
        if long.count >= 2 {
            long[0].name = "Social networks and every forum"
            long[1].name = "Video, streaming and podcasts"
            model.categories = long
            model.selectedCategoryIDs = [long[0].id, long[1].id]
            await shoot(popover(), width: 440, name: "idle-long-category-names", in: directory)
        }
        model.categories = savedCategories
        model.selectedCategoryIDs = ticked
        model.runHarnessScenario("running")
        await shoot(popover(), width: 440, name: "running", in: directory)
        model.runHarnessScenario("break")
        await shoot(popover(), width: 440, name: "break", in: directory)
        await renderCategoryTargetPopover(model: model, in: directory)
        await renderAllowancePopover(model: model, in: directory)
        // A fragmented day (0.8.1): last, as it replaces today.
        model.runHarnessScenario("idle")
        model.seedFragmentedDay()
        await shoot(popover(), width: 440, name: "idle-fragmented", in: directory)
    }
}

/// For the renders only: the top of the Count as menu for a few rows, side
/// by side, in the menu's own order and words.
struct CountAsMenuPicture: View {
    @ObservedObject var model: NidusModel
    let items: [ActivityCountTarget]

    var body: some View {
        let categorizer = model.activityCategorizer
        HStack(alignment: .top, spacing: 16) {
            ForEach(items.indices, id: \.self) { index in
                let target = items[index]
                let why = target.explain(using: categorizer)
                let current = ActivityGroup(id: why.group)
                VStack(alignment: .leading, spacing: 6) {
                    Text(verbatim: "Count \(target.label) as").font(.system(size: 13, weight: .semibold))
                    Text(verbatim: categorizer.reason(why, subject: target.label))
                        .font(.system(size: 12)).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                    if why.isCategoryRule, let group = why.group {
                        Text(verbatim: "Edit \(categorizer.label(of: group).name)\u{2026}").font(.system(size: 13))
                    }
                    Divider()
                    ForEach([(model.workGroup.name, ActivityGroup.work)] + model.categories.map { ($0.name, ActivityGroup.category($0.id)) },
                            id: \.0) { name, group in
                        Label(name, systemImage: current == group ? "checkmark" : "")
                            .font(.system(size: 13))
                    }
                }
                .padding(10)
                .frame(width: 228, alignment: .topLeading)
                .background(Color(nsColor: .windowBackgroundColor), in: .rect(cornerRadius: 8))
                .overlay(RoundedRectangle(cornerRadius: 8).stroke(Color.secondary.opacity(0.3)))
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }
}

#endif
