//
//  ActivityCategorizer.swift
//  Nidus
//
//  Which category a stretch of recorded activity counts under, worked out
//  when viewed. A correction to one visit takes precedence over the rules
//  below. Changes to those rules still apply to every automatic visit.
//
//  Rules, decided once:
//
//  - The groups are the Work group first, then the user's categories in
//    their own order. The first group that matches wins. Work goes first so
//    an explicit "Count as Work" beats a broad category rule (claude.ai in
//    Work and in AI chat is Work).
//  - A website is judged before an app. A browser stretch whose page matches
//    a group counts there, not under the browser; a page that matches
//    nothing falls back to the browser app's group, else Uncategorized.
//  - Websites are read by `WebsiteRule`, the blocker's own rule, exceptions
//    included: a page excepted from one group is read against the next.
//  - "Count as" is an `ActivityOverrides` entry, kept apart from the lists
//    above: a category's apps and websites are what a session blocks and are
//    only read here. See `category(appID:site:url:)` for the order.
//
//  What `site` holds: a stretch's `site` is either a bare domain
//  (`docs.google.com`, no `www.`, from `ActivityDomain`) or a service label
//  ("Google Docs", "Microsoft Word", "Claude", "Capsid", and the like),
//  never both. A label hides the host and a stretch's `url` has the page's
//  address, so the address is read first. A `FocusActivity` row has no `url`;
//  a label there is turned back into a page of that service
//  (`ActivityProbe.address(forService:)`). The two local labels have none and
//  are read by app alone.
//

import Foundation

/// One group's share of the time, for a chart or a list.
struct ActivityCategoryTotal: Equatable, Sendable, Identifiable {
    var id: String
    var name: String
    var symbol: String
    var seconds: TimeInterval
    /// Of all the time counted, Uncategorized included. 0...1.
    var share: Double
}

struct ActivityCategorizer: Sendable {
    /// The Work group's id. Categories made by the user are UUIDs and the
    /// presets are words that are not this one.
    static let workID = "work"
    static let personalID = "visit:personal"
    static let excludedID = "visit:excluded"

    func category(for stretch: FocusActivitySegment) -> String? {
        if let choice = stretch.visitChoice { return choice.groupID }
        return category(appID: stretch.appID, site: stretch.site, url: stretch.url, title: stretch.title)
    }
    /// The id of the entry for time no group claims.
    static let uncategorizedID = "uncategorized"
    static let uncategorizedName = "Uncategorized"
    static let uncategorizedSymbol = "circle.dashed"

    private struct Group: Sendable {
        let id: String
        let name: String
        let symbol: String
        let apps: Set<String>
        let role: FocusCategory.Role
        /// Its daily target in seconds, if it has one (CategoryTarget).
        let target: TimeInterval?
        /// Its daily allowance in seconds, if it has one (CategoryTarget).
        let allowance: TimeInterval?
        /// Its chart hue (CategoryPalette); the Work group has none, it wears
        /// work's own colour.
        var slot: Int?
        /// nil when the group lists no websites.
        let rule: WebsiteRule?

        init(_ category: FocusCategory) {
            id = category.id
            name = category.name
            symbol = category.symbol
            role = category.id == ActivityCategorizer.workID ? .work : category.role
            target = CategoryTarget.valid(category.dailyTarget)
            allowance = CategoryTarget.valid(category.dailyAllowance)
            apps = Set(category.apps.map(\.bundleID))
            rule = category.websites.isEmpty
                ? nil
                : WebsiteRule(mode: .block, domains: category.websites, exceptions: category.websiteExceptions)
        }
    }

    /// Work first, then the categories in order.
    private let groups: [Group]
    private let overrides: ActivityOverrides
    /// Away labels' "Count as", by label id: a group id, or nil for none.
    private let awayCounts: [String: String]

    init(categories: [FocusCategory], work: FocusCategory, overrides: ActivityOverrides = ActivityOverrides(),
         awayLabels: [AwayLabel] = []) {
        var work = work
        work.id = Self.workID
        let others = categories.filter { $0.id != Self.workID }
        let slots = CategoryPalette.slots(for: others)
        groups = [Group(work)] + others.map { category in
            var group = Group(category)
            group.slot = slots[category.id]
            return group
        }
        self.overrides = overrides
        var counts: [String: String] = [:]
        for label in awayLabels { if let target = label.countAs { counts[label.id] = target } }
        awayCounts = counts
    }

    private init(groups: [Group], overrides: ActivityOverrides, awayCounts: [String: String]) {
        self.groups = groups
        self.overrides = overrides
        self.awayCounts = awayCounts
    }

    /// The same groups and labels with other Count as choices: what Review
    /// Work previews a change with before it is applied.
    func replacing(overrides: ActivityOverrides) -> ActivityCategorizer {
        ActivityCategorizer(groups: groups, overrides: overrides, awayCounts: awayCounts)
    }

    // MARK: One stretch

    /// The id of the group a stretch counts under: `workID`, a category's id,
    /// or nil for Uncategorized. `url` is the stretch's address when it has
    /// one; it is preferred over `site`. `title` matters only for a coding
    /// app, where it is the project (ActivityProjectTitle).
    ///
    /// Order, first hit wins:
    ///  1. an override on the page's exact host, then one on its registrable
    ///     domain (which covers subdomains), then one on the bucket of browser
    ///     pages with no website (local pages, Claude Science);
    ///  2. a group whose website rules match the page;
    ///  3. an override on the coding project, whichever coding app it was in;
    ///  4. an override on the app;
    ///  5. a group that lists the app;
    ///  6. Uncategorized.
    /// A project beats its app, so "nidus counts as Work" holds although
    /// Terminal as a whole counts somewhere else.
    /// A page is judged before its app, so a browser's own override or list
    /// never beats a page that has a category of its own. An override whose
    /// category is gone is skipped, as if it were not there. An override to
    /// Uncategorized is a hit: it beats a list that holds the item.
    func category(appID: String, site: String?, url: String? = nil, title: String? = nil) -> String? {
        explain(appID: appID, site: site, url: url, title: title).group
    }

    /// Which step of `category(appID:site:url:title:)` decided, and on what.
    struct Explanation: Equatable, Sendable {
        enum Step: Equatable, Sendable {
            /// Labelled time away: its label's Count as.
            case awayLabel
            /// "Count as" on the page's exact host.
            case hostOverride
            /// "Count as" on the page's registrable domain.
            case domainOverride
            /// "Count as" on browser pages with no website (local pages, Claude Science).
            case browserPageOverride
            /// The group's websites list a rule the page matches.
            case websiteRule
            /// "Count as" on the coding project.
            case projectOverride
            /// "Count as" on the app.
            case appOverride
            /// The group lists the app.
            case appList
            /// Nothing claimed it.
            case nothing
        }
        /// The group's id, nil for Uncategorized.
        var group: String?
        var step: Step
        /// What matched: the host, domain, page bucket, project or app id.
        var matched: String?

        /// The step lives on a category's own page (its apps or websites),
        /// not in Count as.
        var isCategoryRule: Bool { step == .websiteRule || step == .appList }
    }

    /// One muted line for the Count as menu: where it counts now and why.
    /// `subject` is what the menu moves ("nature.com", "Microsoft Word").
    func reason(_ explanation: Explanation, subject: String) -> String {
        let group = label(of: explanation.group).name
        switch explanation.step {
        case .nothing: return "Uncategorized: nothing lists \(subject)"
        case .awayLabel: return "Counted as \(group) by its label"
        case .websiteRule:
            return "Counted as \(group): \(explanation.matched ?? subject) is in \(group)\u{2019}s websites"
        case .appList: return "Counted as \(group): \(subject) is in \(group)\u{2019}s apps"
        case .hostOverride, .appOverride, .projectOverride:
            return "Counted as \(group): chosen here for \(subject)"
        case .domainOverride:
            return "Counted as \(group): chosen for all of \(explanation.matched ?? subject)"
        case .browserPageOverride:
            return "Counted as \(group): chosen for browser pages without a website"
        }
    }

    /// The group a stretch counts under and why. See `category(appID:site:url:title:)`
    /// for the order; this is it, with the step that decided.
    func explain(appID: String, site: String?, url: String? = nil, title: String? = nil) -> Explanation {
        // Labelled time away counts where its label says, and nowhere else.
        if let labelID = ActivityAway.labelID(fromAppID: appID) {
            guard let target = awayCounts[labelID],
                  target == Self.workID || groups.contains(where: { $0.id == target }) else {
                return Explanation(group: nil, step: .nothing, matched: nil)
            }
            return Explanation(group: target, step: .awayLabel, matched: labelID)
        }
        let address = Self.address(site: site, url: url)
        if let address, let host = ActivityDomain.site(from: address) {
            if let hit = resolve(overrides.sites[host]) { return Explanation(group: hit, step: .hostOverride, matched: host) }
            if !overrides.domains.isEmpty, let domain = ActivityDomain.registrable(of: host),
               let hit = resolve(overrides.domains[domain]) {
                return Explanation(group: hit, step: .domainOverride, matched: domain)
            }
        }
        if !overrides.pages.isEmpty, let page = ActivityOverrides.browserPage(appID: appID, site: site, url: url),
           let hit = resolve(overrides.pages[page.rawValue]) {
            return Explanation(group: hit, step: .browserPageOverride, matched: page.rawValue)
        }
        if let address, let match = groups.first(where: { $0.rule?.blocks(address) == true }) {
            return Explanation(group: match.id, step: .websiteRule, matched: ActivityDomain.site(from: address) ?? address)
        }
        if !overrides.projects.isEmpty, let project = ActivityOverrides.project(appID: appID, title: title),
           let hit = resolve(overrides.projects[project]) {
            return Explanation(group: hit, step: .projectOverride, matched: project)
        }
        if let hit = resolve(overrides.apps[appID]) { return Explanation(group: hit, step: .appOverride, matched: appID) }
        if let group = groups.first(where: { $0.apps.contains(appID) }) {
            return Explanation(group: group.id, step: .appList, matched: appID)
        }
        return Explanation(group: nil, step: .nothing, matched: nil)
    }

    /// Where an app counts as a whole, as "Count as" on its row reads it:
    /// its own override, then a group that lists it. No page is read, so a
    /// choice on a browser's local pages (which a browser stretch with no
    /// website meets first) is never taken for the browser's own.
    func explain(app appID: String) -> Explanation {
        if let hit = resolve(overrides.apps[appID]) { return Explanation(group: hit, step: .appOverride, matched: appID) }
        if let group = groups.first(where: { $0.apps.contains(appID) }) {
            return Explanation(group: group.id, step: .appList, matched: appID)
        }
        return Explanation(group: nil, step: .nothing, matched: nil)
    }

    /// Whether time away under this label counts in a group that exists.
    func counts(awayLabel id: String) -> Bool {
        category(appID: ActivityAway.appPrefix + id, site: nil) != nil
    }

    /// What time in a group means: the Work group and any category set to work
    /// are `.work`, neutral ones never count as drift, the rest are
    /// `.distracting`. nil for Uncategorized (nil or an unknown id), which is
    /// none of the three. Every caller that asks "is this work / a
    /// distraction?" goes through here.
    func role(forGroup id: String?) -> FocusCategory.Role? {
        guard let id else { return nil }
        if id == Self.personalID { return .neutral }
        return groups.first { $0.id == id }?.role
    }

    /// True when time in the group counts as a distraction.
    func isDistracting(group id: String?) -> Bool { role(forGroup: id) == .distracting }

    /// The groups that have a daily target, Work first and then the categories
    /// in order, with the target in seconds.
    var targets: [(id: String, target: TimeInterval)] {
        groups.compactMap { group in group.target.map { (id: group.id, target: $0) } }
    }

    /// The groups that have a daily allowance, Work first and then the
    /// categories in order, with the allowance in seconds.
    var allowances: [(id: String, allowance: TimeInterval)] {
        groups.compactMap { group in group.allowance.map { (id: group.id, allowance: $0) } }
    }

    /// The same, as a group.
    func group(appID: String?, site: String?, url: String? = nil, title: String? = nil) -> ActivityGroup {
        ActivityGroup(id: category(appID: appID ?? "", site: site, url: url, title: title))
    }

    /// An override's id, with nil inside for Uncategorized; nil outside when
    /// there is no override or its category no longer exists.
    private func resolve(_ entry: ActivityOverrides.Entry?) -> String?? {
        switch entry?.group {
        case nil: return nil
        case .work?: return .some(Self.workID)
        case .uncategorized?: return .some(nil)
        case .category(let id)?:
            if id == Self.workID { return .some(Self.workID) }
            return groups.contains { $0.id == id } ? .some(id) : nil
        }
    }

    /// The page a site or address names, as a URL the website rules read.
    /// nil when there is none to read (an app, a local tab).
    static func address(site: String?, url: String?) -> String? {
        if let url, DomainMatcher.isWebPage(url) { return url }
        guard let site else { return nil }
        if let service = ActivityProbe.address(forService: site) { return service }
        return ActivityDomain.isDomain(site) ? "https://" + site : nil
    }

    // MARK: Totals

    /// Time per group over a day's stretches, longest first, Uncategorized
    /// as its own entry. Groups with no time are left out.
    func totals(of stretches: [FocusActivitySegment]) -> [ActivityCategoryTotal] {
        totals(stretches.lazy.map { ($0.appID, $0.site, $0.url, $0.title, $0.seconds, $0.visitChoice) })
    }

    /// The same over totals rows. These carry no address, so a site is read
    /// as its domain (or its service's page).
    func totals(of rows: [FocusActivity]) -> [ActivityCategoryTotal] {
        totals(rows.lazy.map { ($0.appID, $0.site, nil, $0.title, $0.seconds, nil) })
    }

    /// Stretches and the rows of time that has no stretches (a session
    /// recorded without a timeline) counted together.
    func totals(of stretches: [FocusActivitySegment], plus rows: [FocusActivity]) -> [ActivityCategoryTotal] {
        let items: [(String, String?, String?, String?, TimeInterval, ActivityVisitChoice?)] =
            stretches.map { ($0.appID, $0.site, $0.url, $0.title, $0.seconds, $0.visitChoice) }
            + rows.map { ($0.appID, $0.site, nil, $0.title, $0.seconds, nil) }
        return totals(items)
    }

    /// Work first, then the categories as they're listed: a group's place,
    /// which unlike its rank doesn't change from day to day.
    func order(of id: String) -> Int? {
        groups.firstIndex { $0.id == id }
    }

    /// The tint a group is drawn in (ActivityInk.series): the Work group
    /// wears work's colour, a category its palette slot, anything else
    /// (Uncategorized, Other, a removed category) the quiet tint. Unlike
    /// `order(of:)` this never changes when the list is reordered.
    func tint(of id: String?) -> Int {
        guard let id, let group = groups.first(where: { $0.id == id }) else { return ActivityTint.quiet }
        if group.id == Self.workID { return ActivityTint.work }
        return group.slot ?? ActivityTint.quiet
    }

    /// The name and symbol of a group by its id; nil is Uncategorized.
    func label(of id: String?) -> (name: String, symbol: String) {
        if id == Self.personalID { return ("Personal", "person") }
        if id == Self.excludedID { return ("Excluded", "minus.circle") }
        if let group = groups.first(where: { $0.id == id }) { return (group.name, group.symbol) }
        return (Self.uncategorizedName, Self.uncategorizedSymbol)
    }

    private func totals(_ items: some Sequence<(String, String?, String?, String?, TimeInterval, ActivityVisitChoice?)>) -> [ActivityCategoryTotal] {
        // Many stretches share an app and page; the matcher parses a URL for
        // every group, so each distinct one is read once.
        var seen: [String: String?] = [:]
        var seconds: [String: TimeInterval] = [:]
        var uncategorized: TimeInterval = 0
        for (appID, site, url, title, time, choice) in items where time.isFinite && time > 0 {
            if let choice {
                if choice != .excluded { seconds[choice.groupID, default: 0] += time }
                continue
            }
            // Only a coding app's title (its project) can change the answer.
            let project = ActivityOverrides.project(appID: appID, title: title)
            let key = appID + "\u{1}" + (url ?? site ?? "") + "\u{1}" + (project ?? "")
            let id: String?
            if let known = seen[key] {
                id = known
            } else {
                id = category(appID: appID, site: site, url: url, title: project)
                seen[key] = .some(id)
            }
            if let id { seconds[id, default: 0] += time } else { uncategorized += time }
        }
        let all = seconds.values.reduce(uncategorized, +)
        guard all > 0 else { return [] }
        var result = groups.compactMap { group -> ActivityCategoryTotal? in
            guard let time = seconds[group.id] else { return nil }
            return ActivityCategoryTotal(id: group.id, name: group.name, symbol: group.symbol,
                                         seconds: time, share: time / all)
        }
        if let time = seconds[Self.personalID] {
            let personal = label(of: Self.personalID)
            result.append(ActivityCategoryTotal(id: Self.personalID, name: personal.name, symbol: personal.symbol,
                                                seconds: time, share: time / all))
        }
        if uncategorized > 0 {
            result.append(ActivityCategoryTotal(id: Self.uncategorizedID, name: Self.uncategorizedName,
                                                symbol: Self.uncategorizedSymbol,
                                                seconds: uncategorized, share: uncategorized / all))
        }
        return result.sorted { ($1.seconds, $0.name) < ($0.seconds, $1.name) }
    }
}

extension FocusActivitySegment {
    /// What decides a stretch's group: its app, its page and, for a coding
    /// app, its project. Stretches with the same key always count under the
    /// same group, so callers judge each key once.
    var categoryKey: String {
        if let choice = visitChoice { return choice.groupID }
        return appID + "\u{1}" + (url ?? site ?? "") + "\u{1}" + (ActivityOverrides.project(appID: appID, title: title) ?? "")
    }
}
