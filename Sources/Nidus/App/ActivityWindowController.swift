//
//  ActivityWindowController.swift
//  Nidus
//
//  Activity has its own lifetime, frame and navigation history. The plain
//  "activity" route still points to the recording controls in Settings.
//

import AppKit
import SwiftUI

enum ActivityDestination: Hashable {
    case overview, search, review, day(Date), session(UUID)

    static let overviewID = "activity:overview"

    init?(page: String) {
        switch page {
        case Self.overviewID: self = .overview
        case NidusModel.activitySearchPageID: self = .search
        case NidusModel.workReviewPageID: self = .review
        default:
            if let key = NidusModel.activityDay(fromPageID: page),
               let day = ActivitySearch.date(ofDay: key, calendar: .current) {
                self = .day(day)
            } else if page.hasPrefix("activity:"), let id = UUID(uuidString: String(page.dropFirst("activity:".count))) {
                self = .session(id)
            } else { return nil }
        }
    }

    @MainActor @ViewBuilder
    func page(model: NidusModel) -> some View {
        switch self {
        case .overview: FocusActivityPage(model: model)
        case .search: ActivitySearchPage(model: model)
        case .review: ActivityWorkReviewPage(model: model)
        case .day(let date): FocusActivityPage(model: model, initialDay: date)
        case .session(let id):
            if let entry = model.activitySessions.first(where: { $0.id == id }) {
                ActivitySessionRecap(entry: entry, showsDone: false)
            } else {
                ContentUnavailableView("Session no longer available", systemImage: "clock")
            }
        }
    }
}

@MainActor @Observable
final class ActivityNavigation {
    var path: [ActivityDestination] = []
    private(set) var searchRequest = 0

    func open(_ destination: ActivityDestination) {
        if destination == .search { searchRequest += 1 }
        if destination == .overview {
            path.removeAll()
        } else if let index = path.firstIndex(of: destination) {
            // ⌘F from a day goes back to the existing query.
            path.removeSubrange((index + 1)...)
        } else {
            path.append(destination)
        }
    }
}

private struct ActivityWindowRoot: View {
    @ObservedObject var model: NidusModel
    @Bindable var navigation: ActivityNavigation

    var body: some View {
        NavigationStack(path: $navigation.path) {
            FocusActivityPage(model: model)
                .navigationDestination(for: ActivityDestination.self) { destination in
                    destination.page(model: model)
                }
        }
        .environment(navigation)
        .tint(FocusPalette.clay)
    }
}

@MainActor
final class ActivityWindowController: NSObject, NSWindowDelegate {
    private(set) var window: SettingsWindow?
    private(set) var navigation = ActivityNavigation()
    private weak var model: NidusModel?
    private static let frameName = "Nidus Activity"

    @discardableResult
    func show(_ destination: ActivityDestination, model: NidusModel, offscreen: Bool = false) -> SettingsWindow {
        self.model = model
        navigation.open(destination)
        let window = window ?? makeWindow(model: model, remembersFrame: !offscreen)
        self.window = window
        if offscreen {
            window.placesAnywhere = true
            window.setFrameOrigin(NSPoint(x: -30000, y: -30000))
        }
        if offscreen || CaptureSurfaces.isActive {
            window.orderFrontRegardless()
        } else {
            if window.isMiniaturized { window.deminiaturize(nil) }
            NSApp.activate()
            window.makeKeyAndOrderFront(nil)
        }
        return window
    }

    private func makeWindow(model: NidusModel, remembersFrame: Bool) -> SettingsWindow {
        let hosting = NSHostingController(rootView: ActivityWindowRoot(model: model, navigation: navigation))
        hosting.sizingOptions = []
        // Share keyboard handling and the per-second redraw exemption with Settings.
        let size = NSSize(width: 960, height: 720)
        let window = SettingsWindow(contentRect: NSRect(origin: .zero, size: size),
                                    styleMask: [.titled, .closable, .miniaturizable, .resizable],
                                    backing: .buffered, defer: false)
        window.contentViewController = hosting
        window.title = "Activity"
        window.onFind = { [weak navigation] in navigation?.open(.search) }
        window.setContentSize(size)
        window.contentMinSize = NSSize(width: 570, height: 460)
        window.isReleasedWhenClosed = false
        window.delegate = self
        window.tabbingMode = .disallowed
        if remembersFrame {
            if !window.setFrameUsingName(Self.frameName) { window.center() }
            window.setFrameAutosaveName(Self.frameName)
        }
        return window
    }

    func windowWillClose(_ notification: Notification) {
        guard let closing = notification.object as? NSWindow, closing === window else { return }
        closing.contentViewController = nil
        window = nil
        navigation = ActivityNavigation()
        model?.clearPresentationCaches()
    }
}
