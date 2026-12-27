# Nidus Activity window and timeline handoff for Claude

## Start here

The local branch `feature/activity-window-zoom` contains the Activity changes (`2ebd5f6`) and incorporates Nidus 0.8.6 from `main` (`04a1feb`, build 347). The combined build is 349. Its linked checkout is `/Users/posamuel/.codex/worktrees/activity-zoom/nidus`. The main checkout is `/Users/posamuel/Documents/Default Project/nidus`. Review the branch with `git diff 04a1feb...feature/activity-window-zoom` from either checkout. Version 0.8.7 on this branch adds the polish from the review: page detail from three hours down, end labels flush with the track, an overview strip in place of the slider, and no Done on a session page that has Back.

Sam wanted Activity in its own window, a zoomable day timeline, and a way to compare alternatives to the filling brain. The brain already fills in timed sessions. The window and zoom are implemented in Swift. The extra icons are an interactive design study awaiting a choice.

## How it works

- From the menu bar choose **Activity…**. The Today popover, Stats, session links and **Open Activity** in Settings share one resizable window. Its size and position persist. At 780 points and wider, the sidebar follows the visible sections. Below that, the page uses a horizontal row. Projects appears when the current selection has project insights.
- **⌘F** searches local history. Use **Show this day** on a hit and then **Back** to return to the same search. **Review Work** shows why an item counted and lets you change a saved classification. Those choices still apply across dates. The Work rules button opens Settings. The underlying review, categorization and search features predate this branch.
- In a single day, pinch or Option-scroll over the track, or use the zoom buttons. Drag, scroll sideways, use the arrows or drag the frame on the overview strip to pan. A focused timeline accepts `+`, `-`, `←`, `→` and `0`. Fit shows the original range extended for visible calendar events. The minimum interval is five minutes. Switching dates resets the zoom. The popover keeps its compact timeline.
- With three hours or less on screen (`ActivityRibbonViewport.pageDetail`) the track uses the recorded page and document blocks before visual grouping. The legend keeps filtered daily totals. Recaps, calendar summaries and time-away edits use the full source intervals. No recording, storage, retention, permission or blocking rules changed.

## Implementation map

| Area | Files under `Sources/Nidus/App` |
| --- | --- |
| Window lifetime, routes, search focus and keyboard | `ActivityWindowController.swift`, `SettingsWindowController.swift`, `FocusSettings.swift`, `SettingsJump.swift` |
| Sidebar, compact layout and scroll tracking | `FocusActivityPage.swift`, `ActivitySectionBar.swift` |
| Settings, Review Work links, lab log sheet | `ActivitySettings.swift`, `ActivityWorkReviewPage.swift`, `ActivitySearchPage.swift` |
| Zoom bounds, gestures, controls, draw and hit testing | `ActivityRibbonZoom.swift`, `ActivityDayRibbon.swift`, `ActivityScope.swift` |
| Fictional renders | `ActivityRenders.swift`, `CalendarActivityRenders.swift`, `RenderSurfaces.swift` |

Keep the two route names distinct. `activity` is the Settings tab with Tracking, Time away and End of day. `activity:overview`, `activity:search`, `activity:work-review`, `activity:day:YYYY-MM-DD` and `activity:<UUID>` open Activity. Both windows share the `SettingsWindow` subclass so ordinary timer ticks still skip costly chart redraws. Each has its own controller and frame. Closing Activity releases its hosted views and navigation path. A history or exclusion change dismisses an open sheet recap, and the calendar cache clears when disabled or title access changes.

## Menu bar animation options

The installed release advanced from 0.8.5 to 0.8.6 while this work was in progress. Its start, completion, break and wake animations are already in this branch. The native files `FocusMenuBar.swift`, `FocusGlyph.swift`, `FocusGlyphView.swift` and `GlyphMoments.swift` match `04a1feb`. Keep those transitions when evaluating new ways to show progress during the session.

Open [the offline motion study](menu-bar-motion.html) locally. Play or scrub a simulated 25-minute session, switch appearances and inspect pause, break and reduced-motion states. The 18-pixel examples approximate the native menu bar. All four share the quiet break state from 0.8.6. The study focuses on elapsed time and omits the short start, finish and wake transitions. They do not change app preferences.

- **Brain** already fills from the bottom up. `FocusMenuBar.steadyState()` supplies progress for timed sessions and zero for an open-ended one. A pause dims it. The fill mask lives in `Sources/Nidus/Core/FocusGlyphView.swift`. Flip Clock takes over when selected.
- **Orbit** keeps the existing ribbons and adds an elapsed arc. This is the clearest alternative for reading time at a glance.
- **Bloom** opens five petals in sequence. It is the most expressive alternative.
- **Moon** grows from a crescent to a full disc for a quieter look.

If Sam chooses a new style, keep Brain as the default. Use the existing progress value and reduced-motion behavior. Check paused, break and open-ended sessions separately. A session with no planned end has no completion fraction.

## Verification and remaining checks

The combined 0.8.6 Swift suite passed with 2,167 tests in 302 suites, including seven in `ActivityRibbonZoomTests`, five in `ActivityWindowTests` and eleven existing animation tests. Tests cover zoom and pan bounds, clock-aligned ticks, overlap handling, calendar and away intervals, routes, window lifetime and the two window shortcuts. Existing unrelated test warnings remain in focus setup and filter tests.

The live Mac demo used fictional records before integrating 0.8.6. After integration, both the Activity and menu-bar renderers ran with sample data. Verified zoom buttons, horizontal dragging, earlier navigation, keyboard zoom and fit, changing coloring without losing the interval, and changing the day to reset it. Verified a recap sheet, returning from Search via Back with the original zoom, reopening the search query from a result's day, and opening Work rules in Settings then closing only Settings with ⌘W. Clicking Sessions at the bottom now keeps it selected until manual scrolling resumes. A regression test covers overlapping document labels.

To reproduce in this checkout, run the following from the repository root. The demo and render flags are debug-only and use fictional data.

```sh
swift test --jobs 6 --no-parallel
swift build --jobs 6
.build/debug/Nidus --demo activity-filled --open activity
.build/debug/Nidus --render-activity-surfaces build/Activity-previews
.build/debug/Nidus --render-virus-moments build/Menu-bar-previews
```

The local build used SwiftPM's `--disable-sandbox` option for the managed environment. The standard release command is `Scripts/build-app.sh`, followed by `codesign --verify --deep --strict build/Nidus.app`. The script assigns its build number from the Git commit count and includes the widget. It does not install the app.

Before public release, try physical trackpad pinch and Option-scroll, VoiceOver and a real multi-display frame restore. With disposable data, test hiding an app or clearing history with a recap open, changing calendar title access, and saving a lab log from each window. The live checks did not access private calendar events or clear real history.
