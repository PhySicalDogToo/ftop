# Development build 34 · Local delivery

The bundle includes the popover fix that discards an unfinished rate entry when the selected Wi-Fi rule or manual profile changes. Only CFBundleVersion changed in the source plist. On macOS 27.0 (26A8425, arm64) with Swift 6.4.2, `scripts/bundle.sh` built **0.2.6 (34)**. The previous local bundle was preserved at `build/previous/Ftop-build33-before-draft-fix.app`.

A new `ditto` copy at `/Users/wuligou/Downloads/Ftop-dev34-shaper.app` matched `build/Ftop.app` under `diff -qr` (exit 0).

| Check | Result |
| --- | --- |
| Gate | The unchanged `scripts/check.sh` passed strict formatting, warnings-as-errors and both full test runs, exiting 0. The visible run reported 452 tests across 52 suites (110 UI, 148 Sensors, 99 Core, 80 App, 15 CFtopSys). A separate run confirmed 14 opt-in skips and 438 executed tests in the visible run. |
| Draft regression | The focused rerun passed all seven offscreen cases for switching profiles before Return, plus the UI test for discarding stale drafts and accepting fresh input. |
| Signature | Both copies passed `codesign --verify --deep --strict --verbose=1` with `flags=0x10002(adhoc,runtime)`. The sole entitlement was `com.apple.security.personal-information.location = true`. |
| Executables | FtopPanel, ftop, ftop-helper and ftop-shaper-worker were 0755 without setuid. `otool -L` confirmed FtopPanel links LocalAuthentication. |
| Location text | `plutil -lint` passed on Info.plist, FtopPanel.entitlements and both InfoPlist.strings files. Separate en and zh-Hans processes used `Bundle(url:)` and `CFBundleGetLocalInfoDictionary`. Both Location keys matched their resources in both copies. |
| Read-only CLI | `ftop shaper --json` and `ftop dns --json` exited 0 with valid JSON. Pipe, High and Bulk IDs were 18000, 18001 and 18002. |
| Preservation | All 64 file hashes from downloads 26–33 matched. All 128 other build inputs matched their initial hashes. The helper and check script had zero Git diff. |

## Owner checks

The panel CDHash and worker SHA-256 changed from build 33. Expect a one-time grant refresh on explicit Enable. Verify the live text editor across a Wi-Fi switch and confirm new input still applies. No installation, panel launch, administrator command or live networking change occurred during packaging.
