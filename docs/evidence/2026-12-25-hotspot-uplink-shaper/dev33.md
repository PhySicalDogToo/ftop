# Development build 33 · Profile-bound rate edits

## Reproduction and fix

The original offscreen QA test reproduced four failed assertions on build 32 sources. With the Office enable paused, a Road drag or Return changed Office to 6.7 Mbps. The preset changed Office to 2 Mbps. The drag also persisted its 4.4 Mbps Road preview.

The queue now captures a manual or byte-exact Wi-Fi target, keeps the first preview's target until release and discards stale work with a clean refresh. The coordinator checks the target before live updates and again before saving. Live previews are separate from committed configuration. Duplicate notifications for the same network can retain a preview without copying it into settings.

The regression uses the real offscreen popover, queue and coordinator with a temporary store and simulated Wi-Fi and worker. All rates below are Mbps.

| Input | Saved Road | Saved Office | Manual | Final live rate |
| --- | ---: | ---: | ---: | --- |
| No roam, drag and release | 6.7 | 10 | 2 | Road 6.7 |
| Roam during drag | 3.5 | 10 | 2 | Office 10 |
| Roam during Return | 3.5 | 10 | 2 | Office 10 |
| Roam during preset | 3.5 | 10 | 2 | Office 10 |

All 37 focused tests passed. Seven key tests passed 20 repetitions each, including all 80 popover cases and the separate inline mouse-up regression from Window 2. Coverage includes a completed roam before release, stale direct requests, interruption, failed commits, unrelated saves and ordered same-profile writes.

## Gate

The initial run printed `check passed`, but the outer `tee` log capture returned an I/O error. A fresh, direct invocation of the unchanged `scripts/check.sh` in an isolated SwiftBuild directory exited 0. Strict formatting, warnings-as-errors compilation and both full runs passed. The visible run reported 450 tests in 52 suites (109 UI, 148 Sensors, 99 Core, 79 App, 15 CFtopSys). A separate filtered run confirmed 14 opt-in skips, leaving 436 executed tests.

## Delivery

`scripts/bundle.sh` produced 0.2.6 (33) on macOS 27.0 arm64. The previous local bundle was preserved under `build/previous/Ftop-build32-before-rate-targets.app`. A new `ditto` copy at `/Users/wuligou/Downloads/Ftop-dev33-shaper.app` matched `build/Ftop.app` under `diff -qr` (exit 0).

- Both copies passed deep strict codesign with `flags=0x10002(adhoc,runtime)` and only `com.apple.security.personal-information.location = true`. FtopPanel links LocalAuthentication. All four executables were 0755 without setuid.
- `plutil -lint` passed for the plist, entitlements and English and Simplified Chinese strings. Foundation and Core Foundation lookups matched both Location keys in both languages and both copies.
- Delivered `ftop shaper --json` and `ftop dns --json` exited 0 with valid JSON. Pipe, High and Bulk were 18000, 18001 and 18002. All 55 file hashes in downloads 26–32 matched. FtopUI, the helper and the check script were unchanged. The helper had zero Git diff.

No panel launch, installation, administrator prompt or network change occurred. A prior grant needs a one-time refresh on explicit Enable because the panel and worker identities changed. Live pointer tracking and Wi-Fi roaming remain owner checks.
