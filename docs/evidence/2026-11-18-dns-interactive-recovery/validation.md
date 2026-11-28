# Build 20 validation

## Result

- Final `scripts/check.sh`: strict Swift formatting, warnings-as-errors build,
  all 290 tests passed twice. First run: 87.036 s; the gate's second run is quiet
  and exited successfully. No source edits followed this final gate.
- 40 coordinator cases, 9 pure interaction-state cases, native fake-backend
  transaction tests and rules-window fitting/render tests are included.
- `git diff --check` passed. Only the existing 350 ms notification debounce sleeps;
  the new interaction monitor has no timer, polling loop or sample-path work.

## Focused scenarios

- Sleep/dark wake never infer interaction from a lit display. Known lock survives
  wake, session-active and app-active callbacks until unlock or a real user action.
- Lock during session release cannot open a subsequent authorization request.
- Interrupted administrator grants are discarded. The next request reads and
  matches the current Wi-Fi, physical service, identity and DNS anew.
- Hotspot-to-company changes during authorization use fresh exact/default rules;
  changed DNS/service become new baselines. Already matching DNS needs no write.
- A missing service after unlock/authorization waits for a later native readiness
  hint without creating a permanent failure. Repeated hints coalesce.
- Explicit cancellation, including cancellation while locked, survives unlock and
  duplicate callbacks until Save & Apply. A matching value is shown accurately
  with the remaining cancellation explained.
- Saved/unknown transaction results remain stopped across sleep/unlock, including
  defensive impossible authorization-backend results and changed connections.
- Task/shutdown cancellation, native checkpoints, complete-field preservation,
  post-write verification and the sixth-external-override stop remain covered.

## UI evidence

Generated 68 rules-window references and 165 panel/control/network references.
Inspected waiting and cancellation in compact/wide, English/Chinese and light/dark
variants. Inspected 270x150 small, 90x330 narrow, 400x30 wide-strip and 1400x800
large main-panel references. Text fits; existing scroll/fitting geometry remains.
The production panel was not launched or dragged: this change adds status content
and event handling only, with no main-panel layout change.

## Artifact

- Version: 0.2.6, build 20, Apple Silicon.
- App: `~/Downloads/Ftop.app`.
- ZIP: `~/Downloads/Ftop-0.2.6-build.20-arm64.zip` (1848717 bytes).
- ZIP SHA-256: `0e08392649599a7da5228567ef3a33973f77beb733e0c84998a1ad119f84991a`.
- FtopPanel SHA-256: `f94201ced57618a7330d36eee27b66916c9ad019ea9ebb8cbc2edf543f11b0cb`.
- Deep strict code-signature verification passed for the source bundle, extracted
  ZIP and delivered bundle. This personal artifact is ad hoc signed, not notarized.
- ZIP extraction round trip and delivered app contents/file modes matched the
  source bundle. The helper is not setuid. Existing build 19 was preserved under
  `build/previous/before-build20-qd8edtvw/Ftop.app` before assembling build 20.

## Integration limits

No real sleep/lock, native authorization dialog, hotspot/company Wi-Fi switch or
DNS write was performed. No app was installed/launched and nothing was published.
The automated tests use injected read/write/authorization/interaction fixtures.

macOS has no public lock-state key used here. Distributed lock/unlock names are
compatibility hints; delivery on macOS 27 remains unverified. If an unlock hint
is missed, the monitor stays conservative until a real Ftop user action (Save &
Apply can recover). Background launch without interaction evidence also waits.
Service recovery depends on native hints; there is no polling fallback if macOS
omits those notifications. Real credential timeout/dialog timing and notification
ordering require a later authorized integration test on the target networks.
