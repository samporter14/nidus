# Flip clock in the menu bar (0.8.2): build notes

2026-12-10, on Sam's Mac (load ~40 and falling; one build/test process at a time, `nice -n 10`, `-j 4`).

## Build and tests
- The app target compiled as written (the Linux-written code needed no source fixes).
- One test didn't compile: `#expect(frames.allSatisfy(\.isTemplate))`: the #expect macro wraps the call in a throwing closure, and a key path argument to a `rethrows` function then reads as "can throw". Now `allSatisfy { $0.isTemplate }`.
- FlipClockTests + MenuBarStyleTests: 24 tests pass. Full suite: 2016 tests in 275 suites pass.

## Look (renders: ~/Downloads/nidus-0.8.2-renders)
Checked every strip on light, dark, wallpaper and highlighted bars, and the flip frames at 4x.
- Changed: "min" now sits on the digits' baseline (it centred its own cap height, so it rode ~0.5 pt high); 2 pt between tiles (was 1.5); digit x snapped to the half-point grid so 1x screens stay crisp.
- Kept: 11 x 16 pt tiles, radius 3, fill alpha 0.18, 12.5 pt semibold digits, 1 pt clear seam, "min" at 0.7. They read as a quiet native control on all four bars; vertical centring is right.
- Flip: old top folds down, edge-on at the midpoint (new top above old bottom, as a real split-flap), then the new bottom falls. Reads correctly.
- Paused (0.4) on the dark bar: the tile fill nearly vanishes, digits still legible. Intentional faintness; worth a look on the real bar.

## Cost
- FLIPCLOCK-COST (render mode, 50 runs): still face 0.07 ms at 2x; two-digit flip, all 8 frames at 2x, 1.2 ms. (In the test run under load: 2.8-4.2 ms per flip.)
- Flip mode: one face change a minute -> 8 frame images over 0.3 s, then the settled image: ~9 images a minute, ~540 an hour, and nothing between minutes (the per-second tick compares faces and returns). The hidden brain is left alone.
- Brain: a 1 s linear Core Animation fill every second, i.e. continuous compositing for the whole session (~3600 animations an hour).
- Not measurable without running the real app in a session: WindowServer/status-item redraw cost per button.image set, real energy impact, how the template tint looks in Increase Contrast and on a real wallpaper-tinted bar, and the flip timer's smoothness under load.
