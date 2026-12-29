//
//  ActivityWorkReview.swift
//  Nidus
//
//  Review Work: what counted as Work in a range of days, one row per thing a
//  choice would move (an app, a website, a whole domain, browser pages, a
//  coding project, or a label for time away), each with its minutes and the
//  rule that put it there. And the Work total a change would leave, worked out
//  before the change is applied.
//
//  "Work" is what the Activity page counts as Work: the Work group and any
//  category whose role is Work. Pure, so it is tested without a model.
//

import Foundation

enum ActivityWorkReview {
    /// What counted, as the categorizer is asked about it: a recorded stretch,
    /// or a row of a day's totals for time its stretches no longer hold.
    struct Item: Equatable, Sendable {
        var appID: String
        var appName: String
        var site: String?
        var url: String?
        /// The window title; for a coding app it names the project.
        var title: String?
        var seconds: TimeInterval
        var visit: ActivityVisitRecord?

        init(appID: String, appName: String, site: String? = nil, url: String? = nil, title: String? = nil,
             seconds: TimeInterval) {
            self.appID = appID
            self.appName = appName
            self.site = site
            self.url = url
            self.title = title
            self.seconds = seconds
        }

        init(_ stretch: FocusActivitySegment, day: String? = nil) {
            self.init(appID: stretch.appID, appName: stretch.appName, site: stretch.site, url: stretch.url,
                      title: stretch.title, seconds: stretch.seconds)
            visit = ActivityVisitRecord(day: day ?? ActivityDayLog.key(for: stretch.start, calendar: .current),
                                        stretch: stretch)
        }

        init(_ row: FocusActivity) {
            self.init(appID: row.appID, appName: row.appName, site: row.site, title: row.title, seconds: row.seconds)
        }
    }

    /// Where the rule that decided lives, which is where it is changed.
    enum Source: Equatable, Sendable {
        /// A Count as choice (on an app, a website, a domain, browser pages
        /// or a coding project): changed here.
        case choice
        /// The group's apps list.
        case appList
        /// The group's websites.
        case websiteRule
        /// A label for time away counts there (Time away settings).
        case awayLabel
        case visit

        init(_ step: ActivityCategorizer.Explanation.Step) {
            switch step {
            case .hostOverride, .domainOverride, .browserPageOverride, .projectOverride, .appOverride: self = .choice
            case .appList: self = .appList
            case .websiteRule: self = .websiteRule
            case .awayLabel, .nothing: self = .awayLabel
            }
        }

        var title: String {
            switch self {
            case .visit: return "Just this visit"
            case .choice: return "Your choice"
            case .appList: return "Apps list"
            case .websiteRule: return "Website rule"
            case .awayLabel: return "Away label"
            }
        }
    }

    struct Row: Identifiable, Equatable, Sendable {
        /// The subject's key, or "away:" and the label for time away.
        var id: String
        var name: String
        /// What a change here moves. nil for time away, whose label decides.
        var subject: ActivityOverrides.Subject?
        var explanation: ActivityCategorizer.Explanation
        var seconds: TimeInterval
        /// How many stretches (or rows) it was counted from.
        var visits: Int
        /// The first item counted under it, which a preview asks about again.
        var sample: Item

        var recorded: [ActivityVisitRecord] = []
        var source: Source { sample.visit?.stretch.visitChoice == .work ? .visit : Source(explanation.step) }
        var group: String? { explanation.group }
    }

    // MARK: Rows

    /// Whether time in a group counts toward the Work total.
    static func isWork(_ group: String?, using categorizer: ActivityCategorizer) -> Bool {
        group == ActivityCategorizer.workID || categorizer.role(forGroup: group) == .work
    }

    /// Everything that counted as Work in `items`, longest first; ties by name.
    static func rows(_ items: [Item], using categorizer: ActivityCategorizer) -> [Row] {
        var rows: [String: Row] = [:]
        var known: [String: ActivityCategorizer.Explanation] = [:]
        for item in items where item.seconds > 0 {
            let lookup = item.appID + "\u{1}" + (item.url ?? item.site ?? "") + "\u{1}"
                + (ActivityOverrides.project(appID: item.appID, title: item.title) ?? "")
            let explanation: ActivityCategorizer.Explanation
            let subject: ActivityOverrides.Subject?
            let name: String
            let id: String
            if let choice = item.visit?.stretch.visitChoice {
                guard choice == .work else { continue }
                explanation = .init(group: choice.groupID, step: .nothing, matched: nil)
                subject = nil
                name = item.site ?? item.appName
                id = "visit:" + item.appID + "\u{1}" + name
            } else {
                explanation = known[lookup] ?? categorizer.explain(appID: item.appID, site: item.site, url: item.url,
                                                                   title: item.title)
                known[lookup] = explanation
                guard isWork(explanation.group, using: categorizer) else { continue }
                (subject, name) = described(item, explanation)
                id = subject.map { "\($0)" } ?? "away:" + (explanation.matched ?? item.appID)
            }
            if rows[id] == nil {
                rows[id] = Row(id: id, name: name, subject: subject, explanation: explanation, seconds: 0,
                               visits: 0, sample: item)
            }
            rows[id]?.seconds += item.seconds
            rows[id]?.visits += 1
            if let visit = item.visit, !ActivityAway.isAway(appID: item.appID) { rows[id]?.recorded.append(visit) }
        }
        return rows.values.sorted {
            $0.seconds != $1.seconds ? $0.seconds > $1.seconds : $0.name.lowercased() < $1.name.lowercased()
        }
    }

    /// What a change to this item moves, and what it is called: the thing the
    /// deciding rule matched, or the page's host for a websites rule (so one
    /// site can be moved out of a pattern) and the app for an apps list.
    static func described(_ item: Item, _ explanation: ActivityCategorizer.Explanation)
        -> (subject: ActivityOverrides.Subject?, name: String) {
        let matched = explanation.matched
        switch explanation.step {
        case .hostOverride:
            let host = matched ?? ActivityOverrides.host(site: item.site, url: item.url) ?? item.appID
            return (.site(host), host)
        case .domainOverride:
            let domain = matched ?? item.site ?? item.appID
            return (.domain(domain), "\(domain) and subdomains")
        case .browserPageOverride:
            let page = matched.flatMap(ActivityOverrides.BrowserPage.init(rawValue:)) ?? .local
            return (.page(page), page.title)
        case .projectOverride:
            let project = matched ?? item.title ?? item.appName
            return (.project(project), "\(project) (coding project)")
        case .websiteRule:
            if let host = ActivityOverrides.host(site: item.site, url: item.url) { return (.site(host), host) }
            return (.app(item.appID), item.appName)
        case .appOverride, .appList:
            return (.app(item.appID), item.appName)
        case .awayLabel, .nothing:
            return (nil, item.appName)
        }
    }

    /// One line on why a row counts as Work, naming the rule and where it
    /// lives, and the category's role when the group is not Work itself.
    static func reason(_ row: Row, using categorizer: ActivityCategorizer) -> String {
        if row.source == .visit { return "Marked as Work for the selected time only" }
        let subject: String
        switch row.subject {
        case .domain(let domain)?: subject = domain
        case .project(let project)?: subject = project
        default: subject = row.name
        }
        var line = categorizer.reason(row.explanation, subject: subject)
        if let group = row.group, group != ActivityCategorizer.workID {
            line += ", which counts as Work"
        }
        return line
    }

    // MARK: Totals

    /// The Work total of `items` as `categorizer` reads them.
    static func workSeconds(_ items: [Item], using categorizer: ActivityCategorizer) -> TimeInterval {
        var known: [String: Bool] = [:]
        var total: TimeInterval = 0
        for item in items where item.seconds > 0 {
            if let choice = item.visit?.stretch.visitChoice {
                if choice == .work { total += item.seconds }
                continue
            }
            let lookup = item.appID + "\u{1}" + (item.url ?? item.site ?? "") + "\u{1}"
                + (ActivityOverrides.project(appID: item.appID, title: item.title) ?? "")
            let counts = known[lookup] ?? isWork(categorizer.category(appID: item.appID, site: item.site, url: item.url,
                                                                      title: item.title), using: categorizer)
            known[lookup] = counts
            if counts { total += item.seconds }
        }
        return total
    }

    /// A change to one subject, before it is applied: the Work total it would
    /// leave, and which items in range would move. `to` nil removes the
    /// choice, so the automatic rules decide again.
    struct Preview: Equatable, Sendable {
        var before: TimeInterval
        var after: TimeInterval
        /// The time in range that would count somewhere else afterwards.
        var moved: TimeInterval
        var change: TimeInterval { after - before }
    }

    static func preview(_ items: [Item], subject: ActivityOverrides.Subject, name: String, to group: ActivityGroup?,
                        overrides: ActivityOverrides, using categorizer: ActivityCategorizer,
                        now: Date = Date()) -> Preview {
        var changed = overrides
        if let group { changed.set(group, subject: subject, name: name, now: now) } else { changed.remove(subject) }
        let after = categorizer.replacing(overrides: changed)
        var moved: TimeInterval = 0
        var known: [String: Bool] = [:]
        for item in items where item.seconds > 0 && item.visit?.stretch.visitChoice == nil {
            let lookup = item.appID + "\u{1}" + (item.url ?? item.site ?? "") + "\u{1}"
                + (ActivityOverrides.project(appID: item.appID, title: item.title) ?? "")
            let moves = known[lookup] ?? (
                categorizer.category(appID: item.appID, site: item.site, url: item.url, title: item.title)
                    != after.category(appID: item.appID, site: item.site, url: item.url, title: item.title))
            known[lookup] = moves
            if moves { moved += item.seconds }
        }
        return Preview(before: workSeconds(items, using: categorizer), after: workSeconds(items, using: after),
                       moved: moved)
    }

    /// What a change covers, in words, before it is applied: every visit, past
    /// and future, that the subject matches. Blocking is never touched.
    static func scope(of subject: ActivityOverrides.Subject, name: String) -> String {
        let what: String
        switch subject {
        case .app: what = "all time in \(name)"
        case .site(let host): what = "every page on \(host) (not its subdomains)"
        case .domain(let domain): what = "every page on \(domain) and its subdomains"
        case .page: what = "browser pages without a website"
        case .project(let project): what = "the coding project \(project), in any coding app"
        }
        return "Changes \(what), in every past and future day. What a session blocks stays the same."
    }
}
