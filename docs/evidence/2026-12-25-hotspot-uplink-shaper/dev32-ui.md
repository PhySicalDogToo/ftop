# dev32 · Main panel rate controls

The arrow toggles shaping. The value opens a 244 pt rate editor. The smallest panel and strips keep only the arrow. Detailed, multi-column and memory-list layouts show a slider when the statistics column reaches 170 scaled points. DNS then has its own row. The slider adds no canvas subviews.

All three controls use the same 0.2–1000 Mbps curve. The thumb follows the selected limit. The inline value shows the worker rate when available. The app serializes updates, replaces pending previews and preserves each release, preset and Enter commit.

## Checks

The unmodified `scripts/check.sh` exited 0 with the local SwiftBuild environment from `/private/tmp/ftop-phase1.67o2TB`. Strict format lint, warnings-as-errors compilation and both test invocations passed. The first run reported 443 tests in 52 suites, including 14 opt-in render and demo tests skipped by default. The script suppresses the second run’s output.

```text
== format
== build
Build complete! (4.35秒)
== test
✔ Test run with 108 tests in 20 suites passed after 284.363 seconds.
✔ Test run with 148 tests in 12 suites passed after 0.204 seconds.
✔ Test run with 99 tests in 15 suites passed after 0.020 seconds.
✔ Test run with 73 tests in 3 suites passed after 1.404 seconds.
✔ Test run with 15 tests in 2 suites passed after 0.001 seconds.
check passed
```

- The focused runs passed 11 UI tests and 2 queue tests. They exercised split targets, offscreen AppKit pointer events, clamping, release without movement, input validation, retained drafts, delayed writes and cancellation. The broader layout run passed 32 tests across 5 suites.
- `FTOP_RENDER_DIR="$PWD/docs/evidence/2026-12-25-hotspot-uplink-shaper/references" swift test --filter writeShaperReferences` passed. All 100 PNGs matched a second independent render byte for byte.
- Inspected 48 main panels, 8 floating editors, 40 settings editors and 4 control panels in light and dark appearances. Small and normal (`full`) layouts kept the value beside the toggle. Wide, large and detailed layouts kept the thumb and value clear of DNS and process rows. Both popover languages fit with distinct preset selection and aligned fields. No clipping or overlap was visible.
- Verification was offscreen. Live window resizing, keyboard focus and dismissal across apps, hardware authorization, network effects and `scripts/perf.sh` remain unverified. This stage did not package or launch an app.

## Files changed in Stage 2

```text
Sources/FtopApp/ShaperRateQueue.swift
Sources/FtopApp/UplinkShaperCoordinator.swift
Sources/FtopApp/main.swift
Sources/FtopUI/ControlPanel.swift
Sources/FtopUI/PanelCanvas.swift
Sources/FtopUI/Scene.swift
Sources/FtopUI/SceneBuilder.swift
Sources/FtopUI/ShaperRatePopover.swift
Sources/FtopUI/Theme.swift
Sources/FtopUI/UplinkShaperContent.swift
Sources/FtopUI/UplinkShaperPresentation.swift
Tests/FtopAppTests/ShaperRateQueueTests.swift
Tests/FtopUITests/FitSweepTests.swift
Tests/FtopUITests/RenderTests.swift
Tests/FtopUITests/UplinkShaperUITests.swift
docs/evidence/2026-12-25-hotspot-uplink-shaper/dev32-ui.md
docs/plans/2026-12-25-hotspot-uplink-shaper.md
docs/progress/2026-12-26.md
```

<details>
<summary>68 inspected PNGs with new or changed content (12 new, 56 updated)</summary>

```text
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-compact-dark-active.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-compact-dark-off.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-compact-light-active.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-compact-light-off.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-detailed-dark-active.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-detailed-dark-off.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-detailed-light-active.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-detailed-light-off.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-full-dark-active.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-full-dark-off.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-full-light-active.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-full-light-off.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-large-dark-active.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-large-dark-off.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-large-light-active.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-large-light-off.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-wide-dark-active.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-wide-dark-off.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-wide-light-active.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-wide-light-off.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/rate-popover-en-dark-active.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/rate-popover-en-dark-off.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/rate-popover-en-light-active.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/rate-popover-en-light-off.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/rate-popover-zh-dark-active.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/rate-popover-zh-dark-off.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/rate-popover-zh-light-active.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/rate-popover-zh-light-off.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-dark-active-380.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-dark-active-520.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-dark-authorizationCancelled-380.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-dark-authorizationCancelled-520.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-dark-needsUpdate-380.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-dark-needsUpdate-520.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-dark-off-380.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-dark-off-520.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-dark-unavailable-380.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-dark-unavailable-520.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-light-active-380.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-light-active-520.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-light-authorizationCancelled-380.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-light-authorizationCancelled-520.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-light-needsUpdate-380.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-light-needsUpdate-520.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-light-off-380.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-light-off-520.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-light-unavailable-380.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-light-unavailable-520.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-dark-active-380.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-dark-active-520.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-dark-authorizationCancelled-380.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-dark-authorizationCancelled-520.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-dark-needsUpdate-380.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-dark-needsUpdate-520.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-dark-off-380.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-dark-off-520.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-dark-unavailable-380.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-dark-unavailable-520.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-light-active-380.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-light-active-520.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-light-authorizationCancelled-380.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-light-authorizationCancelled-520.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-light-needsUpdate-380.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-light-needsUpdate-520.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-light-off-380.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-light-off-520.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-light-unavailable-380.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-light-unavailable-520.png
```

</details>

<details>
<summary>32 inspected PNGs regenerated without content changes</summary>

```text
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/control-en-dark.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/control-en-light.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/control-zh-dark.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/control-zh-light.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-micro-dark-active.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-micro-dark-off.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-micro-light-active.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-micro-light-off.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-narrow-dark-active.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-narrow-dark-off.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-narrow-light-active.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-narrow-light-off.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-plain-dark-active.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-plain-dark-off.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-plain-light-active.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-plain-light-off.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-rich-dark-active.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-rich-dark-off.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-rich-light-active.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-rich-light-off.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-small-dark-active.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-small-dark-off.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-small-light-active.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-small-light-off.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-tall-dark-active.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-tall-dark-off.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-tall-light-active.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-tall-light-off.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-vertical-dark-active.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-vertical-dark-off.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-vertical-light-active.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-vertical-light-off.png
```

</details>
