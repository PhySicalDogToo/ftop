# Development build 30 · PF readback and Location text

## PF regression

Before the fix, readback accepted all eight listings with an extra child anchor. The new unit test reproduced 40 false positives across numbered and plain output, both port sets and both insertion points. Readback now rejects `dummynet-anchor`, `anchor` and any `no` line other than a validated reentry guard. All 18 shaper sensor tests passed, including controls for tables, macros, counters and ALTQ diagnostics.

On macOS 27, a probe linked the workspace FtopCore and FtopSensors objects and fed actual stdout from `/sbin/pfctl -vvn -a com.apple/dev.ftop.uplink-shaper -f -` and `-vn` to the parser. All 12 dry runs exited 0. With 22 default rows and 46 rows including ports 443, 5353 and 39933, it accepted all four clean listings and rejected all eight with `dummynet-anchor "qa-extra"` first or last. The numbered cases placed it at `@0`, `@22` or `@46`. The previous QA mutation probe, rebuilt against these sources, accepted 16/16 valid cases and rejected 1,552/1,552 invalid cases.

## Location text

Build 29 returned English for both Simplified Chinese lookups. Build 30 packages explicit `zh-Hans` and `en` InfoPlist.strings resources before signing. The English entries match the base Info.plist. `plutil -lint` passed on sources and both bundle copies. A separate bilingual probe selected each language in its own process and opened the delivered app with `Bundle(url:)`. Direct resource lookup, `object(forInfoDictionaryKey:)`, `localizedInfoDictionary` and `CFBundleGetLocalInfoDictionary` agreed on both `NSLocationUsageDescription` and `NSLocationWhenInUseUsageDescription`. The Chinese text mentions Wi-Fi DNS 规则 and 热点防断网. The English text mentions Wi-Fi DNS rules and Hotspot Uplink Shaper.

## Test synchronization

One preliminary gate printed `.sessionBusy` in the manual-stop reconnect test despite exiting 0. The gate filters its first test run and checks the second run's exit status. Reconnect publishes `enabled` before finishing its asynchronous grant refresh. Two tests now wait for both `enabled` and an idle coordinator before saving or disabling. Both passed 100 repetitions each, and all 13 coordinator tests passed. This affected test synchronization only.

Two fresh invocations of the unmodified `scripts/check.sh` in separate SwiftBuild directories passed strict formatting, the warnings-as-errors build and both full test runs each. Both exited 0. Each visible log had zero failures across 408 tests in 51 suites (105 UI, 137 Sensors, 96 Core, 55 App, 15 CFtopSys). A separate filtered run confirmed the 14 opt-in image writers were skipped, giving 394 executed tests per reported run.

## Delivery

`/Users/wuligou/Downloads/Ftop-dev30-shaper.app` is 0.2.6 (30). The release build and ditto copy matched under `diff -qr`. Both passed deep strict codesign with `flags=0x10002(adhoc,runtime)` and `com.apple.security.personal-information.location = true`. FtopPanel, ftop, ftop-helper and ftop-shaper-worker were 0755 without setuid. Both delivered CLI commands, `ftop shaper --json` and `ftop dns --json`, exited 0 with valid JSON. SHA-256 manifests matched for all 28 files in downloads 26–29 and for FtopUI, the DNS coordinator, the helper and the gate script. The helper had zero Git diff.

No panel launch, installation, privileged command or live networking change occurred. The panel CDHash and worker SHA-256 changed since build 29, so a previous grant needs a one-time administrator refresh on first enable. The real permission dialog, live SSID access and traffic shaping remain owner checks.
