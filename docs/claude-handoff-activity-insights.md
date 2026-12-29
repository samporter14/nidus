# Nidus activity insights handoff for Claude

The local branch `feature/visit-dial-sweet-spots` starts from `1917958`, the merge of the Activity window and timeline work. Review it with `git diff 1917958...feature/visit-dial-sweet-spots`. The previous [window and zoom handoff](claude-handoff-activity-window.md) describes the existing layout and gestures.

This pass covers three features. Research Trail and Rediscover remain ideas for discussion, including the idea of finding a forgotten paper. There is no new browsing index, content collector or remote service.

## Correct an individual visit

In the single-day view, choose **Review visits…** or secondary-click the timeline and choose **Just This Visit…**. In **Review Work**, choose **Visits…** next to an item to see the recorded visits behind it. **Change rule** remains the broader action.

* Select one or more visits from a day. Drag across the strip for a partial visit, or adjust the start and end controls. The footer previews Work time for the day or review range.
* **Work** and **Personal** apply only to the chosen interval. Personal is neutral. **Exclude** omits the time from category totals while leaving the raw activity available for review and export. **Automatic** returns the time to the current rules. No choice changes blocking.
* The editor requires Track all day and an actual timestamped visit. The single-day editor is available with project and focus filters cleared. Session-only history, old totals without timestamps, and labels for time away keep their existing controls.
* The last action has an in-memory Undo. The recorder checks IDs, intervals and prior choices before applying the entire selection. Undo does not restore an old day file or retain private names. Clearing history clears Undo.

Start with `Core/ActivityVisit.swift`, `Core/ActivityRecorder.swift`, `App/ActivityVisitEditor.swift` and `App/ActivityWorkReviewPage.swift` under `Sources/Nidus`. An optional choice on `FocusActivitySegment` follows the normal redaction, exclusion and retention paths. No migration runs. An older binary can ignore or drop a choice when it rewrites a day. Keep the new binary for testing corrections.

Use `ActivityCategorizer.category(for:)` and `stretch.categoryKey` for timestamped activity. A permanent rule lookup by app or URL alone misses one-off corrections. `ActivityDayLog.categoryInputs` separates corrected visits from the aggregate rows on truncated days. An edit requiring more than the existing 8,192-stretch limit is refused. When fresh observations reach the limit, the oldest automatic visits fold into totals first so existing corrections can stay with the day.

## Read the Focus Dial

Choose **Focus Dial** beside **Timeline** in Activity, in the Today section of the popover, or in the desktop widget gallery. The Activity and popover choices persist independently. The desktop widget supports all three sizes.

* The outer ring and center count Work from the Work group, other categories with a Work role and labelled time away assigned to Work. The session filter and project filter still narrow the Activity view.
* Timed Work intervals are clipped to the local day and combined before summing. Work available only as totals contributes to the center without a fabricated arc. The inner ring shows session windows including pauses. It adds no minutes to Work.
* In Activity, hover for details and click a completed session to open its recap. The clock accounts for daylight saving changes. Its one-time sweep respects Reduce Motion.

See `App/ActivityFocusDial*.swift`, `App/FocusActivityPage.swift`, `App/TodayOverview.swift`, `App/WidgetBridge.swift`, `Core/WidgetSnapshot.swift` and `Widget/NidusWidget.swift`. The face and compact view compile into the widget via `Scripts/build-app.sh` as well as the app. The compact projection skips tooltip names and identifiers.

## Interpret Focus Sweet Spots

Activity and Stats show eight weeks of local timed sessions. Compare completion by local three-hour start window, planned length including extensions, or weekday. Open-ended and expired-while-away sessions are excluded. An early stop counts as incomplete. A block is counted once per session. Timer completion says nothing about whether the user finished the task.

Each group needs five sessions on three distinct dates. A highlight requires two eligible groups and a lead of at least ten percentage points. This is a display threshold. It does not establish an effect. See `Core/FocusSweetSpots.swift` and `App/FocusSweetSpotsCard.swift`.

## Performance and storage

* No additional recorder, timer or history database. The recorder keeps its existing two-minute save interval, default 90-day retention and user-selected exceptions. Accepted changes use the normal atomic day-file write. The increase in retained bytes is smaller than the bytes written when the file is replaced.
* Activity filters history by date before removing excluded apps from session copies. Rules and review rows are grouped outside timer-driven redraws. The dial cache uses the minute and session start. Sweet Spots runs off the main thread when history, date or project changes.
* The widget adds two minute masks and the Work total to the existing snapshot. One ordinary day takes 360 bytes for the masks before JSON encoding. Routine saves use the existing 15-minute throttle. Today’s corrections and session endings can refresh it sooner. WidgetKit controls the visible update time.
* In the synthetic storage test a whole-visit Personal correction added 25 bytes. A sample partial edit added 343 bytes because it split the record. Thirty partial edits followed by Undo left zero extra bytes. A full 8,192-visit day produced 749 bytes of dial JSON. The median of seven debug runs was about 5 ms for projecting the already loaded day and encoding the widget dial. This excludes disk reads, layout and rendering. See `ActivityInsightsFootprintTests`.

## Reproduce the checks

Run from the feature checkout on macOS with Xcode. The debug suite passed 2,198 tests in 307 suites. The preview command uses fictional data in an isolated environment. Check the packaged widget separately because SwiftPM does not compile the extension.

```sh
swift test --jobs 6 --no-parallel
.build/debug/Nidus --render-activity-surfaces "$(mktemp -d)" --insights-only
Scripts/build-app.sh
codesign --verify --deep --strict build/Nidus.app
```

In a running test build, correct part of a Work visit and undo it. Check the timeline, Review Work and dial, then confirm the next visit still follows its original rule. For a widget smoke test, add Focus Dial in each size, finish a session and check that the widget changes after WidgetKit refreshes it. A static preview alone cannot verify live desktop delivery.
