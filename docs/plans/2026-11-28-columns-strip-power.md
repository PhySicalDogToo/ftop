# Optional columns and strip power

Status: implemented and locally validated in build 25, 2026-11-28.
Real-panel interaction remains owner verification; see the matching evidence record.

## Request

Add a persistent native control-panel switch for CPU/GPU column rendering. Fix
whole-machine power missing from very short horizontal panels even at wide sizes.
Preserve the current numerical readings, ranking controls and DNS behavior.

## Implementation

- `Config.columns` defaults on and old configurations retain their current look.
- Off removes CPU/GPU column geometry, numbered column captions and the associated
  Core Animation layer trees/animations. Numeric badges, memory meters and all
  enabled sensors remain. No new timer or collector is added.
- Refit the current window when toggled; do not reserve an empty column area or
  stretch a nonexistent one. Without columns, stack statistics above rankings.
- Horizontal rich/plain strips and the vertical strip include neutral laptop-badge
  system watts when power is enabled. Reserve the widest field independently of
  readings. Unavailable power remains a dash; GPU watts never replace system watts.
- Compact/micro continue their existing bounded degradation; hiding power works.

## Validation and delivery

Focused config/control/layout tests, layer teardown/recreation, layout fit sweeps,
reading-independent geometry, system/GPU watt separation, unavailable values and
new offscreen references. Run format, scripts/check.sh and README-media generation.
Deliver a development App in Downloads as soon as basic behavior is runnable, then
finish regression/visual review. No app launch, installation, DNS change, permission
prompt, GitHub publication or real-panel automation. Owner performs actual resize,
hover and switch interaction. Report full-app performance as unmeasured if it needs
production app control. Evidence lives in the matching docs/evidence directory.
