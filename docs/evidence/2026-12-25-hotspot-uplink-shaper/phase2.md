# Hotspot Uplink Shaper • Phase 2

## App and UI

The optional `shaper` module defaults to visible for existing settings. Hiding the badge has no effect on active shaping or Wi-Fi rules. Column and corner forms pair the ceiling-arrow toggle with DNS above stacked rankings. The hit rectangle reserves the widest supported rate, including `1000M`. Plain, rich, vertical and micro forms keep an icon with a clickable target and a bilingual detail chip. The main panel uses its existing Scene and canvas. The size sweep exposed a one-point rounding error in long strips, fixed by comparing the measured size against the exact available bounds.

Left-click opens an AppKit menu at the release point. The menu reports status, toggles the session, offers 2.0, 3.5 and 10.0 Mbps, and opens the same settings window as More. Pointer movement still uses the existing drag threshold. The advanced editor keeps its footer visible, measures wrapped labels at the available width, scrolls the form as rules grow, and preserves drafts through errors and refreshes. While active, presets and rate edits call `updateBandwidth` and keep the current session. The slider coalesces changes during a write. Save & Apply persists the validated configuration. Unsaved rate changes are session-local. A draft associated with an earlier hotspot cannot live-adjust a different matched network.

`WiFiEventSource` owns the single `DNSWiFiMonitor` used by both coordinators. Independent observers start native monitoring on the first subscription and stop on the last. Both receive SSID, BSSID, power, link, wake and SystemConfiguration hints. The shaper debounces events, checks access, arms opted-in rules and rereads Wi-Fi after authorization. The worker receives no SSID. The coordinator retains the requested interface, including `auto`, across status reads and rate changes. A manual stop suppresses the current association. Cancellation suppresses further automatic authorization until an explicit retry.

An unconfigured launch makes one passive status read. Saved state that cannot be verified is shown with a recovery instruction. Save & Apply can request reconciliation. A corrupt configuration remains intact until explicit replacement. Opening the settings window starts a task that refreshes statistics every 1.5 seconds. Closing cancels it, and late reads cannot overwrite a newer mutation. The updater waits while the editor is shown or an operation is busy. App termination waits up to eight seconds for backend shutdown, with the worker's existing parent-exit and socket-close cleanup as fallback.

## Verification

All shaper tests used injected offline Wi-Fi, authorization and backend fixtures, including the shared DNS observer and native menu actions. The offscreen renderer ordered no windows. The focused rerun passed seven UI/DNS tests and nine coordinator tests. The first full run exposed an obsolete eight-row assertion in the DNS test. It now measures the actual number of settings rows and verifies the shaper action directly follows DNS.

The 72 native PNGs cover 44 panel views, four control views and 24 editor views. All were inspected. Regenerating them after the final edits produced identical SHA-256 hashes. The panel requests in points were micro 96×32, plain 400×30, rich 1400×30, vertical 105×360, small 270×195, narrow 250×434, tall 258×650, compact 480×260, full 300×420, wide 1000×435 and large 1400×800. Each PNG uses the size chosen by the layout. Editor widths are 380 and 520 points.

```sh
FTOP_RENDER_DIR="$PWD/docs/evidence/2026-12-25-hotspot-uplink-shaper/references" swift test --filter writeShaperReferences
scripts/check.sh
```

The unmodified gate ran in the main worktree with the Phase 1 temporary SwiftBuild environment. Neither the toolchain nor the gate or setuid helper source was changed.

Strict formatting and the warnings-as-errors build passed. The first test run reported 386 tests in 50 suites. The second invocation runs the same suite with both streams redirected to /dev/null. It succeeded, as confirmed by the final `check passed` line and gate exit code 0. The gate also prints passing tests with the substring `failed` in their names. Complete gate output follows.

```text
== format
== build
[86 / 89] ftop-product
[90 / 92] FtopApp-product
Build complete! (4.07秒)
== test
◇ Test failedAuthorizationCanRetryAndInFlightAuthorizationKeepsItsGuard() started.
✔ Test failedAuthorizationCanRetryAndInFlightAuthorizationKeepsItsGuard() passed after 97.649 seconds.
✔ Test run with 102 tests in 20 suites passed after 97.674 seconds.
◇ Test failedRereadAfterApplyLeavesAnExplicitUnknownResult() started.
◇ Test failedRegistrationStillReadsTheCurrentStateWithoutNativeAccess() started.
✔ Test failedRereadAfterApplyLeavesAnExplicitUnknownResult() passed after 0.007 seconds.
✔ Test failedRegistrationStillReadsTheCurrentStateWithoutNativeAccess() passed after 0.007 seconds.
✔ Test run with 125 tests in 11 suites passed after 0.010 seconds.
◇ Test failedWritesStillBlockWithoutSpendingAllFiveAttempts() started.
✔ Test failedWritesStillBlockWithoutSpendingAllFiveAttempts() passed after 0.002 seconds.
✔ Test run with 95 tests in 15 suites passed after 0.008 seconds.
◇ Test failedSaveDoesNotAdvanceTheAppliedConfigOrReplaceSavedRules() started.
✔ Test failedSaveDoesNotAdvanceTheAppliedConfigOrReplaceSavedRules() passed after 0.120 seconds.
✔ Test run with 49 tests in 2 suites passed after 0.184 seconds.
✔ Test run with 15 tests in 2 suites passed after 0.001 seconds.
check passed
```

## Scope still requiring the owner's Mac

No administrator dialog, real traffic mutation, production app launch, installation or desktop interaction was attempted. Live resizing, real CoreWLAN and location permission transitions, performance measurement with the running panel, traffic shaping, queue counters and privileged restoration on a hotspot remain unverified. Phase 3 handles the local development bundle and owner testing.

## File inventory

All paths are relative to the repository root. Phase 1 changes are excluded.

### Changed (17)

- `Sources/FtopApp/DNSWiFiRulesCoordinator.swift`
- `Sources/FtopApp/main.swift`
- `Sources/FtopCore/Config.swift`
- `Sources/FtopUI/ControlPanel.swift`
- `Sources/FtopUI/DNSWiFiRulesPanel.swift`
- `Sources/FtopUI/Glyphs.swift`
- `Sources/FtopUI/PanelCanvas.swift`
- `Sources/FtopUI/PanelModel.swift`
- `Sources/FtopUI/Scene.swift`
- `Sources/FtopUI/SceneBuilder.swift`
- `Sources/FtopUI/Theme.swift`
- `Tests/FtopCoreTests/CoreTests.swift`
- `Tests/FtopUITests/ColumnsAndStripPowerTests.swift`
- `Tests/FtopUITests/ControlPanelLayoutTests.swift`
- `Tests/FtopUITests/DNSDetailsTests.swift`
- `Tests/FtopUITests/FitSweepTests.swift`
- `Tests/FtopUITests/RenderTests.swift`

### Added (9)

- `Sources/FtopApp/UplinkShaperCoordinator.swift`
- `Sources/FtopApp/WiFiEventSource.swift`
- `Sources/FtopUI/UplinkShaperContent.swift`
- `Sources/FtopUI/UplinkShaperPanel.swift`
- `Sources/FtopUI/UplinkShaperPresentation.swift`
- `Tests/FtopAppTests/UplinkShaperCoordinatorTests.swift`
- `Tests/FtopUITests/UplinkShaperUITests.swift`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/phase2.md`
- `docs/progress/2026-12-25.md`

### Generated PNGs (72)

- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/control-en-dark.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/control-en-light.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/control-zh-dark.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/control-zh-light.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-compact-dark-active.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-compact-dark-off.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-compact-light-active.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-compact-light-off.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-full-dark-active.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-full-dark-off.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-full-light-active.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-full-light-off.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-large-dark-active.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-large-dark-off.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-large-light-active.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-large-light-off.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-micro-dark-active.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-micro-dark-off.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-micro-light-active.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-micro-light-off.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-narrow-dark-active.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-narrow-dark-off.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-narrow-light-active.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-narrow-light-off.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-plain-dark-active.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-plain-dark-off.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-plain-light-active.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-plain-light-off.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-rich-dark-active.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-rich-dark-off.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-rich-light-active.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-rich-light-off.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-small-dark-active.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-small-dark-off.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-small-light-active.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-small-light-off.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-tall-dark-active.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-tall-dark-off.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-tall-light-active.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-tall-light-off.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-vertical-dark-active.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-vertical-dark-off.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-vertical-light-active.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-vertical-light-off.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-wide-dark-active.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-wide-dark-off.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-wide-light-active.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-wide-light-off.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-dark-active-380.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-dark-active-520.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-dark-authorizationCancelled-380.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-dark-authorizationCancelled-520.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-dark-off-380.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-dark-off-520.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-light-active-380.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-light-active-520.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-light-authorizationCancelled-380.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-light-authorizationCancelled-520.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-light-off-380.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-light-off-520.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-dark-active-380.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-dark-active-520.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-dark-authorizationCancelled-380.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-dark-authorizationCancelled-520.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-dark-off-380.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-dark-off-520.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-light-active-380.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-light-active-520.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-light-authorizationCancelled-380.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-light-authorizationCancelled-520.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-light-off-380.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-light-off-520.png`
