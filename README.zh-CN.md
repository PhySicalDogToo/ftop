<p align="center"><img src="docs/media/icon.png" width="112" alt="ftop 雪鸮图标"></p>
<h1 align="center">ftop · 个人增强版</h1>
<p align="center">
  一款安静、轻量的 Apple Silicon Mac 原生浮动监视器 ——<br>
  新增<strong>热点防断网上行限速</strong>、<strong>按 Wi-Fi 自动切换 DNS</strong> 与 <strong>进程 GPU／网络排行</strong>。
</p>
<p align="center">
  <a href="README.md">English</a> ·
  <a href="https://github.com/PhySicalDogToo/ftop/releases/latest">下载发布版</a> ·
  <a href="#构建与安装">从源码构建</a>
</p>

<p align="center"><img src="docs/media/live.gif" width="760" alt="ftop 浮动面板"></p>

这是我的 `ftop` 个人增强分支。它完整保留了原生 AppKit + Core Animation 的流畅自适应浮窗体验（无 SwiftUI、无历史曲线、无冗余磁盘面板），并聚焦日常高频痛点加入了以下实用功能：

| 核心增强 | 解决的问题 |
| --- | --- |
| **热点防断网（上行整形）** | 基于 macOS 原生 PF + dummynet 限制上传速率（`0.2–1000 Mbps`）并划分高/普通优先级队列、可选临时调小 MTU，防止连手机热点上传时卡死断流；支持触控 ID 授权与主面板一键调速。 |
| **Wi-Fi DNS 自动切换** | 按精确 Wi-Fi 名称自动切换并校验系统 DNS（带不可删除的「默认 DNS」兜底），提供紧凑高效的表格化规则编辑窗格。 |
| **进程 GPU／网络排行** | 在同一进程列表内按 CPU、内存、驱动可见的 GPU 活动、下载或上传速率实时排序。 |
| **右键直达快捷卡片** | 右键菜单主界面常驻「DNS 规则」与「热点防断网」毛玻璃快捷入口，实时展示主 DNS 与限速状态，无需再点开「更多」。 |

---

## 热点防断网（上行限速整形）

Mac 连接手机热点上传文件、同步代码或推送镜像时，很容易打满上行缓存导致延迟飙升、SSH/会议卡顿甚至热点断流。ftop 内置了原生 macOS PF + dummynet 上行限速与优先级队列，在限制大流量上传的同时保障关键交互流畅。

- **双队列分级 + 可选临时 MTU**：ICMP、DNS（`53`、`853`）及自定义优先端口走高优先级队列（`18001`），普通上传流量受限于队列 `18002`（内置 `4G 2.0M`、`5G 3.5M`、`高速 10.0M` 与 `0.2–1000 Mbps` 自定义档位）；可选临时调整 MTU（`1280–1500`，默认 `1380`）降低分片丢包。
- **主面板直接操控**：
  - **小/常规窗口**：点击左边的**箭头圆点**一键开关限速；点击右边的**限速数值**（`10M` / `Off` / `Auto`）原地弹出毛玻璃调速浮层（快捷档 + 对数滑块 + 数字输入）。
  - **宽/大窗口**：自动展开为全宽原生**内联毛玻璃滑块** + 实时数值显示，拖动即时生效。
- **按热点 Wi-Fi 自动启用**：支持添加精确匹配的 Wi-Fi 规则与一键填入「当前 Wi-Fi」，设置窗口支持四边自由拖拽缩放（`380–880 pt`）。自动选网卡会跳过 `utun` 虚拟网卡，不干扰 VPN／代理隧道。
- **触控 ID 授权（告别反复输密码）**：首次启用时输入一次管理员密码，配置仅绑定已签名、非 setuid 的 `ftop-shaper-worker`（校验 SHA-256 与 `FtopPanel` CDHash）的受限 `sudoers` 规则；之后手动开关、前台启动与切热点自动恢复均直接弹出**触控 ID** 验证，绝不在后台主动弹出密码框。可随时在界面内一键撤销，或运行 `sudo ftop revoke-shaper`。
- **安全可逆**：关闭限速、退出应用或进程异常退出时自动清理 PF 锚点与队列，并完整恢复网卡原始 MTU；不改动 `ftop-helper`。

<p align="center">
  <img src="docs/evidence/2026-12-25-hotspot-uplink-shaper/references/panel-large-dark-active.png" width="760" alt="大面板内联上行限速滑块">
</p>
<p align="center">
  <img src="docs/evidence/2026-12-26-control-dns-ui/references/shaper-resize-zh-dark-760x860.png" width="520" alt="热点防断网设置窗口">&nbsp;&nbsp;
  <img src="docs/evidence/2026-12-25-hotspot-uplink-shaper/references/rate-popover-zh-dark-active.png" width="220" alt="快捷调速浮层">
</p>

只读查看当前限速配置与会话状态：

```bash
ftop shaper --json
```

---

## Wi-Fi DNS 规则

ftop 可读取当前系统 DNS，并在切换 Wi-Fi 时自动应用经过验证的 DNS 设置。

- **紧凑表格化设置窗格**：采用固定表头的表格布局（`Wi-Fi 名称` | `规则` | `自定义 DNS`），一屏轻松查看多条 Wi-Fi 规则，支持窗口缩放、单行逗号／空格分隔输入多个 IPv4／IPv6、当前命中规则高亮标识与一键添加「当前 Wi-Fi」。
- **精确规则 + 默认 DNS**：规则严格区分大小写与空格；独立的**默认 DNS** 规则不可删除——命中精确规则时优先应用，其余可识别 Wi-Fi 均使用默认规则。
- **自动获取或自定义地址**：每条规则可选**自动获取**（仅删除手动 `ServerAddresses`）或自定义 IPv4／IPv6（首位首选、次位备用；macOS 仍可能选用任一可用解析器，不保证严格主备切换）。
- **事件驱动与安全校验**：由保存、Wi-Fi／链路／唤醒及系统网络配置事件触发，无后台轮询。外部改写 DNS 时自动重新应用，60 秒滚动窗口内观察到第 6 次外部改写后暂停本次连接的强制写入并保留外部值（重连或重新保存后恢复）；授权过期时原生弹窗续期一次并重新校验当前网络后才写入。
- **隐私与边界**：定位权限仅用于读取当前连接的 Wi-Fi 名称（与热点防断网共用），无法确认名称或物理服务时不改动 DNS；不读取也不修改 Clash、Mihomo、TUN 等任何代理配置。

<p align="center">
  <img src="docs/evidence/2026-12-26-control-dns-ui/references/dns-rules-zh-dark-active-640.png" width="640" alt="表格化 Wi-Fi DNS 规则编辑器">
</p>

只读查看当前系统 DNS 快照：

```bash
ftop dns --json
```

---

## 右键快捷控制面板

在浮窗或菜单栏数字上右键，即可呼出一整块毛玻璃控制面板：

- **模块与显示开关**：一键开关各监控模块、置顶、菜单栏、平滑动画、CPU/GPU **柱体**绘制、收起、退出及三套配色（**海**、**石墨**、**暖**）。
- **常驻网络快捷卡片**：**DNS 规则**（显示当前主 DNS）与**热点防断网**（显示实时限速状态与速率）直接常驻在主界面下方，鼠标悬停即可查看完整详情，点击直达设置页，无需再展开「更多」。
- **更多设置**：展开后集中管理菜单栏显示项、刷新间隔、进程行数上限、进程排序、语言、更新策略与打开 JSON5 配置文件。

<p align="center">
  <img src="docs/evidence/2026-12-26-control-dns-ui/references/control-zh-dark-collapsed-active.png" width="420" alt="右键控制面板常驻 DNS 与热点防断网快捷卡片">
</p>

---

## 进程排行

进程列表将应用的帮助进程合并到主应用图标下，支持按 **CPU**、**内存**、**GPU**、**下载** 或 **上传** 排序。每个可见列表都自带切换按钮，细横条可点击排行图标循环切换。

- **网络排行**读取 macOS 原生 TCP／UDP 套接字活动，首次采样期间显示**“数据读取中”**；切走后保留采集 20 秒便于快速切回，隐藏浮窗或关闭进程模块即停止采集。代理／TUN 流量可能同时出现在原应用和代理进程下。
- **GPU 排行**按驱动报告的每秒执行时间换算，仅在显示 GPU 排行时采集，无需额外辅助程序权限。并行任务可叠加超过 100%，不等同于整机 GPU 利用率，缺失读数保持不可用。

---

## 自适应浮动监视

拖动任意边缘即可在极简长条、紧凑卡片、多列详细视图之间无缝切换——窗口自动贴合所选布局，绝不裁切内容、不留空白。面板只呈现当前实时状态：

- 每核 CPU 占用与频率（可在右键菜单关闭**柱体**以减少动画开销并保留数值）；
- 内存、压缩内存、交换空间与内存压力；
- 总下载／上传速率、当前系统 DNS 与上行限速控制；
- GPU 占用、频率、显存与功耗；整机功耗（扁平横条同样支持）与可用温度传感器；
- 硬件未提供的指标如实标为不可用，绝不伪造为 `0`。

<p align="center"><img src="docs/media/sizes.png" width="760" alt="ftop 的多种尺寸"></p>

---

## 构建与安装

适用于 **Apple Silicon** 及 **macOS 15 或更高版本**。可直接前往 [GitHub Releases](https://github.com/PhySicalDogToo/ftop/releases/latest) 下载压缩包，解压后将 `Ftop.app` 拖入「应用程序」。

从源码构建（需要 Xcode 命令行工具）：

```bash
git clone git@github.com:PhySicalDogToo/ftop.git
cd ftop
scripts/check.sh
scripts/bundle.sh
scripts/install.sh
```

`scripts/install.sh` 会将 `Ftop.app` 安装到 `~/Applications`，并将 `ftop` 命令链接到 `~/.local/bin`。

## 常用命令与操作

```bash
ftop                     # 打开浮窗面板
ftop toggle              # 显示或隐藏面板
ftop quit                # 退出应用
ftop dns --json          # 只读查看当前 DNS 与来源
ftop shaper --json       # 只读查看上行限速配置与状态
ftop doctor              # 检查各传感器可用性
ftop doctor --network    # 检查进程网络采集状态
sudo ftop grant          # 可选：允许 ftop-helper 读取系统进程
sudo ftop revoke-shaper  # 撤销热点防断网触控 ID 授权规则并移除工作进程
```

- 拖动窗口边缘即可切换布局，右键浮窗或菜单栏数字打开控制面板。
- 在右键面板中直接点击 **DNS 规则** 或 **热点防断网** 卡片进入设置；悬停即可查看完整状态。
- 在主面板上，点限速箭头一键开关，点数值弹浮层调速，或在宽屏模式下直接拖动内联滑块。

---

## 验证与边界

- 当前版本：**`0.2.6 (38)`**。
- `scripts/check.sh` 统一执行严格格式化检查、警告即错误编译以及两轮全量自动化测试（52 个测试组共 `467` 项测试）。自动化测试中的特权 DNS／PF 写入均使用模拟后端，真实触控 ID、定位授权与真机网络流量在实机环境验证。[构建 38 验证记录](docs/evidence/2026-12-26-control-dns-ui/dev38.md)
- 支持简体中文与英文，刻意不包含历史趋势图与磁盘面板。

## 来源与许可证

本项目基于 [Nongfsq/ftop](https://github.com/Nongfsq/ftop) 开发，保留了上游 ftop 的核心监控、自适应浮窗布局与传感器实现，并在此基础上新增了热点防断网上行整形（含触控 ID 授权与主面板快捷调速）、表格化 Wi-Fi DNS 自动切换（含不可删除默认规则）、右键常驻网络快捷卡片及进程 GPU／网络排行等功能。上游 ftop 最初由 btop 派生，后已独立重写，目前不共享任何 btop 代码。采用 [MIT](LICENSE) 许可证开源。
