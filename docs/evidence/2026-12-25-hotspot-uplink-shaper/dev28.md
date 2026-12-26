# Development build 28 · Wi-Fi access and uplink shaping

Test host: macOS 27.0 (26A8425), arm64, Darwin 27.0.0, XNU 13432.1.9~5 RELEASE_ARM64_T8152. The tests did not load PF rules, write dummynet settings, change the MTU, install a grant or submit a speed test.

## Why the Wi-Fi name disappeared

Build 25 had signature flags 0x2 (ad hoc). Build 27 had 0x10002 (ad hoc and hardened runtime). Neither had the location entitlement. The usage descriptions in Info.plist describe the permission request but do not confer access. Apple documents the [location entitlement](https://developer.apple.com/documentation/bundleresources/entitlements/com.apple.security.personal-information.location) and the requirement to [enable protected resources under Hardened Runtime](https://developer.apple.com/documentation/xcode/configuring-the-hardened-runtime).

The machine's unified log recorded 12 suppressed prompts for dev.ftop.app between 01:22 and 01:46 local time on 2026-12-26. For example, at 01:29:03.552 the running build 27 panel called `requestWhenInUseAuthorization`. At 01:29:03.553 locationd recorded “Client has supported the hardened runtime but doesn't have the entitlement, not sending #AuthPrompt message to #CoreLocationAgent”. This directly identifies the authorization failure.

The shared Wi-Fi event source holds one DNSWiFiMonitor, which sets the location delegate at initialization and the CoreWLAN delegate on first subscription. Both coordinators forward requests to the same monitor. I also found a separate passive-editor gap. When DNS automation was disabled, the open editor could miss the asynchronous permission callback because it had no subscription and only active rules reevaluated. The editor now observes while open, refreshes the SSID without applying DNS and unsubscribes on close. An offline test confirms one permission request, the new SSID, zero network authorizations and zero writes.

Both signing modes now pass `Support/FtopPanel.entitlements` to the final bundle signature. The Developer ID release script already delegates to this step. A temporary copy of the build 27 panel, with an isolated bundle identifier and home to avoid contacting the running app, was signed using `codesign --force --options runtime --entitlements Support/FtopPanel.entitlements --sign -`. It passed deep strict verification, launched hidden, reached AppKit's finished-launching state, and received the initial Core Location delegate callback (NotDetermined). It remained alive at three seconds and exited normally with code 0 on a targeted quit. There was a sandbox extension warning concerning the temporary path, but no signature kill. No location prompt was requested during this smoke test. The downloaded build was never launched.

## Why the bulk queue stayed empty

In the owner capture, @0 and @2 sum to 20 packets and 1,174 bytes, exactly matching q18001. The two bulk rules total 1,253 packets and 216,505 bytes but q18002 has no flow rows. PF's packet counter alone cannot show that dummynet handled the packet. The two evaluation counts of 1,257 show that the IPv4 rule did not terminate traversal. They do not establish the cause by themselves.

The local kernel image at `/System/Library/Kernels/kernel.release.t8152` embeds the running kernel's exact build string. The addresses below are unslid addresses in its `__TEXT_EXEC,__text` section, inspected read-only with llvm-objdump. Apple’s published [pf_test_dummynet](https://github.com/apple-oss-distributions/xnu/blob/xnu-12377.121.6/bsd/net/pf.c#L6299-L6489) and [pf_step_out_of_anchor](https://github.com/apple-oss-distributions/xnu/blob/xnu-12377.121.6/bsd/net/pf.c#L3153-L3196) are the earlier 12377.121.6 source reference. The local 13432.1.9 image independently confirms the decisive branches.

1. The machine uses `dummynet-anchor "com.apple/*"`. In the dummynet matcher (0xfffffe0007769114), 0xfffffe0007769c14–9c1c sets the local match flag at FP−0xb0 and saves the rule through the caller's rule pointer. At 9c28–9c30, the byte at rule+0x3f0 selects the quick path, which jumps via 9fc8–9fd4 straight to 9cc0.
2. A non-quick leaf advances. Upon exhausting the child, 9c58–9c60 passes the same flag by address to 0xfffffe00077672bc with ruleset 5. On wildcard child exit, 0xfffffe0007767340–7354 records the match on the enclosing anchor and **clears the local flag**. At 0xfffffe0007769ca8–9cbc, a zero flag returns PF_PASS through 9184, before the handoff at 9dfc–9f94. A quick leaf skips this reset.
3. The saved rule pointer survives the early return. Ordinary PF accounting can increment it when no subsequent filter or state replaces it. See the [filter rule selection](https://github.com/apple-oss-distributions/xnu/blob/xnu-12377.121.6/bsd/net/pf.c#L5356-L5377) and [IPv4](https://github.com/apple-oss-distributions/xnu/blob/xnu-12377.121.6/bsd/net/pf.c#L10180-L10191) and [IPv6](https://github.com/apple-oss-distributions/xnu/blob/xnu-12377.121.6/bsd/net/pf.c#L10830-L10841) counters. The local paths at 0xfffffe0007768620–8670 and 0xfffffe000777c16c–c1bc update the same packet and byte fields at +0x290 and +0x2a0. This explains the apparent PF hits without delivery. The counters are a snapshot and cannot reconstruct the complete speed-test traffic.
4. The protocol byte at rule+0x3f6 is checked at 0xfffffe0007769338–9348. A zero protocol skips the protocol comparison. Neither a protocol-specific bulk rule nor replacing the LAN exclusions with `all` is needed.

### Queue ID and parser checks

The addresses in the report correspond to the **arm64e.x1** slice of /sbin/pfctl. The arm64e slice has different offsets. With `otool -arch arm64e.x1 -tV /sbin/pfctl`, 0x100017e88 loads the semantic value one 0xd0-byte slot back. Instructions 0x100017e94–7e98 store the number alongside 0x8000. The pipe-only branch uses 0x4000. At 0x10001bb4c–bb5c the parser writes the pair to SP+0x578/+0x57c relative to the rule at SP+0x170, i.e. +0x408/+0x40c. The printer reads those same fields at 0x10000b6d8 and 0x10000b6e0. The [XNU field names](https://github.com/apple-oss-distributions/xnu/blob/xnu-12377.121.6/bsd/net/pfvar.h#L824-L825) are dnpipe and dntype.

Varying the two operands independently with `/sbin/pfctl -vn -f -` establishes which value is stored. No rules were loaded.

| Input suffix | Parsed target | Exit |
| --- | --- | --- |
| pipe 18001 queue 18002 | queue 18002 | 0 |
| pipe 0 queue 18002 | queue 18002 | 0 |
| pipe 18002 queue 18002 | queue 18002 | 0 |
| pipe 45000 queue 18999 | queue 18999 | 0 |
| pipe 18002 queue 18001 | queue 18001 | 0 |
| pipe 18001 queue 0 | invalid number | 1 |
| pipe 18001 | pipe 18001 | 0 |
| queue 18002 | syntax error | 1 |

The kernel loads the target from +0x408 at 0xfffffe0007769dfc and the type from +0x40c at 9e68. At 0xfffffe00077f5a4c–5aac only 0x4000 selects the pipe lookup. [Type 0x8000 selects a queue](https://github.com/apple-oss-distributions/xnu/blob/xnu-12377.121.6/bsd/netinet/ip_dummynet.h#L322-L323), whose parent is obtained from the [configured flow set](https://github.com/apple-oss-distributions/xnu/blob/main/bsd/netinet/ip_dummynet.c#L1662-L1704). Using distinct queue IDs on one pipe is correct.

In /usr/sbin/dnctl's arm64e slice, the pipe and queue output loops test 0x4000 and 0x8000 at 0x100001c24 and 0x100001d8c, respectively. The queue formatter reads ID, parent and weight at 0x100001da8–1db4. The test feeds the original mixed listing to both show calls, then adds a repeated mask/header pair. The parser identifies queues by ID, reports 20 packets, 1,174 bytes and zero drops for High, and leaves missing Bulk counters unavailable. Numbered PF output is recognized. Status rejects the old non-quick bulk rules even if they show packet counts.

### Fix and offline replay

Both public IPv4 and IPv6 catch-alls are quick. On reinjection, XNU resumes matching after the prior rule (0xfffffe0007769164–9174 and 9bec–9c38). See [IPv4 output](https://github.com/apple-oss-distributions/xnu/blob/xnu-12377.101.15/bsd/netinet/ip_output.c#L506-L526), [IPv6 output](https://github.com/apple-oss-distributions/xnu/blob/main/bsd/netinet6/ip6_output.c#L517-L523) and [PF reentry](https://github.com/apple-oss-distributions/xnu/blob/xnu-12377.121.6/bsd/net/pf.c#L6362-L6416). Matching `no dummynet out quick` guards after the High rules stop those packets from being charged to Bulk a second time. These are dummynet actions only. No filter pass rules or packet tags were added. The compiled default generator passed `/sbin/pfctl -vn -a com.apple/dev.ftop.uplink-shaper -f -` with 10 High, 10 reentry guards and two Bulk expansions.

A temporary C harness compiled the published pf.c lines 3153–3196 and 6365–6400 verbatim, supplying one child, already matched candidate leaves and a synthetic rule list. It stops before I/O. It reproduced a retained pointer to 18002 with no dispatch under a non-quick wildcard leaf. A direct non-wildcard leaf and a quick wildcard leaf both selected 18002. Reinjected High selected Bulk without guards and no second queue with guards. This checks control flow only. Live throughput and queue activity still require a new owner capture.

## Delivery

The ad hoc development app is `~/Downloads/Ftop-dev28-shaper.app`, version 0.2.6 (28). Both copies passed deep strict signature verification with flags 0x10002, a single location entitlement set to true, and four 0755 executables without setuid. The process helper source has zero diff. Builds 26 and 27 retained their file hashes. Passive inspection returned ready for 27 and needsUpdate for 28. The panel CDHash and worker SHA-256 both changed, so the first enable refreshes the grant with one administrator prompt. Subsequent new sessions use device owner authentication.

The focused selection passed 96 tests. Two full executions of the unmodified `scripts/check.sh` in the main worktree both returned 0 and printed `check passed`. The second invocation used an independent SwiftPM build directory. Each reported 105 UI, 134 Sensors, 96 Core, 54 App and 15 CFtopSys tests (404 total in 51 suites). Each also completed its silent second test run. Both used the local temporary SwiftBuild environment.

Quit the running build 27 before opening 28, since a second copy otherwise hands off to the running panel. With the new grant, check SSID autofill in both editors and send a sustained public upload with a 3.5 Mbps setting. Look for rising Bulk flow counters and throughput near the cap, then check that disabling restores the old MTU. Confirm high-priority traffic separately. No live throttling result is claimed here.
