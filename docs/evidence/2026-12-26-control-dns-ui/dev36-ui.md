# Development build 36 · Network controls and Wi-Fi DNS editor

Baseline `7a6aba3`. The owner can now open either editor directly from the three-row control panel. Opening a tile dispatches the editor action without changing configuration. The seven More rows retain their original actions. The shaper editor keeps its existing 520 pt width.

The DNS editor shows eight 36 pt rows at 640 pt when space allows. At 380 pt it stacks each address below the name and mode. The table header stays above the scrolling rows. The active match has a green dot and tinted background. The current network action and match highlight compare exact SSID bytes. The existing Core validation and policy still use Swift String equality for canonically equivalent Unicode spellings. This UI change leaves those semantics in place.

## Inspection

- Reviewed 16 control panels and 72 DNS editor images. All 88 files matched two independent renders byte for byte with the reference renderer fixed to sRGB and overlay scrollbars. The window still supports legacy and overlay scrollbars. Four refreshed shaper reference images matched the expanded active controls.
- Both languages and appearances fit the two tile states and the compact and wide forms. The six-rule fixture shows IPv4, IPv6, automatic mode and an active match. No visible cropping, overlap or misplaced header was found. The compact fixture initially shows four complete rules.
- The checks exercised native offscreen windows, pointer events and field editing, including a 30-rule reveal, pasted addresses, busy locking, failed saves and compact resizing. No system DNS edits, permission prompts or desktop launches were used. Live dragging and focus remain desktop checks. Window 1 owns packaging and the complete gate.

[Collapsed control](references/control-zh-dark-collapsed-active.png) · [Expanded control](references/control-en-light-expanded-off.png) · [Wide table](references/dns-rules-zh-light-active-640.png) · [Compact table](references/dns-rules-en-dark-active-380.png) · [Empty editor](references/dns-rules-zh-dark-off-380.png)

## Verification

Strict lint and the warnings-as-errors build passed. The ordinary filter reported 53 tests in 6 suites including one opt-in skip. With the image writer enabled, **53 tests in 6 suites passed with zero skips**. The shaper reference writer passed separately. The additional DNS checks passed 11 UI and 43 coordinator tests. The full gate was reserved for Window 1.

```sh
export SWBBUILDSERVICE_BUNDLE_PATH=/private/tmp/ftop-phase1.67o2TB/SwiftBuild.framework/PlugIns/SWBBuildService.bundle
export SWBBUILDSERVICE_PATH=$SWBBUILDSERVICE_BUNDLE_PATH/Contents/MacOS/SWBBuildService
export DEVELOPER_DIR=/private/tmp/ftop-phase1.67o2TB/CommandLineTools
export WORK="/private/tmp/ftop-dev36-ui.RwdkAP"
export REF36="$PWD/docs/evidence/2026-12-26-control-dns-ui/references"
export REF35="$PWD/docs/evidence/2026-12-25-hotspot-uplink-shaper/references"
swift format --in-place Sources/FtopUI/ControlPanel.swift Sources/FtopUI/DNSWiFiRulesContent.swift Sources/FtopUI/DNSWiFiRulesPanel.swift Sources/FtopUI/SceneBuilder.swift Sources/FtopUI/Theme.swift Sources/FtopUI/UplinkShaperPanel.swift Sources/FtopUI/UplinkShaperPresentation.swift Tests/FtopUITests/ControlPanelLayoutTests.swift Tests/FtopUITests/DNSDetailsTests.swift Tests/FtopUITests/DNSWiFiRulesRenderTests.swift Tests/FtopUITests/DNSWiFiRulesTests.swift Tests/FtopUITests/ProcessNetworkUITests.swift Tests/FtopUITests/RenderTests.swift Tests/FtopUITests/UplinkShaperUITests.swift
swift format lint --strict --recursive Sources Tests
swift build -Xswiftc -warnings-as-errors
swift test --filter 'ControlPanelLayoutTests|DNSDetailsTests|DNSWiFiRulesUITests|DNSWiFiRulesRenderTests|ProcessNetworkUITests|UplinkShaperUITests'
FTOP_DNS_RULES_RENDER_DIR="$REF36" swift test --filter 'ControlPanelLayoutTests|DNSDetailsTests|DNSWiFiRulesUITests|DNSWiFiRulesRenderTests|ProcessNetworkUITests|UplinkShaperUITests'
FTOP_DNS_RULES_RENDER_DIR="$WORK/pinned" swift test --filter writeWiFiRuleReferences
FTOP_DNS_RULES_RENDER_DIR="$WORK/second" swift test --filter writeWiFiRuleReferences
diff -qr "$REF36" "$WORK/pinned"
diff -qr "$REF36" "$WORK/second"
FTOP_RENDER_DIR="$WORK/shaper" swift test --filter writeShaperReferences
for file in "$WORK/shaper"/control-*.png; do
    name="${file##*/}"
    cmp "$file" "$REF36/${name%.png}-expanded-active.png"
    cp "$file" "$REF35/$name"
done
swift test --filter 'DNSWiFiRulesCoordinatorTests|DNSHoverTests|DNSPanelTests'
git diff --check
```

## Source, test and documentation paths

```text
Sources/FtopUI/ControlPanel.swift
Sources/FtopUI/DNSWiFiRulesContent.swift
Sources/FtopUI/DNSWiFiRulesPanel.swift
Sources/FtopUI/SceneBuilder.swift
Sources/FtopUI/Theme.swift
Sources/FtopUI/UplinkShaperPanel.swift
Sources/FtopUI/UplinkShaperPresentation.swift
Tests/FtopUITests/ControlPanelLayoutTests.swift
Tests/FtopUITests/DNSDetailsTests.swift
Tests/FtopUITests/DNSWiFiRulesRenderTests.swift
Tests/FtopUITests/DNSWiFiRulesTests.swift
Tests/FtopUITests/ProcessNetworkUITests.swift
Tests/FtopUITests/RenderTests.swift
Tests/FtopUITests/UplinkShaperUITests.swift
docs/product/2026-10-06-floating-panel-decision.md
docs/progress/2026-12-26.md
docs/evidence/2026-12-26-control-dns-ui/dev36-ui.md
```

<details>
<summary>All 92 inspected reference paths</summary>

```text
docs/evidence/2026-12-26-control-dns-ui/references/control-en-dark-collapsed-active.png
docs/evidence/2026-12-26-control-dns-ui/references/control-en-dark-collapsed-off.png
docs/evidence/2026-12-26-control-dns-ui/references/control-en-dark-expanded-active.png
docs/evidence/2026-12-26-control-dns-ui/references/control-en-dark-expanded-off.png
docs/evidence/2026-12-26-control-dns-ui/references/control-en-light-collapsed-active.png
docs/evidence/2026-12-26-control-dns-ui/references/control-en-light-collapsed-off.png
docs/evidence/2026-12-26-control-dns-ui/references/control-en-light-expanded-active.png
docs/evidence/2026-12-26-control-dns-ui/references/control-en-light-expanded-off.png
docs/evidence/2026-12-26-control-dns-ui/references/control-zh-dark-collapsed-active.png
docs/evidence/2026-12-26-control-dns-ui/references/control-zh-dark-collapsed-off.png
docs/evidence/2026-12-26-control-dns-ui/references/control-zh-dark-expanded-active.png
docs/evidence/2026-12-26-control-dns-ui/references/control-zh-dark-expanded-off.png
docs/evidence/2026-12-26-control-dns-ui/references/control-zh-light-collapsed-active.png
docs/evidence/2026-12-26-control-dns-ui/references/control-zh-light-collapsed-off.png
docs/evidence/2026-12-26-control-dns-ui/references/control-zh-light-expanded-active.png
docs/evidence/2026-12-26-control-dns-ui/references/control-zh-light-expanded-off.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-en-dark-active-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-en-dark-active-640.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-en-dark-applying-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-en-dark-authorizationCancelled-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-en-dark-authorizationCancelled-640.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-en-dark-blocked-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-en-dark-blocked-640.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-en-dark-locationServicesDisabled-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-en-dark-locationServicesDisabled-640.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-en-dark-needsNetworkAuthorization-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-en-dark-needsNetworkAuthorization-640.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-en-dark-needsWiFiAccess-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-en-dark-off-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-en-dark-off-640.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-en-dark-waiting-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-en-dark-waiting-640.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-en-dark-waitingForAuthorizationInteraction-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-en-dark-waitingForAuthorizationInteraction-640.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-en-light-active-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-en-light-active-640.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-en-light-applying-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-en-light-authorizationCancelled-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-en-light-authorizationCancelled-640.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-en-light-blocked-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-en-light-blocked-640.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-en-light-locationServicesDisabled-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-en-light-locationServicesDisabled-640.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-en-light-needsNetworkAuthorization-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-en-light-needsNetworkAuthorization-640.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-en-light-needsWiFiAccess-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-en-light-off-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-en-light-off-640.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-en-light-waiting-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-en-light-waiting-640.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-en-light-waitingForAuthorizationInteraction-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-en-light-waitingForAuthorizationInteraction-640.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-zh-dark-active-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-zh-dark-active-640.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-zh-dark-applying-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-zh-dark-authorizationCancelled-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-zh-dark-authorizationCancelled-640.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-zh-dark-blocked-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-zh-dark-blocked-640.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-zh-dark-locationServicesDisabled-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-zh-dark-locationServicesDisabled-640.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-zh-dark-needsNetworkAuthorization-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-zh-dark-needsNetworkAuthorization-640.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-zh-dark-needsWiFiAccess-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-zh-dark-off-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-zh-dark-off-640.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-zh-dark-waiting-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-zh-dark-waiting-640.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-zh-dark-waitingForAuthorizationInteraction-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-zh-dark-waitingForAuthorizationInteraction-640.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-zh-light-active-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-zh-light-active-640.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-zh-light-applying-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-zh-light-authorizationCancelled-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-zh-light-authorizationCancelled-640.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-zh-light-blocked-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-zh-light-blocked-640.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-zh-light-locationServicesDisabled-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-zh-light-locationServicesDisabled-640.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-zh-light-needsNetworkAuthorization-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-zh-light-needsNetworkAuthorization-640.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-zh-light-needsWiFiAccess-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-zh-light-off-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-zh-light-off-640.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-zh-light-waiting-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-zh-light-waiting-640.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-zh-light-waitingForAuthorizationInteraction-380.png
docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-zh-light-waitingForAuthorizationInteraction-640.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/control-en-dark.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/control-en-light.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/control-zh-dark.png
docs/evidence/2026-12-25-hotspot-uplink-shaper/references/control-zh-light.png
```

</details>
