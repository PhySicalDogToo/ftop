# Development build 38 · Live resize and queue text

Delivered **0.2.6 (38)** to `/Users/wuligou/Downloads/Ftop-dev38-shaper.app` on macOS 27.0 (26A8425, arm64), Swift 6.4.2. Only CFBundleVersion changed in Support/Info.plist. Build 37 was preserved at `build/previous/Ftop-build37-before-live-reflow.app`.

## Build and tests

The unchanged `scripts/check.sh` ran directly and exited 0. Strict lint, warnings-as-errors and both full test runs passed. The visible run reported 467 tests in 52 suites (124 UI, 148 Sensors, 99 Core, 81 App, 15 CFtopSys). The filtered run confirmed 15 opt-in skips, giving 452 executed tests in the visible full run. All three live-resize regressions passed offscreen, covering wrapped queue text, notices and stable scroll position.

```sh
export SWBBUILDSERVICE_BUNDLE_PATH=/private/tmp/ftop-phase1.67o2TB/SwiftBuild.framework/PlugIns/SWBBuildService.bundle
export SWBBUILDSERVICE_PATH=$SWBBUILDSERVICE_BUNDLE_PATH/Contents/MacOS/SWBBuildService
export DEVELOPER_DIR=/private/tmp/ftop-phase1.67o2TB/CommandLineTools
scripts/check.sh
swift test --skip-build --filter 'FtopUITests\..*write|qa37LiveStatsReflow|liveNoticesReflowInsideTheHeldWindow|statsCannotInterruptLiveResizeOrResetTheScrollPosition'
```

The Release build ran separately. The copy used a fresh destination. For verification only, skip this block.

```sh
unset FTOP_SIGN_IDENTITY
export SWIFTPM_BUILD_DIR=/private/tmp/ftop-dev38-delivery.0O9Vl4/release
scripts/bundle.sh
candidate=/Users/wuligou/Downloads/Ftop-dev38-shaper.app
mkdir "$candidate" && ditto build/Ftop.app "$candidate"
```

## Read-only QA commands

```sh
candidate=/Users/wuligou/Downloads/Ftop-dev38-shaper.app
receipt=/private/tmp/ftop-dev38-delivery.0O9Vl4
diff -qr build/Ftop.app "$candidate"
plutil -lint Support/Info.plist Support/FtopPanel.entitlements Support/{en,zh-Hans}.lproj/InfoPlist.strings
for app in "$PWD/build/Ftop.app" "$candidate"; do
    plutil -lint "$app/Contents/Info.plist" "$app"/Contents/Resources/*.lproj/InfoPlist.strings
    codesign --verify --deep --strict --verbose=1 "$app"
    codesign -dv --verbose=2 "$app"
    codesign -d --entitlements - --xml "$app"
    otool -L "$app/Contents/MacOS/FtopPanel"
    stat -f '%Lp %N' "$app"/Contents/MacOS/*
    for lang in en zh-Hans; do
        "$receipt/Lookup-Bilingual.app/Contents/MacOS/Lookup" "$app" "$lang" -AppleLanguages "(\"$lang\")"
    done
done
"$candidate/Contents/MacOS/ftop" shaper --json
"$candidate/Contents/MacOS/ftop" shaper status --json
git diff --exit-code 7a6aba3 -- Sources/ftop-helper scripts/check.sh Sources/FtopSensors Sources/FtopCore
shasum -a 256 --check --status "$receipt/prior-before.sha" "$receipt/png-before.sha" "$receipt/inputs-before.sha"
```

- Bundle comparison and both deep strict signatures exited 0. Both copies showed `flags=0x10002(adhoc,runtime)` and only `com.apple.security.personal-information.location = true`. FtopPanel links LocalAuthentication. FtopPanel, ftop, ftop-helper and ftop-shaper-worker were 0755 without setuid.
- Plist and strings lint passed. The probe in `$receipt/localized.swift` used `Bundle(url:)` and `CFBundleGetLocalInfoDictionary`. Both Location keys matched both language resources in each copy (8/8).
- Both CLI forms exited 0 with valid JSON and IDs 18000/18001/18002. Results matched excluding the timestamp. All four protected paths had zero diff from `7a6aba3`.
- SHA-256 manifests matched for all 27 files in downloads 35–37, 128 other build inputs and 2,427 documentation PNGs. The 12 resize and 88 control/DNS references also matched build 37.

No panel launch, installation, privileged networking, sudoers change or commit occurred. Live pointer dragging during queue updates remains an owner check. The new panel and worker identities require a one-time refresh of any previous grant on explicit Enable.
