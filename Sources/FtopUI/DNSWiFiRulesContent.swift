import AppKit
import FtopCore

@MainActor
final class DNSWiFiRulesContent: NSView {
    enum Action { case save, close, requestWiFiAccess }

    var onAction: ((Action) -> Void)?
    var onChange: (() -> Void)?
    private(set) var isDirty = false
    private(set) var rows: [DNSWiFiRuleView] = []
    let defaultRule = DNSWiFiRuleView(defaultMode: .automatic)

    let enabled = NSSwitch(frame: .zero)
    let add = NSButton(
        title: Strings.pick("+ Add", "+ 添加"), target: nil, action: nil)
    let useCurrent = NSButton(
        title: Strings.pick("Current Wi-Fi", "当前 Wi-Fi"), target: nil,
        action: nil)
    let grant = NSButton(
        title: Strings.pick("Wi-Fi Access…", "Wi-Fi 权限…"), target: nil,
        action: nil)
    let save = NSButton(
        title: Strings.pick("Save & Apply", "保存并应用"), target: nil, action: nil)
    let close = NSButton(
        title: Strings.pick("Close", "关闭"), target: nil, action: nil)
    let notice = NSTextField(wrappingLabelWithString: "")
    let phase = NSTextField(labelWithString: "")
    let rulesScroll = NSScrollView()

    // On very short displays the cards can scroll too, keeping the footer reachable.
    let cardsScroll = NSScrollView()
    private let cards = DNSFlippedView()
    private let statusCard = DNSFlippedView()
    private let statusDot = NSView()
    private let identity = NSTextField(wrappingLabelWithString: "")
    private let dns = NSTextField(wrappingLabelWithString: "")
    let statusMessage = NSTextField(wrappingLabelWithString: "")
    private let enabledLabel = NSTextField(
        labelWithString: Strings.pick(
            "Automatic switching", "自动切换"))
    private let ruleHelp = NSTextField(
        wrappingLabelWithString: Strings.pick(
            "Exact names are case-sensitive. DNS stays unchanged when the Wi-Fi name is unavailable.",
            "Wi-Fi 名称须完全匹配，区分大小写。无法读取名称时，DNS 保持不变。"))
    private let rulesTitle = NSTextField(labelWithString: Strings.pick("Exact Wi-Fi rules", "精确 Wi-Fi 规则"))
    let count = NSTextField(labelWithString: "")
    private let table = DNSFlippedView()
    private let header = DNSFlippedView()
    let headings = [
        NSTextField(labelWithString: Strings.pick("Wi-Fi Name", "Wi-Fi 名称")),
        NSTextField(labelWithString: Strings.pick("Rule", "规则")),
        NSTextField(labelWithString: Strings.pick("Custom DNS", "自定义 DNS")),
    ]
    private let document = DNSFlippedView()
    let empty = NSTextField(
        wrappingLabelWithString: Strings.pick(
            "No exact rules yet. Other Wi-Fi networks use Default DNS.",
            "尚无精确规则，其他 Wi-Fi 使用默认 DNS。"))
    private let progress = NSProgressIndicator()
    private var status = DNSWiFiRulesStatus()
    private var busy = false
    private var palette = PaletteID.sea
    var identityText: String { identity.stringValue }
    private(set) var minimumHeight: CGFloat = 0

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        cardsScroll.borderType = .noBorder
        cardsScroll.drawsBackground = false
        cardsScroll.documentView = cards
        for view in [cardsScroll, ruleHelp, notice, close, save] { addSubview(view) }
        for view in [statusCard, defaultRule, rulesTitle, count, grant, useCurrent, add, table] { cards.addSubview(view) }
        for card in [statusCard, table] {
            card.wantsLayer = true
            card.layer?.cornerRadius = PanelStyle.dnsRulesCardCorner
            card.layer?.cornerCurve = .continuous
            card.layer?.masksToBounds = true
        }
        for view in [statusDot, phase, progress, enabledLabel, enabled, identity, dns, statusMessage] {
            statusCard.addSubview(view)
        }
        statusDot.wantsLayer = true
        statusDot.layer?.cornerRadius = PanelStyle.dnsRulesStatusDot / 2
        progress.style = .spinning
        progress.controlSize = .small
        progress.isDisplayedWhenStopped = false
        enabled.target = self
        enabled.action = #selector(enabledChanged)
        enabled.setAccessibilityLabel(enabledLabel.stringValue)
        for (view, name) in [
            (phase, "phase"), (identity, "identity"), (dns, "current-dns"), (statusMessage, "message"), (enabled, "enabled"),
            (rulesScroll, "list"), (notice, "notice"),
        ] as [(NSView, String)] {
            view.setAccessibilityIdentifier("ftop.dns.rules." + name)
        }
        for label in [phase, rulesTitle] {
            label.font = .systemFont(ofSize: PanelStyle.dnsRulesHeadingSize, weight: .semibold)
            label.textColor = PanelStyle.inkColor
            label.lineBreakMode = .byTruncatingTail
        }
        for label in [identity, dns, statusMessage, ruleHelp, notice, count, empty, enabledLabel] {
            label.font = .systemFont(ofSize: PanelStyle.controlValueSize)
            label.textColor = PanelStyle.secondaryColor
            label.maximumNumberOfLines = PanelStyle.dnsRulesMaxLines
            label.lineBreakMode = .byWordWrapping
        }
        identity.textColor = PanelStyle.inkColor
        dns.font = .monospacedDigitSystemFont(ofSize: PanelStyle.controlValueSize, weight: .regular)
        count.font = .systemFont(ofSize: PanelStyle.dnsRulesCaptionSize, weight: .medium)
        ruleHelp.font = .systemFont(ofSize: PanelStyle.dnsRulesCaptionSize)
        empty.alignment = .center
        notice.isHidden = true
        defaultRule.onChange = { [weak self] in self?.changed() }
        configure(add, action: #selector(addAction), identifier: "add")
        configure(useCurrent, action: #selector(useCurrentAction), identifier: "use-current")
        configure(grant, action: #selector(grantAction), identifier: "grant")
        for button in [add, useCurrent, grant] { button.controlSize = .small }
        configure(close, action: #selector(closeAction), identifier: "close")
        configure(save, action: #selector(saveAction), identifier: "save")
        close.keyEquivalent = "\u{1b}"
        save.keyEquivalent = "\r"
        save.isBordered = false
        save.wantsLayer = true
        save.layer?.cornerRadius = PanelStyle.dnsSaveCorner
        save.layer?.cornerCurve = .continuous
        save.attributedTitle = NSAttributedString(
            string: save.title,
            attributes: [
                .font: NSFont.systemFont(ofSize: PanelStyle.controlTitleSize, weight: .medium),
                .foregroundColor: PanelStyle.toggleInkColor,
            ])

        table.addSubview(header)
        header.wantsLayer = true
        for label in headings {
            label.font = .systemFont(ofSize: PanelStyle.dnsRulesCaptionSize, weight: .semibold)
            label.textColor = PanelStyle.secondaryColor
            header.addSubview(label)
        }
        table.addSubview(rulesScroll)
        rulesScroll.borderType = .noBorder
        rulesScroll.drawsBackground = false
        rulesScroll.documentView = document
        document.addSubview(empty)
        updateEmptyState()
        updateAppearance()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    override var isFlipped: Bool { true }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateAppearance()
    }

    func applyPalette(_ value: PaletteID) {
        palette = value
        updateAppearance()
    }

    func load(_ configuration: DNSWiFiRulesConfiguration) {
        for row in rows {
            row.removeFromSuperview()
        }
        rows = []
        enabled.state = configuration.enabled ? .on : .off
        defaultRule.loadMode(configuration.defaultMode)
        configuration.rules.forEach(append)
        isDirty = false
        setNotice("", error: false)
        updateEmptyState()
        rulesScroll.contentView.scroll(to: .zero)
        rulesScroll.reflectScrolledClipView(rulesScroll.contentView)
    }

    func draft() throws -> DNSWiFiRulesConfiguration {
        try DNSWiFiRulesConfiguration(
            enabled: enabled.state == .on,
            defaultMode: try defaultRule.modeValue(),
            rules: rows.map { try $0.rule() }
        ).validated()
    }

    func update(_ status: DNSWiFiRulesStatus) {
        self.status = status
        phase.stringValue = Self.phaseName(status.phase)
        phase.textColor = Self.phaseColor(status.phase)
        updateAppearance()

        let ssid =
            status.ssid.map { "\u{201c}\($0)\u{201d}" }
            ?? Strings.pick("Unknown Wi-Fi", "未知 Wi-Fi")
        let matched =
            status.usesDefault
            ? Strings.pick("Default DNS", "默认 DNS")
            : status.matchedSSID.map { "\u{201c}\($0)\u{201d}" }
                ?? Strings.pick("Waiting", "等待匹配")
        identity.stringValue =
            Strings.pick("Wi-Fi: ", "Wi-Fi：") + ssid + "  ·  "
            + Strings.pick("Rule: ", "规则：") + matched
        identity.toolTip = identity.stringValue

        var shown = status.servers.prefix(3).joined(separator: ", ")
        if status.servers.count > 3 {
            shown += Strings.pick(
                " (+\(status.servers.count - 3) more)",
                "（另 \(status.servers.count - 3) 项）")
        }
        dns.stringValue =
            Strings.pick("Current DNS: ", "当前 DNS：")
            + (shown.isEmpty ? Strings.pick("Unavailable", "不可用") : shown)
        dns.toolTip = status.servers.joined(separator: "\n")
        statusMessage.stringValue = String(status.message.prefix(500))
        statusMessage.toolTip = status.message
        statusMessage.isHidden = status.message.isEmpty
        useCurrent.isEnabled = !busy && status.ssid?.isEmpty == false
        if status.phase == .applying || busy {
            progress.startAnimation(nil)
        } else {
            progress.stopAnimation(nil)
        }
    }

    func setControls(busy: Bool, canSave: Bool, canGrant: Bool) {
        if busy && !self.busy { window?.makeFirstResponder(nil) }
        self.busy = busy
        enabled.isEnabled = !busy
        add.isEnabled = !busy
        useCurrent.isEnabled = !busy && status.ssid?.isEmpty == false
        grant.isEnabled = canGrant && !busy
        save.isEnabled = canSave && !busy
        save.alphaValue = save.isEnabled ? 1 : CGFloat(PanelStyle.controlDimOpacity)
        close.isEnabled = !busy
        defaultRule.setEnabled(!busy)
        rows.forEach { $0.setEnabled(!busy) }
        if status.phase == .applying || busy {
            progress.startAnimation(nil)
        } else {
            progress.stopAnimation(nil)
        }
    }

    func setNotice(_ text: String, error: Bool) {
        notice.stringValue = text
        notice.toolTip = text
        notice.textColor =
            error
            ? PanelStyle.criticalColor : PanelStyle.secondaryColor
        notice.isHidden = text.isEmpty
    }

    /// Only the body scrolls. The heading and the editable cells use the
    /// same column widths, including the space taken by a legacy scroller.
    func fittedSize(width: CGFloat, maximumHeight: CGFloat = .greatestFiniteMagnitude, preferredHeight: CGFloat? = nil) -> NSSize {
        let compact = width < PanelStyle.dnsTableWideThreshold
        let pad = PanelStyle.dnsRulesPadding
        let gap = PanelStyle.dnsRulesGap
        let spacing = PanelStyle.dnsRulesButtonGap
        let inner = width - pad * 2
        let line = PanelStyle.dnsRulesControlHeight
        let cardHeight = layoutStatus(width: inner, compact: compact)
        statusCard.frame = CGRect(x: pad, y: pad, width: inner, height: cardHeight)
        let defaultHeight = defaultRule.layoutDefault(width: inner, compact: compact)
        defaultRule.frame = CGRect(x: pad, y: statusCard.frame.maxY + gap, width: inner, height: defaultHeight)

        let top = defaultRule.frame.maxY + gap
        let headingY = top + line / 2
        rulesTitle.centered(at: pad, y: headingY)
        count.centered(at: rulesTitle.frame.maxX + spacing, y: headingY)
        let actionsY = compact ? headingY + line + PanelStyle.dnsRulesLineGap : headingY
        var right = width - pad
        for button in [add, useCurrent, grant] {
            button.centered(at: right - button.fittingSize.width, y: actionsY)
            right = button.frame.minX - spacing
        }
        if compact { grant.frame.origin.x = pad }

        let tableY = actionsY + line / 2 + spacing
        let headerHeight = compact ? 0 : PanelStyle.dnsTableHeaderHeight
        let rowHeight = compact ? PanelStyle.dnsTableCompactRowHeight : PanelStyle.dnsTableRowHeight
        let rowsHeight = CGFloat(rows.count) * rowHeight
        let minimum = rows.isEmpty ? PanelStyle.dnsRulesRulesMinimumHeight : rowHeight
        let visibleRows = compact ? PanelStyle.dnsTableCompactVisibleRows : PanelStyle.dnsTableVisibleRows
        let helpHeight = ruleHelp.measuredHeight(inner)
        let noticeHeight = notice.isHidden ? 0 : notice.measuredHeight(inner) + spacing
        let buttonsHeight = max(PanelStyle.dnsRulesControlHeight, close.fittingSize.height)
        let footer = spacing + helpHeight + noticeHeight + gap + buttonsHeight + pad
        let fixed = tableY + headerHeight + footer
        minimumHeight = fixed + minimum
        let fullHeight = fixed + max(minimum, rowsHeight)
        let completeRows = min(visibleRows, floor(max(0, maximumHeight - fixed) / rowHeight))
        let natural = fixed + max(minimum, min(completeRows * rowHeight, rowsHeight))
        let height = min(maximumHeight, min(fullHeight, max(minimumHeight, preferredHeight ?? natural)))
        let bodyHeight = max(minimum, height - fixed)
        cardsScroll.frame = CGRect(x: 0, y: 0, width: width, height: max(0, height - footer))
        cards.frame.size = CGSize(width: width, height: tableY + headerHeight + bodyHeight)
        if cardsScroll.hasVerticalScroller != (height < minimumHeight) {
            cardsScroll.scrollerStyle = .overlay
            cardsScroll.hasVerticalScroller = height < minimumHeight
        }
        table.frame = CGRect(x: pad, y: tableY, width: inner, height: headerHeight + bodyHeight)
        header.isHidden = compact
        headings.forEach { $0.isHidden = compact }
        header.frame = CGRect(x: 0, y: 0, width: inner, height: headerHeight)
        rulesScroll.frame = CGRect(x: 0, y: headerHeight, width: inner, height: bodyHeight)
        let scrolls = rowsHeight > bodyHeight
        if rulesScroll.hasVerticalScroller != scrolls { rulesScroll.hasVerticalScroller = scrolls }
        rulesScroll.tile()
        let bodyWidth = rulesScroll.contentSize.width
        let columns = PanelStyle.DNSColumns(width: bodyWidth, compact: compact)
        if !compact {
            for (label, rect) in zip(headings, [columns.name, columns.mode, columns.addresses]) {
                label.centered(at: rect.minX + PanelStyle.dnsTableTextInset, y: headerHeight / 2)
            }
        }
        document.frame.size = CGSize(width: bodyWidth, height: max(rowsHeight, bodyHeight))
        if rows.isEmpty {
            let textWidth = bodyWidth - spacing * 2
            let emptyHeight = empty.measuredHeight(textWidth)
            empty.frame = CGRect(x: spacing, y: (bodyHeight - emptyHeight) / 2, width: textWidth, height: emptyHeight)
        }
        for (index, row) in rows.enumerated() {
            row.frame = CGRect(x: 0, y: CGFloat(index) * rowHeight, width: bodyWidth, height: rowHeight)
            row.layoutColumns(columns)
        }
        rulesScroll.reflectScrolledClipView(rulesScroll.contentView)
        ruleHelp.frame = CGRect(x: pad, y: cardsScroll.frame.maxY + spacing, width: inner, height: helpHeight)
        if !notice.isHidden {
            notice.frame = CGRect(x: pad, y: ruleHelp.frame.maxY + spacing, width: inner, height: noticeHeight - spacing)
        }
        let buttonY = height - pad - buttonsHeight / 2
        let saveWidth = ceil(save.attributedTitle.size().width) + PanelStyle.dnsSavePadding * 2
        save.frame = CGRect(x: width - pad - saveWidth, y: buttonY - buttonsHeight / 2, width: saveWidth, height: buttonsHeight)
        close.centered(at: save.frame.minX - spacing - close.fittingSize.width, y: buttonY)
        return NSSize(width: width, height: height)
    }

    private func layoutStatus(width: CGFloat, compact: Bool) -> CGFloat {
        let inset = PanelStyle.dnsRulesCardInset
        let gap = PanelStyle.dnsRulesButtonGap
        let inner = width - inset * 2
        let dot = PanelStyle.dnsRulesStatusDot
        let spinner = PanelStyle.dnsRulesProgressSize
        let h = max(enabled.fittingSize.height, PanelStyle.dnsRulesControlHeight)
        let center = inset + h / 2
        statusDot.frame = CGRect(x: inset, y: center - dot / 2, width: dot, height: dot)
        enabled.centered(at: width - inset - enabled.fittingSize.width, y: center)
        enabledLabel.isHidden = compact
        var right = enabled.frame.minX - gap
        if !compact {
            enabledLabel.centered(at: right - enabledLabel.fittingSize.width, y: center)
            right = enabledLabel.frame.minX - gap
        }
        progress.frame = CGRect(x: right - spinner, y: center - spinner / 2, width: spinner, height: spinner)
        phase.centered(at: statusDot.frame.maxX + gap, y: center)
        phase.frame.size.width = progress.frame.minX - gap - phase.frame.minX
        var y = inset + h
        for label in [identity, dns, statusMessage] where !label.isHidden {
            label.frame = CGRect(x: inset, y: y + PanelStyle.dnsRulesLineGap, width: inner, height: label.measuredHeight(inner))
            y = label.frame.maxY
        }
        return y + inset
    }

    func changed() {
        isDirty = true
        setNotice(Strings.pick("Save to check this Wi-Fi now.", "保存后立即检查当前 Wi-Fi。"), error: false)
        updateRows()
        onChange?()
    }

    private func append(_ rule: DNSWiFiRule) {
        let row = DNSWiFiRuleView(rule)
        row.onChange = { [weak self] in self?.changed() }
        row.onDelete = { [weak self, weak row] in
            guard let self, let row, !busy else { return }
            row.removeFromSuperview()
            rows.removeAll { $0 === row }
            updateEmptyState()
            changed()
        }
        rows.append(row)
        document.addSubview(row)
    }

    private func updateEmptyState() {
        empty.isHidden = !rows.isEmpty
        count.stringValue = Strings.pick(rows.count == 1 ? "1 rule" : "\(rows.count) rules", "\(rows.count) 条")
    }

    private func reveal(_ row: DNSWiFiRuleView) {
        _ = row.scrollToVisible(row.bounds)
        if cardsScroll.hasVerticalScroller { _ = table.scrollToVisible(table.bounds) }
        rulesScroll.reflectScrolledClipView(rulesScroll.contentView)
    }

    private func updateRows() {
        let active = status.phase == .active ? status.matchedSSID : nil
        for (index, row) in rows.enumerated() {
            row.updateAppearance(alternate: !index.isMultiple(of: 2), active: active.map(row.matches) ?? false)
        }
    }

    private func updateAppearance() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = PanelStyle.controlColor.cgColor
            for card in [statusCard, defaultRule, table] {
                card.layer?.backgroundColor = PanelStyle.controlDiscColor.cgColor
            }
            header.layer?.backgroundColor = PanelStyle.dnsTableHeaderColor.cgColor
            save.layer?.backgroundColor = PanelStyle(palette: palette).performanceColor.cgColor
            statusDot.layer?.backgroundColor = Self.phaseColor(status.phase).cgColor
            updateRows()
        }
    }

    private func configure(
        _ button: NSButton, action: Selector, identifier: String
    ) {
        button.bezelStyle = .rounded
        button.target = self
        button.action = action
        button.setAccessibilityIdentifier("ftop.dns.rules." + identifier)
    }

    @objc private func enabledChanged() { changed() }

    @objc private func addAction() {
        guard !busy else { return }
        append(DNSWiFiRule(ssid: "", mode: .automatic))
        updateEmptyState()
        changed()
        if let row = rows.last {
            reveal(row)
            window?.makeFirstResponder(row.ssid)
        }
    }

    @objc private func useCurrentAction() {
        guard !busy, let ssid = status.ssid, !ssid.isEmpty else { return }
        if let row = rows.first(where: { $0.matches(ssid) }) {
            reveal(row)
            window?.makeFirstResponder(row.ssid)
            return
        }
        enabled.state = .on
        append(DNSWiFiRule(ssid: ssid, mode: .automatic))
        updateEmptyState()
        changed()
        if let row = rows.last {
            reveal(row)
            window?.makeFirstResponder(row.mode)
        }
    }

    @objc private func grantAction() { onAction?(.requestWiFiAccess) }
    @objc private func saveAction() { onAction?(.save) }
    @objc private func closeAction() { onAction?(.close) }

    static func phaseName(_ phase: DNSWiFiRulesStatus.Phase) -> String {
        switch phase {
        case .off: Strings.pick("Automatic DNS is off", "自动 DNS 已关闭")
        case .waiting: Strings.pick("Waiting for network", "等待网络就绪")
        case .needsWiFiAccess:
            Strings.pick("Wi-Fi name access required", "需要读取 Wi-Fi 名称")
        case .locationServicesDisabled:
            Strings.pick("Location Services are off", "系统定位服务已关闭")
        case .waitingForAuthorizationInteraction:
            Strings.pick("Waiting to authorize", "等待授权时机")
        case .authorizationCancelled:
            Strings.pick("Authorization cancelled", "已取消授权")
        case .needsNetworkAuthorization:
            Strings.pick("Authorize network changes", "需要网络授权")
        case .applying: Strings.pick("Applying DNS…", "正在应用 DNS…")
        case .active: Strings.pick("Rule active", "规则已生效")
        case .blocked: Strings.pick("Automatic DNS stopped", "自动 DNS 已停止")
        }
    }

    static func phaseColor(_ phase: DNSWiFiRulesStatus.Phase) -> NSColor {
        switch phase {
        case .active: PanelStyle.normalColor
        case .blocked: PanelStyle.criticalColor
        case .needsWiFiAccess, .locationServicesDisabled, .authorizationCancelled,
            .needsNetworkAuthorization:
            PanelStyle.warningColor
        default: PanelStyle.secondaryColor
        }
    }
}

private final class DNSFlippedView: NSView {
    override var isFlipped: Bool { true }
}

extension NSView {
    fileprivate func centered(at x: CGFloat, y: CGFloat) {
        let size = fittingSize
        frame = CGRect(x: x, y: (y - size.height / 2).rounded(), width: ceil(size.width), height: ceil(size.height))
    }
}

extension NSTextField {
    fileprivate func measuredHeight(_ width: CGFloat) -> CGFloat {
        preferredMaxLayoutWidth = width
        let box = NSRect(x: 0, y: 0, width: width, height: .greatestFiniteMagnitude)
        return ceil(cell?.cellSize(forBounds: box).height ?? fittingSize.height)
    }
}

@MainActor
final class DNSWiFiRuleView: NSView, NSTextFieldDelegate {
    var onChange: (() -> Void)?
    var onDelete: (() -> Void)?
    let ssid: NSTextField
    let mode = NSPopUpButton(frame: .zero, pullsDown: false)
    let addresses = NSTextField()
    let remove = NSButton(title: "−", target: nil, action: nil)
    let id: UUID
    let isDefault: Bool
    private let dot = NSView()
    var isMatched: Bool { !dot.isHidden }
    private let defaultDescription = NSTextField(
        wrappingLabelWithString: Strings.pick(
            "Used when no rule matches. Cannot be removed.",
            "未命中精确规则时使用，不可删除。"))
    let priorityHelp = NSTextField(
        wrappingLabelWithString: Strings.pick(
            "List the preferred DNS first, then the alternate. Use commas or spaces. macOS may use any resolver, so failover order can vary.",
            "优先填写首选 DNS，其次填写备用 DNS。多个地址用逗号或空格分隔。macOS 可能选择任一可用解析器，不保证严格主备切换。"))
    private var enabled = true
    private var customText = ""
    private var automaticHint: String { Strings.pick("Automatic (remove manual addresses)", "自动获取（删除手动地址）") }
    private var automaticName: String { Strings.pick("Automatic", "自动获取") }

    convenience init(_ rule: DNSWiFiRule) { self.init(rule: rule, isDefault: false) }
    convenience init(defaultMode: DNSManualMode) { self.init(rule: DNSWiFiRule(ssid: "", mode: defaultMode), isDefault: true) }

    private init(rule: DNSWiFiRule, isDefault: Bool) {
        id = rule.id
        self.isDefault = isDefault
        ssid = isDefault ? NSTextField(labelWithString: Strings.pick("Default DNS", "默认 DNS")) : NSTextField(string: rule.ssid)
        super.init(frame: .zero)
        wantsLayer = true
        let identifier = isDefault ? "ftop.dns.rules.default" : "ftop.dns.rules.rule." + rule.id.uuidString
        for view in [ssid, mode, addresses] { addSubview(view) }
        remove.isHidden = isDefault
        remove.setAccessibilityIdentifier(identifier + ".remove")
        dot.isHidden = true
        if isDefault {
            layer?.cornerRadius = PanelStyle.dnsRulesCardCorner
            layer?.cornerCurve = .continuous
            ssid.font = .systemFont(ofSize: PanelStyle.controlTitleSize, weight: .semibold)
            ssid.textColor = PanelStyle.inkColor
            for label in [defaultDescription, priorityHelp] {
                label.font = .systemFont(ofSize: PanelStyle.dnsRulesCaptionSize)
                label.textColor = PanelStyle.secondaryColor
                addSubview(label)
            }
            defaultDescription.setAccessibilityIdentifier(identifier + ".description")
            priorityHelp.setAccessibilityIdentifier(identifier + ".priority-help")
        } else {
            dot.wantsLayer = true
            dot.layer?.cornerRadius = PanelStyle.dnsTableDot / 2
            addSubview(dot)
            ssid.placeholderString = Strings.pick("Exact Wi-Fi name", "Wi-Fi 名称")
            ssid.toolTip = rule.ssid
            remove.target = self
            remove.action = #selector(removeAction)
            remove.bezelStyle = .circular
            remove.controlSize = .small
            remove.setAccessibilityLabel(Strings.pick("Remove rule", "删除规则"))
            addSubview(remove)
        }
        for field in isDefault ? [addresses] : [ssid, addresses] {
            field.controlSize = .small
            field.bezelStyle = .roundedBezel
            field.usesSingleLineMode = true
            field.lineBreakMode = .byTruncatingTail
            field.delegate = self
        }
        ssid.setAccessibilityIdentifier(identifier + ".ssid")
        ssid.setAccessibilityLabel(isDefault ? Strings.pick("Default DNS rule", "默认 DNS 规则") : Strings.pick("Wi-Fi name", "Wi-Fi 名称"))
        mode.controlSize = .small
        mode.addItems(withTitles: [automaticName, Strings.pick("Custom DNS", "自定义 DNS")])
        mode.item(at: 0)?.toolTip = automaticHint
        mode.target = self
        mode.action = #selector(modeChanged)
        mode.setAccessibilityIdentifier(identifier + ".mode")
        mode.setAccessibilityLabel(Strings.pick("DNS mode", "DNS 获取方式"))
        addresses.font = .monospacedSystemFont(ofSize: PanelStyle.dnsRulesAddressSize, weight: .regular)
        addresses.setAccessibilityIdentifier(identifier + ".addresses")
        addresses.setAccessibilityLabel(Strings.pick("DNS server addresses", "DNS 服务器地址"))
        loadMode(rule.mode)
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }

    func layoutDefault(width: CGFloat, compact: Bool) -> CGFloat {
        let inset = PanelStyle.dnsRulesCardInset
        let gap = PanelStyle.dnsRulesButtonGap
        let inner = width - 2 * inset
        let h = PanelStyle.dnsRulesControlHeight
        let titleSize = ssid.fittingSize
        ssid.frame = CGRect(origin: CGPoint(x: inset, y: inset), size: titleSize)
        let x = compact ? inset : ssid.frame.maxX + gap
        let textWidth = width - inset - x
        let descriptionHeight = defaultDescription.measuredHeight(textWidth)
        let y = compact ? ssid.frame.maxY + PanelStyle.dnsRulesLineGap : ssid.frame.midY - descriptionHeight / 2
        defaultDescription.frame = CGRect(x: x, y: y.rounded(), width: textWidth, height: descriptionHeight)
        mode.frame = CGRect(x: inset, y: max(ssid.frame.maxY, defaultDescription.frame.maxY) + gap, width: compact ? inner : PanelStyle.dnsDefaultModeWidth, height: h)
        let start = compact ? inset : mode.frame.maxX + gap
        addresses.frame = CGRect(x: start, y: compact ? mode.frame.maxY + PanelStyle.dnsRulesLineGap : mode.frame.minY, width: width - inset - start, height: h)
        var bottom = addresses.frame.maxY
        if !priorityHelp.isHidden {
            priorityHelp.frame = CGRect(x: inset, y: bottom + gap, width: inner, height: priorityHelp.measuredHeight(inner))
            bottom = priorityHelp.frame.maxY
        }
        return bottom + inset
    }

    func layoutColumns(_ columns: PanelStyle.DNSColumns) {
        ssid.frame = columns.name
        mode.frame = columns.mode
        addresses.frame = columns.addresses
        remove.frame = columns.remove
        let size = PanelStyle.dnsTableDot
        dot.frame = CGRect(x: (columns.name.minX - size) / 2, y: columns.name.midY - size / 2, width: size, height: size)
    }

    func matches(_ name: String) -> Bool { ssid.stringValue.utf8.elementsEqual(name.utf8) }

    func updateAppearance(alternate: Bool, active: Bool) {
        dot.isHidden = !active
        effectiveAppearance.performAsCurrentDrawingAppearance {
            dot.layer?.backgroundColor = PanelStyle.normalColor.cgColor
            layer?.backgroundColor = active ? PanelStyle.dnsTableActiveRowColor.cgColor : alternate ? PanelStyle.dnsTableAltRowColor.cgColor : nil
        }
    }

    func rule() throws -> DNSWiFiRule {
        precondition(!isDefault)
        return DNSWiFiRule(id: id, ssid: ssid.stringValue, mode: try modeValue())
    }

    func modeValue() throws -> DNSManualMode {
        mode.indexOfSelectedItem == 0 ? .automatic : .custom(try DNSAddressList.parse(addresses.stringValue))
    }

    func loadMode(_ value: DNSManualMode) {
        switch value {
        case .automatic:
            mode.selectItem(at: 0)
            customText = ""
        case .custom(let servers):
            mode.selectItem(at: 1)
            customText = servers.joined(separator: ", ")
        }
        displayMode()
    }

    func setEnabled(_ value: Bool) {
        enabled = value
        ssid.isEnabled = isDefault || value
        remove.isEnabled = value && !isDefault
        mode.isEnabled = value
        addresses.isEnabled = value && mode.indexOfSelectedItem == 1
    }

    private func displayMode() {
        let custom = mode.indexOfSelectedItem == 1
        priorityHelp.isHidden = !isDefault || !custom
        addresses.stringValue = custom ? customText : ""
        addresses.placeholderString = custom ? "114.114.114.114, 8.8.8.8" : isDefault ? automaticHint : automaticName
        addresses.toolTip = custom ? customText : automaticHint
        mode.toolTip = custom ? mode.titleOfSelectedItem : automaticHint
        setEnabled(enabled)
    }

    @objc private func modeChanged() {
        guard enabled else { return }
        let custom = mode.indexOfSelectedItem == 1
        if custom != addresses.isEnabled {
            if !custom { customText = addresses.stringValue }
            displayMode()
            onChange?()
        }
        if addresses.isEnabled { window?.makeFirstResponder(addresses) }
    }

    @objc private func removeAction() { if enabled { onDelete?() } }
    func controlTextDidChange(_ notification: Notification) {
        if let field = notification.object as? NSTextField { field.toolTip = field.stringValue }
        onChange?()
    }
}
