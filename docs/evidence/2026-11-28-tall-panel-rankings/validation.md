# Narrow tall panel validation — build 21

## Automated result

- Focused new layout and existing Core ladder tests: 15/15 passed.
- Render-enabled scripts/check.sh passed two 297-test runs. After the additional
  no-snap choice-persistence fix, the final gate again passed strict formatting,
  warnings-as-errors build and both 297-test runs (first final run 92.440 s;
  the gate's second run is quiet and succeeded).
- Regenerated 195 main-panel/control/network references, including 250x434 and
  258x650 multi-group machines in all palettes and both appearances. Inspected
  narrow tall, small, vertical strip, horizontal strip and large panel references.
- scripts/readme-media.sh completed using a temporary Pillow environment. Existing
  source styles, icons and layout technology remain in use.
- git diff --check passed. No per-sample sensor or DNS behavior changed.

## Geometry regression

For the owner's stored [2,4,6] machine shape with processes enabled and limit 24:

| Requested points | Selected rows | Measured scene points |
|---|---:|---|
| 250x340 | 5 | 250x340 |
| 250x434 | 8 | 250x434 |
| 258x434 | 8 | 258x434 |
| 250x520 | 11 | 250x520 |
| 250x650 | 16 | 250x650 |

Coverage includes adjacent-height pixels, coarse/fine choices, choosing the hugged
size again, multiple core groups, row caps, hidden processes, all four metrics,
hover/click regions and reading-independent geometry. No process data is invented.

## Native preview and owner handoff

A separate native fixture linked only FtopCore/FtopUI and extracted the actual
production window/resize/hug methods. It used [2,4,6], 48 fixture processes and
memory-only defaults. No Sensors, real config, DNS rules, updater or production
notification path was loaded. Static native 250x434 with 8 rows was observed; its
log also records the chosen layout in the preview's savedChoice field.

The UI tool could not grab the native outer resize border. No successful live
resize event was recorded. The owner explicitly stopped further software control
and chose to perform manual verification. The isolated preview was terminated;
no production Ftop instance was changed. Real pointer resize/release and real-app
restart remain owner-side verification, not claimed as passed. A meaningful
steady-state performance sample was not completed before this handoff.

Row caps, unavailable/insufficient process samples and minimum readable width still
limit how much arbitrary space can be filled. The fix adds supported narrow tall
forms; it does not promise every arbitrarily large frame remains unchanged.

## Delivery

- Version 0.2.6, build 21, Apple Silicon.
- App: `~/Downloads/Ftop-build21.app`.
- ZIP: `~/Downloads/Ftop-0.2.6-build.21-arm64.zip` (1850950 bytes).
- ZIP SHA-256: `f879273011816241003e0071236f146362cfc3ab842ded694f0e0b02efd37d1a`.
- Panel SHA-256: `6310f3599922b15dc220d01e643b3d38cb3b0f193b99c2bd485c9c91b135921a`.
- Strict deep signature verification passed for source, extracted and delivered
  bundles. ZIP round-trip contents and modes match. Personal ad hoc signature,
  not notarized. The bundled helper is not setuid.
- Build 20 remains preserved at build/previous/before-build21-76jcdi5d/Ftop.app.
  Existing Downloads/Ftop.app was retained. No install, real DNS write or publish.
