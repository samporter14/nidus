import Foundation
import Testing
@testable import Nidus

private let chrome = "com.google.Chrome"

struct ActivityDomainOverrideTests {
    let work = FocusCategory.workSeed
    let research = FocusCategory(id: "research", name: "Research", symbol: "circle", apps: [], websites: ["scholar.google.com"])

    private func categorizer(_ overrides: ActivityOverrides, _ categories: [FocusCategory] = []) -> ActivityCategorizer {
        ActivityCategorizer(categories: categories, work: work, overrides: overrides)
    }

    @Test func registrableDomains() {
        #expect(ActivityDomain.registrable(of: "docs.google.com") == "google.com")
        #expect(ActivityDomain.registrable(of: "google.com") == "google.com")
        #expect(ActivityDomain.registrable(of: "a.b.example.org") == "example.org")
        #expect(ActivityDomain.registrable(of: "news.bbc.co.uk") == "bbc.co.uk")
        #expect(ActivityDomain.registrable(of: "bbc.co.uk") == "bbc.co.uk")
        #expect(ActivityDomain.registrable(of: "localhost") == nil)
        #expect(ActivityDomain.registrable(of: "10.0.0.1") == nil)
    }

    @Test func aDomainOverrideCoversSubdomainsAndTheDomainItself() {
        var overrides = ActivityOverrides()
        overrides.set(.work, subject: .domain("google.com"), name: "google.com and subdomains")
        let c = categorizer(overrides)
        #expect(c.category(appID: chrome, site: "docs.google.com", url: "https://docs.google.com/document/d/1") == "work")
        #expect(c.category(appID: chrome, site: "google.com", url: "https://www.google.com/search") == "work")
        #expect(c.category(appID: chrome, site: "a.b.google.com", url: "https://a.b.google.com/") == "work")
        #expect(c.category(appID: chrome, site: "notgoogle.com", url: "https://notgoogle.com/") == nil)
        #expect(c.category(appID: chrome, site: "google.com.evil.io", url: "https://google.com.evil.io/") == nil)
    }

    @Test func anExactHostOverrideWinsOverTheDomain() {
        var overrides = ActivityOverrides()
        overrides.set(.work, subject: .domain("google.com"), name: "google.com and subdomains")
        overrides.set(.category("research"), subject: .site("scholar.google.com"), name: "scholar.google.com")
        let c = categorizer(overrides, [research])
        #expect(c.category(appID: chrome, site: "scholar.google.com", url: "https://scholar.google.com/") == "research")
        #expect(c.category(appID: chrome, site: "mail.google.com", url: "https://mail.google.com/") == "work")
        // An exact host set to Uncategorized beats the domain too.
        overrides.set(.uncategorized, subject: .site("mail.google.com"), name: "mail.google.com")
        #expect(categorizer(overrides, [research]).category(appID: chrome, site: "mail.google.com", url: "https://mail.google.com/") == nil)
    }

    @Test func aSiteOverrideStaysExactHost() {
        var overrides = ActivityOverrides()
        overrides.set(.work, appID: chrome, site: "google.com", url: "https://google.com/")
        #expect(overrides.sites["google.com"] != nil)
        #expect(categorizer(overrides).category(appID: chrome, site: "docs.google.com", url: "https://docs.google.com/") == nil)
    }

    @Test func oldSavedOverridesDecodeAsExactHost() throws {
        let old = #"{"apps":{"com.x.App":{"group":"work","name":"X"}},"sites":{"google.com":{"group":"category:research","name":"google.com"}}}"#
        let decoded = try JSONDecoder().decode(ActivityOverrides.self, from: Data(old.utf8))
        #expect(decoded.apps["com.x.App"]?.group == .work)
        #expect(decoded.sites["google.com"]?.group == .category("research"))
        #expect(decoded.domains.isEmpty && decoded.pages.isEmpty)
        #expect(categorizer(decoded, [research]).category(appID: chrome, site: "docs.google.com", url: "https://docs.google.com/") == nil)
    }

    @Test func newOverridesRoundTrip() throws {
        var overrides = ActivityOverrides()
        overrides.set(.work, subject: .domain("google.com"), name: "google.com and subdomains")
        overrides.set(.category("research"), subject: .page(.local), name: "Local and browser pages")
        let back = try JSONDecoder().decode(ActivityOverrides.self, from: JSONEncoder().encode(overrides))
        #expect(back == overrides)
        #expect(back.items.count == 2)
        #expect(!back.isEmpty && back.countsAnythingAsWork)
    }

    @Test func removingAndMovingCategoriesReachDomainsAndPages() {
        var overrides = ActivityOverrides()
        overrides.set(.category("a"), subject: .domain("google.com"), name: "g")
        overrides.set(.category("a"), subject: .page(.science), name: "s")
        overrides.moveCategory("a", to: "b")
        #expect(overrides.domains["google.com"]?.group == .category("b"))
        #expect(overrides.pages["science"]?.group == .category("b"))
        overrides.removeCategory("b")
        #expect(overrides.isEmpty)
        overrides.set(.work, subject: .page(.local), name: "x")
        overrides.remove(.page(.local))
        #expect(overrides.isEmpty)
    }
}

/// Review 2026-12-12: Count as on a row reads and writes one subject. A
/// browser's app row is the browser as a whole, apart from its local pages,
/// its sites and their domains.
struct CountAsSubjectTests {
    private let safari = "com.apple.Safari"
    private let work = FocusCategory.workSeed

    private func categorizer(_ overrides: ActivityOverrides) -> ActivityCategorizer {
        ActivityCategorizer(categories: [], work: work, overrides: overrides)
    }

    @Test func theBrowsersRowIsTheBrowserNotItsLocalPages() throws {
        let row = try #require(ActivityCountTarget(rank: ActivityRank(id: safari, name: "Safari", seconds: 60), kind: .apps))
        #expect(row.subject == .app(safari))
        #expect(row.isBrowserApp)
        var overrides = ActivityOverrides()
        // Local pages left Uncategorized on purpose, then Safari set to Work.
        overrides.set(.uncategorized, subject: .page(.local), name: "Local and browser pages")
        overrides.set(.work, subject: .app(safari), name: "Safari")
        let c = categorizer(overrides)
        #expect(row.explain(using: c).group == ActivityCategorizer.workID, "the menu shows what was chosen for Safari")
        #expect(row.explain(using: c).step == .appOverride)
        // And it is what an ordinary website with no rule counts as.
        #expect(c.category(appID: safari, site: "example.org", url: "https://example.org/") == ActivityCategorizer.workID)
        // The local pages keep their own choice.
        #expect(c.category(appID: safari, site: nil) == nil)
    }

    @Test func aPageWithNoWebsiteIsItsBucketAndASiteIsItsHost() throws {
        var science = ActivityRank(id: "Claude Science", name: "Claude Science", seconds: 60)
        science.sourceAppID = safari
        science.sourceAppName = "Safari"
        let bucket = try #require(ActivityCountTarget(rank: science, kind: .websites))
        #expect(bucket.subject == .page(.science))
        #expect(bucket.label == ActivityOverrides.BrowserPage.science.title)
        #expect(!bucket.isBrowserApp)

        var site = ActivityRank(id: "nature.com", name: "nature.com", seconds: 60, url: "https://nature.com/a")
        site.sourceAppID = safari
        site.sourceAppName = "Safari"
        let page = try #require(ActivityCountTarget(rank: site, kind: .websites))
        #expect(page.subject == .site("nature.com"))
    }

    @Test func anOrdinaryAppReadsAsItAlwaysDid() throws {
        var overrides = ActivityOverrides()
        overrides.set(.work, subject: .app("com.example.Notes"), name: "Notes")
        let c = categorizer(overrides)
        let row = try #require(ActivityCountTarget(rank: ActivityRank(id: "com.example.Notes", name: "Notes", seconds: 60), kind: .apps))
        #expect(!row.isBrowserApp)
        #expect(row.explain(using: c) == c.explain(appID: "com.example.Notes", site: nil))
    }
}

/// Review 2026-12-12: an app with no bundle identifier is recorded as
/// `exec:<name>`; its Apps row offers Exclude from Activity, and says that
/// it covers every window of that executable.
struct ExecutableExclusionTests {
    @Test func anExecutablesIDIsNamedAndCaptioned() {
        let id = ActivityFrontApp.identity(bundleID: nil, executable: URL(fileURLWithPath: "/usr/bin/python3.12"),
                                           localizedName: nil)?.id
        #expect(id == "exec:python3.12")
        #expect(ActivityExclusion.executableName("exec:python3.12") == "python3.12")
        #expect(ActivityExclusion.caption(for: "exec:python3.12")?.contains("every window of python3.12") == true)
        #expect(ActivityExclusion.listName(for: "exec:python3.12", appName: { $0 }) == "python3.12 (executable)")
    }

    @Test func aBundledAppHasNoCaption() {
        #expect(ActivityExclusion.executableName("com.apple.Safari") == nil)
        #expect(ActivityExclusion.caption(for: "com.apple.Safari") == nil)
        #expect(ActivityExclusion.listName(for: "com.apple.Safari", appName: { _ in "Safari" }) == "Safari")
        #expect(ActivityExclusion.executableName("exec:") == nil)
    }

    @Test func onlyAnAppsRowOffersIt() throws {
        let app = try #require(ActivityCountTarget(rank: ActivityRank(id: "exec:python3.12", name: "python3.12", seconds: 60), kind: .apps))
        #expect(app.isAppRow)
        var site = ActivityRank(id: "nature.com", name: "nature.com", seconds: 60)
        site.sourceAppID = "com.apple.Safari"
        #expect(ActivityCountTarget(rank: site, kind: .websites)?.isAppRow == false)
    }

    @Test func excludingAnExecutableHidesItsRecordedTime() {
        var log = ActivityDayLog(day: "2026-11-04")
        let start = Date(timeIntervalSinceReferenceDate: 800_000_000)
        log.add(FocusActivitySegment(start: start, end: start.addingTimeInterval(60), appID: "exec:python3.12", appName: "python3.12"))
        log.add(FocusActivitySegment(start: start.addingTimeInterval(60), end: start.addingTimeInterval(90), appID: "b", appName: "B"))
        #expect(log.hiding(["exec:python3.12"]).totals.map(\.appID) == ["b"])
    }
}
