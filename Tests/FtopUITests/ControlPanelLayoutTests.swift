import AppKit
import Testing

@testable import FtopCore
@testable import FtopUI

@MainActor
@Suite struct ControlPanelLayoutTests {
    @Test func everyDiscLabelAndHitAreaFitsInBothLanguagesAndStates() throws {
        let oldLanguage = Strings.language
        defer { Strings.language = oldLanguage }
        for language in [Language.en, .zh] {
            Strings.language = language
            var config = Config()
            config.language = language
            let face = ControlFace(state: .init(config: config))
            for expanded in [false, true] {
                if expanded { face.expand() } else { face.collapse() }
                face.frame = CGRect(origin: .zero, size: face.fittingSize)
                let targets = face.targetLayout
                let discs = targets.filter { $0.discFrame != nil }
                #expect(discs.count == Config.optional.count + 6 + PaletteID.allCases.count + 1)
                #expect(Set(discs.map(\.item)).isSuperset(of: Config.optional.map { .module($0) }))
                #expect(targets.count == discs.count + 2 + (expanded ? 7 : 0))
                let tiles = targets.filter { $0.item == .dns || $0.item == .shaper }
                let settings = targets.filter { $0.discFrame == nil && $0.item != .dns && $0.item != .shaper }
                #expect(tiles.map(\.item) == [.dns, .shaper])
                #expect(settings.map(\.item) == (expanded ? [.shows, .interval, .rows, .ranking, .language, .updates, .file] : []))
                #expect(tiles.first?.hitFrame.minX == PanelStyle.controlPadding)
                #expect(tiles.last?.hitFrame.maxX == face.bounds.width - PanelStyle.controlPadding)
                for tile in tiles {
                    #expect(tile.discFrame == nil && tile.visualFrames.count == 6)
                    #expect(tile.visualFrames.allSatisfy { tile.hitFrame.contains($0) })
                    let icon = tile.visualFrames[1]
                    let title = tile.visualFrames[3]
                    let detail = tile.visualFrames[4]
                    let arrow = tile.visualFrames[5]
                    #expect(icon.maxX < title.minX && title.maxY < detail.minY && detail.maxX < arrow.minX)
                    #expect(title.minX == detail.minX && title.maxX == detail.maxX)
                    #expect(icon.midY == arrow.midY && tile.hitFrame.midY == icon.midY)
                    let text = tile.item == .dns ? Strings.pick("DNS Rules", "DNS 规则") : Strings.pick("Hotspot Shaper", "热点防断网")
                    let font = NSFont.systemFont(ofSize: PanelStyle.controlTileTitleSize, weight: .semibold)
                    #expect((text as NSString).size(withAttributes: [.font: font]).width <= title.width)
                }
                for (index, target) in targets.enumerated() {
                    for other in targets.dropFirst(index + 1) {
                        #expect(!target.hitFrame.insetBy(dx: 0.01, dy: 0.01).intersects(other.hitFrame))
                    }
                    let label = "\(language) expanded=\(expanded) \(target.item)"
                    #expect(face.bounds.contains(target.hitFrame), "\(label): hit area leaves the control block")
                    for frame in target.visualFrames {
                        #expect(frame.width > 0 && frame.height > 0, "\(label): empty visual")
                        #expect(face.bounds.contains(frame), "\(label): visual leaves the control block")
                    }
                    // Hover and mouse-up use this same hit test; verify the complete area,
                    // including corners, without sending events or invoking settings writes.
                    let inner = target.hitFrame.insetBy(dx: PanelStyle.controlRingLine, dy: PanelStyle.controlRingLine)
                    for point in [
                        CGPoint(x: inner.minX, y: inner.minY), CGPoint(x: inner.maxX, y: inner.minY),
                        CGPoint(x: inner.minX, y: inner.maxY), CGPoint(x: inner.maxX, y: inner.maxY),
                        CGPoint(x: inner.midX, y: inner.midY),
                    ] {
                        #expect(face.targetItem(at: point) == target.item, "\(label): hit test disagrees with layout")
                    }
                }
                let modules = discs.filter { if case .module = $0.item { true } else { false } }
                let lastModule = try #require(modules.max { $0.hitFrame.maxX < $1.hitFrame.maxX })
                let more = try #require(discs.first { $0.item == .more })
                #expect(lastModule.hitFrame.maxX == more.hitFrame.maxX)
                #expect(lastModule.discFrame?.width == PanelStyle.controlDisc)
            }
        }
    }

    @Test func shaperVisibilityAndSettingsAreSeparateActions() throws {
        let face = ControlFace(state: .init(config: Config()))
        var changes: [String] = []
        var actions: [ControlFace.Action] = []
        face.onChange = { _, key, _ in changes.append(key) }
        face.onAction = { actions.append($0) }
        #expect(face.targetLayout.contains { $0.item == .shaper })
        for item in [ControlFace.Item.module(.shaper), .shaper] {
            let rect = try #require(face.targetLayout.first { $0.item == item }?.hitFrame)
            #expect(face.activate(at: CGPoint(x: rect.midX, y: rect.midY)))
        }
        #expect(changes == ["hidden"])
        #expect(actions == [.configureShaper])
    }

    @Test func networkTilesStayLiveAndOnlyOpenTheirOwnEditor() throws {
        let old = Strings.language
        defer { Strings.language = old }
        for language in [Language.en, .zh] {
            Strings.language = language
            var state = ControlPanel.State(config: Config())
            let face = ControlFace(state: state)
            let dns = try #require(face.dnsRowFrame)
            let shaper = try #require(face.shaperTileFrame)
            var actions: [ControlFace.Action] = []
            face.onAction = { actions.append($0) }
            face.onChange = { _, _, _ in Issue.record("Opening an editor wrote settings") }
            #expect(face.tileSubtitle(.dns) == Strings.pick("Open…", "打开设置"))
            let address = "2001:4860:4860:0000:0000:0000:0000:8888"
            state.dns = DNSState(servers: [address, "9.9.9.9"], source: .systemDefault)
            for expanded in [false, true] {
                if expanded { face.expand() }
                let size = face.fittingSize
                for (status, subtitle) in [
                    (UplinkShaperStatus(), Strings.pick("Off", "已关闭")),
                    (.init(phase: .waiting), Strings.pick("Waiting", "等待热点")),
                    (.init(phase: .blocked), Strings.pick("Action required", "需处理")),
                    (.init(phase: .authorizationCancelled), Strings.pick("Cancelled", "已取消授权")),
                    (UplinkShaperUITests.active, Strings.pick("On · 3.5M", "已启用 · 3.5M")),
                ] {
                    state.shaper = status
                    face.apply(state)
                    #expect(face.fittingSize == size && face.dnsRowFrame == dns && face.shaperTileFrame == shaper)
                    #expect(face.hasDNSToolTip && face.hasShaperToolTip)
                    #expect(face.dnsTooltipText.contains(address) && face.dnsTooltipText.contains("9.9.9.9"))
                    #expect(face.shaperTooltipText == UplinkShaperPresentation.summary(status))
                    #expect(face.tileSubtitle(.shaper) == subtitle)
                    #expect(face.tileSubtitle(.dns) == address)
                }
                for rect in [dns, shaper] { #expect(face.activate(at: CGPoint(x: rect.midX, y: rect.midY))) }
            }
            #expect(actions == [.configureDNSRules, .configureShaper, .configureDNSRules, .configureShaper])
        }
    }

    @Test func releasedTileMustMatchPressedTile() throws {
        _ = NSApplication.shared
        let face = ControlFace(state: .init(config: Config()))
        let window = NSWindow(contentRect: NSRect(origin: .zero, size: face.fittingSize), styleMask: .borderless, backing: .buffered, defer: false)
        window.contentView = face
        var actions: [ControlFace.Action] = []
        face.onAction = { actions.append($0) }
        face.onChange = { _, _, _ in Issue.record("Unexpected settings write") }
        let dns = try #require(face.dnsRowFrame)
        let shaper = try #require(face.shaperTileFrame)
        func event(_ type: NSEvent.EventType, _ rect: NSRect) throws -> NSEvent {
            let location = face.convert(NSPoint(x: rect.midX, y: rect.midY), to: nil)
            return try #require(
                NSEvent.mouseEvent(
                    with: type, location: location, modifierFlags: [], timestamp: 0,
                    windowNumber: window.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1))
        }
        for (down, up) in [(dns, shaper), (shaper, dns), (dns, dns), (shaper, shaper)] {
            face.mouseMoved(with: try event(.mouseMoved, down))
            face.mouseDown(with: try event(.leftMouseDown, down))
            face.mouseUp(with: try event(.leftMouseUp, up))
        }
        #expect(actions == [.configureDNSRules, .configureShaper])
        #expect(!window.isVisible)
    }

    @Test func columnDiscChangesOnlyColumnRenderingAndPublishesPersistentKey() throws {
        var config = Config()
        config.motion = false
        config.processSort = .gpu
        let face = ControlFace(state: .init(config: config))
        face.frame = CGRect(origin: .zero, size: face.fittingSize)
        let target = try #require(face.targetLayout.first { $0.item == .columns })
        let point = CGPoint(x: target.hitFrame.midX, y: target.hitFrame.midY)
        var changes: [(Config, String, String)] = []
        face.onChange = { changes.append(($0, $1, $2)) }
        #expect(face.activate(at: point))
        var expected = config
        expected.columns = false
        #expect(changes.count == 1)
        #expect(changes.first?.0 == expected)
        #expect(changes.first?.1 == "columns")
        #expect(changes.first?.2 == "false")
        #expect(face.activate(at: point))
        #expect(changes.count == 2)
        #expect(changes.last?.0 == config)
        #expect(changes.last?.2 == "true")
    }
}
