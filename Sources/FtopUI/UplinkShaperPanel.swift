import AppKit
import FtopCore

/// Native editor. Refresh only replaces a clean draft, including while
/// authorization, a Wi-Fi event or a slow live rate update is in flight.
@MainActor
public final class UplinkShaperPanel: NSObject, NSWindowDelegate {
    public var onSaveConfiguration: (@MainActor (UplinkShaperConfiguration) async throws -> UplinkShaperConfiguration)?
    public var onToggle: (@MainActor (UplinkShaperConfig?) async throws -> Void)?
    public var onBandwidth: (@MainActor (Double, UplinkShaperPreset) async throws -> Void)?
    public var onRequestWiFiAccess: (@MainActor () async throws -> Void)?
    public var onReadCurrentSSID: (@MainActor () async throws -> String)?
    public var onRevokeBiometricGrant: (@MainActor () async throws -> Void)?
    public var onClosed: (() -> Void)?
    public var isShown: Bool { window.isVisible }
    public var isBusy: Bool { external || running || updatingRate }
    let content = UplinkShaperContent()
    private let window: NSPanel
    private var userSize: NSSize?
    private var configuration: UplinkShaperConfiguration?
    private var status = UplinkShaperStatus()
    private var external = false
    private var running = false
    private var updatingRate = false
    private var pendingRate: (Double, UplinkShaperPreset)?

    public override convenience init() {
        self.init(window: ShaperWindow())
    }

    init(window: NSPanel) {
        self.window = window
        super.init()
        window.delegate = self
        window.contentView = content
        content.onResize = { [weak self] in self?.fit() }
        content.onAction = { [weak self] in self?.activate($0) }
    }

    public func present(
        configuration: UplinkShaperConfiguration, status: UplinkShaperStatus,
        grantStatus: UplinkShaperBiometricGrantStatus, accessHint: String, palette: PaletteID, busy: Bool
    ) {
        prepare(configuration: configuration, status: status, grantStatus: grantStatus, accessHint: accessHint, palette: palette, busy: busy)
        if !isShown { window.center() }
        NSApp.activate(ignoringOtherApps: true)
        window.makeKeyAndOrderFront(nil)
    }

    public func refresh(
        configuration: UplinkShaperConfiguration, status: UplinkShaperStatus,
        grantStatus: UplinkShaperBiometricGrantStatus, accessHint: String, palette: PaletteID, busy: Bool
    ) {
        guard self.configuration != nil else { return }
        prepare(configuration: configuration, status: status, grantStatus: grantStatus, accessHint: accessHint, palette: palette, busy: busy)
    }

    /// Offscreen preparation never activates the app or orders a window.
    func prepare(
        configuration: UplinkShaperConfiguration, status: UplinkShaperStatus,
        grantStatus: UplinkShaperBiometricGrantStatus = .notInstalled, accessHint: String = "", palette: PaletteID = .sea, busy: Bool = false
    ) {
        external = busy
        if self.configuration == nil
            || (!content.isDirty && (self.configuration != configuration || self.status.matchedSSID.map { Data($0.utf8) } != status.matchedSSID.map { Data($0.utf8) }))
        {
            content.load(configuration, status: status)
        }
        self.configuration = configuration
        self.status = status
        content.update(status, grantStatus: grantStatus, accessHint: accessHint, palette: palette)
        updateControls()
        fit()
    }

    public func windowShouldClose(_ sender: NSWindow) -> Bool { !isBusy }

    public func windowWillClose(_ notification: Notification) {
        configuration = nil
        userSize = nil
        content.scroll.documentView?.scroll(.zero)
        onClosed?()
    }

    public func windowWillResize(_ sender: NSWindow, to frameSize: NSSize) -> NSSize {
        let proposed = sender.contentRect(forFrameRect: NSRect(origin: .zero, size: frameSize)).size
        let width = min(sender.contentMaxSize.width, max(sender.contentMinSize.width, proposed.width))
        let size = content.fittedSize(width: width, maximumHeight: sender.contentMaxSize.height, preferredHeight: proposed.height)
        return sender.frameRect(forContentRect: NSRect(origin: .zero, size: size)).size
    }

    public func windowDidResize(_ notification: Notification) {
        if window.inLiveResize { reflowDuringLiveResize() }
    }

    /// A poll can change line wrapping while the pointer holds an edge still.
    /// Leave the frame and resize limits to AppKit until the drag ends.
    private func reflowDuringLiveResize() {
        let size = content.bounds.size
        guard size.width > 0, size.height > 0 else { return }
        let scroll = content.scroll
        let origin = scroll.contentView.bounds.origin
        _ = content.fittedSize(width: size.width, maximumHeight: size.height, preferredHeight: size.height)
        let maxY = max(0, (scroll.documentView?.frame.height ?? 0) - scroll.contentSize.height)
        let clamped = NSPoint(x: 0, y: min(max(0, origin.y), maxY))
        if scroll.contentView.bounds.origin != clamped {
            scroll.documentView?.scroll(clamped)
            scroll.reflectScrolledClipView(scroll.contentView)
        }
    }

    public func windowDidEndLiveResize(_ notification: Notification) {
        userSize = content.bounds.size
        fit()
    }

    public func windowDidChangeScreen(_ notification: Notification) {
        if isShown && configuration != nil { fit() }
    }

    private func fit() {
        if window.inLiveResize {
            reflowDuringLiveResize()
            return
        }
        let screen = window.screen?.visibleFrame ?? NSScreen.main?.visibleFrame
        fit(in: screen)
        // A zero-sized panel has no screen. Its first nonempty frame can
        // land on a different display than the one with keyboard focus.
        if let actual = window.screen?.visibleFrame, actual != screen { fit(in: actual) }
    }

    private func fit(in screen: NSRect?) {
        let insets = PanelStyle.dnsRulesPadding * 2
        let availableWidth = (screen?.width ?? .greatestFiniteMagnitude) - insets
        let maxWidth = min(PanelStyle.shaperPanelMaxWidth, availableWidth)
        let minWidth = min(maxWidth, PanelStyle.shaperPanelMinWidth)
        let chrome = window.frame.height - window.contentRect(forFrameRect: window.frame).height
        let availableHeight = (screen?.height ?? .greatestFiniteMagnitude) - chrome - insets
        // The opening height cap only applies until the user chooses a size.
        let width = min(maxWidth, max(minWidth, userSize?.width ?? PanelStyle.shaperPanelWidth))
        let height = userSize == nil ? min(PanelStyle.shaperPanelHeight, availableHeight) : availableHeight
        let size = content.fittedSize(width: width, maximumHeight: height, preferredHeight: userSize?.height)
        let topLeft = NSPoint(x: window.frame.minX, y: window.frame.maxY)
        let minimum = NSSize(width: minWidth, height: min(availableHeight, content.minimumHeight))
        let maximum = NSSize(width: maxWidth, height: availableHeight)
        if window.contentMinSize != minimum { window.contentMinSize = minimum }
        if window.contentMaxSize != maximum { window.contentMaxSize = maximum }
        if content.bounds.size != size { window.setContentSize(size) }
        guard isShown else { return }
        var frame = window.frame
        frame.origin = NSPoint(x: topLeft.x, y: topLeft.y - frame.height)
        if let screen { frame = DNSChangePresentation.constrainedFrame(frame, to: screen, padding: PanelStyle.dnsRulesPadding) }
        if window.frame != frame { window.setFrame(frame, display: false) }
    }

    private func updateControls() {
        content.setControls(busy: external || running, live: updatingRate)
        window.standardWindowButton(.closeButton)?.isEnabled = !isBusy
    }

    func activate(_ action: UplinkShaperContent.Action) {
        guard !external, !running, configuration != nil else { return }
        if case .rate(let value, let preset) = action {
            guard updatingRate || status.uploadLimitMbps != value else { return }
            pendingRate = (value, preset)
            if !updatingRate { sendRates() }
            return
        }
        guard !isBusy else { return }
        if case .close = action { window.close(); return }
        running = true
        updateControls()
        Task {
            defer {
                running = false
                updateControls()
                fit()
            }
            do {
                switch action {
                case .toggle:
                    try await onToggle?(status.enabled ? nil : try content.manualDraft())
                    content.setNotice("")
                case .save:
                    guard let onSaveConfiguration else { return }
                    let saved = try await onSaveConfiguration(try content.draft())
                    configuration = saved
                    content.load(saved, status: status)
                    content.setNotice(Strings.pick("Settings saved.", "设置已保存。"))
                case .grant: try await onRequestWiFiAccess?()
                case .current(let row):
                    guard let onReadCurrentSSID else { return }
                    let ssid = try await onReadCurrentSSID()
                    try content.fillCurrentSSID(ssid, in: row)
                case .revoke:
                    guard let onRevokeBiometricGrant else { return }
                    // Revocation disarms automatic rules even when the user
                    // cancels the removal prompt. Preserve all other draft edits.
                    defer {
                        if configuration?.autoRulesEnabled == false { content.enabled.state = .off }
                    }
                    try await onRevokeBiometricGrant()
                    content.setNotice(Strings.pick("Touch ID authorization revoked. Automatic rules are off.", "已撤销指纹授权，自动规则已关闭。"))
                case .close, .rate: break
                }
            } catch {
                // Keep lookup and validation errors local to the draft. Grant
                // operations can provide a more specific localized recovery tip.
                switch action {
                case .toggle, .save, .revoke:
                    let reported =
                        !(error is UplinkShaperValidationError) && (status.phase == .authorizationCancelled || status.phase == .blocked) && !status.message.isEmpty
                    content.setNotice(reported ? status.message : Self.message(error), error: true)
                default: content.setNotice(Self.message(error), error: true)
                }
            }
        }
    }

    /// Keep the slider interactive. When the worker is slower than the pointer,
    /// send just the latest requested value after the current write finishes.
    private func sendRates() {
        updatingRate = true
        updateControls()
        Task {
            defer {
                pendingRate = nil
                updatingRate = false
                updateControls()
                fit()
            }
            do {
                while let (value, preset) = pendingRate, content.editingCurrentProfile {
                    pendingRate = nil
                    try await onBandwidth?(value, preset)
                }
            } catch {
                content.setNotice(Self.message(error), error: true)
            }
        }
    }

    static func message(_ error: Error) -> String {
        guard Strings.chinese, let code = error as? UplinkShaperValidationError else { return error.localizedDescription }
        switch code {
        case .version: return "配置文件版本不受支持。"
        case .interface: return "请选择自动或填写物理接口名称，例如 en0。"
        case .bandwidth: return "请输入 0.2 到 1000 Mbps 之间的上行限速。"
        case .mtu: return "请输入 1280 到 1500 之间的 MTU。"
        case .port: return "请输入 1 到 65535 之间的端口号，用逗号分隔。"
        case .identifier: return "编号须在 1024 到 65535 之间，两个队列编号不能相同。"
        case .ssid: return "请输入有效的 Wi-Fi 名称，不能包含控制字符。"
        case .duplicateSSID: return "每个 Wi-Fi 名称只能设置一条规则。"
        }
    }
}

private final class ShaperWindow: NSPanel {
    init() {
        super.init(contentRect: .zero, styleMask: [.titled, .closable, .utilityWindow, .resizable], backing: .buffered, defer: false)
        title = UplinkShaperPresentation.title
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        isFloatingPanel = false
        setAccessibilityIdentifier("ftop.shaper")
    }

    override var canBecomeKey: Bool { true }
    override func cancelOperation(_ sender: Any?) { performClose(sender) }
}
