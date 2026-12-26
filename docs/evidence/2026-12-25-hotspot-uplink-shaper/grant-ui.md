# Direct toggle, Wi-Fi name fill and Touch ID status

2026-12-26 • Window 2

## Behavior

- Left-clicking the shaper badge toggles the current manual profile or stops the active session. A pending click, an in-flight operation or a busy editor blocks repeated clicks. Right-click → More → Hotspot Shaper opens presets and advanced settings. The hover hint describes both paths. This replaces the earlier quick menu documented in [Phase 2](phase2.md).
- **Current Wi-Fi** fills the first blank or whitespace-only name, or appends a rule when none is empty. **Current** beside a rule edits that rule alone. Both preserve significant spaces, the automatic switch, rates and MTU values. Missing permission directs the user to Wi-Fi Access. Disconnected, redacted or otherwise invalid names produce a notice and preserve the draft.
- The status card explains first setup, renewal after an app change, ready authorization and unavailability. It shows **Revoke Touch ID** only for a ready grant. Passive grant inspection runs at launch, when the editor opens and following changes, outside the statistics loop. Invalid or unavailable grant errors suppress automatic authorization retries until an explicit action.
- Revocation persists the disabled automatic switch before the backend stops the worker and attempts removal. The saved rules and unrelated draft fields remain intact. In-memory session rate changes do not overwrite saved preferences. The coordinator rereads both the session and grant after success, failure and cancellation. If removal is cancelled, automatic rules stay off and a still-installed grant remains visible.

## Validation

The focused rerun passed eight AppKit tests and thirteen coordinator tests. Coverage includes a held enable operation, immediate double-clicks, both fill targets, access and data errors, compact sizing, grant refresh timing, revocation outcomes, persistence and suppression of automatic retry. The settings controls use fake Wi-Fi and backend callbacks. All render windows remained offscreen.

The reference renderer produced 88 PNGs. The 40 editor views cover English and Chinese, light and dark appearances, 380 and 520 points, and five combinations of session and grant state. The off view shows first setup. Active and cancelled views show the ready grant and revoke button. The remaining views show renewal or unavailable guidance. Compared to the preceding set, 24 editor images changed and 16 were added. All 40 were visually reviewed. The other 48 files are byte-identical. Repeating the render produced identical files.

```sh
swift format --in-place --recursive Package.swift Sources Tests
FTOP_RENDER_DIR="$PWD/docs/evidence/2026-12-25-hotspot-uplink-shaper/references" swift test --filter writeShaperReferences
scripts/check.sh
```

The main worktree used the temporary SwiftBuild environment from Phase 1. No changes were made to the system toolchain, the gate, the grant backend or the setuid helper.

Strict format and the warnings-as-errors build passed. The first test run reported 401 tests in 51 suites. The second invocation was silent and passed. The unmodified gate exited 0. Its complete output follows, including the passing tests whose names contain `failed`.

```text
== format
== build
[89 / 91] FtopApp-product
[91 / 93] FtopApp-product
Build complete! (6.16秒)
== test
◇ Test failedAuthorizationCanRetryAndInFlightAuthorizationKeepsItsGuard() started.
◇ Test failedCurrentLookupAndCancelledRevocationPreserveOtherDraftEdits() started.
✔ Test failedAuthorizationCanRetryAndInFlightAuthorizationKeepsItsGuard() passed after 117.154 seconds.
✔ Test failedCurrentLookupAndCancelledRevocationPreserveOtherDraftEdits() passed after 117.256 seconds.
✔ Test run with 105 tests in 20 suites passed after 117.351 seconds.
◇ Test failedRereadAfterApplyLeavesAnExplicitUnknownResult() started.
◇ Test failedRegistrationStillReadsTheCurrentStateWithoutNativeAccess() started.
✔ Test failedRereadAfterApplyLeavesAnExplicitUnknownResult() passed after 0.007 seconds.
✔ Test failedRegistrationStillReadsTheCurrentStateWithoutNativeAccess() passed after 0.008 seconds.
✔ Test run with 133 tests in 12 suites passed after 0.019 seconds.
◇ Test failedWritesStillBlockWithoutSpendingAllFiveAttempts() started.
✔ Test failedWritesStillBlockWithoutSpendingAllFiveAttempts() passed after 0.003 seconds.
✔ Test run with 95 tests in 15 suites passed after 0.009 seconds.
◇ Test failedSaveDoesNotAdvanceTheAppliedConfigOrReplaceSavedRules() started.
✔ Test failedSaveDoesNotAdvanceTheAppliedConfigOrReplaceSavedRules() passed after 0.038 seconds.
✔ Test run with 53 tests in 2 suites passed after 0.138 seconds.
✔ Test run with 15 tests in 2 suites passed after 0.001 seconds.
check passed
```

## Owner verification

The tests used no real administrator or biometric prompts and wrote no network or grant settings. Actual signed-app setup, device authentication and fallback, access to a live SSID, live traffic and revocation still need an owner session. No installed app was launched or replaced.

## Inventory

Paths are relative to the repository root.

### Source, tests and documentation (11)

- `Sources/FtopApp/main.swift`
- `Sources/FtopApp/UplinkShaperCoordinator.swift`
- `Sources/FtopUI/UplinkShaperPanel.swift`
- `Sources/FtopUI/UplinkShaperContent.swift`
- `Sources/FtopUI/UplinkShaperPresentation.swift`
- `Tests/FtopAppTests/UplinkShaperCoordinatorTests.swift`
- `Tests/FtopUITests/UplinkShaperUITests.swift`
- `Tests/FtopUITests/RenderTests.swift`
- `docs/plans/2026-12-25-hotspot-uplink-shaper.md`
- `docs/progress/2026-12-26.md`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/grant-ui.md`

### Updated and new editor PNGs (40)

- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-dark-active-380.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-dark-active-520.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-dark-authorizationCancelled-380.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-dark-authorizationCancelled-520.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-dark-needsUpdate-380.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-dark-needsUpdate-520.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-dark-off-380.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-dark-off-520.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-dark-unavailable-380.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-dark-unavailable-520.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-light-active-380.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-light-active-520.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-light-authorizationCancelled-380.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-light-authorizationCancelled-520.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-light-needsUpdate-380.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-light-needsUpdate-520.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-light-off-380.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-light-off-520.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-light-unavailable-380.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-en-light-unavailable-520.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-dark-active-380.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-dark-active-520.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-dark-authorizationCancelled-380.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-dark-authorizationCancelled-520.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-dark-needsUpdate-380.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-dark-needsUpdate-520.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-dark-off-380.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-dark-off-520.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-dark-unavailable-380.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-dark-unavailable-520.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-light-active-380.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-light-active-520.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-light-authorizationCancelled-380.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-light-authorizationCancelled-520.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-light-needsUpdate-380.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-light-needsUpdate-520.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-light-off-380.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-light-off-520.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-light-unavailable-380.png`
- `docs/evidence/2026-12-25-hotspot-uplink-shaper/references/shaper-zh-light-unavailable-520.png`

### Regenerated PNGs with unchanged contents (48)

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
