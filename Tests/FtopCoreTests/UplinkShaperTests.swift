import Foundation
import FtopCore
import Testing

@Suite struct UplinkShaperTests {
    @Test func sharedRateScaleClampsRoundsAndKeepsHotspotRangePrecise() {
        let scale = UplinkShaperRateScale.self
        #expect(scale.fraction(forMbps: 0.2) == 0)
        #expect(scale.fraction(forMbps: 1000) == 1)
        #expect((0.65...0.70).contains(scale.fraction(forMbps: 20)))
        for rate in [0.2, 0.3, 2, 3.5, 10, 19.9, 20, 20.1, 99.9, 100, 101, 999, 1000] {
            #expect(scale.mbps(forFraction: scale.fraction(forMbps: rate)) == rate)
        }
        #expect(scale.mbps(forFraction: scale.fraction(forMbps: 3.56)) == 3.6)
        #expect(scale.mbps(forFraction: scale.fraction(forMbps: 100.6)) == 101)
        #expect(scale.mbps(forFraction: -1) == 0.2 && scale.mbps(forFraction: 1.1) == 1000)
        #expect(scale.fraction(forMbps: .nan) == 0 && scale.fraction(forMbps: .infinity) == 1)
        let rates = (0...1000).map { scale.mbps(forFraction: Double($0) / 1000) }
        #expect(rates == rates.sorted())
    }

    @Test func configuredRateSurvivesCodingAndOlderStatusIsStillReadable() throws {
        var status = UplinkShaperStatus(phase: .waiting)
        let old = try JSONEncoder().encode(status)
        #expect(!String(decoding: old, as: UTF8.self).contains("configuredLimitMbps"))
        #expect(try JSONDecoder().decode(UplinkShaperStatus.self, from: old).configuredLimitMbps == nil)
        status.configuredLimitMbps = 3.5
        let decoded = try JSONDecoder().decode(UplinkShaperStatus.self, from: JSONEncoder().encode(status))
        #expect(decoded == status && decoded.uploadLimitMbps == nil)
    }

    @Test func inertDefaultsAndPresets() throws {
        let defaults = UplinkShaperConfiguration.defaults
        #expect(!defaults.autoRulesEnabled && defaults.wifiRules.isEmpty)
        var config = defaults.manualConfig
        #expect(config.interface == "auto" && config.enableMtuClamp)
        #expect(config.uploadLimitMbps == 3.5 && config.targetMtu == 1380)
        #expect(config.pipeId == 18000 && config.highQueueId == 18001 && config.bulkQueueId == 18002)
        config.interface = "en7"
        for (preset, speed) in [(UplinkShaperPreset.weak4G, 2.0), (.narrow5G, 3.5), (.fastHotspot, 10.0)] {
            config.apply(preset)
            #expect(config.uploadLimitMbps == speed && config.targetMtu == 1380)
            #expect(config.interface == "en7")
        }
        config.apply(.custom)
        #expect(config.uploadLimitMbps == 10)
    }

    @Test(arguments: ["en", "", "en1a", "en-1", "e0n0", "EN0", "lo0", "loop0", "bridge1", "awdl0", "utun42", "utunx0", "en0\n", " en0", "en０", "en0;id", "en0\u{0}"])
    func rejectsUnsafeInterfaces(_ name: String) {
        #expect(throws: UplinkShaperValidationError.interface) { try UplinkShaperConfig(interface: name).validated() }
        #expect(throws: UplinkShaperValidationError.interface) { try UplinkShaperRules.pfRules(interface: name) }
    }

    @Test func boundariesAndCanonicalPorts() throws {
        let low = try UplinkShaperConfig(interface: "en10", uploadLimitMbps: 0.2, targetMtu: 1280, extraHighPrioPorts: [65535, 1, 1, 853]).validated()
        #expect(low.extraHighPrioPorts == [1, 853, 65535])
        let high = try UplinkShaperConfig(uploadLimitMbps: 1000, targetMtu: 1500, pipeId: 65535, highQueueId: 65534, bulkQueueId: 1024).validated()
        #expect(high.bandwidthKbps == 1_000_000)
        for value in [0, -1, 0.199, 1000.01, .infinity, .nan] {
            #expect(throws: UplinkShaperValidationError.bandwidth) { try UplinkShaperConfig(uploadLimitMbps: value).validated() }
        }
        for value in [1279, 1501] {
            #expect(throws: UplinkShaperValidationError.mtu) { try UplinkShaperConfig(enableMtuClamp: false, targetMtu: value).validated() }
        }
        for port in [-1, 0, 65536] {
            #expect(throws: UplinkShaperValidationError.port) { try UplinkShaperConfig(extraHighPrioPorts: [port]).validated() }
        }
        for bad in [
            UplinkShaperConfig(pipeId: 1023), .init(highQueueId: 0), .init(bulkQueueId: 65536),
            .init(highQueueId: 18002), .init(pipeId: 18001), .init(pipeId: 18002), .init(pipeId: 19000, bulkQueueId: 19000),
        ] {
            #expect(throws: UplinkShaperValidationError.identifier) { try bad.validated() }
        }
        #expect(throws: UplinkShaperValidationError.identifier) { try UplinkShaperRules.pfRules(interface: "en0", pipeId: 18001) }
    }

    @Test func onlySavedV1DefaultCollisionMigrates() throws {
        let expected = UplinkShaperConfiguration(
            autoRulesEnabled: true, manualConfig: .init(interface: "en7", uploadLimitMbps: 2.35, extraHighPrioPorts: [443]), wifiRules: [.init(ssid: "Phone")])
        let json = String(decoding: try JSONEncoder().encode(expected), as: UTF8.self)
        let legacy = json.replacingOccurrences(of: #""pipeId":18000"#, with: #""pipeId":18001"#)
        #expect(legacy != json)
        #expect(try JSONDecoder().decode(UplinkShaperConfiguration.self, from: Data(legacy.utf8)) == expected)
        let other = legacy.replacingOccurrences(of: "18002", with: "19002")
        #expect(throws: UplinkShaperValidationError.identifier) {
            try JSONDecoder().decode(UplinkShaperConfiguration.self, from: Data(other.utf8))
        }
        var custom = expected
        custom.manualConfig.pipeId = 19000
        #expect(try JSONDecoder().decode(UplinkShaperConfiguration.self, from: JSONEncoder().encode(custom)) == custom)
    }

    @Test func shallowQueueRoundsBytesDownAndKilobytesUp() {
        for (rate, bytes, kb) in [(0.2, 16384, 16), (2, 16384, 16), (3.5, 21875, 22), (3.501, 21881, 22), (8, 50000, 49), (1000, 65536, 64)] {
            let config = UplinkShaperConfig(uploadLimitMbps: rate)
            #expect(config.queueBytes == bytes)
            #expect(config.queueKilobytes == kb)
        }
    }

    @Test func macOS27DualStackNegatedRules() throws {
        let document = try UplinkShaperRules.pfRules(interface: "en0", extraHighPrioPorts: [39933, 853, 39933, 53])
        #expect(document.contains(#"high_prio_ports = "{ 53, 853, 39933 }""#))
        #expect(!document.contains("pass") && !document.contains("dummynet in"))
        for address in ["127.0.0.0/8", "10.0.0.0/8", "172.16.0.0/12", "192.168.0.0/16", "169.254.0.0/16", "::1/128", "fe80::/10", "fc00::/7"] {
            #expect(document.contains(address))
        }
        let lines = document.split(separator: "\n").filter { $0.hasPrefix("dummynet out ") }
        #expect(lines.count == 6)
        for (family, icmp, table) in [("inet", "icmp", "lan4"), ("inet6", "ipv6-icmp", "lan6")] {
            let prefix = "dummynet out quick on en0 \(family) proto"
            let exclude = "to !<uplink_shaper_\(table)>"
            #expect(lines.contains { $0 == "\(prefix) \(icmp) \(exclude) pipe 18000 queue 18001" })
            #expect(lines.contains { $0 == "\(prefix) { udp, tcp } \(exclude) port $high_prio_ports pipe 18000 queue 18001" })
            #expect(lines.contains { $0 == "dummynet out quick on en0 \(family) \(exclude) pipe 18000 queue 18002" })
        }
        let custom = try UplinkShaperRules.pfRules(interface: "en9", highQueueId: 20001, bulkQueueId: 20002, pipeId: 20005)
        #expect(custom.contains("{ 53, 853 }") && custom.contains("pipe 20005 queue 20001") && custom.contains("pipe 20005 queue 20002"))
        #expect(throws: UplinkShaperValidationError.interface) { try UplinkShaperRules.pfRules(interface: "auto") }
        #expect(throws: UplinkShaperValidationError.port) { try UplinkShaperRules.pfRules(interface: "en0", extraHighPrioPorts: [65536]) }
    }

    @Test func everyWildcardActionIsQuickAndHighReentryPrecedesBulk() throws {
        let rules = try UplinkShaperRules.pfRules(interface: "en0", extraHighPrioPorts: [39933])
        let actions = rules.split(separator: "\n").filter { $0.contains("dummynet") }
        try #require(actions.count == 10)
        #expect(actions.allSatisfy { $0.contains("dummynet out quick on en0 ") })
        for (first, guardRule) in zip(actions.prefix(4), actions.dropFirst(4).prefix(4)) {
            let suffix = " pipe 18000 queue 18001"
            #expect(first.hasSuffix(suffix))
            #expect(guardRule == "no " + first.dropLast(suffix.count))
        }
        #expect(actions.suffix(2).allSatisfy { $0.hasSuffix("pipe 18000 queue 18002") && !$0.contains("proto") })
    }

    @Test func exactWiFiNamesAndRuleValidation() throws {
        for name in ["", "   ", "Wi\nFi", "<redacted>"] {
            #expect(throws: UplinkShaperValidationError.ssid) { try UplinkShaperConfiguration(wifiRules: [.init(ssid: name)]).validated() }
        }
        for rule in [
            UplinkShaperWiFiRule(ssid: "Phone", enabled: false), .init(ssid: "test", uploadLimitMbps: 0.1), .init(ssid: "test", targetMtu: 1700),
        ] {
            #expect(throws: UplinkShaperValidationError.self) { try UplinkShaperConfiguration(wifiRules: [.init(ssid: "Phone"), rule]).validated() }
        }
        let list = ["Phone", "phone", " Phone ", "é", "e\u{301}"]
        let valid = try UplinkShaperConfiguration(wifiRules: list.map { .init(ssid: $0) }).validated()
        #expect(valid.wifiRules.map(\.ssid) == list)
    }

    @Test func versionedConfigurationAndStatusRoundTrip() throws {
        let config = UplinkShaperConfiguration(autoRulesEnabled: true, manualConfig: .init(extraHighPrioPorts: [39933]), wifiRules: [.init(ssid: "手机")])
        let data = try JSONEncoder().encode(config)
        #expect(try JSONDecoder().decode(UplinkShaperConfiguration.self, from: data) == config)
        let bad = String(decoding: data, as: UTF8.self).replacingOccurrences(of: #""version":1"#, with: #""version":9"#)
        #expect(throws: UplinkShaperValidationError.version) { try JSONDecoder().decode(UplinkShaperConfiguration.self, from: Data(bad.utf8)) }
        let status = UplinkShaperStatus(
            enabled: true, activeInterface: "en5", uploadLimitMbps: 3.5, highQueueStats: .init(queueId: 18001, packets: 23, bytes: .max, drops: 1),
            matchedSSID: "Phone", autoTriggered: true, phase: .active, updatedAt: Date(timeIntervalSince1970: 100))
        #expect(try JSONDecoder().decode(UplinkShaperStatus.self, from: JSONEncoder().encode(status)) == status)
    }

    @Test func autoActivationUpdateAndDeparture() throws {
        let rule = UplinkShaperWiFiRule(ssid: "Phone", uploadLimitMbps: 2, preset: .weak4G)
        var config = UplinkShaperConfiguration(autoRulesEnabled: true, manualConfig: .init(extraHighPrioPorts: [4000]), wifiRules: [rule])
        let desired = rule.applying(to: config.manualConfig)
        let active = UplinkShaperStatus(enabled: true, uploadLimitMbps: 2, matchedSSID: "Phone", autoTriggered: true)
        #expect(try UplinkShaperPolicy.decide(configuration: config, ssid: "Phone", status: .init()) == .enable(desired, matchedSSID: "Phone"))
        #expect(try UplinkShaperPolicy.decide(configuration: config, ssid: "Phone", status: active, appliedConfig: desired) == .unchanged)
        for name in [nil, "", "<redacted>", "phone", "Home"] {
            #expect(try UplinkShaperPolicy.decide(configuration: config, ssid: name, status: .init()) == .unchanged)
            #expect(try UplinkShaperPolicy.decide(configuration: config, ssid: name, status: active) == .disable)
        }
        config.wifiRules[0].uploadLimitMbps = 5
        #expect(try UplinkShaperPolicy.decide(configuration: config, ssid: "Phone", status: active, appliedConfig: desired) == .updateBandwidth(5))
        config.wifiRules[0].targetMtu = 1350
        let changed = config.wifiRules[0].applying(to: config.manualConfig)
        #expect(try UplinkShaperPolicy.decide(configuration: config, ssid: "Phone", status: active, appliedConfig: desired) == .enable(changed, matchedSSID: "Phone"))
        config.wifiRules[0].enabled = false
        #expect(try UplinkShaperPolicy.decide(configuration: config, ssid: "Phone", status: active) == .disable)
        config.autoRulesEnabled = false
        #expect(try UplinkShaperPolicy.decide(configuration: config, ssid: "Phone", status: active) == .disable)
    }

    @Test(arguments: [0.3, 1.15, 2.345, 2.35])
    func policyComparesRatesAtDummynetPrecision(_ rate: Double) throws {
        let rule = UplinkShaperWiFiRule(ssid: "Phone", uploadLimitMbps: rate, preset: .custom)
        let config = UplinkShaperConfiguration(autoRulesEnabled: true, wifiRules: [rule])
        let applied = rule.applying(to: config.manualConfig)
        func decision(_ reported: Double?) throws -> UplinkShaperPolicy.Decision {
            let status = UplinkShaperStatus(enabled: true, uploadLimitMbps: reported, matchedSSID: rule.ssid, autoTriggered: true)
            return try UplinkShaperPolicy.decide(configuration: config, ssid: rule.ssid, status: status, appliedConfig: applied)
        }
        #expect(try decision(rate.nextUp) == .unchanged)
        #expect(try decision(rate.nextDown) == .unchanged)
        #expect(try decision(rate + 0.001) == .updateBandwidth(rate))
        #expect(try decision(nil) == .updateBandwidth(rate))
        #expect(try decision(.infinity) == .updateBandwidth(rate))
    }

    @Test func manualOverrideWinsEvenWithRedactedOrMatchedNetwork() throws {
        let config = UplinkShaperConfiguration(autoRulesEnabled: true, wifiRules: [.init(ssid: "Phone", uploadLimitMbps: 2)])
        let active = UplinkShaperStatus(enabled: true)
        for name in [nil, "Phone", "<redacted>", "Home"] {
            #expect(try UplinkShaperPolicy.decide(configuration: config, ssid: name, status: active) == .unchanged)
            #expect(try UplinkShaperPolicy.decide(configuration: config, ssid: name, status: active, manualOverride: false) == .disable)
            #expect(
                try UplinkShaperPolicy.decide(configuration: config, ssid: name, status: .init(), manualOverride: true) == .enable(config.manualConfig, matchedSSID: nil))
        }
    }
}
