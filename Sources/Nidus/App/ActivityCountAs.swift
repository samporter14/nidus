//
//  ActivityCountAs.swift
//  Nidus
//
//  "Count as" on a ranked row: move the app or website behind it to Work, to
//  one of the categories, or out of them all. The menu is the same on the
//  Activity page and in the popover.
//

import SwiftUI

/// What a ranked row moves when it is counted as something else.
struct ActivityCountTarget: Equatable {
    var appID: String?
    var appName: String?
    var site: String?
    var url: String?
    /// A coding project's name: it counts as itself, in any coding app.
    var project: String?
    /// A row of the Apps list: the app itself can be excluded from Activity.
    var isAppRow = false

    /// Apps count as themselves. A coding project counts as itself, apart
    /// from the app it was open in. A website counts as its site; one that is
    /// only a label with no page behind it counts as the app it was in. A
    /// document counts as its site if it has one, else its app. Categories
    /// are not counted as anything.
    init?(rank: ActivityRank, kind: ActivityListKind) {
        switch kind {
        case .apps:
            self.init(appID: rank.id, appName: rank.name, site: nil, url: nil)
            isAppRow = true
        case .websites:
            self.init(appID: rank.sourceAppID, appName: rank.sourceAppName, site: rank.id, url: rank.url)
        case .documents:
            self.init(appID: rank.appID, appName: rank.appName, site: rank.site, url: rank.url)
            if ActivityTotals.isProjectKey(rank.id) { project = rank.name }
        case .categories:
            return nil
        }
    }

    init?(appID: String?, appName: String?, site: String?, url: String?) {
        guard appID != nil || site != nil else { return nil }
        self.appID = appID
        self.appName = appName
        self.site = site
        self.url = url
    }

    /// What the menu reads and writes, the one subject both use: the coding
    /// project; the page's exact host; for a browser row naming a page with
    /// no website (a local page, Claude Science), that bucket of pages; else
    /// the app. An app row of a browser is the browser as a whole, the
    /// default for its pages that no rule of their own covers.
    var subject: ActivityOverrides.Subject? {
        if let project { return .project(project) }
        if let host = ActivityOverrides.host(site: site, url: url) { return .site(host) }
        if site != nil, let page = ActivityOverrides.browserPage(appID: appID, site: site, url: url) { return .page(page) }
        return appID.map { .app($0) }
    }

    /// A browser counted as a whole, whose menu also offers its local pages
    /// apart.
    var isBrowserApp: Bool {
        if case .app(let id)? = subject { return FocusController.isBrowser(id) }
        return false
    }

    /// What the menu says is being moved.
    var label: String {
        if let project { return project }
        if case .page(let page)? = subject { return page.title }
        let isPage = ActivityCategorizer.address(site: site, url: url) != nil
        return (isPage ? site : nil) ?? appName ?? appID ?? site ?? ""
    }

    /// Where the subject counts now and why, read as the menu writes it. An
    /// app is read as a whole (its own choice, then a list that holds it), so
    /// a rule on a browser's local pages never shows as the browser's.
    func explain(using categorizer: ActivityCategorizer) -> ActivityCategorizer.Explanation {
        if case .app(let id)? = subject { return categorizer.explain(app: id) }
        return categorizer.explain(appID: appID ?? "", site: site, url: url, title: project)
    }
}

struct ActivityCountAsMenu: View {
    @ObservedObject var model: NidusModel
    let target: ActivityCountTarget
    /// Called after the move, for a view that holds its own copy of the day.
    var counted: () -> Void = {}

    var body: some View {
        let categorizer = model.activityCategorizer
        let why = target.explain(using: categorizer)
        Menu("Count \(target.label) as") {
            // Why it counts where it does, muted; the rule's own page when
            // the rule lives on one.
            Text(verbatim: categorizer.reason(why, subject: target.label))
            if target.isBrowserApp {
                Text("For \(target.label) pages that no website, domain or local-page choice covers")
            }
            if why.isCategoryRule, let group = why.group {
                Button("Edit \(categorizer.label(of: group).name)\u{2026}") { model.openActivityGroupPage(group) }
            }
            Divider()
            choices(current: ActivityGroup(id: why.group)) { move(to: $0) }
            if target.isBrowserApp, let browser = target.appID {
                // The browser's local pages are a subject of their own, read
                // and written apart from the browser as a whole.
                let page = ActivityOverrides.BrowserPage.local
                let pageWhy = categorizer.explain(appID: browser, site: nil)
                Divider()
                Menu("Count \(page.title) as") {
                    Text(verbatim: categorizer.reason(pageWhy, subject: page.title))
                    Text("In every browser")
                    Divider()
                    choices(current: ActivityGroup(id: pageWhy.group)) { group in
                        model.countActivity(subject: .page(page), name: page.title, as: group)
                        counted()
                    }
                }
            }
        }
    }

    /// Work, the categories and Uncategorized, with a checkmark on `current`.
    @ViewBuilder
    private func choices(current: ActivityGroup, choose: @escaping @MainActor (ActivityGroup) -> Void) -> some View {
        choice(model.workGroup.name, .work, current, choose)
        ForEach(model.categories) { choice($0.name, .category($0.id), current, choose) }
        choice(ActivityCategorizer.uncategorizedName, .uncategorized, current, choose)
    }

    private func choice(_ name: String, _ group: ActivityGroup, _ current: ActivityGroup,
                        _ choose: @escaping @MainActor (ActivityGroup) -> Void) -> some View {
        Toggle(name, isOn: Binding(get: { current == group }, set: { _ in choose(group) }))
    }

    /// Writes the same subject the menu read.
    private func move(to group: ActivityGroup) {
        switch target.subject {
        case .app(let id)?:
            model.countActivity(appID: id, appName: target.appName, site: nil, url: nil, as: group)
        case let subject?:
            let name: String
            switch subject {
            case .site(let host): name = host
            case .domain(let domain): name = domain
            case .page(let page): name = page.title
            case .project(let project): name = project
            case .app(let id): name = target.appName ?? id
            }
            model.countActivity(subject: subject, name: name, as: group)
        case nil:
            return
        }
        counted()
    }
}

/// "Exclude from Activity" for an app as it was recorded: by bundle
/// identifier, or for an app with none, by its executable's name
/// (`exec:python3.12`), which the app picker in Settings can't choose.
enum ActivityExclusion {
    /// The executable's name for an id made from one; nil for a bundle id.
    static func executableName(_ id: String) -> String? {
        guard id.hasPrefix(ActivityFrontApp.executablePrefix) else { return nil }
        let name = String(id.dropFirst(ActivityFrontApp.executablePrefix.count))
        return name.isEmpty ? nil : name
    }

    /// What excluding it covers, said under the button: nil for a bundled
    /// app, which is only itself.
    static func caption(for id: String) -> String? {
        executableName(id).map { "Applies to every window of \($0), whichever program runs it" }
    }

    /// How the Settings list names it.
    static func listName(for id: String, appName: (String) -> String) -> String {
        if let name = executableName(id) { return "\(name) (executable)" }
        return appName(id)
    }
}

extension View {
    /// Adds "Count as" to a row's context menu; a row with nothing to move gets
    /// none. An Apps row also offers to exclude the app from Activity.
    @ViewBuilder
    func activityCountAs(model: NidusModel, target: ActivityCountTarget?, counted: @escaping () -> Void = {}) -> some View {
        if let target {
            contextMenu {
                ActivityCountAsMenu(model: model, target: target, counted: counted)
                if target.isAppRow, let id = target.appID {
                    Divider()
                    Button("Exclude \(target.appName ?? id) from Activity") {
                        model.activityExcludedApps.insert(id)
                        counted()
                    }
                    if let caption = ActivityExclusion.caption(for: id) { Text(caption) }
                }
            }
        } else {
            self
        }
    }
}
