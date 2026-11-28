# Narrow tall panels keep useful ranking space

Owner report: stretching a narrow floating panel vertically leaves large empty
bands during the drag and snaps back to the short statistics panel on release.
The extra height should show application rankings.

## Diagnosis

The live resize and release handlers both choose a layout and then hug its Scene.
The canvas centers a short Scene in the larger drag frame, causing both empty
bands. The corner composition has no process candidate, while full/compact
compositions have a larger minimum width and cannot shrink below scale 1.
A multi-group machine can therefore fit the corner but no ranked composition,
regardless of available height. Processes are enabled in the owner's settings;
the stored shape is [2, 4, 6], with a corner choice and maximum core-height stretch.

## Implementation

- Extend the existing corner composition with one process ranking below all its
  statistics, including DNS. Use the existing row badges, fonts, figures, hover
  and click/card presentation. No second layout system or extra sample-time view.
- Offer a row at a time from one through the configured maximum. Row limits and
  disabled-process settings remain authoritative. Full/detailed and existing
  compact compositions keep their priority when they fit nearly as well.
- Determine minimum width from fixed statistics and fixed process-name/figure
  reservations, never from live names, addresses, values or available process count.
  Keep the existing bounded core-height stretch to fill the remainder of a row.
- Persist a changed layout choice even when it already fills the frame and no snap
  is necessary; otherwise restoring the old choice can discard the tall size on restart.
- Keep natural type sizes and the current window hugging/edge anchoring behavior.
  The new Scene fills the useful tall frame, so release needs no large shrink.
  Test the coarse drag choice and fine settled choice, plus reselecting the hugged
  size, to prevent a second unexpected jump.
- Keep all metrics, module order, four process sorts, DNS rules and readers unchanged.
  Move any reused corner padding values into Theme, the sole spacing owner.

## Validation and delivery

Use measured Scene regressions for the screenshot-sized [2,4,6] machine and other
12/14-core multi-group shapes, nearby widths/heights, upper row limits, hidden
processes, all sorts, unavailable readings, and stable layout size.
Run formatting and scripts/check.sh, regenerate and inspect small/thin/tall/wide/
large references and README pictures. Drag an isolated native preview through
those sizes using the production resize/hug handlers and sample data, then measure
its steady-state cost with scripts/perf.sh. The preview must not load real rules,
change DNS, install a helper, update the production config or replace the running app.
Deliver a new local app after validation, without installing or publishing it.

## Owner handoff

Automated gates and artifact checks passed. The native preview was observed at
250x434, but the tool could not grab its outer resize border. The owner explicitly
requested manual validation and no further software control. Native drag/release
and restart, plus representative performance measurement, remain unverified.
Build 21 is delivered for this manual check. Future work delivers a development App
as soon as basic functionality is usable; final checks and polish then continue.
