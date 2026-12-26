# Development build 36 · Local delivery

Delivered **0.2.6 (36)** to `/Users/wuligou/Downloads/Ftop-dev36-shaper.app` on macOS 27.0 (26A8425, arm64) with Swift 6.4.2. The bundle includes the persistent network tiles and resizable Wi-Fi DNS editor from [Window 2](dev36-ui.md). Only CFBundleVersion changed in the source plist. Build 35 was preserved at `build/previous/Ftop-build35-before-control-dns.app`.

## Build commands

The unchanged `scripts/check.sh` ran directly and exited 0. Strict lint, warnings-as-errors compilation and both full test runs passed. The visible run reported 461 tests in 52 suites (118 UI, 148 Sensors, 99 Core, 81 App, 15 CFtopSys). The filtered run reported 31 tests in nine suites. All 17 control panel and DNS editor tests passed and 14 opt-in writers skipped, giving 447 executed tests in the visible full run.

```sh
export SWBBUILDSERVICE_BUNDLE_PATH=/private/tmp/ftop-phase1.67o2TB/SwiftBuild.framework/PlugIns/SWBBuildService.bundle
export SWBBUILDSERVICE_PATH=$SWBBUILDSERVICE_BUNDLE_PATH/Contents/MacOS/SWBBuildService
export DEVELOPER_DIR=/private/tmp/ftop-phase1.67o2TB/CommandLineTools
scripts/check.sh
swift test --skip-build --filter 'FtopUITests\..*write|ControlPanelLayoutTests|DNSWiFiRulesUITests'
```

The Release build ran in a separate SwiftPM directory. The delivery command created the destination exclusively. Repeat QA can use the read-only commands below without rebuilding.

```sh
unset FTOP_SIGN_IDENTITY
export SWIFTPM_BUILD_DIR=/private/tmp/ftop-dev36-delivery.119R3H/release
scripts/bundle.sh
candidate=/Users/wuligou/Downloads/Ftop-dev36-shaper.app
mkdir "$candidate" && ditto build/Ftop.app "$candidate"
```

## Read-only verification

```sh
candidate=/Users/wuligou/Downloads/Ftop-dev36-shaper.app
receipt=/private/tmp/ftop-dev36-delivery.119R3H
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
find "$HOME"/Downloads/Ftop-dev{26,27,28,29,30,31,32,33,34,35}-shaper.app -type f -exec shasum -a 256 {} + | LC_ALL=C sort | cmp "$receipt/prior-before.sha" -
```

- Bundle comparison and deep strict codesign exited 0. Both copies had `flags=0x10002(adhoc,runtime)`, only `com.apple.security.personal-information.location = true`, and FtopPanel linked LocalAuthentication. FtopPanel, ftop, ftop-helper and ftop-shaper-worker were regular 0755 executables without setuid.
- Plist and strings lint passed. The probe in `$receipt/localized.swift` compared both Location keys using `Bundle(url:)` and `CFBundleGetLocalInfoDictionary` against explicit resources. All eight bilingual checks passed across both copies.
- Both CLI forms exited 0 with valid JSON, pipe 18000, High 18001 and Bulk 18002. Summaries matched after ignoring `status.updatedAt`.
- The scoped Git diff was empty. All 82 file hashes from downloads 26–35 and the 128 other build inputs were unchanged. The 88 new reference PNGs matched both independent renders, and all four refreshed shaper controls matched the expanded active references.

No installation, panel launch, privileged network or sudoers change, or commit occurred. The panel CDHash and worker digest changed, so an existing grant needs one administrator refresh on explicit Enable. Live resize, focus and authorization remain owner checks.
