import AppKit
import FtopCore

@MainActor
final class UplinkShaperContent: NSView, NSTextFieldDelegate {
    enum Action { case toggle, save, close, grant, current(ShaperRuleView?), revoke, rate(Double, UplinkShaperPreset) }
    var onAction: ((Action) -> Void)?
    var onResize: (() -> Void)?
    private(set) var isDirty = false
    private(set) var minimumHeight = PanelStyle.shaperPanelMinHeight
    private(set) var rows: [ShaperRuleView] = []
    private var original = UplinkShaperConfiguration.defaults
    private weak var editingRule: ShaperRuleView?
    private var status = UplinkShaperStatus()
    private var busy = false

    let scroll = NSScrollView()
    private let document = ShaperDocument()
    private let banner = ShaperCard()
    private let bandwidth = ShaperCard()
    private let network = ShaperCard()
    private let wifi = ShaperCard()
    private let queues = ShaperCard()

    let phase = heading("")
    let toggle = NSButton(title: "", target: nil, action: nil)
    private let identity = note()
    let guidance = note()
    let grantHint = note()
    let revoke = NSButton(title: Strings.pick("Revoke Touch ID", "撤销指纹授权"), target: nil, action: nil)
    private let limitLabel = heading(Strings.pick("Upload limit", "上行限速"))
    let preset = NSSegmentedControl(labels: presetLabels, trackingMode: .selectOne, target: nil, action: nil)
    let slider = NSSlider(
        value: UplinkShaperRateScale.fraction(forMbps: UplinkShaperConfiguration.defaults.manualConfig.uploadLimitMbps), minValue: 0, maxValue: 1, target: nil,
        action: nil)
    let rate = NSTextField()
    private let units = heading("Mbps")
    private let recommendation = note(Strings.pick("Try 70%–75% of measured hotspot upload.", "建议设为热点实测上行速率的 70%–75%。"))
    private let interfaceLabel = heading(Strings.pick("Interface", "网络接口"))
    let automatic = NSButton(checkboxWithTitle: Strings.pick("Auto (skip utun)", "自动（跳过 utun）"), target: nil, action: nil)
    let interface = NSTextField()
    let clamp = NSButton(checkboxWithTitle: Strings.pick("Temporary MTU", "临时调整 MTU"), target: nil, action: nil)
    let mtu = NSTextField()
    private let range = note("1280–1500")
    let ports = NSTextField()
    private let portsLabel = heading(Strings.pick("Priority ports", "优先端口"))
    private let portsHint = note(Strings.pick("53 and 853 are built in. Separate extra ports with commas.", "已内置 53 和 853，其他端口用逗号分隔。"))
    let enabled = NSSwitch()
    private let autoLabel = heading(Strings.pick("Auto-enable on hotspot Wi-Fi", "连接热点 Wi-Fi 时自动启用"))
    let access = note()
    let grant = NSButton(title: Strings.pick("Wi-Fi Access…", "Wi-Fi 权限…"), target: nil, action: nil)
    let current = NSButton(title: Strings.pick("Current Wi-Fi", "当前 Wi-Fi"), target: nil, action: nil)
    let add = NSButton(title: Strings.pick("Add Rule", "添加规则"), target: nil, action: nil)
    private let rulesHint = note(Strings.pick("Wi-Fi names must match exactly, including case.", "Wi-Fi 名称须完全一致，区分大小写。"))
    private let queueTitle = heading(Strings.pick("Queues", "队列统计"))
    let high = note()
    let bulk = note()
    let notice = note()
    let save = NSButton(title: Strings.pick("Save & Apply", "保存并应用"), target: nil, action: nil)
    let close = NSButton(title: Strings.pick("Close", "关闭"), target: nil, action: nil)
    private var cards: [ShaperCard] { [banner, bandwidth, network, wifi, queues] }

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        scroll.drawsBackground = false
        scroll.hasVerticalScroller = true
        scroll.autohidesScrollers = true
        scroll.borderType = .noBorder
        scroll.documentView = document
        for view in [scroll, notice, close, save] { addSubview(view) }
        cards.forEach { document.addSubview($0) }
        banner.add([phase, toggle, identity, guidance, grantHint, revoke])
        bandwidth.add([limitLabel, preset, slider, rate, units, recommendation])
        network.add([interfaceLabel, automatic, interface, clamp, mtu, range, portsLabel, ports, portsHint])
        wifi.add([enabled, autoLabel, access, grant, current, add, rulesHint])
        queues.add([queueTitle, high, bulk])
        for button in [grant, current, add, revoke] { button.controlSize = .small }
        revoke.toolTip = Strings.pick(
            "Stops shaping and turns off automatic Wi-Fi rules before revoking authorization.",
            "撤销授权前会停止限速并关闭 Wi-Fi 自动规则。")
        current.toolTip = Strings.pick("Fill the first empty rule or add the connected Wi-Fi.", "填入第一条空白规则，或新增当前 Wi-Fi 规则。")
        slider.isContinuous = true
        preset.controlSize = .small
        preset.segmentStyle = .rounded
        preset.font = .systemFont(ofSize: PanelStyle.shaperPresetSize, weight: .medium)
        for (field, label) in [(rate, "Mbps"), (interface, interfaceLabel.stringValue), (mtu, "MTU"), (ports, portsLabel.stringValue)] {
            field.delegate = self
            field.setAccessibilityLabel(label)
        }
        slider.setAccessibilityLabel(limitLabel.stringValue)
        preset.setAccessibilityLabel(Strings.pick("Preset", "预设"))
        enabled.setAccessibilityLabel(autoLabel.stringValue)
        interface.placeholderString = "en0"
        ports.placeholderString = "39933"
        rate.alignment = .right
        mtu.alignment = .right
        save.keyEquivalent = "\r"
        close.keyEquivalent = "\u{1b}"
        for (control, action, id) in [
            (toggle as NSControl, #selector(toggleAction), "toggle"),
            (preset, #selector(presetChanged), "preset"),
            (slider, #selector(sliderChanged), "slider"),
            (rate, #selector(commitRate), "rate"),
            (automatic, #selector(changed), "automatic"),
            (clamp, #selector(changed), "clamp"),
            (enabled, #selector(changed), "enabled"),
            (grant, #selector(grantAction), "access"),
            (current, #selector(currentAction), "current"),
            (revoke, #selector(revokeAction), "revoke"),
            (add, #selector(addAction), "add"),
            (save, #selector(saveAction), "save"),
            (close, #selector(closeAction), "close"),
        ] {
            control.target = self
            control.action = action
            control.setAccessibilityIdentifier("ftop.shaper." + id)
        }
        updateAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    private func updateAppearance() {
        layer?.backgroundColor = PanelStyle.controlColor.cgColor
        for card in cards { card.layer?.backgroundColor = PanelStyle.controlDiscColor.cgColor }
        rows.forEach { $0.updateAppearance() }
    }

    func load(_ config: UplinkShaperConfiguration, status: UplinkShaperStatus) {
        original = config
        rows.forEach { $0.removeFromSuperview() }
        rows.removeAll()
        config.wifiRules.forEach(append)
        enabled.state = config.autoRulesEnabled ? .on : .off
        let manual = config.manualConfig
        interface.stringValue = manual.interface == "auto" ? "" : manual.interface
        automatic.state = manual.interface == "auto" ? .on : .off
        ports.stringValue = manual.extraHighPrioPorts.map(String.init).joined(separator: ", ")
        editingRule = status.autoTriggered ? rows.first { $0.ssid.stringValue.utf8.elementsEqual((status.matchedSSID ?? "").utf8) } : nil
        if let editingRule {
            loadProfile(editingRule)
        } else {
            setRate(manual.uploadLimitMbps, preset: manual.preset)
            clamp.state = manual.enableMtuClamp ? .on : .off
            mtu.stringValue = String(manual.targetMtu)
        }
        isDirty = false
        setNotice("")
        updateEnabled()
    }

    func manualDraft() throws -> UplinkShaperConfig {
        var value = original.manualConfig
        value.interface = automatic.state == .on ? "auto" : interface.stringValue.trimmingCharacters(in: .whitespaces)
        let list = ports.stringValue.trimmingCharacters(in: .whitespaces)
        value.extraHighPrioPorts =
            try list.isEmpty
            ? []
            : list.split(separator: ",", omittingEmptySubsequences: false).map {
                guard let port = Int($0.trimmingCharacters(in: .whitespaces)) else { throw UplinkShaperValidationError.port }
                return port
            }
        value.uploadLimitMbps = try parseRate(rate.stringValue)
        value.preset = UplinkShaperPreset.allCases[preset.selectedSegment]
        value.enableMtuClamp = clamp.state == .on
        guard let number = Int(mtu.stringValue) else { throw UplinkShaperValidationError.mtu }
        value.targetMtu = number
        return try value.validated()
    }

    func draft() throws -> UplinkShaperConfiguration {
        var manual = try manualDraft()
        if editingRule != nil {
            // The live profile belongs to the matching SSID. Leave the saved
            // manual rate and clamp untouched when saving that rule.
            let shared = manual
            manual = original.manualConfig
            manual.interface = shared.interface
            manual.extraHighPrioPorts = shared.extraHighPrioPorts
        }
        return try UplinkShaperConfiguration(
            autoRulesEnabled: enabled.state == .on, manualConfig: manual,
            wifiRules: rows.map { try $0.rule() }
        ).validated()
    }

    func update(_ status: UplinkShaperStatus, grantStatus: UplinkShaperBiometricGrantStatus, accessHint: String, palette: PaletteID) {
        self.status = status
        save.bezelColor = PanelStyle(palette: palette).performanceColor
        grantHint.stringValue = Self.grantMessage(grantStatus)
        revoke.isHidden = grantStatus != .ready
        phase.stringValue = UplinkShaperPresentation.phase(status.phase)
        phase.textColor = PanelStyle(palette: palette).color(UplinkShaperPresentation.paint(status))
        toggle.title = status.enabled ? Strings.pick("Disable", "关闭限速") : Strings.pick("Enable", "启用限速")
        var details = [status.activeInterface ?? Strings.pick("Interface —", "接口 —")]
        if let limit = status.uploadLimitMbps { details.append("\(limit) Mbps") }
        details.append(UplinkShaperPresentation.mtu(status))
        let anchor = status.phase == .unavailable ? "—" : status.pfAnchorActive ? Strings.pick("on", "已加载") : Strings.pick("off", "未加载")
        details.append(Strings.pick("PF anchor ", "PF 锚点 ") + anchor)
        if status.autoTriggered, let name = status.matchedSSID { details.append("Wi-Fi “\(name)”") }
        identity.stringValue = details.joined(separator: "  ·  ")
        guidance.stringValue = status.message.isEmpty ? Self.hint(status.phase) : status.message
        if status.phase == .active, !editingCurrentProfile {
            guidance.stringValue = Strings.pick(
                "The active profile changed. Save or reopen before making live adjustments.",
                "生效的配置已改变。请保存或重新打开设置后再实时调速。")
        }
        guidance.textColor = UplinkShaperPresentation.paint(status) == .warning ? PanelStyle.warningColor : PanelStyle.secondaryColor
        limitLabel.stringValue = editingRule == nil ? Strings.pick("Upload limit", "上行限速") : Strings.pick("Hotspot rule · upload limit", "热点规则 · 上行限速")
        access.stringValue = status.message == accessHint ? "" : accessHint
        access.textColor = PanelStyle.warningColor
        high.stringValue = queue(Strings.pick("High", "高优先级"), status.highQueueStats, original.manualConfig.highQueueId)
        bulk.stringValue = queue(Strings.pick("Bulk", "普通"), status.bulkQueueStats, original.manualConfig.bulkQueueId)
    }

    static func grantMessage(_ status: UplinkShaperBiometricGrantStatus) -> String {
        switch status {
        case .notInstalled:
            Strings.pick(
                "First enable asks for your administrator password once to set up Touch ID; later enables use Touch ID (or Apple Watch / password).",
                "首次启用需输入一次管理员密码以配置触控 ID，后续均使用触控 ID（或 Apple Watch / 密码）授权。")
        case .needsUpdate:
            Strings.pick(
                "The app changed; next enable asks for your administrator password once to refresh Touch ID authorization.",
                "应用已更新，下次启用需重新输入一次管理员密码以更新触控 ID 授权。")
        case .ready:
            Strings.pick("Touch ID authorization is ready.", "触控 ID 授权已就绪，启用限速可直接按指纹验证。")
        case .unavailable:
            Strings.pick(
                "Persistent Touch ID authorization requires running from a signed Ftop.app.",
                "持久化触控 ID 授权需从已签名的 Ftop.app 运行。")
        }
    }

    private static func hint(_ phase: UplinkShaperStatus.Phase) -> String {
        switch phase {
        case .active: Strings.pick("Rate changes apply live. Disable to restore the network.", "限速调整即时生效，关闭后恢复原网络设置。")
        case .waiting: Strings.pick("Waiting for an enabled Wi-Fi rule to match.", "正在等待连接已启用规则的热点。")
        case .authorizationCancelled: Strings.pick("Use Enable or Save & Apply to retry.", "点「启用限速」或「保存并应用」重新授权。")
        case .blocked: Strings.pick("Review your settings and try again.", "请检查设置后重试。")
        case .unavailable: Strings.pick("Save & Apply to check and restore the previous session.", "点「保存并应用」检查并恢复上次会话。")
        default: ""
        }
    }

    private func queue(_ name: String, _ stats: UplinkShaperQueueStats?, _ id: Int) -> String {
        let packets = stats.map { String($0.packets) } ?? "—"
        let bytes = stats.map { String($0.bytes) } ?? "—"
        let drops = stats.map { String($0.drops) } ?? "—"
        return "\(name) \(stats?.queueId ?? id)   "
            + Strings.pick(
                "\(packets) packets · \(bytes) bytes · \(drops) drops", "\(packets) 包 · \(bytes) 字节 · 丢包 \(drops)")
    }

    func setNotice(_ value: String, error: Bool = false) {
        notice.stringValue = String(value.prefix(500))
        notice.toolTip = value
        notice.textColor = error ? PanelStyle.criticalColor : PanelStyle.secondaryColor
    }

    func setControls(busy: Bool, live: Bool) {
        self.busy = busy
        updateEnabled()
        for control in [toggle, save, close, grant, current] { control.isEnabled = !busy && !live }
        revoke.isEnabled = !busy && !live && !revoke.isHidden
        for row in rows { row.current.isEnabled = !busy && !live }
    }

    private func updateEnabled() {
        for control: NSControl in [preset, slider, rate, automatic, clamp, ports, enabled, add] { control.isEnabled = !busy }
        mtu.isEnabled = !busy && clamp.state == .on
        interface.isEnabled = !busy && automatic.state == .off
        rows.forEach { $0.setEnabled(!busy) }
    }

    /// The cards scroll together. The notice and action buttons keep their own
    /// space below the viewport, even when the user drags it shorter.
    func fittedSize(width: CGFloat, maximumHeight: CGFloat = .greatestFiniteMagnitude, preferredHeight: CGFloat? = nil) -> CGSize {
        let inset = PanelStyle.shaperInset
        let gap = PanelStyle.shaperCardGap
        let footer = PanelStyle.controlDisc
        let inner = width - inset * 2
        let maxNotice = max(0, maximumHeight - inset - footer - gap - PanelStyle.shaperPanelMinBodyHeight)
        let messageHeight = min(measure(notice, width: inner), maxNotice)
        let bottom = inset + footer + (messageHeight > 0 ? gap + messageHeight : 0)
        let scrolledWidth = NSScrollView.contentSize(
            forFrameSize: NSSize(width: width, height: maximumHeight), horizontalScrollerClass: nil, verticalScrollerClass: NSScroller.self,
            borderType: .noBorder, controlSize: .regular, scrollerStyle: scroll.scrollerStyle
        ).width
        // Keep the original gutter on first open. A user-sized window can
        // reclaim a legacy scroller's width when every card fits.
        let offset = scroll.contentView.bounds.minY
        var contentWidth = scrolledWidth
        var documentHeight = layoutCards(width: contentWidth)
        let natural = min(maximumHeight, documentHeight + bottom)
        minimumHeight = min(natural, max(PanelStyle.shaperPanelMinHeight, bottom + PanelStyle.shaperPanelMinBodyHeight))
        let height = preferredHeight.map { min(maximumHeight, max(minimumHeight, $0)) } ?? natural
        let body = max(0, height - bottom)
        if preferredHeight != nil && documentHeight <= body && scrolledWidth < width {
            contentWidth = width
            documentHeight = layoutCards(width: contentWidth)
        }
        scroll.frame = CGRect(x: 0, y: 0, width: width, height: body)
        document.frame = CGRect(x: 0, y: 0, width: contentWidth, height: documentHeight)
        let origin = CGPoint(x: 0, y: max(0, min(offset, documentHeight - body)))
        if scroll.contentView.bounds.origin != origin {
            scroll.contentView.scroll(to: origin)
            scroll.reflectScrolledClipView(scroll.contentView)
        }
        notice.frame = CGRect(x: inset, y: body, width: inner, height: messageHeight)
        notice.isHidden = messageHeight == 0
        var right = width - inset
        for button in [save, close] {
            let size = button.fittingSize
            button.frame = CGRect(x: right - size.width, y: height - inset - (footer + size.height) / 2, width: size.width, height: size.height)
            right = button.frame.minX - gap
        }
        return CGSize(width: width, height: height)
    }

    private func layoutCards(width: CGFloat) -> CGFloat {
        let inset = PanelStyle.shaperInset
        let gap = PanelStyle.shaperCardGap
        let number = PanelStyle.shaperNumberWidth
        let cardWidth = width - inset * 2
        var y = inset
        func card(_ view: ShaperCard, _ body: () -> Void) {
            view.begin(width: cardWidth)
            body()
            view.frame = CGRect(x: inset, y: y, width: cardWidth, height: view.height)
            y = view.frame.maxY + gap
        }
        card(banner) {
            banner.row([phase, toggle], flexible: phase)
            banner.wrap(identity)
            banner.wrap(guidance)
            banner.wrap(grantHint, beside: revoke.isHidden ? nil : revoke)
        }
        card(bandwidth) {
            bandwidth.wrap(limitLabel)
            bandwidth.row([preset], flexible: preset)
            bandwidth.row([slider, rate, units], flexible: slider, widths: [rate: number])
            bandwidth.wrap(recommendation)
        }
        card(network) {
            network.row([interfaceLabel, automatic, interface], flexible: interfaceLabel, widths: [interface: PanelStyle.shaperInterfaceWidth])
            network.row([clamp, range, mtu], flexible: clamp, widths: [mtu: number])
            network.row([portsLabel, ports], flexible: ports)
            network.wrap(portsHint)
        }
        card(wifi) {
            wifi.row([autoLabel, enabled], flexible: autoLabel)
            wifi.wrap(rulesHint)
            wifi.wrap(access)
            wifi.row([grant, wifi.space, current, add], flexible: wifi.space)
            for row in rows {
                row.begin(width: wifi.inner)
                row.row([row.enabled, row.ssid, row.current, row.remove], flexible: row.ssid)
                row.row([row.preset, row.rate, row.unit], flexible: row.preset, widths: [row.rate: number])
                row.row([row.clamp, row.mtu], flexible: row.clamp, widths: [row.mtu: number])
                wifi.embed(row)
            }
        }
        card(queues) {
            queues.wrap(queueTitle)
            queues.wrap(high)
            queues.wrap(bulk)
        }
        return y
    }

    private func append(_ rule: UplinkShaperWiFiRule) {
        let row = ShaperRuleView(rule)
        row.onChange = { [weak self, weak row] in
            guard let self, let row else { return }
            if row === editingRule { loadProfile(row) }
            markDirty()
            updateEnabled()
        }
        row.onCurrent = { [weak self, weak row] in
            guard let row else { return }
            self?.onAction?(.current(row))
        }
        row.onRemove = { [weak self, weak row] in
            guard let self, let row else { return }
            rows.removeAll { $0 === row }
            row.removeFromSuperview()
            if row === editingRule {
                editingRule = nil
                let manual = original.manualConfig
                setRate(manual.uploadLimitMbps, preset: manual.preset)
                clamp.state = manual.enableMtuClamp ? .on : .off
                mtu.stringValue = String(manual.targetMtu)
            }
            changed()
            onResize?()
        }
        rows.append(row)
        wifi.addSubview(row)
        row.updateAppearance()
    }

    private func loadProfile(_ row: ShaperRuleView) {
        rate.stringValue = row.rate.stringValue
        preset.selectedSegment = row.preset.indexOfSelectedItem
        if let value = try? parseRate(rate.stringValue) { slider.doubleValue = UplinkShaperRateScale.fraction(forMbps: value) }
        clamp.state = row.clamp.state
        mtu.stringValue = row.mtu.stringValue
    }

    private func setRate(_ value: Double, preset selected: UplinkShaperPreset) {
        rate.stringValue = String(value)
        slider.doubleValue = UplinkShaperRateScale.fraction(forMbps: value)
        preset.selectedSegment = UplinkShaperPreset.allCases.firstIndex(of: selected)!
    }

    private func markDirty() {
        isDirty = true
        if !notice.stringValue.isEmpty {
            setNotice("")
            onResize?()
        }
    }

    @objc private func changed() {
        markDirty()
        editingRule?.rate.stringValue = rate.stringValue
        editingRule?.preset.selectItem(at: preset.selectedSegment)
        editingRule?.clamp.state = clamp.state
        editingRule?.mtu.stringValue = mtu.stringValue
        updateEnabled()
    }

    func controlTextDidChange(_ notification: Notification) {
        if notification.object as? NSTextField === rate { preset.selectedSegment = UplinkShaperPreset.allCases.count - 1 }
        changed()
    }

    func controlTextDidEndEditing(_ notification: Notification) {
        if notification.object as? NSTextField === rate { commitRate() }
    }

    @objc private func presetChanged() {
        let selected = UplinkShaperPreset.allCases[preset.selectedSegment]
        var profile = UplinkShaperConfig()
        profile.apply(selected)
        if selected != .custom {
            setRate(profile.uploadLimitMbps, preset: selected)
            clamp.state = .on
            mtu.stringValue = String(profile.targetMtu)
        }
        changed()
        if selected != .custom { commitRate() }
    }

    @objc private func sliderChanged() {
        setRate(UplinkShaperRateScale.mbps(forFraction: slider.doubleValue), preset: .custom)
        changed()
        commitRate()
    }

    /// A dirty draft can outlive a Wi-Fi change. Do not use its slider to
    /// change the rate of a different, newly matched hotspot.
    var editingCurrentProfile: Bool {
        if let name = status.matchedSSID, status.autoTriggered {
            return editingRule?.ssid.stringValue.utf8.elementsEqual(name.utf8) == true
        }
        return editingRule == nil
    }

    @objc private func commitRate() {
        guard let value = try? parseRate(rate.stringValue) else {
            setNotice(UplinkShaperPanel.message(UplinkShaperValidationError.bandwidth), error: true)
            onResize?()
            return
        }
        slider.doubleValue = UplinkShaperRateScale.fraction(forMbps: value)
        if status.enabled, editingCurrentProfile {
            onAction?(.rate(value, UplinkShaperPreset.allCases[preset.selectedSegment]))
        }
    }

    func fillCurrentSSID(_ ssid: String, in target: ShaperRuleView?) throws {
        let row: ShaperRuleView
        if let target {
            guard rows.contains(where: { $0 === target }) else { throw CancellationError() }
            row = target
        } else if let empty = rows.first(where: { $0.ssid.stringValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
            row = empty
        } else {
            append(.init(ssid: ssid))
            row = rows[rows.count - 1]
        }
        row.ssid.stringValue = ssid
        markDirty()
        onResize?()
        _ = row.scrollToVisible(row.bounds)
    }

    @objc private func currentAction() { onAction?(.current(nil)) }
    @objc private func revokeAction() { onAction?(.revoke) }

    @objc private func addAction() {
        append(.init(ssid: ""))
        changed()
        onResize?()
        if let row = rows.last {
            _ = row.scrollToVisible(row.bounds)
            window?.makeFirstResponder(row.ssid)
        }
    }
    @objc private func grantAction() { onAction?(.grant) }
    @objc private func saveAction() { onAction?(.save) }
    @objc private func closeAction() { onAction?(.close) }
    @objc private func toggleAction() { onAction?(.toggle) }
}

@MainActor private var presetLabels: [String] {
    ["4G 2.0M", "5G 3.5M", Strings.pick("Fast 10.0M", "高速 10.0M"), Strings.pick("Custom", "自定义")]
}

private func parseRate(_ string: String) throws -> Double {
    guard let value = Double(string.trimmingCharacters(in: .whitespaces)), (0.2...1000).contains(value) else { throw UplinkShaperValidationError.bandwidth }
    return value
}

@MainActor
final class ShaperRuleView: ShaperCard, NSTextFieldDelegate {
    let ssid = NSTextField()
    let enabled = NSSwitch()
    let preset = NSPopUpButton()
    let rate = NSTextField()
    let unit = note("Mbps")
    let clamp = NSButton(checkboxWithTitle: Strings.pick("Temporary MTU", "临时调整 MTU"), target: nil, action: nil)
    let mtu = NSTextField()
    let current = NSButton(title: Strings.pick("Current", "当前"), target: nil, action: nil)
    let remove = NSButton(title: "−", target: nil, action: nil)
    var onChange: (() -> Void)?
    var onRemove: (() -> Void)?
    var onCurrent: (() -> Void)?

    init(_ rule: UplinkShaperWiFiRule) {
        super.init(frame: .zero)
        add([ssid, enabled, preset, rate, unit, clamp, mtu, current, remove])
        current.controlSize = .small
        current.toolTip = Strings.pick("Fill this rule with the current Wi-Fi name.", "将当前 Wi-Fi 名称填入这条规则。")
        current.setAccessibilityLabel(Strings.pick("Fill this rule with the current Wi-Fi name", "将当前 Wi-Fi 名称填入这条规则"))
        ssid.placeholderString = Strings.pick("Exact Wi-Fi name", "Wi-Fi 名称（精确匹配）")
        ssid.stringValue = rule.ssid
        enabled.state = rule.enabled ? .on : .off
        preset.addItems(withTitles: presetLabels)
        preset.selectItem(at: UplinkShaperPreset.allCases.firstIndex(of: rule.preset)!)
        rate.stringValue = String(rule.uploadLimitMbps)
        clamp.state = rule.enableMtuClamp ? .on : .off
        mtu.stringValue = String(rule.targetMtu)
        remove.bezelStyle = .circular
        for control: NSControl in [enabled, clamp, preset, current, remove] {
            control.target = self
            control.action = #selector(changed(_:))
        }
        enabled.setAccessibilityLabel(Strings.pick("Enable rule", "启用规则"))
        remove.setAccessibilityLabel(Strings.pick("Remove rule", "删除规则"))
        rate.setAccessibilityLabel("Mbps")
        mtu.setAccessibilityLabel("MTU")
        for field in [ssid, rate, mtu] { field.delegate = self }
        setEnabled(true)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func rule() throws -> UplinkShaperWiFiRule {
        guard let number = Int(mtu.stringValue) else { throw UplinkShaperValidationError.mtu }
        return UplinkShaperWiFiRule(
            ssid: ssid.stringValue, enabled: enabled.state == .on, uploadLimitMbps: try parseRate(rate.stringValue),
            enableMtuClamp: clamp.state == .on, targetMtu: number, preset: UplinkShaperPreset.allCases[preset.indexOfSelectedItem])
    }

    func setEnabled(_ value: Bool) {
        for control: NSControl in [enabled, ssid, preset, rate, clamp, current, remove] { control.isEnabled = value }
        mtu.isEnabled = value && clamp.state == .on
    }

    func updateAppearance() { layer?.backgroundColor = PanelStyle.controlDiscColor.cgColor }

    func controlTextDidChange(_ notification: Notification) {
        if notification.object as? NSTextField === rate { preset.selectItem(at: UplinkShaperPreset.allCases.count - 1) }
        onChange?()
    }

    @objc private func changed(_ sender: NSControl) {
        if sender === current { onCurrent?(); return }
        if sender === remove { onRemove?(); return }
        if sender === preset {
            let choice = UplinkShaperPreset.allCases[preset.indexOfSelectedItem]
            if let limit = choice.uploadLimitMbps, let target = choice.targetMtu {
                rate.stringValue = String(limit)
                clamp.state = .on
                mtu.stringValue = String(target)
            }
        }
        onChange?()
    }
}

@MainActor
private func heading(_ text: String) -> NSTextField {
    let field = NSTextField(labelWithString: text)
    field.font = .systemFont(ofSize: PanelStyle.controlTitleSize, weight: .semibold)
    return field
}

@MainActor
private func note(_ text: String = "") -> NSTextField {
    let field = NSTextField(wrappingLabelWithString: text)
    field.font = .systemFont(ofSize: PanelStyle.controlValueSize)
    field.textColor = PanelStyle.secondaryColor
    field.lineBreakMode = .byWordWrapping
    return field
}

@MainActor
private func measure(_ label: NSTextField, width: CGFloat) -> CGFloat {
    guard !label.stringValue.isEmpty else { return 0 }
    label.preferredMaxLayoutWidth = width
    return ceil(label.cell?.cellSize(forBounds: CGRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)).height ?? label.fittingSize.height)
}

class ShaperDocument: NSView {
    override var isFlipped: Bool { true }
}

class ShaperCard: ShaperDocument {
    let space = NSView()
    private var y: CGFloat = 0
    private let inset = PanelStyle.shaperCardInset
    private let gap = PanelStyle.shaperRowGap
    var inner: CGFloat { bounds.width - inset * 2 }
    var height: CGFloat { y - gap + inset }

    override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        layer?.cornerRadius = PanelStyle.dnsRulesCardCorner
        layer?.cornerCurve = .continuous
        addSubview(space)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    func add(_ views: [NSView]) { views.forEach { addSubview($0) } }
    func begin(width: CGFloat) {
        frame.size.width = width
        y = inset
    }
    func wrap(_ label: NSTextField, beside button: NSButton? = nil) {
        let action = button?.fittingSize ?? .zero
        let width = inner - (button == nil ? 0 : action.width + gap)
        let height = measure(label, width: width)
        let rowHeight = max(height, action.height)
        label.frame = CGRect(x: inset, y: y + (rowHeight - height) / 2, width: width, height: height)
        label.isHidden = height == 0
        button?.frame = CGRect(x: inset + inner - action.width, y: y + (rowHeight - action.height) / 2, width: action.width, height: action.height)
        if rowHeight > 0 { y += rowHeight + gap }
    }
    func embed(_ row: ShaperCard) {
        row.frame = CGRect(x: inset, y: y, width: inner, height: row.height)
        y = row.frame.maxY + gap
    }
    func row(_ views: [NSView], flexible: NSView, widths: [NSView: CGFloat] = [:]) {
        let sizes = views.map { $0.fittingSize }
        let h = max(PanelStyle.shaperRowHeight, sizes.map(\.height).max() ?? 0)
        let fixed = zip(views, sizes).reduce(CGFloat(0)) { $0 + ($1.0 === flexible ? 0 : widths[$1.0] ?? ceil($1.1.width)) }
        var x = inset
        for (view, size) in zip(views, sizes) {
            let w = view === flexible ? max(0, inner - fixed - gap * CGFloat(views.count - 1)) : widths[view] ?? ceil(size.width)
            let height = min(h, ceil(size.height))
            view.frame = CGRect(x: x, y: y + (h - height) / 2, width: w, height: height)
            x += w + gap
        }
        y += h + gap
    }
}
