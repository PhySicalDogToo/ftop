# Development build 37 · Resizable shaper editor

Delivered **0.2.6 (37)** to `/Users/wuligou/Downloads/Ftop-dev37-shaper.app` on macOS 27.0 (26A8425, arm64) with Swift 6.4.2. Only CFBundleVersion changed in the source plist. Build 36 was preserved at `build/previous/Ftop-build36-before-shaper-resize.app`.

## Results

- The unchanged `scripts/check.sh` ran directly and exited 0. Strict formatting, warnings-as-errors compilation and both full runs passed. The visible run reported 465 tests in 52 suites (122 UI, 148 Sensors, 99 Core, 81 App, 15 CFtopSys). The filtered run confirmed 15 opt-in skips, giving 450 executed tests in the visible run.
- All three targeted resize tests passed, including the 192-layout sweep. All 12 [resize references](references/shaper-resize-zh-dark-760x860.png) matched Window 2's repeat render byte for byte.
- Bundle comparison and deep strict codesign returned 0. Both copies showed `flags=0x10002(adhoc,runtime)` and only `com.apple.security.personal-information.location = true`. FtopPanel links LocalAuthentication. FtopPanel, ftop, ftop-helper and ftop-shaper-worker were 0755 with no setuid.
- Plist and strings lint passed. The temporary `localized.swift` probe compared both Location keys in en and zh-Hans using `Bundle(url:)` and `CFBundleGetLocalInfoDictionary` against the explicit resources. All 8 checks across both copies passed.
- Both CLI forms exited 0 with valid JSON, pipe 18000, High 18001 and Bulk 18002. Summaries matched after ignoring `status.updatedAt`. All four protected paths had zero diff from `7a6aba3`.
- **Prior downloads** — only 35 and 36 were present before packaging. Their 18 file hashes were unchanged and matched the last independent QA manifest. Builds 26–34 were absent throughout. All 73 files in their existing `build/previous` archives matched the prior download hashes. No missing downloads were recreated.

## Commands for isolated QA

Run from the repository root. The Release build used a separate SwiftPM directory. Delivery used an exclusive destination, so repeat verification can skip the build and copy.

```sh
export SWBBUILDSERVICE_BUNDLE_PATH=/private/tmp/ftop-phase1.67o2TB/SwiftBuild.framework/PlugIns/SWBBuildService.bundle
export SWBBUILDSERVICE_PATH=$SWBBUILDSERVICE_BUNDLE_PATH/Contents/MacOS/SWBBuildService
export DEVELOPER_DIR=/private/tmp/ftop-phase1.67o2TB/CommandLineTools
scripts/check.sh
swift test --skip-build --filter 'FtopUITests\..*write|resizeBoundsKeepNaturalOpeningAndResetAfterClose|statsCannotInterruptLiveResizeOrResetTheScrollPosition|everyShaperCardAndFooterFitsBothScrollerStylesAtUserSizes'
```

```sh
unset FTOP_SIGN_IDENTITY
export SWIFTPM_BUILD_DIR=/private/tmp/ftop-dev37-delivery.9fj9Ul/release
scripts/bundle.sh
candidate=/Users/wuligou/Downloads/Ftop-dev37-shaper.app
mkdir "$candidate" && ditto build/Ftop.app "$candidate"
```

## Read-only verification

```sh
candidate=/Users/wuligou/Downloads/Ftop-dev37-shaper.app
receipt=/private/tmp/ftop-dev37-delivery.9fj9Ul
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
shasum -a 256 --check --status "$receipt/prior-before.sha" "$receipt/archive-before.sha"
grep -E '/Downloads/Ftop-dev(35|36)-shaper.app/' "$receipt/qa36-baseline.sha" | LC_ALL=C sort | cmp "$receipt/prior-before.sha" -
sed -E 's@build/previous/Ftop-build([0-9]+)-[^/]*\.app/@/Users/wuligou/Downloads/Ftop-dev\1-shaper.app/@' "$receipt/archive-after.sha" | grep -v -F 'Ftop-dev35-shaper.app' | LC_ALL=C sort | cmp "$receipt/qa26-34.sha" -
for png in docs/evidence/2026-12-26-control-dns-ui/references/shaper-resize-*.png; do
    cmp "$png" "/private/tmp/ftop-dev37-resize.pIOBSo/repeat/${png##*/}"
done
```

No installation, panel launch, privileged networking, sudoers change or commit occurred. The changed panel and worker identities require a prior grant to be refreshed once on explicit Enable. Live dragging, resize during polling and cross-display movement remain owner checks.
