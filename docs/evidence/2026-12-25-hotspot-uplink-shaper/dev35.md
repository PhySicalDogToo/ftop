# Development build 35 · Interrupted rate drafts

Delivered **0.2.6 (35)** to `/Users/wuligou/Downloads/Ftop-dev35-shaper.app` on macOS 27.0 (26A8425, arm64) with Swift 6.4.2. The prior local bundle was preserved at `build/previous/Ftop-build34-before-interrupted-drafts.app`. Only CFBundleVersion changed in Info.plist.

## Build and checks

The unchanged `scripts/check.sh` ran directly and exited 0. Strict formatting, warnings-as-errors and both full test runs passed. The visible run reported 454 tests across 52 suites (111 UI, 148 Sensors, 99 Core, 81 App, 15 CFtopSys). A filtered rerun confirmed 14 opt-in skips, giving 440 executed tests in the visible run. All seven interrupted-session integration cases and two UI cases passed again.

```sh
export SWBBUILDSERVICE_BUNDLE_PATH=/private/tmp/ftop-phase1.67o2TB/SwiftBuild.framework/PlugIns/SWBBuildService.bundle
export SWBBUILDSERVICE_PATH=$SWBBUILDSERVICE_BUNDLE_PATH/Contents/MacOS/SWBBuildService
export DEVELOPER_DIR=/private/tmp/ftop-phase1.67o2TB/CommandLineTools
swift format --in-place Sources/ftop/main.swift
scripts/check.sh
swift test --skip-build --filter 'FtopUITests\..*write|qa34InterruptedTarget|interruptedRuleDraftFollowsTheEffectiveTarget'
```

The Release build ran in a separate SwiftPM directory. The destination was created exclusively to avoid overwrites. For repeat verification, use the read-only checks below and leave the delivered copy in place.

```sh
unset FTOP_SIGN_IDENTITY
export SWIFTPM_BUILD_DIR=/private/tmp/ftop-dev35-delivery.Myfbsy/release
scripts/bundle.sh
candidate=/Users/wuligou/Downloads/Ftop-dev35-shaper.app
mkdir "$candidate" && ditto build/Ftop.app "$candidate"
```

## Read-only verification

```sh
candidate=/Users/wuligou/Downloads/Ftop-dev35-shaper.app
diff -qr build/Ftop.app "$candidate"
plutil -lint Support/Info.plist Support/FtopPanel.entitlements Support/{en,zh-Hans}.lproj/InfoPlist.strings
for app in build/Ftop.app "$candidate"; do
    plutil -lint "$app/Contents/Info.plist" "$app"/Contents/Resources/*.lproj/InfoPlist.strings
    codesign --verify --deep --strict --verbose=1 "$app"
    codesign -dv --verbose=2 "$app"
    codesign -d --entitlements - --xml "$app"
    otool -L "$app/Contents/MacOS/FtopPanel"
    stat -f '%Lp %N' "$app"/Contents/MacOS/*
done
"$candidate/Contents/MacOS/ftop" shaper --json
"$candidate/Contents/MacOS/ftop" shaper status --json
git diff --exit-code HEAD -- scripts/check.sh Sources/ftop-helper
receipt=/private/tmp/ftop-dev35-delivery.Myfbsy
for lang in zh-Hans en; do
    "$receipt/Lookup-Bilingual.app/Contents/MacOS/Lookup" "$candidate" "$lang" -AppleLanguages "(\"$lang\")"
done
find "$HOME"/Downloads/Ftop-dev{26,27,28,29,30,31,32,33,34}-shaper.app -type f -exec shasum -a 256 {} + | LC_ALL=C sort | cmp "$receipt/prior-before.sha" -
shasum -a 256 "$PWD/docs/evidence/2026-12-25-hotspot-uplink-shaper/references/"*.png | cmp /private/tmp/ftop-dev35-target.RKW9rT/refs.txt -
```

- Bundle comparison and both deep strict signature checks exited 0. Flags were `0x10002(adhoc,runtime)`. The sole entitlement was `com.apple.security.personal-information.location = true`. FtopPanel links LocalAuthentication. FtopPanel, ftop, ftop-helper and ftop-shaper-worker were regular files with mode 0755 and no setuid.
- All plist and strings files passed lint. Independent en and zh-Hans processes used `Bundle(url:)`, `localizedInfoDictionary` and `CFBundleGetLocalInfoDictionary`. Both Location keys matched their explicit resources in both copies (8/8 checks).
- Build 34 rejected `shaper status --json` with exit 1. Build 35 adds `status` as a strict alias for the same read-only inspection. Both JSON commands exited 0 with pipe 18000, High 18001 and Bulk 18002. Outputs matched apart from the ignored timestamp. Plain-text results also matched. Invalid tails `status --json --json`, `--json status`, `status other` and `unknown` each returned usage and exit 1.
- Both Git diffs were empty. All 73 file hashes in downloads 26–34 and the other 127 build inputs matched the initial SHA-256 manifests. All 100 reference PNG hashes matched Window 2's manifest.

The panel CDHash and worker SHA-256 changed. A prior grant needs one administrator refresh on explicit Enable. Live recovery and text entry after a Wi-Fi change remain owner checks. No panel launch, installation, privileged networking or sudoers change occurred.
