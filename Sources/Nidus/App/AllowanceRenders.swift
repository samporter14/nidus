//
//  AllowanceRenders.swift
//  Nidus
//
//  What the render runs draw for daily allowances and "Count as" on a coding
//  project (0.7.2). Each is added at the very end of its run, so no earlier
//  picture changes. The seeded day has no News or Video, so these add both
//  categories and some fictional reading and watching to today, then set the
//  allowances from what today holds: News used up and over, Video part-way,
//  however far into the day the render is made.
//

#if NIDUS_RENDERS  // debug builds only: not in the app that ships (Package.swift)

import AppKit
import SwiftUI

extension RenderSurfaces {
    /// Adds News and Video to the categories and a fictional stretch of each
    /// to today's record (news.ycombinator.com, then youtube.com), ending
    /// before now. Returns the seconds each group holds today. Demo only.
    @discardableResult
    static func seedAllowanceDay(model: NidusModel) -> (news: TimeInterval, video: TimeInterval) {
        guard Demo.isActive, let recorder = model.controller?.activityRecorder else { return (0, 0) }
        let presets = FocusCategory.presets
        for id in ["news", "video"] where !model.categories.contains(where: { $0.id == id }) {
            if let preset = presets.first(where: { $0.id == id }) { model.categories.append(preset) }
        }
        let now = Date()
        let calendar = Calendar.current
        let day = ActivityDayLog.key(for: now, calendar: calendar)
        var log = recorder.store.load(day: day) ?? ActivityDayLog(day: day)
        // Two hours back, or the start of the day if that is nearer.
        var cursor = max(calendar.startOfDay(for: now).addingTimeInterval(60), now.addingTimeInterval(-2 * 3600))
        let chrome = ("com.google.Chrome", "Google Chrome")
        for (minutes, site, title) in [(38.0, "news.ycombinator.com", "A fictional front page"),
                                       (21.0, "youtube.com", "A fictional lecture")] {
            let end = min(cursor.addingTimeInterval(minutes * 60), now.addingTimeInterval(-60))
            guard end > cursor else { break }
            log.add(FocusActivitySegment(start: cursor, end: end, appID: chrome.0, appName: chrome.1,
                                         site: site, title: title, continuity: 9_000 + Int(minutes)))
            cursor = end.addingTimeInterval(4 * 60)
        }
        recorder.store.enqueue(.write(log))
        recorder.store.flush()
        model.controller?.bumpActivityDayVersion()
        model.objectWillChange.send()
        let totals = model.activityCategorizer.totals(of: log.stretches)
        func seconds(_ id: String) -> TimeInterval { totals.first { $0.id == id }?.seconds ?? 0 }
        return (seconds("news"), seconds("video"))
    }

    /// An allowance a day has gone past (a quarter hour under it, so the row
    /// reads over), and one it is about halfway to, on the Settings grid.
    private static func usedUp(_ done: TimeInterval) -> TimeInterval {
        max(CategoryTarget.step, ((done - 60) / CategoryTarget.step).rounded(.down) * CategoryTarget.step)
    }
    private static func halfway(_ done: TimeInterval) -> TimeInterval {
        max(2 * CategoryTarget.step, (done * 2 / CategoryTarget.step).rounded(.up) * CategoryTarget.step)
    }

    private static func clearAllowances(model: NidusModel) {
        model.updateWorkGroup { $0.dailyTarget = nil }
        for id in model.categories.map(\.id) {
            model.updateCategory(id) { $0.dailyAllowance = nil; $0.dailyTarget = nil }
        }
    }

    /// Activity: the overview listing "Daily targets and allowances" (Work's
    /// target, News used up with its hourglass, Video part-way), the News
    /// editor with its allowance, then a coding project counted as Work in
    /// the Documents list and on the Count as page. Runs last: it replaces
    /// the seeded today twice.
    static func renderAllowances(model: NidusModel, in directory: URL) async {
        model.seedActivityPreview()
        let (news, video) = seedAllowanceDay(model: model)
        let work = model.activityCategorizer.totals(of: model.controller?.activityRecorder.store
            .load(day: ActivityDayLog.key(for: Date(), calendar: .current))?.stretches ?? [])
            .first { $0.id == ActivityCategorizer.workID }?.seconds ?? 0
        model.updateWorkGroup { $0.dailyTarget = max(CategoryTarget.step, (work * 1.4 / CategoryTarget.step).rounded(.up) * CategoryTarget.step) }
        model.updateCategory("news") { $0.dailyAllowance = usedUp(news) }
        model.updateCategory("video") { $0.dailyAllowance = halfway(video) }
        await shoot(FocusActivityPage(model: model), width: 640, height: 1500,
                    name: "allowance-activity-overview", in: directory)
        await shoot(FocusCategoryPage(model: model, categoryID: "news").environment(SettingsRouter()),
                    width: 640, height: 820, name: "allowance-category-editor", in: directory)
        clearAllowances(model: model)

        // Count as on a coding project: Plate Reader, open in Xcode and a
        // terminal, counts as Work although neither app is in Work.
        model.seedCodingDay()
        model.countActivity(subject: .project("Plate Reader"), name: "Plate Reader", as: .work)
        await shoot(FocusActivityPage(model: model, initialListKind: .documents), width: 640, height: 2900,
                    name: "countas-project-documents", in: directory)
        // Cut to Work: Plate Reader is there only because of the override.
        await shoot(FocusActivityPage(model: model, initialListKind: .documents,
                                      initialCategoryFilter: ActivityCategorizer.workID),
                    width: 640, height: 2900, name: "countas-project-work-filter", in: directory)
        await shoot(ActivityOverridesPage(model: model).background(Color(nsColor: .windowBackgroundColor)),
                    width: 640, height: 300, name: "countas-project-overrides", in: directory)
        model.removeActivityOverride(.project("Plate Reader"))
    }

    /// The popover's Today piece with an allowance line, alone and under a
    /// target's line.
    static func renderAllowancePopover(model: NidusModel, in directory: URL) async {
        model.runHarnessScenario("running")
        model.runHarnessScenario("idle")
        model.goalDraft = ""
        model.seedActivityPreview()
        let (news, video) = seedAllowanceDay(model: model)
        model.updateCategory("news") { $0.dailyAllowance = usedUp(news) }
        model.updateCategory("video") { $0.dailyAllowance = halfway(video) }
        await shoot(NidusPopover(model: model).background(Color(nsColor: .windowBackgroundColor)), width: 440,
                    name: "allowance-popover", in: directory)
        model.updateWorkGroup { $0.dailyTarget = 4 * 3600 }
        await shoot(NidusPopover(model: model).background(Color(nsColor: .windowBackgroundColor)), width: 440,
                    name: "allowance-popover-with-target", in: directory)
        clearAllowances(model: model)
    }

    /// The card once News reaches its allowance, light and dark.
    static func renderAllowanceCard(model: NidusModel, host: NidusHost, in directory: URL) async {
        if !model.categories.contains(where: { $0.id == "news" }),
           let news = FocusCategory.presets.first(where: { $0.id == "news" }) {
            model.categories.append(news)
        }
        model.updateCategory("news") { $0.dailyAllowance = 30 * 60 }
        let categorizer = model.activityCategorizer
        let totals = [ActivityCategoryTotal(id: "news", name: "News", symbol: "newspaper", seconds: 31 * 60, share: 1)]
        guard let progress = CategoryTargetProgress.allowanceRows(totals: totals, categorizer: categorizer).first else { return }
        if let shown = host.hud.lastRequest?.id { host.hud.dismiss(id: shown) }
        if model.presentAllowanceHUD(progress), let request = host.hud.lastRequest, request.id == NidusModel.allowanceHUDID {
            await shoot(HUDCardView(content: request.content), width: HUDPresenter.width,
                        name: "card-allowance", in: directory, padded: true)
        }
        host.hud.dismiss(id: NidusModel.allowanceHUDID)
        model.updateCategory("news") { $0.dailyAllowance = nil }
    }
}

#endif
