import AppKit
import FtopCore

/// A temporary, nonactivating editor. All rate mutations are sent to the app.
@MainActor
public final class ShaperRatePopover: NSPanel {
    public var onRateChange: ((Double, UplinkShaperPreset, Bool) -> Void)?
    let face = ShaperRateFace()
    private var monitors: [Any] = []
    private var activation: NSObjectProtocol?
    private var anchor = NSRect.zero
    private var visibleFrame = NSRect.zero

    public init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: false)
        becomesKeyOnlyIfNeeded = true
        hidesOnDeactivate = false
        isReleasedWhenClosed = false
        isOpaque = false
        backgroundColor = PanelStyle.rateCardClear
        hasShadow = true
        animationBehavior = .none
        let glass = NSVisualEffectView()
        glass.material = .popover
        glass.blendingMode = .behindWindow
        glass.state = .active
        glass.maskImage = ControlPanel.mask(radius: PanelStyle.rateCardCorner)
        glass.addSubview(face)
        contentView = glass
        face.onRateChange = { [weak self] rate, preset, commit in self?.onRateChange?(rate, preset, commit) }
        face.onResize = { [weak self] in self?.fit() }
        setAccessibilityLabel(UplinkShaperPresentation.title)
    }

    public override var canBecomeKey: Bool { true }
    public override func cancelOperation(_ sender: Any?) { dismiss() }

    public func show(_ status: UplinkShaperStatus, targetSSID: String?, anchor: NSRect, parent: NSWindow, palette: PaletteID) {
        let point = NSPoint(x: anchor.midX, y: anchor.midY)
        guard let screen = NSScreen.screens.first(where: { $0.frame.contains(point) }) ?? parent.screen ?? NSScreen.main else { return }
        dismiss()
        appearance = parent.effectiveAppearance
        prepare(status, targetSSID: targetSSID, anchor: anchor, visibleFrame: screen.visibleFrame, palette: palette)
        level = parent.level
        parent.addChildWindow(self, ordered: .above)
        makeKeyAndOrderFront(nil)
        makeFirstResponder(nil)
        watch()
    }

    /// Used for native offscreen references, without showing UI or watching events.
    func prepare(_ status: UplinkShaperStatus, targetSSID: String?, anchor: NSRect, visibleFrame: NSRect, palette: PaletteID = .sea) {
        self.anchor = anchor
        self.visibleFrame = visibleFrame
        face.reset()
        face.update(status, targetSSID: targetSSID, palette: palette, updateRate: true)
        fit()
    }

    public func refresh(_ status: UplinkShaperStatus, targetSSID: String?, palette: PaletteID, updateRate: Bool = true) {
        guard isVisible else { return }
        let prior = face.phase.stringValue
        face.update(status, targetSSID: targetSSID, palette: palette, updateRate: updateRate)
        if prior != face.phase.stringValue { fit() }
    }

    public func showError(_ message: String) {
        // A late worker response must not clear a newer validation notice
        // or move the card under a slider that is still tracking.
        guard isVisible, !face.draft, !face.slider.trackingRate else { return }
        face.showError(message)
    }

    private func fit() {
        let size = face.fittedSize()
        let gap = PanelStyle.rateCardAnchorGap
        let below = anchor.minY - gap - size.height
        let above = anchor.maxY + gap
        let y = below >= visibleFrame.minY + gap ? below : above
        let proposed = NSRect(origin: NSPoint(x: anchor.maxX - size.width, y: y), size: size)
        let bounded = DNSChangePresentation.constrainedFrame(proposed, to: visibleFrame, padding: gap)
        if frame != bounded { setFrame(bounded, display: false) }
        face.frame = NSRect(origin: .zero, size: size)
        invalidateShadow()
    }

    private func watch() {
        let outside = NSEvent.addGlobalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown]) { [weak self] _ in
            MainActor.assumeIsolated { self?.dismiss() }
        }
        let local = NSEvent.addLocalMonitorForEvents(matching: [.leftMouseDown, .rightMouseDown, .otherMouseDown, .keyDown]) { [weak self] event in
            let key = event.type == .keyDown
            let escape = key && event.keyCode == 53
            let number = event.windowNumber
            MainActor.assumeIsolated {
                if escape || (!key && number != self?.windowNumber) { self?.dismiss() }
            }
            return escape ? nil : event
        }
        monitors = [outside, local].compactMap { $0 }
        activation = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] notification in
            guard let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication,
                app.processIdentifier != ProcessInfo.processInfo.processIdentifier
            else { return }
            MainActor.assumeIsolated { self?.dismiss() }
        }
    }

    public func dismiss() {
        monitors.forEach(NSEvent.removeMonitor)
        monitors.removeAll()
        if let activation { NSWorkspace.shared.notificationCenter.removeObserver(activation) }
        activation = nil
        parent?.removeChildWindow(self)
        if isVisible { orderOut(nil) }
    }
}

/// NSSlider's cell runs its own tracking loop inside mouseDown. The return
/// from that loop is the release boundary, including clicks with no drag.
final class ShaperRateSlider: NSSlider {
    private(set) var trackingRate = false
    var onRelease: (() -> Void)?

    override func mouseDown(with event: NSEvent) {
        beginTrackingRate()
        super.mouseDown(with: event)
        endTrackingRate()
    }

    func beginTrackingRate() { trackingRate = true }
    func endTrackingRate() {
        trackingRate = false
        onRelease?()
    }
}

private final class ShaperRateField: NSTextField {
    override var needsPanelToBecomeKey: Bool { true }
}

@MainActor
final class ShaperRateFace: NSView, NSTextFieldDelegate {
    var onRateChange: ((Double, UplinkShaperPreset, Bool) -> Void)?
    var onResize: (() -> Void)?
    let title = NSTextField(labelWithString: "")
    let phase = NSTextField(labelWithString: "")
    let presetButtons = ["2M", "3.5M", "10M"].map { NSButton(title: $0, target: nil, action: nil) }
    let slider = ShaperRateSlider()
    let field: NSTextField = ShaperRateField()
    let notice = NSTextField(wrappingLabelWithString: "")
    private let dot = NSView()
    private let label = NSTextField(labelWithString: "")
    private let unit = NSTextField(labelWithString: "Mbps")
    private let choices: [UplinkShaperPreset] = [.weak4G, .narrow5G, .fastHotspot]
    private var selected = UplinkShaperConfiguration.defaults.manualConfig.uploadLimitMbps
    private var style = PanelStyle()
    private var phasePaint = Paint.secondary
    // A nil target is manual mode. Wi-Fi rules match the exact SSID bytes.
    private var target: Data?
    private var hasTarget = false
    private var staleDraft = false
    private(set) var draft = false

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = PanelStyle.rateCardCorner
        layer?.cornerCurve = .continuous
        for view in [title, phase, dot, slider, field, label, unit, notice] { addSubview(view) }
        title.font = Typesetter.nsFont(FontSpec(PanelStyle.rateCardTitleSize, .semibold))
        title.textColor = PanelStyle.inkColor
        dot.wantsLayer = true
        dot.layer?.cornerRadius = PanelStyle.rateCardStatusDot / 2
        for text in [phase, label, unit, notice] {
            text.font = Typesetter.nsFont(FontSpec(PanelStyle.rateCardLabelSize, .medium))
            text.textColor = PanelStyle.secondaryColor
        }
        phase.alignment = .right
        notice.textColor = PanelStyle.criticalColor
        notice.lineBreakMode = .byWordWrapping
        notice.isHidden = true
        for (index, button) in presetButtons.enumerated() {
            addSubview(button)
            button.wantsLayer = true
            button.layer?.cornerRadius = PanelStyle.rateCardButtonCorner
            button.layer?.cornerCurve = .continuous
            button.isBordered = false
            button.tag = index
            button.target = self
            button.action = #selector(presetPressed(_:))
        }
        slider.minValue = 0
        slider.maxValue = 1
        slider.isContinuous = true
        slider.target = self
        slider.action = #selector(sliderMoved)
        slider.onRelease = { [weak self] in self?.sliderMoved() }
        field.font = Typesetter.nsFont(FontSpec(PanelStyle.rateCardFieldSize, .medium))
        field.bezelStyle = .roundedBezel
        field.alignment = .right
        field.target = self
        field.action = #selector(submitField)
        field.cell?.sendsActionOnEndEditing = false
        field.delegate = self
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }
    override var isFlipped: Bool { true }
    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        updateColors()
    }

    func reset() {
        hasTarget = false
        target = nil
        draft = false
        staleDraft = false
        notice.isHidden = true
        notice.stringValue = ""
        label.stringValue = Strings.pick("Upload limit", "上行限速")
        slider.setAccessibilityLabel(label.stringValue)
        field.setAccessibilityLabel(label.stringValue + " (Mbps)")
    }

    func update(_ status: UplinkShaperStatus, targetSSID: String?, palette: PaletteID, updateRate: Bool) {
        // An interrupted rule can still own the draft while the worker reports no match.
        let nextTarget = targetSSID.map { Data($0.utf8) }
        let targetChanged = hasTarget && nextTarget != target
        target = nextTarget
        hasTarget = true
        style.palette = palette
        phasePaint = UplinkShaperPresentation.paint(status)
        phase.stringValue =
            switch status.phase {
            case .waiting: Strings.pick("Waiting", "等待热点")
            case .authorizationCancelled: Strings.pick("Cancelled", "已取消")
            case .blocked: Strings.pick("Blocked", "需处理")
            case .unavailable: Strings.pick("Unavailable", "不可用")
            default: UplinkShaperPresentation.phase(status.phase)
            }
        phase.toolTip = status.message
        if targetChanged {
            if draft {
                staleDraft = true
                draft = false
                showError("")
            }
            setRate(UplinkShaperPresentation.selectedRate(status))
            syncFieldEditor()
        } else if updateRate && !slider.trackingRate {
            setRate(UplinkShaperPresentation.selectedRate(status))
        } else {
            updateColors()
        }
    }

    // Return can arrive through an active AppKit editor after a network switch.
    private func syncFieldEditor() {
        let number = UplinkShaperPresentation.number(selected)
        field.stringValue = number
        if let editor = field.currentEditor() as? NSTextView {
            editor.string = number
            editor.setSelectedRange(NSRange(location: number.utf16.count, length: 0))
        }
    }

    private func setRate(_ rate: Double) {
        selected = rate
        let number = UplinkShaperPresentation.number(rate)
        // The field retains the exact input. The heading uses Kbit/s precision.
        title.stringValue = UplinkShaperPresentation.number((rate * 1000).rounded() / 1000) + " Mbps"
        if !draft && field.stringValue != number { field.stringValue = number }
        if !slider.trackingRate { slider.doubleValue = UplinkShaperRateScale.fraction(forMbps: rate) }
        updateColors()
    }

    private func updateColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = PanelStyle.rateCardBackground.cgColor
            dot.layer?.backgroundColor = style.color(phasePaint).cgColor
            slider.trackFillColor = style.performanceColor
            for (choice, button) in zip(choices, presetButtons) {
                let chosen = choice.uploadLimitMbps == selected
                button.layer?.backgroundColor = (chosen ? style.performanceColor : PanelStyle.controlDiscColor).cgColor
                button.attributedTitle = NSAttributedString(
                    string: button.title,
                    attributes: [
                        .font: Typesetter.nsFont(FontSpec(PanelStyle.rateCardPresetSize, .semibold)),
                        .foregroundColor: chosen ? PanelStyle.toggleInkColor : PanelStyle.inkColor,
                    ])
            }
        }
    }

    @objc private func presetPressed(_ sender: NSButton) {
        staleDraft = false
        let preset = choices[sender.tag]
        if let rate = preset.uploadLimitMbps { send(rate, preset: preset, commit: true) }
    }

    @objc private func sliderMoved() {
        staleDraft = false
        let rate = UplinkShaperRateScale.mbps(forFraction: slider.doubleValue)
        if !slider.trackingRate || selected != rate { send(rate, preset: .custom, commit: !slider.trackingRate) }
    }

    func controlTextDidChange(_ notification: Notification) {
        staleDraft = false
        draft = true
        showError("")
    }

    @objc private func submitField() {
        if staleDraft {
            staleDraft = false
            syncFieldEditor()
            return
        }
        let text = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let rate = Double(text), (0.2...1000).contains(rate) else {
            draft = true
            showError(Strings.pick("Enter 0.2–1000 Mbps.", "请输入 0.2–1000 Mbps。"))
            return
        }
        send(rate, preset: .custom, commit: true)
    }

    private func send(_ rate: Double, preset: UplinkShaperPreset, commit: Bool) {
        draft = false
        showError("")
        setRate(rate)
        onRateChange?(rate, preset, commit)
    }

    func showError(_ message: String) {
        guard notice.stringValue != message else { return }
        notice.stringValue = String(message.prefix(320))
        notice.toolTip = message
        notice.isHidden = message.isEmpty
        onResize?()
    }

    func fittedSize() -> NSSize {
        let width = PanelStyle.rateCardWidth
        let inset = PanelStyle.rateCardInset
        let gap = PanelStyle.rateCardGap
        let inner = width - inset * 2
        let end = width - inset
        let line = PanelStyle.rateCardTitleHeight
        let dotSize = PanelStyle.rateCardStatusDot
        let unitWidth = PanelStyle.rateCardUnitWidth
        let space = PanelStyle.rateCardFieldGap
        var y = inset
        let statusWidth = ceil(phase.fittingSize.width)
        phase.frame = NSRect(x: end - statusWidth, y: y + (line - phase.fittingSize.height) / 2, width: statusWidth, height: phase.fittingSize.height)
        dot.frame = NSRect(x: phase.frame.minX - space - dotSize, y: y + (line - dotSize) / 2, width: dotSize, height: dotSize)
        title.frame = NSRect(x: inset, y: y, width: dot.frame.minX - space - inset, height: line)
        y += line + gap
        let buttonGap = PanelStyle.rateCardButtonGap
        let w = (inner - 2 * buttonGap) / 3
        for (index, button) in presetButtons.enumerated() {
            button.frame = NSRect(x: inset + CGFloat(index) * (w + buttonGap), y: y, width: w, height: PanelStyle.rateCardPresetHeight)
        }
        y += PanelStyle.rateCardPresetHeight + gap
        slider.frame = NSRect(x: inset, y: y, width: inner, height: PanelStyle.rateCardSliderHeight)
        y += PanelStyle.rateCardSliderHeight + gap
        let h = PanelStyle.rateCardFieldHeight
        let labelY = y + (h - label.fittingSize.height) / 2
        unit.frame = NSRect(x: end - unitWidth, y: labelY, width: unitWidth, height: unit.fittingSize.height)
        field.frame = NSRect(x: unit.frame.minX - space - PanelStyle.rateCardFieldWidth, y: y, width: PanelStyle.rateCardFieldWidth, height: h)
        label.frame = NSRect(x: inset, y: labelY, width: field.frame.minX - space - inset, height: label.fittingSize.height)
        y += h
        if !notice.isHidden {
            notice.preferredMaxLayoutWidth = inner
            let box = NSRect(x: inset, y: y + gap, width: inner, height: .greatestFiniteMagnitude)
            let height = ceil(notice.cell?.cellSize(forBounds: box).height ?? notice.fittingSize.height)
            notice.frame = NSRect(x: inset, y: box.minY, width: inner, height: height)
            y = notice.frame.maxY
        }
        return NSSize(width: width, height: y + inset)
    }
}
