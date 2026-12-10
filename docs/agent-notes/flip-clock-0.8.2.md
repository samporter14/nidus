# Flip clock in the menu bar (0.8.2): build notes

2026-12-10, on Sam's Mac (load ~40 and falling; one build/test process at a time, `nice -n 10`, `-j 4`).

## Build and tests
- The app target compiled as written (the Linux-written code needed no source fixes).
- One test didn't compile: `#expect(frames.allSatisfy(\.isTemplate))`: the #expect macro wraps the call in a throwing closure, and a key path argument to a `rethrows` function then reads as "can throw". Now `allSatisfy { $0.isTemplate }`.
- FlipClockTests + MenuBarStyleTests: 24 tests pass. Full suite: 2016 tests in 275 suites pass.

## Look (renders: ~/Downloads/nidus-0.8.2-renders)
Checked every strip (25min, 05min, 1h25, paused, break, sequence) on light, dark, wallpaper and highlighted bars, and the flip frames at 4x.
- Compared with the mockup Sam picked (option 3 of the "Nidus menu bar timer options" canvas: 11x16 tiles, radius 3, 17% fill, 1 px gap, 12.5 pt semibold, 1 px seam, "min" 11 pt at 0.72 inline). The code already matched it.
- Changed: "min" and the "2/3 ·" prefix now sit on the digits' baseline, as inline text does in the mockup (each centred its own cap height, so they rode ~0.5 pt off); digit x snapped to the half-point grid so 1x screens stay crisp. Tried 2 pt between tiles, went back to 1.5 (the mockup has 1 px).
- Kept: 11 x 16 pt tiles, radius 3, fill alpha 0.18, 12.5 pt semibold digits, 1 pt clear seam, "min" at 0.7. They read as a quiet native control on all four bars; vertical centring is right.
- Flip (frames viewed at 4x): old top folds down, edge-on at the midpoint (new top above old bottom, as a real split-flap), then the new bottom falls. Reads correctly. Small nit: where the cleared rectangle under the flap meets the flap's rounded corners there is a thin dark line at the flap's edge; at 1x/2x it reads as the card's edge.
- Paused (0.4) on the dark bar: the tile fill nearly vanishes, digits still legible. Intentional faintness; worth a look on the real bar.

## Cost
- FLIPCLOCK-COST times `bitmap()`, a proxy: the live path is an NSImage with a drawing handler, drawn when the status item displays. Render mode, 50 runs: still face 0.07 ms at 2x; two-digit flip, all 8 frames at 2x, 1.2 ms. (In the test run under load: 2.8-4.2 ms per flip.)
- Flip mode: one face change a minute -> 8 frame images over 0.3 s, then the settled image: ~9 images a minute, ~540 an hour, and nothing between minutes (the per-second tick compares faces and returns). The hidden brain is left alone.
- Brain: a 1 s linear Core Animation fill every second, i.e. continuous compositing for the whole session (~3600 animations an hour). From reading the code, not measured.
- Not measurable without running the real app in a session: WindowServer/status-item redraw cost per button.image set, real energy impact, how the template tint looks in Increase Contrast and on a real wallpaper-tinted bar, and the flip timer's smoothness under load.
