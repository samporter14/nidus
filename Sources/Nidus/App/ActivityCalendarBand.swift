//
//  ActivityCalendarBand.swift
//  Nidus
//
//  The calendar's events as a thin band over the Activity day ribbon, on the
//  ribbon's own clock. The view takes events as values, so renders and tests
//  never touch EventKit. The page reads them (CalendarBandLoader's rules in
//  `FocusActivityPage`), keeps them only in its own state until the window
//  closes or the calendar changes, and never writes them anywhere.
//

import Combine
import EventKit
import SwiftUI

/// What the band slot above the ribbon shows.
enum CalendarBandState {
    /// Nothing: the band is off, refused, or not loaded yet.
    case hidden
    case events([CalendarBandItem])
    /// Never asked: one small button that runs the Allow Calendar Access flow.
    case allow(() -> Void)
}

/// The band's rows and the pointer hit-testing for them.
struct ActivityCalendarBandStrip: View {
    let ribbon: ActivityRibbon
    let items: [CalendarBandItem]
    /// Reports the event under the pointer (nil: none) with the pointer, in the named space.
    let hover: (CalendarBandItem?, CGPoint?) -> Void
    let space: String

    static let rowHeight: CGFloat = 6
    static let rowGap: CGFloat = 2

    /// The band's height: one row, or two when an overlap needs the second.
    static func height(of items: [CalendarBandItem]) -> CGFloat {
        guard let last = items.map(\.row).max() else { return 0 }
        return CGFloat(last + 1) * rowHeight + CGFloat(last) * rowGap
    }

    /// The fill of an event: Free is lighter, since it doesn't take your time.
    static func fill(free: Bool) -> Color { Solanum.calendarBand.opacity(free ? 0.28 : 0.75) }

    var body: some View {
        GeometryReader { proxy in
            ForEach(items) { item in
                let x = proxy.size.width * ribbon.position(of: item.start)
                let end = proxy.size.width * ribbon.position(of: item.end)
                let width = max(3, end - x)
                RoundedRectangle(cornerRadius: 2, style: .continuous)
                    .fill(Self.fill(free: item.isFree))
                    .frame(width: width, height: Self.rowHeight)
                    .offset(x: min(x, max(0, proxy.size.width - width)),
                            y: CGFloat(item.row) * (Self.rowHeight + Self.rowGap))
                    .onContinuousHover(coordinateSpace: .named(space)) { phase in
                        switch phase {
                        case .active(let point): hover(item, point)
                        case .ended: hover(nil, nil)
                        }
                    }
                    .accessibilityElement()
                    .accessibilityLabel("Calendar, \(CalendarBand.hoverText(item))")
            }
        }
        .frame(height: Self.height(of: items))
    }
}

extension Solanum {
    /// Calendar events: a quiet slate, apart from focus's clay, the category
    /// colors and the empty track.
    static let calendarBand = Color(nsColor: NSColor(name: nil) { appearance in
        appearance.bestMatch(from: [.darkAqua, .aqua]) == .darkAqua
            ? NSColor(srgbRed: 0x93 / 255, green: 0xA4 / 255, blue: 0xBA / 255, alpha: 1)
            : NSColor(srgbRed: 0x6F / 255, green: 0x7F / 255, blue: 0x95 / 255, alpha: 1)
    })
}

/// The small button where the band would be, before access was ever asked.
struct ActivityCalendarAllowButton: View {
    let action: () -> Void

    var body: some View {
        HStack {
            Button(action: action) {
                Label("Show your calendar here", systemImage: "calendar")
                    .font(.solanum(.caption))
                    .foregroundStyle(Solanum.clayText)
            }
            .buttonStyle(.plain)
            .accessibilityHint("Asks macOS for Calendar access")
            Spacer(minLength: 0)
        }
        .frame(height: 16)
    }
}

/// Tells the Activity page when the calendar changes, so what it read is
/// read again. It holds an event store only while the page asks it to watch,
/// because EventKit posts the change to stores that exist. No polling.
@MainActor
final class CalendarChangeWatcher: ObservableObject {
    /// Counts the changes seen.
    @Published private(set) var changes = 0
    private var store: EKEventStore?
    private var token: AnyCancellable?

    var isWatching: Bool { store != nil }

    func watch(_ on: Bool) {
        guard on != isWatching else { return }
        guard on else {
            token = nil
            store = nil
            return
        }
        let store = EKEventStore()
        self.store = store
        token = NotificationCenter.default.publisher(for: .EKEventStoreChanged, object: store)
            .receive(on: DispatchQueue.main)
            .sink { [weak self] _ in MainActor.assumeIsolated { self?.changes += 1 } }
    }
}
