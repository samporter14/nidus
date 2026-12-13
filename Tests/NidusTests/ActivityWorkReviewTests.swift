import Foundation
import Testing
@testable import Nidus

private let safari = "com.apple.Safari"
private let notes = "com.apple.Notes"
private let word = "com.microsoft.Word"
private let terminal = "com.apple.Terminal"

private func category(_ id: String, apps: [String] = [], sites: [String] = [],
                      role: FocusCategory.Role = .distracting) -> FocusCategory {
    var category = FocusCategory(id: id, name: id.capitalized, symbol: "circle",
                                 apps: apps.map { BlockedApp(bundleID: $0, name: $0) }, websites: sites)
    category.role = role
    return category
}

private func work(apps: [String] = [], sites: [String] = []) -> FocusCategory {
    var group = FocusCategory.workSeed
    group.apps = apps.map { BlockedApp(bundleID: $0, name: $0) }
    group.websites = sites
    return group
}

private func item(_ app: String, _ name: String? = nil, site: String? = nil, url: String? = nil, title: String? = nil,
                  seconds: TimeInterval = 60) -> ActivityWorkReview.Item {
    ActivityWorkReview.Item(appID: app, appName: name ?? app, site: site, url: url, title: title, seconds: seconds)
}

struct ActivityWorkReviewTests {
    @Test func eachRowNamesTheRuleThatPutItInWork() throws {
        var overrides = ActivityOverrides()
        overrides.set(.work, subject: .site("arxiv.org"), name: "arxiv.org")
        overrides.set(.work, subject: .domain("nih.gov"), name: "nih.gov and subdomains")
        let categorizer = ActivityCategorizer(categories: [category("reading", apps: [notes], role: .work)],
                                              work: work(apps: [word], sites: ["nature.com"]), overrides: overrides)
        let rows = ActivityWorkReview.rows([
            item(word, "Word", seconds: 600),
            item(safari, "Safari", url: "https://www.nature.com/articles/x", seconds: 300),
            item(safari, "Safari", url: "https://arxiv.org/abs/1", seconds: 200),
            item(safari, "Safari", url: "https://pubmed.ncbi.nih.gov/1", seconds: 100),
            item(notes, "Notes", seconds: 50),
            item(safari, "Safari", url: "https://x.com/home", seconds: 999),
        ], using: categorizer)
        #expect(rows.map(\.name) == ["Word", "nature.com", "arxiv.org", "nih.gov and subdomains", "Notes"])
        #expect(rows.map(\.source) == [.appList, .websiteRule, .choice, .choice, .appList])
        #expect(rows.map(\.subject) == [.app(word), .site("nature.com"), .site("arxiv.org"), .domain("nih.gov"), .app(notes)])
        let reading = try #require(rows.last)
        #expect(reading.group == "reading")
        #expect(ActivityWorkReview.reason(reading, using: categorizer).hasSuffix(", which counts as Work"))
        #expect(ActivityWorkReview.reason(rows[0], using: categorizer).contains("Word is in Work"))
    }

    @Test func visitsOfOneSubjectAddUpIntoOneRow() throws {
        let categorizer = ActivityCategorizer(categories: [], work: work(sites: ["nature.com"]))
        let rows = ActivityWorkReview.rows([
            item(safari, url: "https://www.nature.com/a", seconds: 120),
            item(safari, url: "https://www.nature.com/b", seconds: 60),
            item(safari, url: "https://nature.com/c", seconds: 30),
        ], using: categorizer)
        let row = try #require(rows.first)
        #expect(rows.count == 1)
        #expect(row.seconds == 210)
        #expect(row.visits == 3)
    }

    @Test func aCodingProjectAndTimeAwayAreRowsOfTheirOwn() throws {
        var overrides = ActivityOverrides()
        overrides.set(.work, subject: .project("nidus"), name: "nidus")
        let labels = [AwayLabel(id: "bench", name: "Bench", symbol: "flask", countAs: ActivityCategorizer.workID)]
        let categorizer = ActivityCategorizer(categories: [], work: work(), overrides: overrides, awayLabels: labels)
        let rows = ActivityWorkReview.rows([
            item(terminal, "Terminal", title: "nidus", seconds: 300),
            item(ActivityAway.appPrefix + "bench", "Bench", seconds: 900),
        ], using: categorizer)
        #expect(rows.count == 2)
        let bench = try #require(rows.first)
        #expect(bench.subject == nil)
        #expect(bench.source == .awayLabel)
        #expect(rows.last?.subject == .project("nidus"))
        #expect(rows.last?.name == "nidus (coding project)")
    }

    @Test func theWorkTotalCountsWorkCategoriesToo() {
        let categorizer = ActivityCategorizer(categories: [category("reading", apps: [notes], role: .work),
                                                           category("social", sites: ["x.com"])],
                                              work: work(apps: [word]))
        let items = [item(word, seconds: 100), item(notes, seconds: 50), item(safari, url: "https://x.com", seconds: 40)]
        #expect(ActivityWorkReview.workSeconds(items, using: categorizer) == 150)
    }

    @Test func aPreviewShowsTheNewTotalWithoutChangingAnything() {
        let overrides = ActivityOverrides()
        let categorizer = ActivityCategorizer(categories: [category("social", sites: ["x.com"])],
                                              work: work(sites: ["nature.com"]), overrides: overrides)
        let items = [item(safari, url: "https://nature.com/a", seconds: 300),
                     item(safari, url: "https://nature.com/b", seconds: 100),
                     item(word, seconds: 60)]
        let out = ActivityWorkReview.preview(items, subject: .site("nature.com"), name: "nature.com", to: .uncategorized,
                                             overrides: overrides, using: categorizer)
        #expect(out.before == 400)
        #expect(out.after == 0)
        #expect(out.change == -400)
        #expect(out.moved == 400)
        #expect(overrides.isEmpty)
        let into = ActivityWorkReview.preview(items, subject: .app(word), name: "Word", to: .work,
                                              overrides: overrides, using: categorizer)
        #expect(into.after == 460)
        #expect(into.moved == 60)
    }

    @Test func removingAChoiceIsPreviewedAsTheAutomaticRules() {
        var overrides = ActivityOverrides()
        overrides.set(.work, subject: .app(word), name: "Word")
        let categorizer = ActivityCategorizer(categories: [], work: work(), overrides: overrides)
        let out = ActivityWorkReview.preview([item(word, seconds: 90)], subject: .app(word), name: "Word", to: nil,
                                             overrides: overrides, using: categorizer)
        #expect(out.before == 90)
        #expect(out.after == 0)
    }

    @Test func theScopeSaysPastAndFutureAndBlockingUntouched() {
        let site = ActivityWorkReview.scope(of: .site("nature.com"), name: "nature.com")
        #expect(site.contains("not its subdomains"))
        #expect(site.contains("every past and future day"))
        #expect(site.contains("never") || site.contains("stays the same"))
        #expect(ActivityWorkReview.scope(of: .domain("nih.gov"), name: "nih.gov").contains("subdomains"))
    }
}

struct ActivityOverridesReviewTests {
    @Test func aChoiceRemembersWhenItWasMadeAndOldOnesStillRead() throws {
        var overrides = ActivityOverrides()
        let when = Date(timeIntervalSince1970: 2_000_000)
        overrides.set(.work, subject: .site("arxiv.org"), name: "arxiv.org", now: when)
        #expect(overrides[.site("arxiv.org")]?.savedAt == when)
        let old = #"{"apps":{"com.apple.Notes":{"group":"work","name":"Notes"}}}"#
        let decoded = try JSONDecoder().decode(ActivityOverrides.self, from: Data(old.utf8))
        #expect(decoded.apps["com.apple.Notes"]?.savedAt == nil)
        #expect(decoded.apps["com.apple.Notes"]?.group == .work)
        let again = try JSONDecoder().decode(ActivityOverrides.self, from: JSONEncoder().encode(overrides))
        #expect(again == overrides)
    }

    @Test func savedChoicesAreSearchedByNameAndKey() {
        var overrides = ActivityOverrides()
        overrides.set(.work, subject: .app(notes), name: "Lab Notebook")
        overrides.set(.work, subject: .site("example.org"), name: "example.org")
        overrides.set(.uncategorized, subject: .project("Nidus"), name: "Nidus")
        #expect(overrides.items(matching: "").count == 3)
        #expect(overrides.items(matching: "  noTEBoOk ").map(\.subject) == [.app(notes)])
        #expect(overrides.items(matching: "APPLE.NOTES").map(\.entry.name) == ["Lab Notebook"])
        #expect(overrides.items(matching: "EXAMPLE").map(\.subject) == [.site("example.org")])
        #expect(overrides.items(matching: "lab apple").map(\.subject) == [.app(notes)])
        #expect(overrides.items(matching: "zzz").isEmpty)
    }

    @Test func theSubscriptReadsAndWritesEveryKind() {
        var overrides = ActivityOverrides()
        let subjects: [ActivityOverrides.Subject] = [.app("a"), .site("b.org"), .domain("c.org"), .page(.local), .project("d")]
        for subject in subjects { overrides[subject] = ActivityOverrides.Entry(group: .work, name: subject.key) }
        for subject in subjects { #expect(overrides[subject]?.name == subject.key) }
        for subject in subjects { overrides.remove(subject) }
        #expect(overrides.isEmpty)
    }
}

@MainActor
struct WorkReviewModelTests {
    func model(_ name: String, categories: [FocusCategory] = [], work: FocusCategory = FocusCategory.workSeed) -> NidusModel {
        let defaults = UserDefaults(suiteName: "local.sam.nidus.tests.\(name)")!
        defaults.removePersistentDomain(forName: "local.sam.nidus.tests.\(name)")
        let model = NidusModel()
        model.preferencesOverride = NidusHost.Preferences(defaults: defaults)
        model.categories = categories
        model.workGroup = work
        return model
    }

    @Test func sortingCanBeUndoneEvenForTheLastItem() {
        let model = model("undoSort")
        model.countActivity(appID: notes, appName: "Notes", site: nil, as: .work)
        #expect(model.activityAssignment(appID: notes, site: nil) == .work)
        #expect(model.countAsUndo?.subject == .app(notes))
        model.undoCountAs()
        #expect(model.activityOverrides.isEmpty)
        #expect(model.countAsUndo == nil)
    }

    @Test func undoPutsBackTheChoiceThatWasThere() {
        let model = model("undoPrevious", categories: [category("reading")])
        model.countActivity(subject: .site("arxiv.org"), name: "arxiv.org", as: .category("reading"))
        model.changeCountAs(.site("arxiv.org"), name: "arxiv.org", to: .work)
        #expect(model.activityOverrides[.site("arxiv.org")]?.group == .work)
        model.undoCountAs()
        #expect(model.activityOverrides[.site("arxiv.org")]?.group == .category("reading"))
    }

    @Test func changingAChoiceKeepsItsNameAndNeverTouchesBlocking() {
        let model = model("reviewChange", categories: [category("reading")], work: work(apps: [word]))
        model.countActivity(appID: notes, appName: "Lab Notebook", site: nil, as: .work)
        let before = (model.categories, model.workGroup)
        model.changeCountAs(.app(notes), name: "Notes", to: .category("reading"))
        #expect(model.activityOverrides[.app(notes)]?.name == "Lab Notebook")
        #expect(model.activityOverrides[.app(notes)]?.group == .category("reading"))
        model.changeCountAs(.app(notes), name: "Notes", to: nil)
        #expect(model.activityOverrides.isEmpty)
        model.changeCountAs(.app(word), name: "Word", to: .uncategorized)
        #expect(model.activityAssignment(appID: word, site: nil) == .uncategorized)
        #expect(model.categories == before.0)
        #expect(model.workGroup == before.1)
    }

    @Test func aCategoryThatIsGoneChangesNothing() {
        let model = model("reviewGone")
        model.changeCountAs(.app(notes), name: "Notes", to: .category("gone"))
        #expect(model.activityOverrides.isEmpty)
        #expect(model.countAsUndo == nil)
    }

    @Test func theReviewOpensInsideActivity() {
        #expect(SettingsRoute.resolve(NidusModel.workReviewPageID) == SettingsRoute(tab: .activity, pushes: true))
        #expect(NidusModel().makeSettingsPage(id: NidusModel.workReviewPageID) != nil)
    }
}
