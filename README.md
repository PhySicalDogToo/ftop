<p align="center"><img src="docs/media/icon.png" width="112" alt="ftop snowy owl icon"></p>
<h1 align="center">ftop · Personal Enhanced Edition</h1>
<p align="center">
  A quiet, native floating monitor for Apple Silicon Macs —<br>
  enhanced with <strong>Hotspot Uplink Shaping</strong>, <strong>Per-Wi-Fi DNS Switching</strong>, and <strong>Per-Process GPU &amp; Network Rankings</strong>.
</p>
<p align="center">
  <a href="README.zh-CN.md">简体中文</a> ·
  <a href="https://github.com/PhySicalDogToo/ftop/releases/latest">Releases</a> ·
  <a href="#build-and-install">Build from Source</a>
</p>

<p align="center"><img src="docs/media/live.gif" width="760" alt="ftop floating panel"></p>

This is my personal fork of `ftop`. It keeps the lightweight, adaptive macOS floating panel (pure AppKit + Core Animation, no SwiftUI, no history graphs or disk clutter) and focuses on practical network and monitoring features I use every day:

| Enhancement | What it does |
| --- | --- |
| **Hotspot Uplink Shaper** | Caps upload bandwidth (`0.2–1000 Mbps`) with macOS PF + dummynet priority queues and optional MTU clamping to stop hotspot bufferbloat and drops — with Touch ID authorization and direct main-panel controls. |
| **Per-Wi-Fi DNS Rules** | Automatically applies verified system DNS per exact Wi-Fi name (plus a non-removable default rule), managed in a compact table-style editor. |
| **Process GPU & Network Rankings** | Ranks grouped apps by CPU, memory, driver-reported GPU activity, download, or upload directly inside the panel. |
| **Right-Click Quick Surface** | Always-visible **DNS Rules** and **Hotspot Shaper** Control Center-style tiles with live status and full hover details — no digging into **More**. |

---

## Hotspot Uplink Shaper

Uploads on cellular hotspots easily saturate the uplink buffer, causing high latency, stalled SSH/video calls, or dropped connections. ftop integrates native macOS PF + dummynet uplink shaping so interactive traffic stays responsive while bulk uploads stay capped.

- **Two-tier priority queues & temporary MTU clamp**: ICMP, DNS (`53`, `853`), and optional custom priority ports route through the high-priority queue (`18001`), while bulk upload traffic stays capped in queue `18002` (`4G 2.0M`, `5G 3.5M`, `Fast 10.0M`, or custom `0.2–1000 Mbps`). Optional temporary MTU clamping (`1280–1500`, default `1380`) reduces fragmentation.
- **Direct controls on the main panel**:
  - On small/standard panels: click the **arrow icon** to toggle shaping on/off, or click the **rate number** (`10M` / `Off` / `Auto`) to open a compact floating glass rate popover (`2M` / `3.5M` / `10M` presets, logarithmic slider, and numeric input).
  - On wide/large panels: automatically expands into a full-width native **inline glass slider** + live rate readout.
- **Per-Wi-Fi auto-shaping**: Add exact-match hotspot rules with one-click **Current Wi-Fi** autofill inside a freely resizable editor window (`380–880 pt`). Auto interface detection skips `utun` interfaces so VPN/proxy tunnels are left untouched.
- **Touch ID authorization (no repetitive password prompts)**: A one-time administrator password installs a narrowly scoped `sudoers` entry pinned to the signed, non-setuid `ftop-shaper-worker` binary's SHA-256 and `FtopPanel`'s CDHash. Afterwards, enabling shaping, startup arming, and hotspot roaming prompt **Touch ID** directly — background events never trigger an administrator password prompt. Revoke anytime in the UI or via `sudo ftop revoke-shaper`.
- **Safe & reversible**: Disabling shaping, quitting ftop, or an unexpected exit tears down the PF anchor/dummynet pipes and restores the original interface MTU. `ftop-helper` remains untouched.

<p align="center">
  <img src="docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-large-dark-active.png" width="760" alt="Large panel with inline uplink shaper slider">
</p>
<p align="center">
  <img src="docs/evidence/2026-12-26-control-dns-ui/references/shaper-resize-en-dark-760x860.png" width="520" alt="Hotspot Uplink Shaper settings window">&nbsp;&nbsp;
  <img src="docs/evidence/2026-12-25-hotspot-uplink-shaper/references/rate-popover-en-dark-active.png" width="220" alt="Floating rate popover">
</p>

Inspect shaper state without modifying anything:

```bash
ftop shaper --json
```

---

## Wi-Fi DNS Rules

ftop reads the current system DNS and applies verified per-Wi-Fi DNS configurations automatically as networks change.

- **Compact table-style editor**: View and edit all exact Wi-Fi rules in a resizable table (`Wi-Fi Name` | `Rule` | `Custom DNS`) with pinned headers, single-line comma/space-separated IPv4/IPv6 input, active-match highlighting, and one-click **Current Wi-Fi** rule creation.
- **Exact rules + Default DNS**: Rules match Wi-Fi names strictly (case- and space-sensitive). A separate **Default DNS** rule is always present and cannot be removed — exact rules win, and every other identifiable Wi-Fi uses the default.
- **Automatic or Custom IPv4/IPv6**: Choose **Automatic** (deletes manual `ServerAddresses` only) or enter validated custom IPv4/IPv6 resolvers (preferred first, alternate second; macOS may still pick any available resolver, so strict failover is not guaranteed).
- **Event-driven & guarded writes**: Driven by save, Wi-Fi/link/wake, and SystemConfiguration events with no polling timer. External DNS overrides are reapplied up to 5 times in a rolling 60-second window; the 6th pauses reassertion for that connection until reconnect or **Save & Apply**. Expired network authorization prompts once natively and re-verifies the current network before writing.
- **Privacy & boundaries**: Location permission is used solely to read the connected Wi-Fi name (shared with Hotspot Shaper). If the SSID or physical service cannot be verified, DNS is left untouched. ftop never inspects or edits Clash, Mihomo, TUN, or other proxy configs.

<p align="center">
  <img src="docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-en-dark-active-640.png" width="640" alt="Table-style Wi-Fi DNS rules editor">
</p>

Read the current system DNS snapshot without changing anything:

```bash
ftop dns --json
```

---

## Right-Click Control Surface

Right-clicking the panel or menu bar item opens a single translucent control block:

- **Module toggles & display controls**: Toggle individual modules, On Top, Menu Bar, Smooth motion, CPU/GPU **Columns**, Hide, Quit, and color palettes (**Sea**, **Graphite**, **Warm**).
- **Always-visible network quick tiles**: **DNS Rules** (showing the active primary DNS) and **Hotspot Shaper** (showing live active rate or status) sit directly on the main surface with full read-only snapshots on hover — no need to expand **More**.
- **More**: Expands cleanly in place for Menu bar metric, Update interval, Process row cap, Process ranking, Language, Updates, and opening the JSON5 config file.

<p align="center">
  <img src="docs/evidence/2026-12-26-control-dns-ui/references/control-en-dark-collapsed-active.png" width="420" alt="Right-click control panel with persistent DNS and Hotspot Shaper tiles">
</p>

---

## Process Rankings

The process list ranks grouped applications (folding helper processes under their parent app icon) by **CPU**, **Memory**, **GPU**, **Download**, or **Upload**. Every visible list offers the same ranking switches; the rich strip cycles via its ranking badge.

- **Network rankings** use native macOS TCP/UDP socket activity and display **Reading data…** until initial samples arrive. Switching away retains collection for 20 seconds for instant return; hiding the panel or turning off Processes stops it. Proxy/TUN traffic may appear under both the originating app and the proxy process.
- **GPU rankings** use driver-reported execution time per second, collected only while GPU ranking is visible without extra helper privileges. Overlapping work can exceed 100%, and values do not sum to whole-GPU utilization; unavailable counters remain unavailable.

---

## Adaptive Floating Monitor

Drag any edge to resize from a minimal strip to a multi-column detail view — the window snaps cleanly to the layout it renders, with zero clipping or empty margins. It displays current state only:

- Per-core CPU usage and frequency (with optional **Columns** toggle to reduce animation cost while keeping numeric readings);
- Memory usage, compressed memory, swap, and memory pressure;
- Total download/upload rates, current system DNS, and uplink shaper control;
- GPU usage, frequency, VRAM, and power; whole-machine power (also shown in flat strips) and available temperature sensors;
- Unavailable hardware sensors are shown honestly as unavailable, never faked as zero.

<p align="center"><img src="docs/media/sizes.png" width="760" alt="ftop at several sizes"></p>

---

## Build and Install

Requires **Apple Silicon** and **macOS 15 or later**. Prebuilt archives are published on [GitHub Releases](https://github.com/PhySicalDogToo/ftop/releases/latest) (extract and move `Ftop.app` to Applications).

To build from source (requires Xcode Command Line Tools):

```bash
git clone git@github.com:PhySicalDogToo/ftop.git
cd ftop
scripts/check.sh
scripts/bundle.sh
scripts/install.sh
```

`scripts/install.sh` installs `Ftop.app` into `~/Applications` and symlinks `ftop` into `~/.local/bin`.

## CLI & Usage

```bash
ftop                     # open the panel
ftop toggle              # hide or show the panel
ftop quit                # close the panel
ftop dns --json          # inspect current DNS and source (read-only)
ftop shaper --json       # inspect saved shaper settings and state (read-only)
ftop doctor              # inspect sensor availability
ftop doctor --network    # inspect process-network collection
sudo ftop grant          # optional: allow system-process visibility via ftop-helper
sudo ftop revoke-shaper  # remove the Touch ID shaper sudoers grant & worker
```

- Drag any edge to change layout; right-click anywhere on the panel or menu bar item for controls.
- Click **DNS Rules** or **Hotspot Shaper** directly in the right-click panel to open their editors.
- On the main panel, click the shaper arrow to toggle or click the numeric limit / drag the inline slider to adjust upload speed live.

---

## Validation and Scope

- Current build: **`0.2.6 (38)`**.
- `scripts/check.sh` enforces strict `swift format` linting, warnings-as-errors compilation, and two full test runs (`467` tests across `52` suites). Privileged DNS/PF writes are mocked in automated tests; real Touch ID, Location consent, and live network traffic are verified on hardware. [Build 38 validation evidence](docs/evidence/2026-12-26-control-dns-ui/dev38.md)
- Supports English and Simplified Chinese. Intentionally omits history graphs and disk panels.

## Origin and License

This personal enhanced edition is based on [Nongfsq/ftop](https://github.com/Nongfsq/ftop). It retains substantial upstream ftop code — including core monitoring, adaptive floating-panel layout, and sensor implementations — while adding hotspot uplink shaping with Touch ID authorization, table-based per-Wi-Fi DNS switching with a non-removable default rule, right-click quick network tiles, and per-process GPU/network rankings. Upstream ftop originated as a btop fork before being independently rewritten and shares no btop code. Licensed under [MIT](LICENSE).
