import Foundation
import Testing
@testable import Nidus

/// The 0.8.4 fixes from the outside review of 0.8.3: what a `nidus://` link,
/// which any web page can open, may and may not do.
@MainActor
struct LinkBoundaryTests {
    @Test func aLinkCannotAskForStrictModeOrAnAllowList() {
        let target = FakeFocusTarget()
        #expect(throws: OutsideStartProblem.notFromALink) {
            try target.outsideRequest(NidusLink.Start(minutes: 1440, strict: true), fromLink: true).get()
        }
        #expect(throws: OutsideStartProblem.notFromALink) {
            try target.outsideRequest(NidusLink.Start(categories: ["social"], mode: .allow), fromLink: true).get()
        }
    }

    @Test func shortcutsAndTheJSONCommandStillCan() throws {
        let target = FakeFocusTarget()
        let request = try target.outsideRequest(NidusLink.Start(mode: .allow, strict: true)).get().request
        #expect(request.strict == true && request.mode == .allow)
    }

    @Test func aSetupThatIsStrictStaysStrictFromALink() throws {
        let target = FakeFocusTarget()
        let setup = FocusSetup(name: "Deep", categoryIDs: ["social"], strict: true)
        target.setups = [setup]
        let request = try target.outsideRequest(NidusLink.Start(preset: "Deep"), fromLink: true).get().request
        #expect(request.strict == true, "the person's own setup, not the link, chose strict")
    }

    @Test func aLinkOpensNoAppsAndAsksNoPermission() throws {
        let target = FakeFocusTarget()
        let setup = FocusSetup(name: "Work", categoryIDs: ["social"], launchApps: [BlockedApp(bundleID: "com.apple.TextEdit", name: "TextEdit")])
        target.setups = [setup]
        let request = try target.outsideRequest(NidusLink.Start(preset: "Work"), fromLink: true).get().request
        #expect(request.launchApps == [])
        #expect(!request.asksBrowserAccess)
    }

    @Test func theLastPlanFromAToggleLinkHasNoSideEffects() {
        let resource = WorkspaceResource(kind: .webPage, displayName: "Example", url: "https://example.com")
        var plan = SessionPlan(goal: "Write", duration: 1500, mode: .block, apps: [], websites: ["x.com"],
                               launchApps: ["com.apple.TextEdit"], startShortcut: "On", endShortcut: "Off")
        plan.resources = [resource]
        plan.strict = true
        let stripped = plan.withoutSideEffects
        #expect(stripped.resources.isEmpty && stripped.launchApps.isEmpty)
        #expect(stripped.startShortcut == nil && stripped.endShortcut == nil)
        #expect(stripped.websites == ["x.com"] && stripped.strict && stripped.goal == "Write", "what it blocks is kept")
    }
}

struct BlockPageTokenTests {
    private func directory() throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("nidus-token-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    @Test func onlyASnoozeLinkWithTheBlockPagesTokenCounts() throws {
        let dir = try directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        let token = try #require(InboxSaveToken.loadOrCreate(in: dir))
        let good = try #require(URL(string: "nidus://snooze?site=youtube.com&k=\(token)"))
        let none = try #require(URL(string: "nidus://snooze?site=youtube.com"))
        let wrong = try #require(URL(string: "nidus://snooze?site=youtube.com&k=\(String(repeating: "0", count: token.count))"))
        #expect(NidusModel.carriesBlockPageToken(good, in: dir))
        #expect(!NidusModel.carriesBlockPageToken(none, in: dir))
        #expect(!NidusModel.carriesBlockPageToken(wrong, in: dir))
        #expect(!NidusModel.carriesBlockPageToken(good, in: nil))
    }

    @Test func aTabIsOnlyEverSentBackToAWebAddress() throws {
        let page = BlockPage(directory: URL(fileURLWithPath: "/tmp/Focus Test"))
        for bad in ["javascript:alert(1)", "file:///etc/hosts", "nidus://end"] {
            #expect(page.original(from: page.url(blocking: bad)) == nil, "\(bad)")
        }
        #expect(page.original(from: page.url(blocking: "https://example.com/a")) == "https://example.com/a")
    }

    @Test func theFolderAndPageAreTheOwnersOnly() throws {
        let dir = try directory()
        defer { try? FileManager.default.removeItem(at: dir) }
        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: dir.path)
        let page = BlockPage(directory: dir)
        try page.install()
        let folder = try FileManager.default.attributesOfItem(atPath: dir.path)[.posixPermissions] as? Int
        let file = try FileManager.default.attributesOfItem(atPath: page.fileURL.path)[.posixPermissions] as? Int
        #expect(folder == 0o700)
        #expect(file == 0o600)
    }
}
