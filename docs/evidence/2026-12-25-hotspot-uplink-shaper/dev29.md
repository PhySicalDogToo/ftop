# Development build 29 · Passive Wi-Fi and PF readback

## Reproduction and regression checks

The old coordinator failed all six save cases. It cancelled the pending read, cleared the SSID, and dropped passive callbacks while the save was busy. Completion now uses the final mode after releasing the busy flag. With automation off, the open editor retains its subscription, discards any pending active-mode event and rereads permission and association. Normal and cancelled evaluations use the same completion path.

All 42 DNS coordinator tests and 17 shaper sensor tests passed. The real offscreen DNS editor kept Current Wi-Fi enabled after an unchanged Hotspot save, a roam to Office, a mid-save permission grant, switching automation off during a roam, and cancellation during a roam. Each needed no later event. Disabling Location Services instead reported that state and disabled Current Wi-Fi. All six cases had zero DNS authorizations and writes.

## PF readback

The original parser accepted a default listing stripped of all reentry guards. The new parser requires every expected ICMP and UDP/TCP selector to enqueue before its matching guard and requires all guards before each family's unrestricted Bulk action. It checks the interface, negated family-specific table, ports, quick flags and queue IDs. The worker continues to use `pfctl -a com.apple/dev.ftop.uplink-shaper -s dummynet`. The passive inspector does not invoke PF.

A probe linked the workspace's FtopCore and FtopSensors objects, generated rules and passed the actual stdout of `/sbin/pfctl -vvn -a com.apple/dev.ftop.uplink-shaper -f -` to the production parser. Both dry runs exited 0. Unnumbered `-vn` output and simulated table counts of 5 and 3 also passed. Mutations removed rows, quick flags or exclusions, changed interfaces, tables or queues, and moved guards before High or after Bulk.

| Ports | High | Guards | Bulk | Accepted rows | Invalid variants rejected |
| --- | ---: | ---: | ---: | ---: | ---: |
| 53, 853 | 10 | 10 | 2 | 22 | 142 |
| 53, 443, 853, 5353, 39933 | 22 | 22 | 2 | 46 | 298 |

## Gate

The unmodified `scripts/check.sh` exited 0 twice on the same sources, using the existing SwiftBuild workaround and separate build directories. Each invocation passed strict formatting, the warnings-as-errors build and both full test runs. Each visible run reported 407 tests in 51 suites (105 UI, 136 Sensors, 96 Core, 55 App, 15 CFtopSys). Swift Testing includes the 14 opt-in image writers in that count. A separate filtered rerun confirmed all 14 were skipped, giving 393 executed tests per reported run.

## Delivery

`~/Downloads/Ftop-dev29-shaper.app` is 0.2.6 (29). Both bundle copies passed deep strict codesign verification and matched byte for byte. Flags were `0x10002(adhoc,runtime)`, the location entitlement was true, and all four executables were 0755 without setuid. Both delivered CLI commands, `ftop shaper --json` and `ftop dns --json`, exited 0 with valid JSON. The helper source had zero Git diff, FtopUI matched the QA snapshot, and all file hashes for the prior downloads 26–28 were unchanged. No GUI launch, installation, privileged command, authentication prompt or live network modification occurred. Live Wi-Fi access and throttling remain owner checks.
