import AppKit
import Testing

@testable import FtopCore
@testable import FtopUI

private let shaperResizeDirectory = ProcessInfo.processInfo.environment["FTOP_SHAPER_RESIZE_RENDER_DIR"]

@MainActor
@Suite struct UplinkShaperUITests {
    init() { _ = NSApplication.shared }

    static var active: UplinkShaperStatus {
        .init(
            enabled: true, activeInterface: "en0", uploadLimitMbps: 3.5, queueSizeKB: 22, currentMtu: 1380, originalMtu: 1500,
            pfAnchorActive: true, pfTokenPresent: true,
            highQueueStats: .init(queueId: 18001, packets: 887, bytes: 139425, drops: 0),
            bulkQueueStats: .init(queueId: 18002, packets: 4921, bytes: 6201940, drops: 18),
            matchedSSID: "Road Wi-Fi", autoTriggered: true, phase: .active)
    }

    static var configuration: UplinkShaperConfiguration {
        .init(autoRulesEnabled: true, manualConfig: .init(extraHighPrioPorts: [39933]), wifiRules: [.init(ssid: "Road Wi-Fi")])
    }

    private static var sixRules: UplinkShaperConfiguration {
        var config = configuration
        config.wifiRules += (2...6).map { .init(ssid: "Hotspot \($0)") }
        return config
    }

    @Test func resizeBoundsKeepNaturalOpeningAndResetAfterClose() throws {
        let panel = UplinkShaperPanel()
        let form = panel.content
        panel.prepare(configuration: .defaults, status: .init())
        let window = try #require(form.window)
        let screen = try #require(window.screen ?? NSScreen.main).visibleFrame
        let chrome = window.frame.height - window.contentRect(forFrameRect: window.frame).height
        let maximum = NSSize(
            width: min(880, screen.width - 2 * PanelStyle.dnsRulesPadding),
            height: screen.height - chrome - 2 * PanelStyle.dnsRulesPadding)
        #expect(window.styleMask.contains(.resizable))
        #expect(window.contentMinSize == NSSize(width: 380, height: 320))
        #expect(window.contentMaxSize == maximum)
        let opening = form.bounds.size
        let natural = try #require(form.scroll.documentView).frame.height + PanelStyle.shaperInset + PanelStyle.controlDisc
        #expect(opening.width == min(520, maximum.width))
        #expect(opening.height == min(natural, 810, maximum.height))

        func propose(_ width: CGFloat, _ height: CGFloat) -> NSSize {
            let frame = window.frameRect(forContentRect: NSRect(x: 0, y: 0, width: width, height: height))
            let adjusted = panel.windowWillResize(window, to: frame.size)
            return window.contentRect(forFrameRect: NSRect(origin: .zero, size: adjusted)).size
        }
        #expect(propose(100, 100) == window.contentMinSize)
        #expect(propose(1800, 2400) == maximum)
        let chosen = propose(760, 860)
        #expect(chosen == NSSize(width: min(760, maximum.width), height: min(860, maximum.height)))
        window.setContentSize(chosen)
        panel.windowDidEndLiveResize(Notification(name: NSWindow.didEndLiveResizeNotification, object: window))
        for status in [Self.active, .init(phase: .waiting), .init()] {
            panel.refresh(configuration: .defaults, status: status, grantStatus: .ready, accessHint: "", palette: .sea, busy: false)
            #expect(form.bounds.size == chosen)
        }
        var closed = 0
        panel.onClosed = { closed += 1 }
        window.close()
        #expect(closed == 1)
        panel.prepare(configuration: .defaults, status: .init())
        #expect(form.bounds.size == opening && !panel.isShown)
    }

    @Test func statsCannotInterruptLiveResizeOrResetTheScrollPosition() throws {
        let window = LiveResizeWindow(contentRect: .zero, styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
        let panel = UplinkShaperPanel(window: window)
        let form = panel.content
        let config = Self.sixRules
        var status = Self.active
        func poll() {
            status.highQueueStats?.packets += 1
            panel.refresh(configuration: config, status: status, grantStatus: .ready, accessHint: "", palette: .sea, busy: false)
        }
        panel.prepare(configuration: config, status: status, grantStatus: .ready)
        form.ports.stringValue = "40000"
        form.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: form.ports))
        window.resizing = true
        for size in [NSSize(width: 760, height: 500), NSSize(width: 520, height: 420), NSSize(width: 380, height: 320)] {
            window.setContentSize(size)
            panel.windowDidResize(Notification(name: NSWindow.didResizeNotification, object: window))
            #expect(form.scroll.frame.width == size.width && form.bounds.contains(form.save.frame))
            let frame = window.frame
            poll()
            #expect(window.frame == frame && form.bounds.size == size)
        }
        window.resizing = false
        panel.windowDidEndLiveResize(Notification(name: NSWindow.didEndLiveResizeNotification, object: window))
        let chosen = form.bounds.size
        let last = try #require(form.rows.last)
        _ = last.scrollToVisible(last.bounds)
        let offset = form.scroll.documentVisibleRect.origin
        try #require(offset.y > 0)
        for _ in 0..<3 {
            poll()
            #expect(form.bounds.size == chosen && form.scroll.documentVisibleRect.origin == offset)
        }
        #expect(form.high.stringValue.contains("893"))
        #expect(form.isDirty && form.ports.stringValue == "40000" && form.rows.last === last)
        form.setNotice(String(repeating: "The current upload limit could not be applied. ", count: 10), error: true)
        poll()
        #expect(window.contentMinSize.height == form.minimumHeight && form.minimumHeight > chosen.height)
        #expect(form.bounds.height == form.minimumHeight)
        #expect(form.scroll.frame.height >= PanelStyle.shaperPanelMinBodyHeight)
        form.setNotice("")
        poll()
        #expect(form.bounds.size == chosen && window.contentMinSize.height == PanelStyle.shaperPanelMinHeight)
        window.close()
        panel.prepare(configuration: config, status: status, grantStatus: .ready)
        #expect(form.scroll.documentVisibleRect.origin == .zero && !form.isDirty)
        #expect(!window.isVisible)
    }

    @Test func qa37LiveStatsReflow() throws {
        let previous = Strings.language
        Strings.language = .en
        defer { Strings.language = previous }
        let window = LiveResizeWindow(contentRect: .zero, styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
        let panel = UplinkShaperPanel(window: window)
        let form = panel.content
        form.scroll.scrollerStyle = .legacy
        let config = Self.sixRules
        var status = Self.active
        let short = UplinkShaperQueueStats(queueId: 18002, packets: 999, bytes: 999000, drops: 10)
        let wrapped = UplinkShaperQueueStats(queueId: 18002, packets: 1000, bytes: 1000000, drops: 10)
        status.bulkQueueStats = short
        panel.prepare(configuration: config, status: status, grantStatus: .ready)
        window.resizing = true
        window.setContentSize(NSSize(width: 380, height: 320))
        panel.windowDidResize(Notification(name: NSWindow.didResizeNotification, object: window))
        let document = try #require(form.scroll.documentView)
        let cell = try #require(form.bulk.cell)
        func needed() -> CGFloat {
            let box = NSRect(x: 0, y: 0, width: form.bulk.bounds.width, height: .greatestFiniteMagnitude)
            return ceil(cell.cellSize(forBounds: box).height)
        }
        func scrollToEnd() {
            document.scroll(NSPoint(x: 0, y: document.bounds.height - form.scroll.contentSize.height))
            window.layoutIfNeeded()
        }
        scrollToEnd()
        let frame = window.frame
        let minimum = window.contentMinSize
        let maximum = window.contentMaxSize
        let offset = form.scroll.documentVisibleRect.origin
        let original = needed()
        try #require(offset.y > 0 && form.bulk.frame.height == original)

        func poll(_ counters: UplinkShaperQueueStats) {
            status.bulkQueueStats = counters
            panel.refresh(configuration: config, status: status, grantStatus: .ready, accessHint: "", palette: .sea, busy: false)
            window.layoutIfNeeded()
            #expect(window.frame == frame && !window.isVisible)
            #expect(window.contentMinSize == minimum && window.contentMaxSize == maximum)
            #expect(form.scroll.documentVisibleRect.origin == offset)
        }

        poll(wrapped)
        let pending = form.bulk.frame.height
        let required = needed()
        #expect(required > original && pending >= required)
        #expect(form.bulk.stringValue.contains("1000000") && form.bulk.stringValue.hasSuffix("10\u{a0}drops"))
        #expect(form.scroll.documentVisibleRect.contains(form.bulk.convert(form.bulk.bounds, to: document)))

        // The new bottom is past the old end. Shrinking clamps only the excess.
        scrollToEnd()
        #expect(form.scroll.documentVisibleRect.minY > offset.y)
        poll(short)
        #expect(form.bulk.frame.height == original && needed() == original)
        poll(wrapped)
        #expect(form.bulk.frame.height == required)
        window.resizing = false
        panel.windowDidEndLiveResize(Notification(name: NSWindow.didEndLiveResizeNotification, object: window))
        window.layoutIfNeeded()
        #expect(window.frame == frame && form.scroll.documentVisibleRect.origin == offset)
        #expect(form.bulk.frame.height >= needed() && !window.isVisible)
    }

    @Test func liveNoticesReflowInsideTheHeldWindow() throws {
        let window = LiveResizeWindow(contentRect: .zero, styleMask: [.titled, .closable, .resizable, .utilityWindow], backing: .buffered, defer: false)
        let panel = UplinkShaperPanel(window: window)
        let form = panel.content
        let config = Self.sixRules
        panel.prepare(configuration: config, status: Self.active, grantStatus: .ready)
        window.resizing = true
        window.setContentSize(NSSize(width: 380, height: 320))
        panel.windowDidResize(Notification(name: NSWindow.didResizeNotification, object: window))
        let document = try #require(form.scroll.documentView)
        let offset = NSPoint(x: 0, y: 100)
        document.scroll(offset)
        let frame = window.frame
        let minimum = window.contentMinSize
        for message in ["Check the upload limit.", String(repeating: "The hotspot rule could not be saved. ", count: 12), "Retry.", ""] {
            form.setNotice(message, error: true)
            panel.refresh(configuration: config, status: Self.active, grantStatus: .ready, accessHint: "", palette: .sea, busy: false)
            window.layoutIfNeeded()
            #expect(!window.isVisible && window.frame == frame && window.contentMinSize == minimum)
            #expect(form.scroll.documentVisibleRect.origin == offset)
            #expect(form.notice.isHidden == message.isEmpty)
            #expect(form.scroll.frame.height >= PanelStyle.shaperPanelMinBodyHeight)
            #expect(form.scroll.frame.maxY <= form.notice.frame.minY)
            #expect(form.notice.frame.maxY <= min(form.close.frame.minY, form.save.frame.minY))
            #expect(form.close.frame.maxX < form.save.frame.minX)
            for view in [form.scroll, form.notice, form.close, form.save] as [NSView] where !view.isHidden {
                #expect(!view.frame.isEmpty && form.bounds.contains(view.frame))
            }
            checkFrames(in: document, context: "Live resize with notice length \(message.count)")
        }
        window.resizing = false
        panel.windowDidEndLiveResize(Notification(name: NSWindow.didEndLiveResizeNotification, object: window))
        #expect(window.frame == frame && form.scroll.documentVisibleRect.origin == offset)
    }

    @Test func everyShaperCardAndFooterFitsBothScrollerStylesAtUserSizes() throws {
        let previous = Strings.language
        defer { Strings.language = previous }
        for language in [Language.en, .zh] {
            Strings.language = language
            for config in [Self.configuration, Self.sixRules] {
                let panel = UplinkShaperPanel()
                panel.prepare(configuration: config, status: Self.active, grantStatus: .ready)
                let form = panel.content
                let document = try #require(form.scroll.documentView)
                let window = try #require(form.window)
                let message = String(repeating: Strings.pick("Check your Wi-Fi rule and try again. ", "请检查热点规则，然后重新应用设置。"), count: 12)
                for style in [NSScroller.Style.legacy, .overlay] {
                    form.scroll.scrollerStyle = style
                    for width: CGFloat in [380, 520, 760, 880] {
                        for notice in ["", message] {
                            form.setNotice(notice, error: true)
                            for requested: CGFloat in [320, 560, 860] {
                                let size = form.fittedSize(width: width, maximumHeight: 900, preferredHeight: requested)
                                window.setContentSize(size)
                                form.layoutSubtreeIfNeeded()
                                let context = "\(language) \(style) \(size) \(config.wifiRules.count) rules, notice \(notice.count)"
                                #expect(size.width == width && size.height == max(form.minimumHeight, requested), "\(context)")
                                #expect(form.scroll.frame.height >= PanelStyle.shaperPanelMinBodyHeight)
                                #expect(form.notice.isHidden == notice.isEmpty)
                                #expect(form.scroll.frame.maxY <= form.notice.frame.minY)
                                #expect(form.notice.frame.maxY <= min(form.close.frame.minY, form.save.frame.minY))
                                #expect(form.close.frame.maxX < form.save.frame.minX)
                                for view in [form.scroll, form.notice, form.close, form.save] as [NSView] where !view.isHidden {
                                    #expect(form.bounds.contains(view.frame), "\(context)")
                                }
                                #expect(document.frame.width == form.scroll.contentSize.width, "\(context)")
                                #expect(form.scroll.documentVisibleRect.minX == 0)
                                #expect(form.scroll.documentVisibleRect.maxY <= max(document.frame.height, form.scroll.contentSize.height))
                                checkFrames(in: document, context: context)
                                #expect(try form.draft() == config)
                            }
                        }
                    }
                }
                #expect(!window.isVisible)
            }
        }
    }

    private func checkFrames(in parent: NSView, context: String) {
        let views = parent.subviews.filter { !$0.isHidden && ($0 is NSControl || $0 is ShaperCard) }
        for (index, view) in views.enumerated() {
            if view.frame.isEmpty || !parent.bounds.contains(view.frame) {
                Issue.record("\(context) \(type(of: view)) \(view.frame) outside \(parent.bounds)")
            }
            for other in views.dropFirst(index + 1) where view.frame.intersects(other.frame) {
                Issue.record("\(context) \(type(of: view)) \(view.frame) overlaps \(type(of: other)) \(other.frame)")
            }
            if view is ShaperCard { checkFrames(in: view, context: context) }
        }
    }

    @Test(.enabled(if: shaperResizeDirectory != nil))
    func writeShaperResizeReferences() throws {
        NSApp.setActivationPolicy(.prohibited)
        NSApp.finishLaunching()
        let directory = URL(fileURLWithPath: try #require(shaperResizeDirectory), isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let previous = Strings.language
        defer { Strings.language = previous }
        for language in [Language.en, .zh] {
            Strings.language = language
            for dark in [false, true] {
                for (width, height) in [(760.0, 860.0), (760, 360), (380, 360)] {
                    let panel = UplinkShaperPanel()
                    let form = panel.content
                    let window = try #require(form.window)
                    window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                    window.colorSpace = .sRGB
                    form.scroll.scrollerStyle = .overlay
                    panel.prepare(configuration: height == 360 ? Self.sixRules : Self.configuration, status: Self.active, grantStatus: .ready)
                    if height == 360 {
                        form.setNotice(
                            Strings.pick(
                                "The hotspot rule could not be saved.\nCheck the upload limit and try again.",
                                "未能保存热点规则。\n请检查上行限速后重试。"), error: true)
                    }
                    let size = form.fittedSize(width: width, preferredHeight: height)
                    window.setContentSize(size)
                    window.layoutIfNeeded()
                    if width == 380 {
                        let document = try #require(form.scroll.documentView)
                        document.scroll(NSPoint(x: 0, y: document.frame.height - form.scroll.contentSize.height))
                    }
                    #expect(!window.isVisible && form.bounds.size == size)
                    let bitmap = try #require(form.bitmapImageRepForCachingDisplay(in: form.bounds))
                    form.effectiveAppearance.performAsCurrentDrawingAppearance { form.cacheDisplay(in: form.bounds, to: bitmap) }
                    let name = "shaper-resize-\(language.rawValue)-\(dark ? "dark" : "light")-\(Int(width))x\(Int(height)).png"
                    try #require(bitmap.representation(using: .png, properties: [:])).write(to: directory.appending(path: name))
                }
            }
        }
    }

    @Test func everyTierKeepsSplitShaperTargetsAndBilingualDetailsStable() throws {
        let previous = Strings.language
        defer { Strings.language = previous }
        var fast = Self.active
        fast.uploadLimitMbps = 1000
        let states: [(UplinkShaperStatus, String, String)] = [
            (.init(configuredLimitMbps: 0.2), "Off", "0.2M"), (.init(configuredLimitMbps: 99.9, phase: .waiting), "Auto", "99.9M"),
            (.init(phase: .applying), "…", "3.5M"), (.init(phase: .authorizationCancelled), "!", "3.5M"),
            (.init(configuredLimitMbps: 10, phase: .blocked), "!", "10M"), (Self.active, "3.5M", "3.5M"), (fast, "1000M", "1000M"),
        ]
        let machine = MachineShape(groups: [2, 4, 6])
        for language in [Language.en, .zh] {
            Strings.language = language
            for candidate in LayoutLadder.candidates(maxProcesses: 12, showsProcesses: true) {
                var builder = SceneBuilder(snapshot: .sample(groups: machine.groups), machine: machine)
                builder.dns = .init(servers: ["ffff:ffff:ffff:ffff:ffff:ffff:ffff:ffff", "8.8.8.8"], source: .systemDefault)
                let natural = builder.build(candidate)
                let targets = natural.clicks.filter { $0.action.isShaperControl }
                let toggle = try #require(targets.first { $0.action == .shaperToggle })
                let iconOnly = candidate.tier == .micro || candidate.tier == .strip
                let large = candidate.tier == .detailed || candidate.columns >= 2 || candidate.memoryList
                #expect(targets.count == (iconOnly ? 1 : large ? 3 : 2))
                #expect(toggle.rect.width == builder.style.badge && toggle.rect.height == builder.style.badge)
                if iconOnly {
                    #expect(targets.map(\.action) == [.shaperToggle])
                } else {
                    let value = try #require(targets.first { $0.action == .shaperRate })
                    #expect(toggle.rect.maxX <= value.rect.minX)
                    if !large {
                        #expect(abs(toggle.rect.maxX - value.rect.minX) < 0.0001)
                        #expect(abs(value.rect.maxX - toggle.rect.minX - builder.style.shaperWidth) < 0.0001)
                    }
                }
                for (status, compact, expanded) in states {
                    builder.shaper = status
                    let scene = builder.build(candidate)
                    #expect(scene.size == natural.size)
                    #expect(scene.clicks.filter { $0.action.isShaperControl } == targets)
                    for target in targets {
                        let point = CGPoint(x: target.rect.midX, y: target.rect.midY)
                        #expect(scene.click(at: point)?.action == target.action)
                        let text = try #require(scene.hover(at: point)?.text)
                        #expect(text.contains(Strings.pick("Hotspot Uplink Shaper", "热点防断网")))
                        switch target.action {
                        case .shaperToggle:
                            #expect(text.contains(status.enabled ? Strings.pick("turn off", "关闭限速") : Strings.pick("turn on", "启用限速")))
                            #expect(text.contains(Strings.pick("Right-click → Hotspot Shaper", "右键 → 热点防断网")))
                        case .shaperRate:
                            #expect(text.contains(Strings.pick("Click to adjust", "点击数值")))
                            #expect(scene.texts.contains { $0.string == (large ? expanded : compact) && $0.frame.intersects(target.rect) })
                        case .shaperSlider(let track):
                            #expect(text.contains(Strings.pick("Drag to adjust", "拖动调整")))
                            #expect(target.rect.contains(track))
                            #expect(
                                scene.shapes.contains {
                                    guard case .slider(let fraction, let active, let paint) = $0.kind else { return false }
                                    let expected = UplinkShaperRateScale.fraction(forMbps: status.configuredLimitMbps ?? status.uploadLimitMbps ?? 3.5)
                                    return $0.rect == target.rect && fraction == expected && active == status.enabled && paint == UplinkShaperPresentation.paint(status)
                                })
                        default: Issue.record("Unexpected shaper action")
                        }
                        if status.enabled {
                            for detail in ["en0", "Mbps", "22 KB", "1380", "1500", "Road Wi-Fi", "887", "4921", "18"] { #expect(text.contains(detail)) }
                        }
                    }
                    #expect(
                        scene.shapes.contains {
                            if case .toggle(.shaper, let on, let paint) = $0.kind {
                                return on == (compact == "!" || status.enabled) && (compact != "!" || paint == .warning)
                            }
                            return false
                        })
                    FitSweepTests.expectWellFormed(scene, "\(candidate) \(status.phase)")
                }
                builder.modules.removeAll { $0 == .shaper }
                let hidden = builder.build(candidate)
                #expect(!hidden.clicks.contains { $0.action.isShaperControl })
                FitSweepTests.expectWellFormed(hidden, "hidden \(candidate)")
            }
        }
    }

    @Test func inlineControlUsesFullStatisticsWidthAndOnlyAddsARowWithDNS() throws {
        let machine = MachineShape(groups: [2, 4, 6])
        let model = FitSweepTests.model(machine, ModuleID.allCases)
        let wide = model.choice(for: CGSize(width: 1000, height: 435))
        let large = model.choice(for: CGSize(width: 1400, height: 800))
        let detailed = LayoutChoice(candidate: LayoutCandidate(tier: .detailed, processCount: 3), scale: 1)
        for choice in [wide, large, detailed] {
            var builder = SceneBuilder(snapshot: model.snapshot, machine: machine, style: model.style(scale: choice.scale))
            let scene = builder.build(choice)
            let icon = try #require(scene.clicks.first { $0.action == .shaperToggle })
            let value = try #require(scene.clicks.first { $0.action == .shaperRate })
            let dns = try #require(scene.shapes.first { if case .badge(.dns, _) = $0.kind { true } else { false } })
            #expect(scene.clicks.contains { if case .shaperSlider = $0.action { true } else { false } })
            #expect(icon.rect.minX == dns.rect.minX)
            #expect(abs(icon.rect.minY - dns.rect.maxY - builder.style.innerGap) < 0.001)
            #expect(value.rect.maxX - icon.rect.minX >= builder.style.shaperInlineMinWidth)
            builder.modules.removeAll { $0 == .dns }
            let noDNS = builder.build(choice)
            #expect(noDNS.clicks.contains { if case .shaperSlider = $0.action { true } else { false } })
            if choice == detailed {
                #expect(scene.size.height - noDNS.size.height == builder.style.badge + builder.style.innerGap)
            }
            FitSweepTests.expectWellFormed(noDNS, "slider without DNS")
        }
    }

    @Test func canvasSplitsToggleAndScreenAnchorAndCommitsDragOrSingleClick() throws {
        let model = PanelModel()
        let choice = LayoutChoice(candidate: LayoutCandidate(tier: .detailed, columns: 2, processCount: 5), scale: 1)
        model.setChoice(choice)
        let size = model.hugSize
        model.setShaper(Self.active)
        #expect(model.hugSize == size)
        let scene = FitSweepTests.scene(model, choice, snapshot: nil)
        let icon = try #require(scene.clicks.first { $0.action == .shaperToggle }?.rect)
        let value = try #require(scene.clicks.first { $0.action == .shaperRate }?.rect)
        let track = try #require(scene.clicks.compactMap { if case .shaperSlider(let rect) = $0.action { rect } else { nil } }.first)
        let window = NSWindow(
            contentRect: CGRect(x: 40, y: 80, width: size.width + 20, height: size.height + 16), styleMask: [.borderless], backing: .buffered, defer: false)
        let canvas = model.canvas
        window.contentView = canvas
        let count = canvas.subviews.count
        model.render()
        var toggles = 0
        var anchors: [NSRect] = []
        var rates: [Double] = []
        var commits: [Bool] = []
        canvas.onShaperToggle = { toggles += 1 }
        canvas.onShaperRateClick = { anchors.append($0) }
        canvas.onShaperRateChange = {
            rates.append($0); commits.append($1)
        }
        func event(_ type: NSEvent.EventType, _ rect: NSRect, _ fraction: Double = 0.5) throws -> NSEvent {
            let point = NSPoint(x: rect.minX + fraction * rect.width + 10, y: rect.midY + 8)
            return try #require(
                NSEvent.mouseEvent(
                    with: type, location: canvas.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        for rect in [icon, value] {
            canvas.mouseDown(with: try event(.leftMouseDown, rect))
            canvas.mouseUp(with: try event(.leftMouseUp, rect))
        }
        #expect(toggles == 1)
        #expect(anchors == [window.convertToScreen(canvas.convert(value.offsetBy(dx: 10, dy: 8), to: nil))])
        canvas.mouseDown(with: try event(.leftMouseDown, track, 0.25))
        for fraction in [0.25, 0.5, 0.5, 1.2, -0.1] { canvas.mouseDragged(with: try event(.leftMouseDragged, track, fraction)) }
        canvas.mouseUp(with: try event(.leftMouseUp, track, -0.1))
        canvas.mouseDown(with: try event(.leftMouseDown, track))
        canvas.mouseUp(with: try event(.leftMouseUp, track))
        #expect(rates == [0.25, 0.5, 1, 0, 0, 0.5, 0.5].map(UplinkShaperRateScale.mbps(forFraction:)))
        #expect(commits == [false, false, false, false, true, false, true])
        #expect(toggles == 1 && anchors.count == 1)
        #expect(canvas.subviews.count == count && !window.isVisible)
    }

    @Test func qa32NearEdgeMouseUp() throws {
        let model = PanelModel()
        let choice = LayoutChoice(candidate: LayoutCandidate(tier: .detailed, columns: 2, processCount: 3), scale: 1)
        model.setChoice(choice)
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: model.hugSize), styleMask: [.borderless], backing: .buffered, defer: false)
        let canvas = model.canvas
        window.contentView = canvas
        model.render()
        let scene = FitSweepTests.scene(model, choice, snapshot: nil)
        let track = try #require(scene.clicks.compactMap { if case .shaperSlider(let rect) = $0.action { rect } else { nil } }.first)
        func event(_ type: NSEvent.EventType, _ fraction: Double) throws -> NSEvent {
            let point = NSPoint(x: track.minX + track.width * fraction, y: track.midY)
            return try #require(
                NSEvent.mouseEvent(
                    with: type, location: canvas.convert(point, to: nil), modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }

        let nearEdge = 1 - 1 / track.width
        let cases: [(drag: Double, release: Double, preview: Double, finalRate: Double)] = [
            (nearEdge, 1, 925, 1000), (nearEdge, nearEdge, 925, 925), (0.25, 0.75, 1.1, 53.2),
        ]
        for sample in cases {
            var rates: [Double] = []
            var commits: [Bool] = []
            canvas.onShaperRateChange = {
                rates.append($0)
                commits.append($1)
            }
            canvas.mouseDown(with: try event(.leftMouseDown, 0.1))
            canvas.mouseDragged(with: try event(.leftMouseDragged, sample.drag))
            canvas.mouseUp(with: try event(.leftMouseUp, sample.release))
            #expect(rates == [0.4, sample.preview, sample.finalRate])
            #expect(commits == [false, false, true])
        }
        #expect(!window.isVisible)
    }

    @Test func ratePopoverEditsAndValidatesWithoutOrderingAnyWindow() throws {
        let previous = Strings.language
        defer { Strings.language = previous }
        let visible = CGRect(x: -900, y: 120, width: 800, height: 580)
        for language in [Language.en, .zh] {
            Strings.language = language
            for dark in [true, false] {
                let popover = ShaperRatePopover()
                popover.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
                let face = popover.face
                var rates: [Double] = []
                var presets: [UplinkShaperPreset] = []
                var commits: [Bool] = []
                popover.onRateChange = {
                    rates.append($0); presets.append($1); commits.append($2)
                }
                for x in [visible.minX, visible.maxX - 40] {
                    for y in [visible.minY, visible.maxY - 20] {
                        let anchor = CGRect(x: x, y: y, width: 40, height: 20)
                        popover.prepare(.init(configuredLimitMbps: 10), targetSSID: nil, anchor: anchor, visibleFrame: visible)
                        #expect(visible.contains(popover.frame) && !popover.frame.intersects(anchor))
                        #expect(face.field.stringValue == "10")
                        #expect(face.title.stringValue == "10 Mbps")
                        #expect(face.phase.stringValue == Strings.pick("Off", "已关闭"))
                        #expect(face.slider.doubleValue == UplinkShaperRateScale.fraction(forMbps: 10))
                        #expect(face.notice.isHidden)
                        for view in face.subviews where !view.isHidden {
                            #expect(!view.frame.isEmpty && face.bounds.contains(view.frame))
                            #expect(!face.subviews.contains { $0 !== view && !$0.isHidden && $0.frame.intersects(view.frame) })
                        }
                    }
                }
                #expect(popover.styleMask.contains(.nonactivatingPanel))
                #expect(popover.becomesKeyOnlyIfNeeded && popover.canBecomeKey && face.field.needsPanelToBecomeKey)
                for button in face.presetButtons { _ = button.sendAction(button.action, to: button.target) }
                #expect(rates == [2, 3.5, 10])
                #expect(presets == [.weak4G, .narrow5G, .fastHotspot])
                #expect(commits == [true, true, true])

                face.slider.beginTrackingRate()
                for position in [0.0, 0.5, 1.0] {
                    face.slider.doubleValue = position
                    _ = face.slider.sendAction(face.slider.action, to: face.slider.target)
                }
                face.slider.endTrackingRate()
                #expect(rates.suffix(4) == [0.2, UplinkShaperRateScale.mbps(forFraction: 0.5), 1000, 1000])
                #expect(commits.suffix(4) == [false, false, false, true])
                #expect(presets.last == .custom)
                for invalid in ["", "NaN", "0.1", "1000.1", "10 Mbps"] {
                    face.field.stringValue = invalid
                    _ = face.field.sendAction(face.field.action, to: face.field.target)
                    #expect(rates.count == 7)
                    #expect(!face.notice.isHidden && face.notice.stringValue.contains("0.2"))
                    #expect(face.bounds.contains(face.notice.frame))
                    #expect(visible.contains(popover.frame))
                    face.update(.init(enabled: true, uploadLimitMbps: 3.5, phase: .active), targetSSID: nil, palette: .sea, updateRate: true)
                    #expect(face.field.stringValue == invalid)
                }
                face.field.stringValue = " 123.4 "
                _ = face.field.sendAction(face.field.action, to: face.field.target)
                #expect(rates.last == 123.4 && commits.last == true && presets.last == .custom)
                #expect(face.notice.isHidden && face.title.stringValue == "123.4 Mbps")
                face.showError(Strings.pick("Authorization cancelled. Retry manually.", "已取消授权，请手动重试。"))
                #expect(face.bounds.contains(face.notice.frame) && !face.notice.isHidden)
                #expect(rates.count == 8 && !popover.isVisible)
            }
        }
    }

    @Test func popoverInvalidatesOnlyReplacedTargetsAndAcceptsFreshTyping() throws {
        let popover = ShaperRatePopover()
        let first = UplinkShaperStatus(configuredLimitMbps: 3.5, matchedSSID: "Caf\u{e9}")
        let second = UplinkShaperStatus(configuredLimitMbps: 10, matchedSSID: "Cafe\u{301}")
        popover.prepare(first, targetSSID: first.matchedSSID, anchor: .zero, visibleFrame: .init(x: 0, y: 0, width: 800, height: 600))
        let face = popover.face
        var commits: [Double] = []
        popover.onRateChange = { rate, _, commit in
            if commit { commits.append(rate) }
        }
        func edit(_ text: String) throws -> NSTextView {
            _ = popover.makeFirstResponder(face.field)
            let editor = try #require(face.field.currentEditor() as? NSTextView)
            editor.selectAll(nil)
            editor.insertText(text, replacementRange: editor.selectedRange())
            try #require(face.draft)
            return editor
        }
        let editor = try edit("6.7")
        face.update(first, targetSSID: first.matchedSSID, palette: .sea, updateRate: true)
        #expect(face.draft && editor.string == "6.7")
        face.showError("Previous target")
        face.update(second, targetSSID: second.matchedSSID, palette: .sea, updateRate: false)
        #expect(!face.draft && face.notice.isHidden)
        #expect(face.title.stringValue == "10 Mbps" && face.field.stringValue == "10")
        #expect(editor.string == "10" && editor.selectedRange() == NSRange(location: 2, length: 0))
        face.update(second, targetSSID: second.matchedSSID, palette: .sea, updateRate: true)
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(commits.isEmpty && face.field.stringValue == "10")

        _ = try edit("4.4")
        face.update(.init(configuredLimitMbps: 2), targetSSID: nil, palette: .sea, updateRate: true)
        #expect(!face.draft && face.field.stringValue == "2")
        let fresh = try edit("7.8")
        fresh.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(commits == [7.8] && !popover.isVisible)
    }

    @Test(arguments: [false, true])
    func interruptedRuleDraftFollowsTheEffectiveTarget(recovered: Bool) throws {
        let popover = ShaperRatePopover()
        let interrupted = UplinkShaperStatus(configuredLimitMbps: 3.5, phase: .waiting)
        popover.prepare(interrupted, targetSSID: "Road", anchor: .zero, visibleFrame: .init(x: 0, y: 0, width: 800, height: 600))
        let face = popover.face
        var commits: [Double] = []
        popover.onRateChange = { rate, _, commit in
            if commit { commits.append(rate) }
        }
        _ = popover.makeFirstResponder(face.field)
        let editor = try #require(face.field.currentEditor() as? NSTextView)
        editor.selectAll(nil)
        editor.insertText("6.7", replacementRange: editor.selectedRange())
        try #require(face.draft && editor.string == "6.7")
        if recovered {
            let active = UplinkShaperStatus(enabled: true, uploadLimitMbps: 3.5, matchedSSID: "Road", autoTriggered: true, phase: .active)
            face.update(active, targetSSID: "Road", palette: .sea, updateRate: true)
        } else {
            face.update(.init(configuredLimitMbps: 2), targetSSID: nil, palette: .sea, updateRate: true)
        }
        let expected = recovered ? "6.7" : "2"
        #expect(face.draft == recovered)
        #expect(editor.string == expected && face.field.stringValue == expected)
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        #expect(commits == (recovered ? [6.7] : []))
        #expect(!popover.isVisible)
    }

    @Test func editorAndPopoverUseTheSameFullRangeSliderScale() throws {
        let editor = UplinkShaperPanel()
        editor.prepare(configuration: .defaults, status: .init())
        let form = editor.content
        #expect(form.slider.minValue == 0 && form.slider.maxValue == 1)
        #expect(form.slider.doubleValue == UplinkShaperRateScale.fraction(forMbps: 3.5))
        for rate in [0.2, 2, 3.5, 10, 20, 99.9, 150, 1000] {
            form.slider.doubleValue = UplinkShaperRateScale.fraction(forMbps: rate)
            _ = form.slider.sendAction(form.slider.action, to: form.slider.target)
            #expect(try form.draft().manualConfig.uploadLimitMbps == rate)
        }
        form.rate.stringValue = "800"
        _ = form.rate.sendAction(form.rate.action, to: form.rate.target)
        #expect(form.slider.doubleValue == UplinkShaperRateScale.fraction(forMbps: 800))
        #expect(!editor.isShown)
    }

    @Test func editingValidatesExactNamesNumbersAndPortsWithoutLosingDrafts() throws {
        let panel = UplinkShaperPanel()
        panel.prepare(configuration: Self.configuration, status: .init())
        let form = panel.content
        #expect(try form.draft() == Self.configuration)
        form.rate.stringValue = "1000.0"
        form.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: form.rate))
        form.ports.stringValue = "39933, 443"
        #expect(try form.draft().manualConfig.uploadLimitMbps == 1000)
        #expect(try form.draft().manualConfig.preset == .custom)
        #expect(try form.draft().manualConfig.extraHighPrioPorts == [443, 39933])
        form.ports.stringValue = "53,,853"
        #expect(throws: UplinkShaperValidationError.port) { try form.draft() }
        panel.prepare(configuration: .defaults, status: .init(phase: .blocked))
        #expect(form.ports.stringValue == "53,,853")
        form.ports.stringValue = ""
        form.mtu.stringValue = "1501"
        #expect(throws: UplinkShaperValidationError.mtu) { try form.draft() }
        form.mtu.stringValue = "1280"
        form.add.performClick(nil)
        let row = try #require(form.rows.last)
        row.ssid.stringValue = "Road Wi-Fi"
        #expect(throws: UplinkShaperValidationError.duplicateSSID) { try form.draft() }
        row.ssid.stringValue = "road Wi-Fi"
        #expect(try form.draft().wifiRules.count == 2)
        row.remove.performClick(nil)
        #expect(try form.draft().wifiRules.count == 1)
    }

    @Test func sliderCoalescesBackToTheOriginalRateAndFailedSavesKeepTheRuleDraft() async throws {
        let panel = UplinkShaperPanel()
        panel.prepare(configuration: Self.configuration, status: Self.active)
        var values: [Double] = []
        var release: CheckedContinuation<Void, Never>?
        panel.onBandwidth = { rate, _ in
            values.append(rate)
            if values.count == 1 { await withCheckedContinuation { release = $0 } }
        }
        let form = panel.content
        func drag(_ value: Double) {
            form.slider.doubleValue = UplinkShaperRateScale.fraction(forMbps: value)
            _ = form.slider.sendAction(form.slider.action, to: form.slider.target)
        }
        drag(9.2)
        for _ in 0..<100 where release == nil { await Task.yield() }
        let resume = try #require(release)
        #expect(panel.isBusy && form.slider.isEnabled)
        drag(8.1)
        drag(3.5)
        resume.resume()
        for _ in 0..<100 where panel.isBusy { await Task.yield() }
        #expect(values == [9.2, 3.5])
        var moved = Self.active
        moved.matchedSSID = "Other hotspot"
        panel.prepare(configuration: Self.configuration, status: moved)
        drag(7.5)
        #expect(!panel.isBusy && !form.editingCurrentProfile)
        #expect(values == [9.2, 3.5])
        panel.onSaveConfiguration = { _ in throw CocoaError(.fileWriteNoPermission) }
        form.ports.stringValue = "39933, 853"
        form.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: form.ports))
        panel.activate(.save)
        for _ in 0..<100 where panel.isBusy { await Task.yield() }
        #expect(!panel.isBusy && form.isDirty && !form.notice.stringValue.isEmpty)
        panel.prepare(configuration: .defaults, status: .init(phase: .blocked))
        #expect(form.ports.stringValue == "39933, 853")
        #expect(try form.draft().wifiRules[0].ssid == "Road Wi-Fi")
        #expect(try form.draft().manualConfig.preset == .narrow5G)
    }

    @Test func currentWiFiFillsFirstEmptyOrAppendsAndRowButtonTargetsOnlyItsOwnRule() async throws {
        let panel = UplinkShaperPanel()
        var config = Self.configuration
        config.autoRulesEnabled = false
        config.wifiRules += [
            .init(ssid: "  ", enabled: false, uploadLimitMbps: 8, targetMtu: 1400, preset: .custom),
            .init(ssid: ""),
        ]
        panel.prepare(configuration: config, status: .init())
        let form = panel.content
        let names = [" Exact Name ", "Second", "Third", "Fourth"]
        var reads = 0
        panel.onReadCurrentSSID = {
            defer { reads += 1 }
            return names[reads]
        }
        let original = form.rows[0]
        form.current.performClick(nil)
        try await settle(panel)
        #expect(form.isDirty && form.enabled.state == .off)
        #expect(form.rows.map { $0.ssid.stringValue } == ["Road Wi-Fi", " Exact Name ", ""])
        var filled = config.wifiRules[1]
        filled.ssid = names[0]
        #expect(try form.rows[1].rule() == filled)

        original.current.performClick(nil)
        try await settle(panel)
        #expect(form.rows.map { $0.ssid.stringValue } == ["Second", " Exact Name ", ""])
        form.current.performClick(nil)
        try await settle(panel)
        form.current.performClick(nil)
        try await settle(panel)
        #expect(try form.draft().wifiRules.map(\.ssid) == ["Second", " Exact Name ", "Third", "Fourth"])
        #expect(reads == names.count)
        #expect(!panel.isShown)
    }

    @Test func failedCurrentLookupAndCancelledRevocationPreserveOtherDraftEdits() async throws {
        let panel = UplinkShaperPanel()
        panel.prepare(configuration: Self.configuration, status: Self.active, grantStatus: .ready)
        let form = panel.content
        form.ports.stringValue = "43210"
        form.controlTextDidChange(Notification(name: NSControl.textDidChangeNotification, object: form.ports))
        let before = try form.draft()
        let hint = "Click Wi-Fi Access…"
        panel.onReadCurrentSSID = { throw NSError(domain: "fixture", code: 1, userInfo: [NSLocalizedDescriptionKey: hint]) }
        for button in [form.current, form.rows[0].current] {
            button.performClick(nil)
            try await settle(panel)
            #expect(form.notice.stringValue == hint && !form.notice.isHidden)
            #expect(try form.draft() == before)
        }
        var revocations = 0
        panel.onRevokeBiometricGrant = { [weak panel] in
            revocations += 1
            var disarmed = Self.configuration
            disarmed.autoRulesEnabled = false
            panel?.prepare(configuration: disarmed, status: .init(phase: .authorizationCancelled), grantStatus: .ready)
            throw CancellationError()
        }
        form.revoke.performClick(nil)
        try await settle(panel)
        #expect(revocations == 1 && form.enabled.state == .off)
        #expect(form.isDirty && form.ports.stringValue == "43210" && form.revoke.isEnabled)
        #expect(try form.draft().wifiRules == before.wifiRules)
        #expect(!panel.isShown)
    }

    private func settle(_ panel: UplinkShaperPanel) async throws {
        for _ in 0..<100 where panel.isBusy { await Task.yield() }
        try #require(!panel.isBusy)
    }

    @Test func grantGuidanceAndCurrentButtonsFitBothWidthsAndLanguages() throws {
        let previous = Strings.language
        defer { Strings.language = previous }
        for language in [Language.en, .zh] {
            Strings.language = language
            for width in [380.0, 520] {
                let panel = UplinkShaperPanel()
                let form = panel.content
                for grant: UplinkShaperBiometricGrantStatus in [.notInstalled, .ready, .needsUpdate, .unavailable] {
                    panel.prepare(configuration: Self.configuration, status: .init(), grantStatus: grant)
                    let size = form.fittedSize(width: width, maximumHeight: 620)
                    form.window?.setContentSize(size)
                    form.layoutSubtreeIfNeeded()
                    let row = try #require(form.rows.first)
                    #expect(form.current.title == Strings.pick("Current Wi-Fi", "当前 Wi-Fi"))
                    #expect(row.current.title == Strings.pick("Current", "当前"))
                    let token: String =
                        switch grant {
                        case .notInstalled: "Apple Watch"
                        case .needsUpdate: Strings.pick("app changed", "应用已更新")
                        case .ready: Strings.pick("is ready", "已就绪")
                        case .unavailable: "Ftop.app"
                        }
                    #expect(form.grantHint.stringValue.contains(token))
                    #expect(form.revoke.isHidden == (grant != .ready))
                    #expect(form.revoke.isEnabled == (grant == .ready))
                    let measured = try #require(form.grantHint.cell?.cellSize(forBounds: form.grantHint.bounds))
                    #expect(measured.height <= form.grantHint.bounds.height + 1)
                    for views in [
                        [form.grant, form.current, form.add] as [NSView], [row.enabled, row.ssid, row.current, row.remove],
                        grant == .ready ? [form.grantHint, form.revoke] : [form.grantHint],
                    ] {
                        for view in views {
                            #expect(view.frame.width > 0 && view.frame.height > 0)
                            #expect(view.superview?.bounds.contains(view.frame) == true)
                            if let button = view as? NSButton { #expect(button.frame.width >= button.fittingSize.width) }
                        }
                        for (first, next) in zip(views, views.dropFirst()) { #expect(first.frame.maxX < next.frame.minX) }
                    }
                    panel.prepare(configuration: Self.configuration, status: .init(), grantStatus: grant, busy: true)
                    #expect(!form.revoke.isEnabled && !form.current.isEnabled && !row.current.isEnabled)
                }
                #expect(!panel.isShown)
            }
        }
    }

    @Test func queueStatsAndEveryFormStateFitWithoutOrderingWindows() throws {
        let previous = Strings.language
        defer { Strings.language = previous }
        for language in [Language.en, .zh] {
            Strings.language = language
            for width in [380.0, 520] {
                for status: UplinkShaperStatus in [.init(), Self.active, .init(phase: .waiting), .init(phase: .authorizationCancelled), .init(phase: .blocked)] {
                    let panel = UplinkShaperPanel()
                    var config = Self.configuration
                    for i in 1...6 { config.wifiRules.append(.init(ssid: "Hotspot \(i)")) }
                    panel.prepare(configuration: config, status: status)
                    let form = panel.content
                    let size = form.fittedSize(width: width, maximumHeight: 620)
                    form.window?.setContentSize(size)
                    form.layoutSubtreeIfNeeded()
                    #expect(!panel.isShown && size.width == width && size.height <= 620)
                    #expect((form.scroll.documentView?.frame.height ?? 0) > form.scroll.bounds.height)
                    #expect(form.high.stringValue.contains(status.enabled ? "887" : "—"))
                    #expect(form.bulk.stringValue.contains(status.enabled ? "6201940" : "—"))
                    for button in [form.save, form.close] { #expect(form.bounds.contains(button.frame)) }
                    for control: NSControl in [form.toggle, form.enabled, form.preset, form.slider, form.interface, form.rate, form.grant, form.add] {
                        #expect(control.frame.height > 0 && control.frame.width > 0)
                        #expect(control.superview?.bounds.contains(control.frame) == true)
                    }
                    #expect(try form.draft() == config)
                }
            }
        }
    }
}

/// Exercise the actual live-resize delegate path without ordering a desktop window.
private final class LiveResizeWindow: NSPanel {
    var resizing = false
    override var inLiveResize: Bool { resizing }
}
