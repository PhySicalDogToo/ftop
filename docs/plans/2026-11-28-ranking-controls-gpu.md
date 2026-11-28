# Ranking controls, full hover text and GPU activity

Owner request: make metric switching reachable at most sizes, add GPU ranking,
and fix clipped/missing descriptions. Deliver an early development App as soon as
basic functionality is usable; the owner handles native UI verification.

## Changes

- Every visible process list reserves the same Theme-sized row of CPU, memory,
  GPU, download and upload badge switches. Empty/loading/unavailable lists retain
  the switches. Existing rich strips use the current metric badge as a cycle
  action, with current/next information; forms without a process list keep More.
- Reuse the existing Scene/layer pipeline and fixed geometry. The selector row
  consumes height before choosing how many process rows fit; no per-sample views,
  separators or data-dependent sizes. Existing user row limits still apply.
- Measure tooltip strings using the actual NSTextFieldCell, including its inset.
  Resize the window before laying out the label, recover a hidden child explicitly,
  and avoid orphan tips when the parent is hidden. Keep screen-edge wrapping and
  card suppression. Real hovering is an owner-side check.
- GPU ranking uses independent IOAccelerator descendant client counters, not CPU,
  memory or a CPU top-list subset. Clients report cumulative GPU execution time;
  difference per stable registry client and process incarnation before summing PID
  and folding apps. Missing identity, fresh/reset counters and failures stay unknown.
- Reuse the existing sampler queue/timer only while GPU ranking and processes are
  visible. No extra helper, shell collector, privilege, long-running task or timer.
  Stop/hidden/wake clear baselines; near-duplicate collects reuse the current result.
- GPU rates express driver-reported execution nanoseconds per wall second times
  100. Concurrent work can overlap; values can exceed 100. No arc or clamp implies
  a partition of the overall GPU utilization. Explain scope in the selector hover
  and process card. Other drivers, APIs or short-lived clients may be missing.
- Preserve old Codable defaults and four existing metrics. GPU gets a separate
  steady ranking, availability state and GPU-only rows never invent CPU/memory.

## Source evidence and validation

Public IOKit functions read undocumented driver properties. A bounded 35 ms Metal
command was compared with its own driver counter delta: roughly 33.9 million ticks
for 0.035 seconds supports nanosecond units on this Mac. This is an empirical unit
check, not a promise that the driver counts exactly the public command-buffer span.
Forty read-only native scans averaged 1.42 ms (p95 2.36 ms). No administrator request,
real DNS change, app control or helper installation is needed for GPU collection.

Use injected GPU counters, identities and clocks for resets/reuse/unknown/overlap,
plus selector hit regions, five metrics, cold/loading/unavailable and real text-cell
layout tests. Generate/inspect references, format and run scripts/check.sh. Do not
operate the owner's software for UI testing. Early development App goes in Downloads
before all regression and polish finish, followed by a verified final local build.

## Final hardening

- Preserve observed unknown helpers before app folding, so a partial known subtotal
  cannot stand for the whole app. Unknown rows sort after measured values.
- Use one kernel process-identity namespace; transient failures remain unknown.
  Never join separate GPU/usage snapshots through a bare PID.
- Bound native owner records even on early errors. At the 8192-record safety limit
  report unavailable with a restart hint rather than grow without limit.
- GPU demand follows the actual layout: list/rich-strip forms request it; micro,
  plain/vertical strips and statistics-only forms stop it. Crossing that boundary
  during resize restarts only when demand changes. Existing network grace is kept.
