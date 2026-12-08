import Testing
@testable import Nidus

@Suite("Why is this counted as Work?")
struct CountExplanationTests {
    typealias Step = ActivityCategorizer.Explanation.Step

    private var work: FocusCategory {
        var work = FocusCategory.workSeed
        work.apps = [BlockedApp(bundleID: "com.microsoft.Word", name: "Microsoft Word")]
        work.websites = ["nature.com"]
        return work
    }
    private var social: FocusCategory {
        FocusCategory(id: "social", name: "Social", symbol: "circle",
                      apps: [BlockedApp(bundleID: "id.Feed", name: "Feed")], websites: ["reddit.com"])
    }
    private func sorter(_ change: (inout ActivityOverrides) -> Void = { _ in }) -> ActivityCategorizer {
        var overrides = ActivityOverrides()
        change(&overrides)
        return ActivityCategorizer(categories: [social], work: work, overrides: overrides, awayLabels: AwayLabel.defaults)
    }
    private let safari = "com.apple.Safari"

    @Test func eachStepSaysItDecided() {
        let plain = sorter()
        #expect(plain.explain(appID: safari, site: "nature.com", url: "https://nature.com/x")
                == .init(group: ActivityCategorizer.workID, step: .websiteRule, matched: "nature.com"))
        #expect(plain.explain(appID: "com.microsoft.Word", site: nil)
                == .init(group: ActivityCategorizer.workID, step: .appList, matched: "com.microsoft.Word"))
        #expect(plain.explain(appID: "id.Unknown", site: nil) == .init(group: nil, step: .nothing, matched: nil))
        #expect(plain.explain(appID: ActivityAway.appPrefix + "bench", site: nil)
                == .init(group: ActivityCategorizer.workID, step: .awayLabel, matched: "bench"))
        #expect(plain.explain(appID: ActivityAway.appPrefix + "lunch", site: nil).step == .nothing)

        let host = sorter { $0.set(.category("social"), subject: .site("www2.nature.com"), name: "www2.nature.com") }
        #expect(host.explain(appID: safari, site: "www2.nature.com", url: "https://www2.nature.com/a")
                == .init(group: "social", step: .hostOverride, matched: "www2.nature.com"))

        let domain = sorter { $0.set(.uncategorized, subject: .domain("nature.com"), name: "nature.com") }
        #expect(domain.explain(appID: safari, site: "blogs.nature.com", url: "https://blogs.nature.com/a")
                == .init(group: nil, step: .domainOverride, matched: "nature.com"))

        let page = sorter { $0.set(.work, subject: .page(.local), name: "Local") }
        #expect(page.explain(appID: safari, site: nil, url: "http://localhost:3000/")
                == .init(group: ActivityCategorizer.workID, step: .browserPageOverride, matched: "local"))

        let project = sorter { $0.set(.work, subject: .project("nidus"), name: "nidus") }
        #expect(project.explain(appID: ActivityProjectTitle.terminalID, site: nil, title: "nidus")
                == .init(group: ActivityCategorizer.workID, step: .projectOverride, matched: "nidus"))

        let app = sorter { $0.set(.category("social"), subject: .app("com.microsoft.Word"), name: "Word") }
        #expect(app.explain(appID: "com.microsoft.Word", site: nil)
                == .init(group: "social", step: .appOverride, matched: "com.microsoft.Word"))
    }

    @Test func categoryIsTheExplanationsGroup() {
        let plain = sorter()
        for (app, site, url) in [(safari, "reddit.com", "https://reddit.com/r"), ("id.Feed", nil, nil), ("id.Other", nil, nil)] {
            #expect(plain.category(appID: app, site: site, url: url) == plain.explain(appID: app, site: site, url: url).group)
        }
    }

    @Test func theLineSaysWhereTheRuleLives() {
        let plain = sorter()
        let rule = plain.explain(appID: safari, site: "nature.com", url: "https://nature.com/x")
        #expect(plain.reason(rule, subject: "nature.com") == "Counted as Work: nature.com is in Work\u{2019}s websites")
        #expect(rule.isCategoryRule, "so the menu offers Edit Work…")
        let listed = plain.explain(appID: "com.microsoft.Word", site: nil)
        #expect(plain.reason(listed, subject: "Microsoft Word") == "Counted as Work: Microsoft Word is in Work\u{2019}s apps")
        let chosen = sorter { $0.set(.category("social"), subject: .app("com.microsoft.Word"), name: "Word") }
        let override = chosen.explain(appID: "com.microsoft.Word", site: nil)
        #expect(chosen.reason(override, subject: "Microsoft Word") == "Counted as Social: chosen here for Microsoft Word")
        #expect(!override.isCategoryRule, "Count as itself is the control")
        #expect(plain.reason(plain.explain(appID: "id.X", site: nil), subject: "X") == "Uncategorized: nothing lists X")
    }
}
