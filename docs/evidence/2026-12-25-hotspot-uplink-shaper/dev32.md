# Development build 32 · Local delivery

On macOS 27.0 (26A8425, arm64) with Swift 6.4.2, only CFBundleVersion changed in Support/Info.plist, from 31 to 32. The previous local bundle was preserved at `build/previous/Ftop-build31-before-rate-controls.app`. `scripts/bundle.sh` built the Release app with the local SwiftBuild workaround. A fresh `ditto` copy to `/Users/wuligou/Downloads/Ftop-dev32-shaper.app` reports **0.2.6 (32)**. `diff -qr` against `build/Ftop.app` exited 0.

| Check | Result |
| --- | --- |
| Full gate | The unchanged `scripts/check.sh` passed strict formatting, the warnings-as-errors build and both complete test runs, exiting 0. The visible run reported 443 tests in 52 suites (108 UI, 148 Sensors, 99 Core, 73 App, 15 CFtopSys). A separate filtered run confirmed 14 opt-in skips, leaving 429 executed tests in the visible run. |
| Signature | Both bundles passed `codesign --verify --deep --strict --verbose=1`. Both show `flags=0x10002(adhoc,runtime)`. The sole entitlement is `com.apple.security.personal-information.location = true`. |
| Executables | FtopPanel, ftop, ftop-helper and ftop-shaper-worker are regular files, 0755 without setuid. `otool -L` confirms FtopPanel links LocalAuthentication. |
| Localization | `plutil -lint` passed for Info.plist, FtopPanel.entitlements and both InfoPlist.strings files. Independent en and zh-Hans processes opened both bundles with `Bundle(url:)`. Both Location keys matched their resources in Foundation and Core Foundation. |
| Read-only CLI | `ftop shaper --json` and `ftop dns --json` exited 0 with valid JSON. The shaper reported pipe 18000, High 18001 and Bulk 18002. |
| Preservation | All 46 SHA-256 hashes from downloads 26–31 matched. The helper and gate script had zero Git diff. All 128 source, test, script, package and other support files matched their pre-build hashes. |

## Owner checks

The new panel CDHash and worker SHA-256 differ from build 31. A prior grant needs a one-time administrator refresh through explicit Enable. Startup should stay passive while a grant needs updating. Check Touch ID on the next interactive launch, cancellation and Wi-Fi changes, real slider and popover behavior during resize, live shaping and MTU restoration. See the [Stage 2 UI evidence](dev32-ui.md) for the 100 offscreen renders.

No app installation, panel launch, administrator command or PF, dummynet or MTU change was performed.
