//
//  WidgetBridge.swift
//  Nidus
//
//  Keeps `widget.json` (WidgetSnapshot) up to date for the desktop widgets,
//  and asks WidgetKit to redraw them only when
//  it changed: at a start, a pause, an end, a new setup. The countdown is
//  drawn by the widget itself from the end time, so nothing is written
//  every second.
//
//  Today's activity is worked out away from the main actor at session end
//  and on throttled saves. Clock ticks only read what's kept.
//

import Foundation
import WidgetKit

extension WidgetSnapshot {
    /// Only Nidus Today and Focus Dial have anything new to draw.
    func differsOnlyInToday(from other: WidgetSnapshot?) -> Bool {
        guard var other, other.today != today else { return false }
        other.today = today
        return other == self
    }
}

extension NidusModel {
    @MainActor private static var lastWidget: WidgetSnapshot?

    var widgetSnapshot: WidgetSnapshot {
        var snapshot = WidgetSnapshot()
        snapshot.setups = widgetSetupCache.value(setups: setups)
        snapshot.today = widgetToday
        if let session = engine?.session {
            snapshot.goal = session.plan.goal
            snapshot.strict = session.plan.strict
            switch session.phase {
            case .running(let deadline):
                snapshot.state = .focusing
                snapshot.endsAt = session.plan.duration == nil ? nil : deadline.timeIntervalSince1970.rounded()
            case .paused(let remaining, _):
                snapshot.state = .paused
                snapshot.secondsLeft = session.plan.duration == nil ? nil : remaining.rounded()
            }
        } else if let pending = engine?.breakState {
            snapshot.state = .onBreak
            snapshot.goal = pending.plan.goal
            snapshot.endsAt = pending.endsAt.timeIntervalSince1970.rounded()
        }
        return snapshot
    }

    /// Writes the file and reloads the widgets when anything they show changed.
    func publishWidget(quitting: Bool = false) {
        guard !Demo.isActive, let directory = containerDirectory else { return }
        var snapshot = widgetSnapshot
        // What was counted today stays true after Nidus quits.
        if quitting { snapshot = WidgetSnapshot(setups: snapshot.setups, today: snapshot.today) }
        guard snapshot != Self.lastWidget else { return }
        // A finished session may be the only record when all-day tracking
        // is off. In that case there won't be a daily save to wake us up.
        if !quitting, !isActive, let state = Self.lastWidget?.state, state == .focusing || state == .paused {
            refreshWidgetToday(force: true)
        }
        let onlyToday = snapshot.differsOnlyInToday(from: Self.lastWidget)
        let previous = Self.lastWidget?.today
        Self.lastWidget = snapshot
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? data.write(to: directory.appendingPathComponent(WidgetSnapshot.fileName), options: .atomic)
        if onlyToday {
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetSnapshot.todayKind)
            if snapshot.today?.day != previous?.day || snapshot.today?.dial != previous?.dial
                || (previous?.dial == nil && snapshot.today?.work != previous?.work) {
                WidgetCenter.shared.reloadTimelines(ofKind: WidgetSnapshot.dialKind)
            }
        } else {
            WidgetCenter.shared.reloadAllTimelines()
        }
    }

    /// What the last run left, if it's about today, so that launching doesn't
    /// blank the widget until the first summary lands.
    func restoreWidgetToday(now: Date = Date()) {
        guard !Demo.isActive, let directory = containerDirectory,
              let data = try? Data(contentsOf: directory.appendingPathComponent(WidgetSnapshot.fileName)),
              let today = try? JSONDecoder().decode(WidgetSnapshot.self, from: data).today,
              today.day == WidgetToday.key(for: now) else { return }
        widgetToday = today
    }

    /// Throttle ordinary saves. Session endings and manual corrections can
    /// refresh immediately. The latest call wins if two saves overlap.
    func refreshWidgetToday(now: Date = Date(), force: Bool = false) {
        guard !Demo.isActive, let controller else { return }
        let day = WidgetToday.key(for: now)
        let source = WidgetTodayThrottle.Source(version: controller.historyClears, excluded: controller.activityExcludedApps)
        guard force || widgetTodayThrottle.isDue(day: day, source: source, now: now) else { return }
        widgetTodayThrottle.source = source
        widgetTodayTask?.cancel()
        widgetTodayTask = Task { [weak self] in
            guard !Task.isCancelled, let summary = await self?.activityToday(now: now, includeDial: true),
                  !Task.isCancelled, let self else { return }
            let today = summary.total > 0 || summary.dial != nil ? summary : nil
            // An unchanged result is still fresh. Avoid repeating the same
            // calculation on every recorder save after the interval elapses.
            widgetTodayThrottle.didWrite(day: day, at: now)
            guard today != widgetToday else { return }
            widgetToday = today
            publishWidget()
        }
    }

    /// Today as the views show it, for the widget and the Shortcuts actions.
    /// The record is read here, on the main actor, and split away from it.
    func activityToday(now: Date = Date(), includeDial: Bool = false) async -> WidgetToday {
        let calendar = Calendar.current
        guard let controller, let day = calendar.dateInterval(of: .day, for: now) else {
            return WidgetToday(day: WidgetToday.key(for: now, calendar: calendar))
        }
        let excluded = controller.activityExcludedApps
        let log = TodayOverview.todaysLog(controller.activityRecorder.today(), now: now, calendar: calendar).hiding(excluded)
        let categorizer = activityCategorizer
        // Filter dates before copying or redacting any session's activity.
        // Shortcuts need only the summary, which uses the daily record.
        let sessions: [SessionEntry] = includeDial
            ? ActivityFocusDial.overlapping(controller.history.sessions, day: day).map { $0.hiding(excluded) }
            : []
        let live: ActivityRibbon.Focus?
        if includeDial, controller.engine.isRunning, let start = controller.engine.session?.startedAt, start < now {
            live = ActivityRibbon.Focus(id: "live", sessionID: nil, start: start, end: now, name: "Focus")
        } else { live = nil }
        let worker = Task.detached(priority: .utility) {
            guard !Task.isCancelled else { return WidgetToday(day: log.day) }
            var today = ActivityTodaySummary.build(log: log, categorizer: categorizer, sessions: sessions, now: now, calendar: calendar)
            guard includeDial, !Task.isCancelled else { return today }
            today.dial = WidgetToday.Dial(TodayOverview.focusDial(log: log, sessions: sessions, live: live,
                                                                  day: day, categorizer: categorizer, calendar: calendar))
            return today
        }
        return await withTaskCancellationHandler { await worker.value } onCancel: { worker.cancel() }
    }
}
