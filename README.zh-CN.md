<p align="center"><img src="docs/media/icon.png" width="112" alt="ftop 雪鸮图标"></p>
<h1 align="center">ftop · 个人增强版</h1>
<p align="center">
  一个给 Apple Silicon Mac 使用的原生浮动监视器，<br>
  新增按 Wi-Fi 自动切换 DNS 和进程 GPU／上传／下载排行。
</p>
<p align="center"><a href="README.md">English</a></p>

<p align="center"><img src="docs/media/live.gif" width="760" alt="ftop 浮动面板"></p>

这是我的 ftop 个人分支。它保留了安静、自适应的 macOS 监视面板，
重点加入了日常使用的功能：

- 根据当前 Wi-Fi 自动选择系统 DNS；
- 按当前下载、上传和驱动可见的 GPU 活动排列应用。

## 重点新功能：Wi-Fi DNS 规则

ftop 可以读取当前系统 DNS，并在 Wi-Fi 变化时应用经过验证的 DNS 设置。

- 可为具体 Wi-Fi 名称添加大小写和空格都精确匹配的规则。
- **默认 DNS** 是一条独立且无法删除的规则。精确规则优先，其他可识别 Wi-Fi
  全部使用默认规则。
- 每条规则可选 **自动获取**（删除手动 `ServerAddresses`）或自定义 IPv4／IPv6。
- 填写两个自定义 DNS 时，第一行为首选，第二行为备用。macOS 仍可能选择
  任一可用解析器，因此不保证严格主备切换。
- 保存、Wi-Fi／链路／唤醒和网络配置事件会触发检查，不轮询。外部改变 DNS 地址后会重新应用规则；
  60 秒滚动窗口内观察到第 6 次改写时，暂停当前连接的强制写入并保留外部值，重连或重新保存后恢复。
  每次写入仍需要有效的系统授权。
- 需要写入时若授权已过期且确认尚未保存，ftop 会主动请求一次 macOS 网络授权，
  成功后重新读取当前网络并匹配规则。取消或授权失败后，点击**保存并应用**才会再次询问；
  DNS 已符合规则时不会为续期而弹窗。
- 每次写入都保留原生授权、网络服务识别、冲突检查、提交／应用和写后验证。
- 定位权限只用于读取当前 Wi-Fi 名称。名称或物理网络服务无法确认时不修改 DNS。
- ftop 不检测或修改 Clash、Mihomo、TUN 以及其他代理软件配置。

<p align="center"><img src="docs/evidence/2026-10-29-default-dns-rule/references/dns-rules-zh-dark-active-520.png" width="520" alt="默认 DNS 和精确 Wi-Fi DNS 规则"></p>

浮窗也会显示当前 DNS 和来源。鼠标悬停在 **更多 → Wi-Fi DNS 规则** 可查看完整的
只读快照，也可以运行：

```bash
ftop dns --json
```

## 进程排行

进程列表可按 CPU、内存、GPU、下载或上传排序。每个可见列表都有同样的切换按钮，
细横条可点击当前排行图标循环切换。网络排行使用 macOS 报告的原生 TCP／UDP
套接字活动，首次采样期间显示**“数据读取中”**。切到其他排行后保留采集 20 秒，
方便快速切回；隐藏浮窗或关闭进程模块时停止采集。

代理和 TUN 流量可能同时出现在原应用和代理进程下。这是应用活动排行，不是物理网卡总流量。

GPU 排行按驱动报告的执行时间换算，仅在显示 GPU 进程排行时读取，无需新增辅助程序权限。
部分应用或驱动可能无法读取，计数也可能延后更新；并行工作可叠加，数值可能超过 100%。
它不等同于主界面的整机 GPU 利用率。首次读取需要建立基线，未知数据保持不可用。

## 系统监视

浮动面板仍可从极窄长条自适应到完整进程视图，不裁切内容，不留无用空白。
它只显示当前状态：

- 每核占用和频率；
- 内存、压缩、交换和压力；
- 总下载和上传速率；
- GPU 占用、频率、显存和功耗；
- 整机功耗和可用温度传感器；
- 带原生图标、合并帮助进程的应用列表；
- 当前系统 DNS。

硬件没有提供的读数会显示为“不可用”，不会冒充为 0。

![ftop 的多种尺寸](docs/media/sizes.png)

## 构建和安装

个人版适用于 Apple Silicon 和 macOS 15 或更高版本。下载 ZIP，解压后将 `Ftop.app`
移入「应用程序」。[GitHub 下载页](https://github.com/PhySicalDogToo/ftop/releases/latest)

从源码构建需要安装 Xcode 命令行工具。

```bash
git clone git@github.com:PhySicalDogToo/ftop.git
cd ftop
scripts/check.sh
scripts/bundle.sh
scripts/install.sh
```

这会把 `Ftop.app` 安装到 `~/Applications`，并把 `ftop` 命令链接到 `~/.local/bin`。

## 使用

```bash
ftop                    # 打开面板
ftop toggle             # 隐藏或显示
ftop quit               # 退出
ftop doctor             # 检查传感器可用性
ftop doctor --network   # 检查进程网络采集
```

- 拖动边缘切换布局，右键打开设置。
- 设置中的 **柱体** 开关可关闭 CPU/GPU 柱体绘制与动画，保留数值；开启功耗后，扁平横条也显示整机功耗。
- 使用列表上方按钮或 **更多 → 进程排序**，选择 CPU、内存、GPU、下载或上传。
- 在 **更多 → Wi-Fi DNS 规则** 中配置默认和精确规则。
- `sudo ftop grant` 可选地允许显示系统进程；它只使用源码中那个不接受参数的小型辅助程序。

## 验证和边界

当前构建为 `0.2.6 (25)`。`scripts/check.sh` 检查严格格式、无警告构建，并运行两轮完整测试。
DNS 写入测试全部使用模拟后端。[构建 25 验证记录](docs/evidence/2026-11-28-columns-strip-power/validation.md)

ftop 支持中文和英文，故意不加入历史曲线和磁盘面板。macOS 私有传感器接口可能随系统
版本变化，缺失读数会如实标记。

## 来源和许可证

本项目是基于 [Nongfsq/ftop](https://github.com/Nongfsq/ftop) 开发的个人增强版本，
保留了上游 ftop 的核心监控、浮窗布局和传感器实现，并新增 Wi‑Fi DNS 自动切换、
不可删除的默认 DNS 规则及进程网络排行等功能。上游 ftop 最初由 btop 派生，后来已独立重写，
当前不共享 btop 代码。项目采用 [MIT](LICENSE) 许可证。
