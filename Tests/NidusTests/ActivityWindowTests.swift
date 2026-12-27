import AppKit
import Testing
@testable import Nidus

@MainActor
struct ActivityWindowTests {
    @Test func settingsAndActivityHaveDistinctDestinations() {
        #expect(ActivityDestination(page: SettingsTab.activity.pageID) == nil)
        #expect(ActivityDestination(page: NidusModel.workPageID) == nil)
        #expect(ActivityDestination(page: NidusModel.activityOverridesPageID) == nil)
        #expect(ActivityDestination(page: "activity:day:bad") == nil)
        #expect(ActivityDestination(page: ActivityDestination.overviewID) == .overview)
        #expect(ActivityDestination(page: NidusModel.activitySearchPageID) == .search)
        #expect(ActivityDestination(page: NidusModel.workReviewPageID) == .review)
        let id = UUID()
        #expect(ActivityDestination(page: "activity:" + id.uuidString) == .session(id))
        let day = "2026-12-08"
        let date = ActivitySearch.date(ofDay: day, calendar: .current)!
        #expect(ActivityDestination(page: NidusModel.activityDayPageID(day)) == .day(date))
    }

    @Test func searchReusesItsPageAndReturnsFromDayDrillDown() {
        let navigation = ActivityNavigation()
        navigation.open(.search)
        navigation.open(.day(Date()))
        #expect(navigation.path.count == 2)
        navigation.open(.search)
        navigation.open(.search)
        #expect(navigation.path == [.search])
        #expect(navigation.searchRequest == 3)
        navigation.open(.review)
        navigation.open(.review)
        #expect(navigation.path == [.search, .review])
        navigation.open(.overview)
        #expect(navigation.path.isEmpty)
    }

    @Test func sidebarOnlyOffersSectionsOnScreen() {
        #expect(ActivitySection.shown(for: .today, shape: .empty) == [.overview])
        #expect(ActivitySection.shown(for: .today, shape: .awayOnly) == [.overview, .day])
        #expect(ActivitySection.shown(for: .week, shape: .awayOnly) == [.overview])
        #expect(!ActivitySection.shown(for: .today).contains(.projects))
        #expect(ActivitySection.shown(for: .today, hasProjects: true).suffix(2) == [.projects, .sessions])
    }

    @Test func theLastSectionCanStaySelectedEvenWhenItsHeaderCannotReachTheTop() {
        let tracker = ActivitySectionTracker()
        tracker.order = [.overview, .apps, .projects, .sessions]
        tracker.choose(.sessions)
        tracker.update(.apps, top: 40)
        tracker.update(.sessions, top: 540)
        #expect(tracker.active == .sessions)
        tracker.resumeTracking()
        #expect(tracker.active == .apps)
        tracker.choose(.projects)
        tracker.order = [.overview, .apps, .sessions]
        #expect(tracker.active == .apps)
    }

    @Test func independentlyReusesAndReleasesActivity() throws {
        _ = NSApplication.shared
        let model = NidusModel()
        let settings = SettingsWindowController()
        settings.model = model
        defer {
            settings.activity.window?.close()
            settings.window?.close()
        }
        let window = try #require(settings.showOffscreen(page: ActivityDestination.overviewID))
        #expect(settings.window == nil)
        #expect(window.styleMask.contains(.resizable))
        let preferences = try #require(settings.showOffscreen(page: SettingsTab.activity.pageID))
        #expect(window !== preferences)
        #expect(NidusModel.onlySettingsIsShowing([window]))
        #expect(NidusModel.onlySettingsIsShowing([window, preferences]))
        #expect(!NidusModel.onlySettingsIsShowing([window, preferences, NSPanel()]))
        let review = settings.showOffscreen(page: NidusModel.workReviewPageID)
        #expect(review === window)
        #expect(settings.activity.navigation.path == [.review])
        func command(_ key: String, code: UInt16) throws -> NSEvent {
            try #require(NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: .command, timestamp: 0,
                                          windowNumber: window.windowNumber, context: nil, characters: key,
                                          charactersIgnoringModifiers: key, isARepeat: false, keyCode: code))
        }
        let find = try command("f", code: 3)
        #expect(window.performKeyEquivalent(with: find))
        #expect(settings.activity.navigation.path == [.review, .search])
        let close = try command("w", code: 13)
        #expect(window.performKeyEquivalent(with: close))
        #expect(window.contentViewController == nil)
        #expect(settings.activity.window == nil)
        #expect(settings.activity.navigation.path.isEmpty)
        #expect(settings.window === preferences)
        let reopened = try #require(settings.showOffscreen(page: ActivityDestination.overviewID))
        #expect(reopened !== window)
    }
}
