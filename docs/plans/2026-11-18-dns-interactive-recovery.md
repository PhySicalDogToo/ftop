# Event-driven DNS authorization recovery

Owner request: implement option 2 after diagnosing a background-wake native
network authorization denial that left a permanent authorization-failure latch.
Deliver local build 20 in Downloads after validation; do not install or publish it.

## Diagnosis and decisions

- A retained session does not imply a valid right. A native `-60005` denial is
  not an explicit user cancellation (`-60006`) and is not, by itself, proof of
  DarkWake. Preserve the native Authorization status separately from SCError.
- Always read Wi-Fi, service and DNS and make the current rule decision before
  applying an authorization stop. Already matching DNS is active without writing
  or refreshing credentials. If the user previously cancelled, explain that
  future changes still require Save & Apply.
- Add a read-only, event-driven interaction monitor in FtopSensors. Public
  console/login and display state are necessary, not sufficient, evidence.
  Sleep, screen sleep, session departure and known lock revoke readiness.
  A known lock cannot be cleared by app activation or a lit display alone.
- Distributed screen lock/unlock notifications are compatibility hints, not a
  public delivery guarantee. If unlock is missed, a real user action in Ftop
  recovers conservatively. No polling, power assertion or private symbol is added.
  Background startup without interaction evidence waits for activation/unlock or
  Save & Apply. Merely reading a lit display does not imply an unlocked session.
- Readiness transitions have a generation. One failed automatic authorization
  is allowed per generation; repeated callbacks coalesce in the existing queue.
  A new interactive episode can retry a system denial. Successful authorization
  permits a later genuinely expired right to be renewed. Explicit cancellation
  suppresses all automatic prompts until Save & Apply, even across sleep/unlock.
- Negative interaction events synchronously invalidate mutation checkpoints.
  Keep an in-flight evaluation alive to classify saved/unknown results. A late
  authorization grant is discarded after interruption. Confirmed unchanged
  cancellation conflicts can wait and recover; saved/unknown results remain
  blocked with the original failed-write policy. Never retry an uncertain write.
- Authorization success starts fresh Wi-Fi/SSID, physical-service, association,
  DNS and policy reads. Only those new values may enter the existing transaction.
  Service readiness gaps wait for later native hints, with no timeout or polling.
- Keep native lock, complete immutable baselines, commit/apply/full readback,
  cancellation and first-five-in-60-seconds external-override arbitration intact.
- Add neutral waiting-for-interaction and explicit-cancellation states using the
  existing rules-window geometry and Theme styling. Main-panel layout, hardware,
  process and network sampling paths do not change.

## Validation

Use only pure event reducers and injected coordinator/native backend fixtures.
Cover dark wake, lit lock screen, session changes, repeated callbacks, cancelled
requests, interrupted grants, Wi-Fi/service/DNS changes during authorization,
readiness later, matching DNS, saved/unknown results and external-override budget.
Run strict formatting and scripts/check.sh; render and inspect compact/wide,
English/Chinese, light/dark rules-window states and existing panel references.

Actual OS sleep/lock, native authorization dialogs and real company/hotspot DNS
writes are not automated or triggered on the owner's current session. Native
notification delivery and macOS 27 dialog behavior remain integration-test limits.
