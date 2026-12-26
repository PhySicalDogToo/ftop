import AppKit
import FtopCore
import Testing

@testable import FtopUI

@MainActor
@Suite struct DNSDetailsTests {
    @Test func dnsRowFitsOpensRulesDirectlyAndWritesNothing() throws {
        let oldLanguage = Strings.language
        defer { Strings.language = oldLanguage }
        let dns = DNSState(
            servers: ["114.114.114.114", "2001:4860:4860::8888"],
            source: .systemDefault)

        for language in [Language.en, .zh] {
            Strings.language = language
            let face = ControlFace(
                state: .init(config: Config(), dns: dns))
            let closed = face.fittingSize
            let row = try #require(face.dnsRowFrame)
            let shaper = try #require(face.shaperTileFrame)
            #expect(row.maxX + PanelStyle.controlTileGap == shaper.minX)
            #expect(row.size == shaper.size && row.minY == shaper.minY)
            #expect(face.hasDNSToolTip && face.hasShaperToolTip)
            #expect(face.tileSubtitle(.dns) == "114.114.114.114 +1")
            var actions: [ControlFace.Action] = []
            var writes = 0
            face.onAction = { actions.append($0) }
            face.onChange = { _, _, _ in writes += 1 }
            #expect(
                face.activate(at: CGPoint(x: row.midX, y: row.midY)))
            face.expand()
            #expect(face.dnsRowFrame == row && face.shaperTileFrame == shaper)
            #expect(face.hasDNSToolTip && face.hasShaperToolTip)
            #expect(face.fittingSize.height == row.maxY + PanelStyle.controlListGap + PanelStyle.controlListRow * 7 + PanelStyle.controlListBottom)
            #expect(face.activate(at: CGPoint(x: row.midX, y: row.midY)))
            #expect(actions == [.configureDNSRules, .configureDNSRules])
            #expect(writes == 0)
            #expect(face.dnsTooltipText.contains("114.114.114.114"))
            #expect(face.dnsTooltipText.contains("2001:4860:4860::8888"))
            #expect(
                face.dnsTooltipText.contains(
                    Strings.pick(
                        "Source: System default", "来源：系统默认")))
            face.collapse()
            #expect(face.dnsRowFrame == row)
            #expect(face.hasDNSToolTip && face.hasShaperToolTip)
            #expect(face.fittingSize == closed)
        }
    }

    @Test func tooltipKeepsFullAddressesAndSanitizesControlCharacters() {
        let oldLanguage = Strings.language
        Strings.language = .en
        defer { Strings.language = oldLanguage }
        let ipv6 = "2001:4860:4860:0000:0000:0000:0000:8888"
        let tooltip = DNSDetails.tooltip(
            DNSState(
                servers: ["114.114.114.114", ipv6],
                source: .serviceReference,
                unavailableReason: "ignored\ntext"))
        #expect(tooltip.contains("Current system DNS"))
        #expect(tooltip.contains("114.114.114.114"))
        #expect(tooltip.contains(ipv6))
        #expect(
            tooltip.contains(
                "Source: Service reference; system default unavailable"))
        #expect(!tooltip.contains("ignored"))

        let unavailable = DNSDetails.tooltip(
            DNSState(unavailableReason: "System\nDNS\tunavailable"))
        #expect(unavailable.contains("Unavailable"))
        #expect(unavailable.contains("Reason: System DNS unavailable"))
        #expect(!unavailable.contains("\t"))
    }
}
