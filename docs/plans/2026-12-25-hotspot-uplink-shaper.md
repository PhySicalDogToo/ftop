# Plan: Hotspot Uplink Shaper in ftop

Date: 2026-12-25  
Owner decisions:
- Build directly in `main` worktree on top of `0.2.6 (build 25)`.
- In dev32, the arrow toggles shaping. The adjacent status or number opens a floating rate editor. Strips and the smallest layout retain only the arrow. In sufficiently wide detailed and multi-column layouts, DNS and the shaper occupy separate rows, with a draggable rate slider between the arrow and number. Right-click → More → Hotspot Shaper opens the full editor.
- All three sliders use the shared 0.2–1000 Mbps scale. On the main panel and rate popover, dragging previews the rate and release saves the final value. Presets and Enter also commit. Preserve each commit while coalescing consecutive previews. The full editor retains its Save & Apply workflow.
- Current Wi-Fi fills the first empty rule or appends a rule. Current in a rule fills that specific SSID. Preserve exact SSID bytes, existing draft values and the automatic switch. Wi-Fi Access is the explicit permission action.
- The 2026-12-26 owner decision replaces per-session administrator prompts. On first activation, one administrator authorization installs the restricted grant and starts the worker. Later sessions use device owner authentication with Touch ID, Apple Watch or the login password. The same worker stays alive while shaping or watching automatic rules.
- Scope in v1: manual toggle, presets (4G `2.0 Mbps`, Narrow 5G `3.5 Mbps`, Fast `10.0 Mbps`, Custom), live bandwidth hot-update, temporary MTU clamp (`1280...1500`, default `1380`), custom high-priority ports, real-time High/Bulk queue stats (polled only while UI panel is open), Wi-Fi SSID automatic enable/disable rules, startup orphan reconciliation, exit/crash automatic restore, and `ftop shaper [--json]` CLI inspection.

## Source Specification
- `/Users/wuligou/ChatGPT工程/杂项文件整理/macOS热点防断网上行整形功能需求与技术规格书.md`

## Hard Boundaries & Safety Rules
1. **Never touch `Sources/ftop-helper`**: it may be installed setuid root and must stay argument-free, env-free, and file-write-free.
2. **New non-setuid worker binary**: `Sources/ftop-shaper-worker` packaged into `Ftop.app/Contents/MacOS/ftop-shaper-worker` (signed in `scripts/bundle.sh`, NOT setuid).
   - One administrator-authorized setup installs `/usr/local/libexec/ftop/ftop-shaper-worker` (root:wheel 0755) and `/etc/sudoers.d/ftop-shaper` (root:wheel 0440). Validate the temporary rule with `visudo -cf` before publishing it. Restrict sudo to the exact account, worker SHA-256, path and anchored socket/PID/token arguments. User sessions launch only via `/usr/bin/sudo -n`.
   - Socket credentials alone cannot establish that the app requested local authentication. A root-managed worker attribute binds the grant to the account, policy and hardened panel's code directory hash. The worker checks the socket peer's audit token and signed identity before accepting any command. A changed worker or panel requires renewed setup.
   - Inspect the grant passively at startup, when opening the editor, and after mutations. Keep it out of the 1.5-second queue polling loop. The status card explains the four grant states and offers Revoke Touch ID for a ready grant. Revocation first persists automatic rules as disabled, then shuts down the session and removes the policy before the worker. Refresh both states after success, cancellation or failure. The administrator CLI alternative is `sudo ftop revoke-shaper` after ending the session. Neither path changes the independent process-monitoring helper.
   - Connects to the coordinator's Unix domain socket, verifies a random 256-bit token, and watches both socket EOF and parent PID exit (`kqueue EVFILT_PROC NOTE_EXIT`).
   - On socket close OR parent exit (including `kill -9`), automatically performs full `disable` cleanup (clear private PF anchor, delete dummynet queues/pipe, `pfctl -X <token>`, restore original MTU, remove state file) and exits.
   - Strict argument validation before `posix_spawn`: interface matches `^[a-z]+[0-9]+$` and rejects `utun*`, `lo*`, `bridge*`, `awdl*`; bandwidth `0.2...1000.0` Mbps; MTU `1280...1500`; ports `1...65535`; pipe/queue IDs in safe range (defaults `18001` / `18001` / `18002`). Never invoke `/bin/sh` with user input.
3. **PF / Dummynet / MTU invariants**:
   - Anchor name: `com.apple/dev.ftop.uplink-shaper` (must be under `com.apple/*`).
   - Never modify `/etc/pf.conf`. Never run global `pfctl -F all` or `pfctl -d`.
   - Use pure `dummynet` negated-table rules (`to !<uplink_shaper_lan4>` and `to !<uplink_shaper_lan6>`) covering both IPv4 (`inet`) and IPv6 (`inet6`) with zero `pass` statements.
   - Build 28 requires quick on every queue action in the wildcard child. Mirror the High selectors as `no dummynet out quick` before Bulk to stop reinjection from charging both queues. Validate quick on readback. See [the kernel trace and replay](../evidence/2026-12-25-hotspot-uplink-shaper/dev28.md).
   - Shared parent pipe (`18001`) with adaptive shallow queue: `clamp(floor(bandwidthKbps * 125 * 0.05), 16KB, 64KB)`. High queue (`18001`, weight `100`, `16Kbytes`) for ICMP, ICMPv6, UDP/TCP `53`, `853`, and configured extra ports; Bulk queue (`18002`, weight `10`, `queueBytes`) for remaining public IPv4/IPv6 outbound traffic.
   - Save PF enable token (`pfctl -E` -> `Token : <id>`) and original MTU in `/var/run/dev.ftop.uplink-shaper.json`. Reuse/reconcile existing token on re-enable to prevent token leaks. Release only our token via `pfctl -X <token>`.
   - MTU adjustment uses non-persistent `/sbin/ifconfig <iface> mtu <value>` ONLY. Never call `networksetup -setMTU`.
4. **Module boundaries (`Package.swift`)**:
   - `FtopCore`: Foundation-only models, presets, validation, shallow-buffer formula, pure PF rule text builder, Wi-Fi auto-shaper policy state machine, and config additions.
   - `FtopSensors`: physical outbound interface detection (skipping `utun*`, `lo*`, `bridge*`, `awdl*`; preferring active Wi-Fi interface or highest-priority physical service so Clash/Mihomo TUN mode works), persisted configuration store (`~/.config/ftop/uplink-shaper.json`), session worker client/runtime, `dnctl`/`pfctl`/`ifconfig` parsers, and injectable fake backend protocol.
   - `FtopUI`: never imports `FtopSensors`. All colors, typography, and spacing live only in `Sources/FtopUI/Theme.swift`. Pure AppKit (no SwiftUI). Fixed width reservation for panel badge/text so layout never depends on current reading.
   - `FtopApp`: `UplinkShaperCoordinator` integrating Wi-Fi events (`DNSWiFiMonitor`), session lifecycle, quit/update guards, and UI bindings.
   - `ftop`: read-only `ftop shaper [--json]` command.
5. **Offline testing**: `scripts/check.sh` must remain 100% offline using fake backends — unit tests must never invoke real `pfctl`/`dnctl`/`ifconfig` writes or trigger macOS authorization dialogs.

## Phased Execution
1. **Phase 1 (Worker A - Core/Backend/Worker/CLI)**:
   - Dry-run validate PF rule syntax on local macOS (`pfctl -vn -f -`).
   - Implement `FtopCore` shaper models, validation, rule builder, and auto-trigger policy.
   - Implement `Sources/ftop-shaper-worker` + `Package.swift` + `scripts/bundle.sh`.
   - Implement `FtopSensors` store, interface resolver, parser, worker runtime, and fake-backend test seam.
   - Add read-only `ftop shaper [--json]` CLI command.
   - Add thorough unit tests in `FtopCoreTests` and `FtopSensorsTests`, pass `scripts/check.sh`.
2. **Phase 2 (Worker B - UI/App Integration/Visuals)**:
   - Add `ModuleID.shaper` (optional, default visible) and `Glyph.shaper` + `Theme.swift` tokens.
   - Integrate lightweight clickable badge into `Scene`, `SceneBuilder`, `PanelModel`, and `PanelCanvas` across all layout forms (with fixed-width reservation, distinct hover hints, an arrow toggle, a rate popover and an inline slider where space permits).
   - Add `More → Hotspot Shaper` row in `ControlPanel` and implement native `UplinkShaperPanel` / `UplinkShaperContent` (presets, live slider, MTU, extra ports, Wi-Fi auto-trigger rules, on-demand queue stats).
   - Implement `UplinkShaperCoordinator` in `FtopApp` and wire `main.swift` (startup reconcile, Wi-Fi events, quit cleanup, update guard).
   - Add `FtopUITests` (fit sweep, renders, control panel, shaper panel) and `FtopAppTests` (coordinator tests), regenerate reference PNGs, and pass `scripts/check.sh`.
3. **Phase 3 (Early Dev Build & Final Review)**:
   - Build and sign local dev App to `~/Downloads/Ftop-dev26-shaper.app` (without touching existing Apps) for owner's live hotspot test.
   - Review all diffs, reference images, and docs (`docs/architecture/`, `docs/product/`, `docs/progress/`, `README*.md`).
