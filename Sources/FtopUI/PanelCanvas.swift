import AppKit
import CoreText
import IOSurface
import FtopCore

/// Draws a scene. Text and shapes are drawn into a surface the layer shows directly,
/// only where something changed; the core columns are layers in a subview. Nothing here runs
/// between samples.
///
/// The surface is the view's own rather than the bitmap AppKit gives `draw(_:)`: drawing
/// text there kept a glyph cache of several megabytes for every type size the panel
/// had ever used. It is a surface rather than an image made from a bitmap because an
/// image is a copy: every sample the system copied each memory page that had changed,
/// which in a large window cost more than the drawing.
@MainActor
public final class PanelCanvasView: NSView {
    public var onTogglePin: () -> Void = {}
    public var onHide: () -> Void = {}
    /// The user chose what the process list is ranked by.
    public var onSort: (ProcessSort) -> Void = { _ in }
    public var onShaperToggle: () -> Void = {}
    public var onShaperRateClick: (NSRect) -> Void = { _ in }
    public var onShaperRateChange: (Double, Bool) -> Void = { _, _ in }
    /// A right-click or control-click on the panel, with the pointer's place on screen.
    public var onContextMenu: (NSPoint) -> Void = { _ in }

    private var scene = Scene()
    private var style = PanelStyle()
    private var origin: CGPoint = .zero
    private let content = NSView()
    private let barsView = CoreBarsView()
    private let gpuBarView = CoreBarsView()
    private let arcsView = ArcsView()
    private let rowsView = ProcessRowsView()
    private let card = ProcessCardWindow()
    /// The row whose card is open.
    private var cardKey: String?
    /// A click that began on something clickable, until it ends or turns into a drag.
    private var pressing: (region: ClickRegion, start: CGPoint)?
    private var sliderDrag: (track: CGRect, rate: Double)?
    private var monitors: [Any] = []
    private var activation: NSObjectProtocol?
    private let controls = ControlsView()
    private let chip = ChipWindow()
    private var pointer: CGPoint?
    private var hoverText: String?
    private struct Buffer {
        let surface: IOSurface
        let context: CGContext
        /// Areas changed on the other surface since this one was last drawn.
        var stale: [CGRect]
    }

    private var buffers: [Buffer] = []
    private var front = 0
    private var bitmapScale: CGFloat = 0
    private lazy var controlsSize = controls.fittingSize

    public override init(frame: NSRect) {
        super.init(frame: frame)
        wantsLayer = true
        content.wantsLayer = true
        // Its layer shows a surface drawn here; AppKit must not draw into it.
        content.layerContentsRedrawPolicy = .never
        content.layer?.contentsGravity = .resize
        addSubview(content)
        addSubview(barsView)
        addSubview(gpuBarView)
        addSubview(arcsView)
        addSubview(rowsView)
        addSubview(controls)
        controls.alphaValue = 0
        controls.pin.target = self
        controls.pin.action = #selector(pinPressed)
        controls.hide.target = self
        controls.hide.action = #selector(hidePressed)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeAlways, .inVisibleRect], owner: self))
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    public override var isFlipped: Bool { true }
    public override var mouseDownCanMoveWindow: Bool { false }
    public override var acceptsFirstResponder: Bool { false }

    /// Dragging anywhere moves the window. Done here instead of
    /// `isMovableByWindowBackground`, which makes AppKit recompute drag regions on every frame.
    public override func mouseDown(with event: NSEvent) {
        hideChip()
        let point = convert(event.locationInWindow, from: nil)
        guard let region = scene.click(at: CGPoint(x: point.x - origin.x, y: point.y - origin.y)) else {
            closeCard()
            window?.performDrag(with: event)
            return
        }
        if case .shaperSlider(let track) = region.action {
            dismissHover()
            let rate = sliderRate(point.x, track: track)
            sliderDrag = (track, rate)
            onShaperRateChange(rate, false)
            return
        }
        pressing = (region, point)
        if case .process(let key) = region.action { rowsView.press(key) }
    }

    private func sliderRate(_ x: CGFloat, track: CGRect) -> Double {
        let fraction = (x - origin.x - track.minX) / track.width
        return UplinkShaperRateScale.mbps(forFraction: fraction)
    }

    /// A press that travels is a drag of the window after all.
    public override func mouseDragged(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if let drag = sliderDrag {
            let rate = sliderRate(point.x, track: drag.track)
            if rate != drag.rate {
                sliderDrag = (drag.track, rate)
                onShaperRateChange(rate, false)
            }
            return
        }
        guard let pressing else { return }
        guard abs(point.x - pressing.start.x) > PanelStyle.dragThreshold || abs(point.y - pressing.start.y) > PanelStyle.dragThreshold else { return }
        self.pressing = nil
        rowsView.press(nil)
        closeCard()
        window?.performDrag(with: event)
    }

    public override func mouseUp(with event: NSEvent) {
        let point = convert(event.locationInWindow, from: nil)
        if var drag = sliderDrag {
            // The pointer may have moved since the last drag sample.
            drag.rate = sliderRate(point.x, track: drag.track)
            sliderDrag = nil
            onShaperRateChange(drag.rate, true)
            return
        }
        guard let pressing else { return }
        self.pressing = nil
        rowsView.press(nil)
        guard pressing.region.rect.contains(CGPoint(x: point.x - origin.x, y: point.y - origin.y)) else { return }
        switch pressing.region.action {
        case .shaperToggle:
            dismissHover()
            onShaperToggle()
        case .shaperRate:
            dismissHover()
            let anchor = pressing.region.rect.offsetBy(dx: origin.x, dy: origin.y)
            if let window { onShaperRateClick(window.convertToScreen(convert(anchor, to: nil))) }
        case .shaperSlider: break  // Handled by sliderDrag, including a click without movement.
        case .sort(let sort):
            closeCard()
            onSort(sort)
        case .process(let key):
            if cardKey == key { closeCard() } else { openCard(key) }
        }
    }

    // MARK: The process card

    /// The panel has no menu of its own; the control block stands in for it.
    public override func menu(for event: NSEvent) -> NSMenu? {
        dismissHover()
        onContextMenu(NSEvent.mouseLocation)
        return nil
    }

    private func openCard(_ key: String) {
        cardKey = key
        rowsView.hold(key)
        hideChip()
        rowsView.light(nil)
        refreshCard()
        guard monitors.isEmpty else { return }
        // A click anywhere else, another app coming forward, or the panel moving puts the card away.
        if let monitor = NSEvent.addGlobalMonitorForEvents(
            matching: [.leftMouseDown, .rightMouseDown],
            handler: { [weak self] _ in
                MainActor.assumeIsolated { self?.closeCard() }
            })
        {
            monitors.append(monitor)
        }
        if let monitor = NSEvent.addLocalMonitorForEvents(
            matching: [.keyDown, .rightMouseDown],
            handler: { [weak self] event in
                MainActor.assumeIsolated {
                    // Escape.
                    if event.type != .keyDown || event.keyCode == 53 { self?.closeCard() }
                }
                return event
            })
        {
            monitors.append(monitor)
        }
        activation = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didActivateApplicationNotification, object: nil, queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated { self?.closeCard() }
        }
    }

    public func closeCard() {
        guard cardKey != nil else { return }
        cardKey = nil
        rowsView.hold(nil)
        card.dismiss(animated: style.motion)
        refreshHover()
        monitors.forEach(NSEvent.removeMonitor)
        monitors = []
        if let activation { NSWorkspace.shared.notificationCenter.removeObserver(activation) }
        activation = nil
    }

    /// Keeps the open card on its row with the row's latest figures; a row that left the list takes its card with it.
    private func refreshCard() {
        guard let key = cardKey else { return }
        guard let window, let row = scene.processes?.rows.first(where: { $0.key == key }), let frame = rowsView.frame(of: key) else {
            closeCard()
            return
        }
        let inWindow = rowsView.convert(frame, to: nil)
        card.show(row.card, style: style, anchor: window.convertToScreen(inWindow), parent: window)
    }

    // MARK: Showing a scene

    /// `fade` cross-fades the whole canvas, for a change of layout rather than of values.
    public func show(_ new: Scene, style newStyle: PanelStyle, pinned: Bool, fade: Bool = false) {
        let old = scene
        let backing = window?.backingScaleFactor ?? NSScreen.main?.backingScaleFactor ?? 2
        let wholeRedraw = old.size != new.size || newStyle != style || buffers.isEmpty || backing != bitmapScale
        scene = new
        style = newStyle
        if wholeRedraw {
            makeBitmap(scale: backing)
            paint([CGRect(origin: .zero, size: new.size)])
        } else {
            paint(changedRects(from: old, to: new))
        }
        if fade, newStyle.motion, let layer = content.layer {
            let transition = CATransition()
            transition.type = .fade
            transition.duration = 0.14
            layer.add(transition, forKey: "layout")
        }
        controls.setPinned(pinned)
        placeContent()
        refreshHover()
        refreshCard()
    }

    private func changedRects(from old: Scene, to new: Scene) -> [CGRect] {
        var rects: [CGRect] = []
        for item in Set(old.texts).symmetricDifference(new.texts) { rects.append(item.frame.insetBy(dx: -2, dy: -2)) }
        for item in Set(old.shapes).symmetricDifference(new.shapes) { rects.append(item.rect.insetBy(dx: -1, dy: -1)) }
        return rects
    }

    /// Two surfaces drawn in turn: the layer always shows a finished one, and giving it
    /// the other surface is what makes it show the new pixels.
    private func makeBitmap(scale: CGFloat) {
        bitmapScale = scale
        let width = max(1, Int((scene.size.width * scale).rounded(.up)))
        let height = max(1, Int((scene.size.height * scale).rounded(.up)))
        // The screen's own color space, so the system does not convert the pixels every time they change.
        let space = (window?.screen ?? NSScreen.main)?.colorSpace?.cgColorSpace ?? CGColorSpace(name: CGColorSpace.sRGB)!
        buffers = []
        for _ in 0..<2 {
            guard let surface = IOSurface(properties: [.width: width, .height: height, .bytesPerElement: 4, .pixelFormat: kCVPixelFormatType_32BGRA]),
                let context = CGContext(
                    data: surface.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: surface.bytesPerRow, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            else {
                buffers = []
                return
            }
            if let profile = space.copyPropertyList() {
                IOSurfaceSetValue(unsafeBitCast(surface, to: IOSurfaceRef.self), kIOSurfaceColorSpace, profile)
            }
            // Top-left origin in points, matching scene coordinates.
            context.translateBy(x: 0, y: CGFloat(height))
            context.scaleBy(x: scale, y: -scale)
            context.setShouldSmoothFonts(false)
            context.setAllowsFontSubpixelPositioning(true)
            context.setShouldSubpixelPositionFonts(true)
            context.setAllowsFontSubpixelQuantization(false)
            // The bitmap is flipped; flip glyphs back.
            context.textMatrix = CGAffineTransform(scaleX: 1, y: -1)
            buffers.append(Buffer(surface: surface, context: context, stale: []))
        }
        front = 0
    }

    /// Redraws the given parts of the scene and shows the result.
    private func paint(_ rects: [CGRect]) {
        guard buffers.count == 2, !rects.isEmpty else { return }
        // The surface drawn now missed what the previous pass changed; redraw that too.
        let back = 1 - front
        // Most numbers change in place every sample, so the two lists largely repeat each other.
        var seen = Set<[CGFloat]>()
        let areas = (buffers[back].stale + rects).filter { seen.insert([$0.minX, $0.minY, $0.width, $0.height]).inserted }
        buffers[back].stale = []
        buffers[front].stale = rects
        let surface = buffers[back].surface
        let context = buffers[back].context
        surface.lock(options: [], seed: nil)
        effectiveAppearance.performAsCurrentDrawingAppearance {
            // Resolve each color once per pass, not once per piece of text.
            var colors: [Paint: CGColor] = [:]
            let style = style
            func color(_ paint: Paint) -> CGColor {
                if let known = colors[paint] { return known }
                let resolved = style.color(paint).cgColor
                colors[paint] = resolved
                return resolved
            }
            for rect in areas {
                // Whole pixels, so neighbors of the cleared area are not left half erased.
                guard let area = erase(rect, in: context) else { continue }
                context.saveGState()
                context.clip(to: area)
                for shape in scene.shapes where shape.rect.insetBy(dx: -1, dy: -1).intersects(area) { draw(shape, in: context, color: color) }
                for item in scene.texts where item.frame.insetBy(dx: -2, dy: -2).intersects(area) {
                    context.setFillColor(color(item.paint))
                    context.textPosition = CGPoint(x: item.x, y: item.baseline)
                    CTLineDraw(Typesetter.line(item.string, item.font).line, context)
                }
                context.restoreGState()
            }
        }
        surface.unlock(options: [], seed: nil)
        front = back
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        content.layer?.contents = surface
        CATransaction.commit()
    }

    /// Zeroes the pixels under `rect` and returns the area cleared, in points. Written
    /// to the bitmap's memory directly: clearing through the context cost more than
    /// drawing the text that replaced it.
    private func erase(_ rect: CGRect, in context: CGContext) -> CGRect? {
        guard let data = context.data else { return nil }
        let scale = bitmapScale
        let left = max(0, Int((rect.minX * scale).rounded(.down)))
        let top = max(0, Int((rect.minY * scale).rounded(.down)))
        let right = min(context.width, Int((rect.maxX * scale).rounded(.up)))
        let bottom = min(context.height, Int((rect.maxY * scale).rounded(.up)))
        guard right > left, bottom > top else { return nil }
        // Row 0 of the bitmap's memory is the top row, as in scene coordinates.
        for row in top..<bottom {
            memset(data + row * context.bytesPerRow + left * 4, 0, (right - left) * 4)
        }
        return CGRect(x: CGFloat(left) / scale, y: CGFloat(top) / scale, width: CGFloat(right - left) / scale, height: CGFloat(bottom - top) / scale)
    }

    public override func layout() {
        super.layout()
        // The window changed size around the same scene: move what is drawn, redraw nothing.
        placeContent(moveOnly: true)
    }

    /// Moved to a screen with another pixel density or color space: draw again for it.
    public override func viewDidChangeBackingProperties() {
        super.viewDidChangeBackingProperties()
        buffers = []
        show(scene, style: style, pinned: controls.pinned)
    }

    /// Centers the scene; while the window is being dragged it is briefly larger than the scene.
    private func placeContent(moveOnly: Bool = false) {
        let pixel = 1 / (window?.backingScaleFactor ?? 2)
        let x = ((bounds.width - scene.size.width) / 2 / pixel).rounded() * pixel
        let y = ((bounds.height - scene.size.height) / 2 / pixel).rounded() * pixel
        origin = CGPoint(x: x, y: y)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        let frame = CGRect(origin: origin, size: scene.size)
        if content.frame != frame { content.frame = frame }
        if let item = scene.bars {
            barsView.isHidden = false
            let frame = item.rect.offsetBy(dx: origin.x, dy: origin.y)
            if barsView.frame != frame { barsView.frame = frame }
            if !moveOnly { barsView.update(item, style: style) }
        } else {
            barsView.isHidden = true
            barsView.clear()
        }
        if let item = scene.gpuBar {
            gpuBarView.isHidden = false
            let frame = item.rect.offsetBy(dx: origin.x, dy: origin.y)
            if gpuBarView.frame != frame { gpuBarView.frame = frame }
            if !moveOnly { gpuBarView.update(item, style: style) }
        } else {
            gpuBarView.isHidden = true
            gpuBarView.clear()
        }
        if arcsView.frame != frame { arcsView.frame = frame }
        if !moveOnly { arcsView.update(scene.arcs, style: style) }
        if let item = scene.processes {
            rowsView.isHidden = false
            let frame = item.rect.offsetBy(dx: origin.x, dy: origin.y)
            if rowsView.frame != frame { rowsView.frame = frame }
        } else {
            rowsView.isHidden = true
        }
        if !moveOnly { rowsView.update(scene.processes, style: style) }
        CATransaction.commit()
        // The buttons need room; small layouts use the right-click menu instead.
        let roomy = bounds.width >= 150 && bounds.height >= 96
        controls.isHidden = !roomy
        let size = controlsSize
        controls.frame = CGRect(x: bounds.width - size.width - 7, y: 7, width: size.width, height: size.height)
    }

    private func draw(_ shape: ShapeItem, in context: CGContext, color: (Paint) -> CGColor) {
        switch shape.kind {
        case .circle:
            context.setFillColor(color(shape.paint))
            context.fillEllipse(in: shape.rect)
        case .badge(let glyph, let tint):
            // Every badge is the same disc; a gauge adds its arc around the edge.
            context.setFillColor(color(.badge))
            context.fillEllipse(in: shape.rect)
            let side = style.badgeGlyph
            let box = CGRect(x: shape.rect.midX - side / 2, y: shape.rect.midY - side / 2, width: side, height: side)
            GlyphArt.draw(glyph, in: box, color: color(tint), context: context)
        case .toggle(let glyph, let on, let paint):
            context.setFillColor(color(on ? paint : .badge))
            context.fillEllipse(in: shape.rect)
            let side = style.badgeGlyph
            let box = CGRect(x: shape.rect.midX - side / 2, y: shape.rect.midY - side / 2, width: side, height: side)
            GlyphArt.draw(glyph, in: box, color: on ? PanelStyle.toggleInkColor.cgColor : color(.secondary), context: context)
        case .slider(let fraction, let active, let paint):
            let track = style.shaperTrack(in: shape.rect)
            let radius = track.height / 2
            let x = track.minX + track.width * fraction
            let capsule = CGPath(roundedRect: track, cornerWidth: radius, cornerHeight: radius, transform: nil)
            context.saveGState()
            context.addPath(capsule)
            context.clip()
            context.setFillColor(color(.track))
            context.fill(track)
            context.setFillColor(color(active ? paint : .faded(paint)))
            context.fill(CGRect(x: track.minX, y: track.minY, width: x - track.minX, height: track.height))
            context.restoreGState()
            let side = style.shaperThumbDiameter
            let thumb = CGRect(x: x - side / 2, y: track.midY - side / 2, width: side, height: side)
            context.setFillColor(color(paint))
            context.fillEllipse(in: thumb)
            let edge = style.shaperThumbEdge
            context.setFillColor(PanelStyle.shaperThumbColor.cgColor)
            context.fillEllipse(in: thumb.insetBy(dx: edge, dy: edge))
        case .meter(let track, let segments, let outline):
            let capsule = CGPath(roundedRect: shape.rect, cornerWidth: shape.rect.height / 2, cornerHeight: shape.rect.height / 2, transform: nil)
            context.saveGState()
            context.addPath(capsule)
            context.clip()
            if let track {
                context.setFillColor(color(track))
                context.fill(shape.rect)
            }
            var x = shape.rect.minX
            for segment in segments {
                let width = shape.rect.width * min(1, max(0, segment.fraction))
                context.setFillColor(color(segment.paint))
                context.fill(CGRect(x: x, y: shape.rect.minY, width: width, height: shape.rect.height))
                x += width
            }
            context.restoreGState()
            if let outline {
                let inset = shape.rect.insetBy(dx: 0.5, dy: 0.5)
                context.addPath(CGPath(roundedRect: inset, cornerWidth: inset.height / 2, cornerHeight: inset.height / 2, transform: nil))
                context.setStrokeColor(color(outline))
                context.setLineWidth(1)
                context.strokePath()
            }
        }
    }

    public override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        paint([CGRect(origin: .zero, size: scene.size)])
    }

    // MARK: Hover

    public override func mouseMoved(with event: NSEvent) {
        pointer = convert(event.locationInWindow, from: nil)
        refreshHover()
    }

    public override func mouseEntered(with event: NSEvent) {
        pointer = convert(event.locationInWindow, from: nil)
        refreshHover()
    }

    public override func mouseExited(with event: NSEvent) {
        pointer = nil
        refreshHover()
    }

    /// True while the pointer is on a row of the process list.
    public private(set) var pointerOnProcesses = false

    private func refreshHover() {
        // The buttons appear while the pointer is along the top edge, where a title bar would be.
        let overControls = pointer.map { $0.y < 38 || controls.frame.insetBy(dx: -8, dy: -8).contains($0) } ?? false
        controls.setVisible(overControls && !controls.isHidden)

        let onButtons = pointer.map { controls.alphaValue > 0 && controls.frame.contains($0) } ?? false
        let region = onButtons ? nil : pointer.flatMap { scene.hover(at: CGPoint(x: $0.x - origin.x, y: $0.y - origin.y)) }
        barsView.highlight(region?.coreIndex)
        pointerOnProcesses = region?.processKey != nil
        // While a card is open it is the only thing that speaks: no chip over it, and no other row lighting up under it.
        guard cardKey == nil, sliderDrag == nil else {
            rowsView.light(nil)
            hideChip()
            return
        }
        rowsView.light(region?.processKey)
        var text = region?.text
        if text?.isEmpty == true, let index = region?.coreIndex, let cores = scene.bars?.cores, index < cores.count { text = Strings.core(cores[index]) }
        if text?.isEmpty == true { text = nil }
        guard let text, let pointer, let window else {
            hideChip()
            return
        }
        hoverText = text
        let onScreen = window.convertPoint(toScreen: convert(pointer, to: nil))
        chip.show(text, above: onScreen, parent: window)
    }

    private func hideChip() {
        guard hoverText != nil else { return }
        hoverText = nil
        chip.dismiss()
    }

    public func dismissHover() {
        closeCard()
        pointer = nil
        refreshHover()
    }

    @objc private func pinPressed() { onTogglePin() }
    @objc private func hidePressed() { onHide() }
}

/// The pin and hide buttons that appear along the top edge.
@MainActor
final class ControlsView: NSView {
    let pin = ControlsView.button("pin")
    let hide = ControlsView.button("minus")
    private var shown = false
    private(set) var pinned = false

    init() {
        super.init(frame: .zero)
        wantsLayer = true
        layer?.cornerRadius = 9
        layer?.cornerCurve = .continuous
        let stack = NSStackView(views: [pin, hide])
        stack.spacing = 2
        stack.edgeInsets = NSEdgeInsets(top: 2, left: 4, bottom: 2, right: 4)
        stack.translatesAutoresizingMaskIntoConstraints = false
        addSubview(stack)
        NSLayoutConstraint.activate([
            stack.leadingAnchor.constraint(equalTo: leadingAnchor), stack.trailingAnchor.constraint(equalTo: trailingAnchor),
            stack.topAnchor.constraint(equalTo: topAnchor), stack.bottomAnchor.constraint(equalTo: bottomAnchor),
        ])
        hide.toolTip = Strings.pick("Hide (the menu bar number brings it back)", "收起（点菜单栏的数字可再显示）")
        applyColors()
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { fatalError("not used") }

    private static func button(_ symbol: String) -> NSButton {
        let button = NSButton(title: "", target: nil, action: nil)
        button.isBordered = false
        button.imagePosition = .imageOnly
        button.image = image(symbol)
        button.contentTintColor = PanelStyle.inkColor
        button.translatesAutoresizingMaskIntoConstraints = false
        button.widthAnchor.constraint(equalToConstant: 22).isActive = true
        button.heightAnchor.constraint(equalToConstant: 20).isActive = true
        return button
    }

    private static func image(_ symbol: String) -> NSImage? {
        NSImage(systemSymbolName: symbol, accessibilityDescription: nil)?
            .withSymbolConfiguration(NSImage.SymbolConfiguration(pointSize: 11, weight: .semibold))
    }

    func setPinned(_ pinned: Bool) {
        guard pinned != self.pinned || pin.toolTip == nil else { return }
        self.pinned = pinned
        pin.image = Self.image(pinned ? "pin.fill" : "pin")
        pin.toolTip = pinned ? Strings.pick("Stop keeping on top", "取消置顶") : Strings.pick("Keep on top", "置顶")
    }

    func setVisible(_ visible: Bool) {
        guard visible != shown else { return }
        shown = visible
        NSAnimationContext.runAnimationGroup { context in
            context.duration = 0.14
            animator().alphaValue = visible ? 1 : 0
        }
    }

    override func viewDidChangeEffectiveAppearance() {
        super.viewDidChangeEffectiveAppearance()
        applyColors()
    }

    private func applyColors() {
        effectiveAppearance.performAsCurrentDrawingAppearance {
            layer?.backgroundColor = PanelStyle.controlColor.cgColor
        }
    }
}

/// The detail line shown while the pointer rests on something. It is its own small
/// window so it is never cut off by the panel's edge, however small the panel is.
@MainActor
final class ChipWindow: NSPanel {
    let label = ChipWindow.makeLabel()
    private static let measuringLabel = makeLabel()
    private var placedAt = NSPoint.zero
    private var placedText = ""
    private var placedVisibleFrame: NSRect?
    private static let font: NSFont = {
        let base = NSFont.systemFont(ofSize: PanelStyle.chipTextSize, weight: .medium)
        return NSFont(descriptor: base.fontDescriptor.withDesign(.rounded) ?? base.fontDescriptor, size: PanelStyle.chipTextSize) ?? base
    }()

    struct Presentation {
        let text: String
        let frame: NSRect
        let textFrame: NSRect
        let omittedLines: Int
    }

    /// The chip is measured only when its text, pointer anchor or screen changes.
    /// Wrap at any character so a complete IPv6 address never needs truncation.
    static func presentation(_ text: String, above point: NSPoint, visibleFrame: NSRect) -> Presentation {
        let insetX = min(PanelStyle.chipScreenInset, max(0, visibleFrame.width / 2))
        let insetY = min(PanelStyle.chipScreenInset, max(0, visibleFrame.height / 2))
        let available = visibleFrame.insetBy(dx: insetX, dy: insetY)
        let maximumWidth = max(1, min(PanelStyle.chipMaxWidth, available.width))
        let maximumTextWidth = max(1, maximumWidth - PanelStyle.chipPaddingX * 2)
        // NSTextFieldCell reserves drawing space of its own. Bare NSString
        // widths omit that space: a nominally single-line label can wrap its last
        // glyph into a clipped second line (for example CPU becoming CP).
        let field = measuringLabel
        func measure(_ value: String) -> (size: NSSize, textSize: NSSize) {
            field.stringValue = value
            let natural = field.cell?.cellSize ?? .zero
            let textWidth = min(maximumTextWidth, max(1, ceil(natural.width)))
            let measured =
                field.cell?.cellSize(
                    forBounds: NSRect(x: 0, y: 0, width: textWidth, height: .greatestFiniteMagnitude)) ?? .zero
            let textHeight = ceil(max(measured.height, font.ascender - font.descender))
            let singleLine = !value.contains("\n") && natural.width <= textWidth
            // Preserve the established 20-point chip for ordinary short hovers.
            let height = singleLine ? PanelStyle.chipMinHeight : max(PanelStyle.chipMinHeight, textHeight + PanelStyle.chipPaddingY * 2)
            return (NSSize(width: min(maximumWidth, textWidth + PanelStyle.chipPaddingX * 2), height: height), NSSize(width: textWidth, height: textHeight))
        }

        var shown = text
        var dimensions = measure(shown)
        var omitted = 0
        if dimensions.size.height > available.height {
            var lines = text.components(separatedBy: "\n")
            repeat {
                lines.removeLast()
                omitted += 1
                let count = Strings.pick("… \(omitted) more \(omitted == 1 ? "line" : "lines")", "…另有 \(omitted) 行未显示")
                shown = (lines + [count]).joined(separator: "\n")
                dimensions = measure(shown)
            } while !lines.isEmpty && dimensions.size.height > available.height
        }
        let size = NSSize(width: dimensions.size.width, height: min(dimensions.size.height, max(1, available.height)))
        var frame = NSRect(x: point.x - size.width / 2, y: point.y + PanelStyle.chipPointerGap, width: size.width, height: size.height)
        if frame.maxY > available.maxY { frame.origin.y = point.y - size.height - PanelStyle.chipPointerGap }
        frame.origin.x = min(max(frame.minX, available.minX), available.maxX - size.width)
        frame.origin.y = min(max(frame.minY, available.minY), available.maxY - size.height)
        let textHeight = min(dimensions.textSize.height, size.height)
        let textFrame = NSRect(
            x: (size.width - dimensions.textSize.width) / 2, y: (size.height - textHeight) / 2,
            width: dimensions.textSize.width, height: textHeight)
        return Presentation(text: shown, frame: frame, textFrame: textFrame, omittedLines: omitted)
    }

    private static func makeLabel() -> NSTextField {
        let field = NSTextField(labelWithString: "")
        field.font = font
        field.lineBreakMode = .byCharWrapping
        field.maximumNumberOfLines = 0
        field.cell?.wraps = true
        field.cell?.isScrollable = false
        field.cell?.usesSingleLineMode = false
        return field
    }

    init() {
        super.init(contentRect: .zero, styleMask: [.borderless, .nonactivatingPanel], backing: .buffered, defer: true)
        isOpaque = false
        backgroundColor = .clear
        hasShadow = true
        ignoresMouseEvents = true
        isReleasedWhenClosed = false
        hidesOnDeactivate = false
        animationBehavior = .none
        let background = NSView()
        background.wantsLayer = true
        background.layer?.cornerRadius = PanelStyle.chipCornerRadius
        background.layer?.cornerCurve = .continuous
        background.addSubview(label)
        contentView = background
    }

    func show(_ text: String, above point: NSPoint, parent: NSWindow) {
        guard parent.isVisible, let background = contentView else {
            dismiss()
            return
        }
        if appearance?.name != parent.effectiveAppearance.name || !isVisible {
            appearance = parent.effectiveAppearance
            background.effectiveAppearance.performAsCurrentDrawingAppearance {
                background.layer?.backgroundColor = PanelStyle.chipColor.cgColor
            }
            label.textColor = PanelStyle.chipTextColor
        }
        // Moving a window is costly; follow the pointer in steps, not on every event.
        let moved = abs(point.x - placedAt.x) > PanelStyle.chipMoveStep || abs(point.y - placedAt.y) > PanelStyle.chipMoveStep
        guard let visible = (NSScreen.screens.first { $0.frame.contains(point) } ?? parent.screen ?? NSScreen.main)?.visibleFrame else { return }
        guard moved || text != placedText || visible != placedVisibleFrame || !isVisible else { return }
        let anchor = moved || !isVisible ? point : placedAt
        placedAt = anchor
        placedText = text
        placedVisibleFrame = visible
        let presentation = Self.presentation(text, above: anchor, visibleFrame: visible)
        prepare(presentation)
        if parent.childWindows?.contains(self) != true {
            level = parent.level
            parent.addChildWindow(self, ordered: .above)
        }
        // An attached child may have been ordered out by a parent visibility
        // change. Attachment alone does not restore its on-screen presentation.
        if !isVisible { orderFront(nil) }
    }

    /// Set the window/content geometry before laying out its label. This also
    /// permits offscreen verification without ordering any application window.
    func prepare(_ presentation: Presentation) {
        if presentation.frame != frame { setFrame(presentation.frame, display: false) }
        if label.stringValue != presentation.text { label.stringValue = presentation.text }
        label.preferredMaxLayoutWidth = presentation.textFrame.width
        label.frame = presentation.textFrame
        label.needsDisplay = true
        contentView?.needsDisplay = true
    }

    func dismiss() {
        parent?.removeChildWindow(self)
        orderOut(nil)
    }
}
