# Optional columns and strip power validation

Date: 2026-11-28. Local version 0.2.6, final build 25.

## Result and cause

The old horizontal/vertical strips never emitted a power figure, irrespective of
width. They now emit a neutral machine badge and systemWatts with a fixed reserved
width in rich/plain/vertical forms whenever Power is enabled. GPU/input watts do
not replace system power. Missing values are a dash. Compact/micro retain their
existing degradation priorities.

The native control block's second row adds Columns. Config.columns defaults true
for legacy files, round-trips independently of motion/modules and persists through
the existing generic ConfigStore path. Off removes CPU/GPU BarsItems, numbered
frequency captions and core hover targets while preserving numeric badges, memory
meters, all selected ranks and DNS. PanelModel invalidates sizes and App refits the
current frame. No empty column height is stretched. Statistics stack above rankings
when columns are off, including wide rankings. A review found that the latter used
half its requested extra width; fixed and covered by a regression before build25.

PanelCanvas clears missing CoreBarsViews instead of only hiding them. Clear stops
track/fill/tick animations, detaches tracks and resets state for safe recreation.
No sampling changes, new timers, helpers, system APIs or network operations.

## Checks

- Full swift format over Package.swift, Sources and Tests.
- scripts/check.sh: strict formatting, warnings-as-errors build, two complete
  **345-test** runs passed. See check.log (earlier pre-review gate retained).
- Focused config/control/prior-layout run: 19 passed. New config/control/column
  run: 18 passed before the final additional width regression. The final full
  gate includes that regression and all existing DNS/sensor/ranking tests.
- Tests cover all forms and several machine shapes/module combinations; off/on
  fit sweeps, unchanged size across missing/busy readings, meters/rank controls,
  cache invalidation/restoration, no stale core hovers, teardown of animations
  on all layer descendants and reenabling.
- Explicit owner screenshot sizes915x29/30pt and wider24/30/36pt strips retain
  enabled whole-machine power, including unknown values and hidden Power.
- Native offscreen RenderTests: 13 passed, 327 generated PNGs including32 new
  column-mode comparisons. Inspected dark/light small, narrow, tall, wide, large
  and thin/owner-strip forms and control panel; three review montages retained.
- scripts/readme-media.sh passed; refreshed sizes, settings, large and live
  media. Static media inspected. No real window was ordered front.
- Release build completed; ad-hoc deep strict signature verified on source,
  copied App and extracted ZIP. All file hashes/modes match the ZIP roundtrip;
  helper is not setuid. Public artifact metadata/hashes in artifact.json (local full-path receipt in delivery.json).

## Performance evidence and limits

Release UI-only hidden-view probe,12-core+GPU example,4 runs alternating on/off,
160 measured updates each after20 warmup frames. Columns fell from39 layers to0;
all view layer trees from74 to35. Mean scene/model/canvas update cost averaged
0.407ms on versus 0.286ms off. Different resulting geometry and removed
column captions contribute too. This is a synthetic main-thread update comparison,
not a whole-app CPU, energy, display-refresh or render-server measurement.

Reproducible probe source and raw numbers retained. Scripts/perf.sh was not run
on the final running product: owner requested no app UI control and will perform
live resizing and interaction manually. Sensor sampling, badge arcs and process
rows remain; disabling columns cannot eliminate their cost. Actual drag/release,
reopen/persistence and long-running CPU/energy comparison remain owner verification.

## Delivery and boundaries

Development build24 was delivered after basic functionality/focused checks, before
regression/visual/performance review, as requested. Use final build25:

- App: ~/Downloads/Ftop-build25.app
- ZIP: ~/Downloads/Ftop-0.2.6-build.25-arm64.zip
- ZIP SHA256: d0460f34823ab46977af54dc99d24ef7ae0b668efaf2699eb06da0318a59bc48

Old Apps and all preexisting workspace changes retained. No install, production
launch, real DNS write, permission prompt, helper grant, Git push or Release
publication. No manual interaction has been claimed as verified.
