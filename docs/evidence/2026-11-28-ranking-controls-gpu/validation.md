# Ranking controls, hover and GPU activity — build 23

## Delivered in two stages

- Development build 22 was delivered early after 69 focused tests passed, before
  the full matrix/review. App: `~/Downloads/Ftop-dev-build22.app`. It remains available for comparison.
- The final source passed strict formatting, warnings-as-errors build and both
  333-test runs in scripts/check.sh (first final run 85.353 s; second is quiet
  and succeeded). README media was regenerated afterward; no production source
  edits followed this final gate. Final app: `~/Downloads/Ftop-build23.app`.
- ZIP: `~/Downloads/Ftop-0.2.6-build.23-arm64.zip` (1943931 bytes).
- ZIP SHA-256: `6d53c37d4a087bd351fe85fad12eef147b12080c3600df4fe0aed95c40018a6f`.
- FtopPanel SHA-256: `11e24fd64b4beb5d0bed38cb78442e60a2364fb097df2b1cb0faafc1473e697b`.
- Strict deep code-signature checks passed for the built, extracted and delivered
  bundles. ZIP contents and file modes round-tripped identically. The helper is
  not setuid. This local artifact is ad hoc signed, not notarized.

## What was verified

- Five metric controls in every list form, including empty/loading/unavailable;
  rich-strip cycling, hit/hover regions, fixed geometry and existing row caps.
- Native NSTextFieldCell measurement preserves complete CPU/Chinese labels and
  long GPU descriptions. Short/long adjacent changes, pixel-aligned frames,
  screen-edge wrapping and hidden-parent protection passed offscreen checks.
- GPU first observations, stable real zero, resets, array changes, disappearing
  clients, PID reuse, clock gaps, unavailable readers and throttled repeated reads.
- Different clients are differenced before PID totals; all observed identifiable
  helpers participate in app folding, including unknown helpers, so a known partial
  subtotal cannot masquerade as a complete app value. GPU values never borrow CPU.
- Independent GPU ranking, old Codable defaults, values over 100, stale-value
  clearing, GPU-only card placeholders and no cross-snapshot bare-PID joins.
- GPU demand includes only real ranking compositions and visible enabled panels;
  tiny/statistics-only forms stop it, while list/rich-strip return establishes a
  new baseline. Both pointer-resize handlers and command resizing reconcile demand.
- Existing hardware, DNS mock safety, CPU/memory/network rankings, network departure
  grace, narrow tall sizing and ordering regressions all passed the full gate.

## Visual evidence

Generated 307 references: 195 existing panel/control/network compositions, 100
selector combinations (five forms, five metrics, two languages and appearances),
and 12 GPU-card/CPU-tip/GPU-tip detail images. Inspected narrow/tall and wide forms,
rich strips, the fifth GPU control, the separate GPU card metric, complete CPU text
and wrapped full GPU scope. Detail images use the actual hidden AppKit view/cell
renderer with fixtures, not a screen capture or UI automation.

The owner requested manual software testing. No CUA or native application control,
installation, production app launch, real DNS change or permission prompt was used.
Real pointer-hover/click behavior, resize/reopen and GPU workloads in the owner's
apps remain manual integration checks. Full running-app CPU/memory was not measured;
only read-only collector cost was measured below.

## GPU source evidence and limits

The public IOKit API reads undocumented AGX client properties. The controlled unit
probe used about 0.0351 s of GPU work and observed 33,901,875 driver ticks (~0.0339 s
if nanoseconds). The ratio to Metal timing was ~0.966, supporting nanosecond units
on this Mac, not exact equality of scopes. Public [Metal GPU timing documentation](https://developer.apple.com/documentation/metal/mtlcommandbuffer/gpuendtime)
provides the comparison time base.

Forty prototype native scans averaged 1.42 ms (p95 2.36 ms, max 4.52 ms). A new Swift
provider read-only smoke transitioned loading→available, with 41 rows, 25 mapped
apps and four active entries; a sampled provider call took ~3.38 ms. These are
collector probe figures, not final whole-app performance promises.

Counters can omit APIs, apps or short-lived clients and can publish late. GPU rates
are execution-time per wall second; overlapping work can exceed 100 and totals are
not a partition of global GPU utilization. Record arrays lack stable identifiers;
length changes/backward counters reset baselines, but undocumented schema/order
changes cannot be guaranteed detectable. Kernel identity failures stay unknown.
Owner records are bounded at 8192 even on registry failures; hitting this extreme
limit reports unavailable and requires restart, never an unbounded cache.

No sudo, helper reinstall, shell collector, extra timer/thread or GPU work is used
in normal collection. The tiny Metal calibration was a bounded standalone probe;
tests use injected counters. Existing user config, DNS rules and old Apps were
preserved; no Git push or Release publication was performed.
