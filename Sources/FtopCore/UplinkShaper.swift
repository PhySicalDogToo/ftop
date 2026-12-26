import Foundation

/// Passive grant inspection never requests authentication or starts a worker.
public enum UplinkShaperBiometricGrantStatus: String, Codable, Equatable, Sendable {
    case notInstalled, needsUpdate, ready, unavailable
}

public enum UplinkShaperPreset: String, Codable, CaseIterable, Sendable {
    case weak4G, narrow5G, fastHotspot, custom

    public var uploadLimitMbps: Double? {
        switch self {
        case .weak4G: 2
        case .narrow5G: 3.5
        case .fastHotspot: 10
        case .custom: nil
        }
    }

    public var targetMtu: Int? { self == .custom ? nil : 1380 }
}

public enum UplinkShaperValidationError: LocalizedError, Equatable, Sendable {
    case version, interface, bandwidth, mtu, port, identifier, ssid, duplicateSSID

    public var errorDescription: String? {
        switch self {
        case .version: "Unsupported uplink shaper configuration version."
        case .interface: "Choose Auto or enter a physical interface name such as en0."
        case .bandwidth: "Enter an upload limit between 0.2 and 1000 Mbps."
        case .mtu: "Enter an MTU between 1280 and 1500."
        case .port: "Enter port numbers between 1 and 65535."
        case .identifier: "Use three different pipe and queue IDs between 1024 and 65535."
        case .ssid: "Enter a Wi-Fi name without control characters."
        case .duplicateSSID: "Keep one rule for each exact Wi-Fi name."
        }
    }
}

public struct UplinkShaperConfig: Codable, Equatable, Sendable {
    public static let defaultPipeId = 18000
    public var interface: String
    public var uploadLimitMbps: Double
    public var enableMtuClamp: Bool
    public var targetMtu: Int
    public var extraHighPrioPorts: [Int]
    public var pipeId: Int
    public var highQueueId: Int
    public var bulkQueueId: Int
    public var preset: UplinkShaperPreset

    public init(
        interface: String = "auto", uploadLimitMbps: Double = 3.5, enableMtuClamp: Bool = true,
        targetMtu: Int = 1380, extraHighPrioPorts: [Int] = [], pipeId: Int = UplinkShaperConfig.defaultPipeId,
        highQueueId: Int = 18001, bulkQueueId: Int = 18002, preset: UplinkShaperPreset = .narrow5G
    ) {
        self.interface = interface
        self.uploadLimitMbps = uploadLimitMbps
        self.enableMtuClamp = enableMtuClamp
        self.targetMtu = targetMtu
        self.extraHighPrioPorts = extraHighPrioPorts
        self.pipeId = pipeId
        self.highQueueId = highQueueId
        self.bulkQueueId = bulkQueueId
        self.preset = preset
    }

    public mutating func apply(_ preset: UplinkShaperPreset) {
        self.preset = preset
        if let speed = preset.uploadLimitMbps, let mtu = preset.targetMtu {
            uploadLimitMbps = speed
            targetMtu = mtu
            enableMtuClamp = true
        }
    }

    public static func isPhysicalInterface(_ name: String) -> Bool {
        guard name.utf8.count < 16, !["utun", "lo", "bridge", "awdl"].contains(where: name.hasPrefix) else { return false }
        let letters = name.utf8.prefix { (97...122).contains($0) }
        let digits = name.utf8.dropFirst(letters.count)
        return !letters.isEmpty && !digits.isEmpty && digits.allSatisfy { (48...57).contains($0) }
    }

    /// Apply only when reading persisted v1 data. New requests must already use distinct IDs.
    package var migratingLegacyPipe: Self {
        guard (pipeId, highQueueId, bulkQueueId) == (18001, 18001, 18002) else { return self }
        var result = self
        result.pipeId = Self.defaultPipeId
        return result
    }

    public func validated() throws -> Self {
        guard interface == "auto" || Self.isPhysicalInterface(interface) else { throw UplinkShaperValidationError.interface }
        guard (0.2...1000).contains(uploadLimitMbps) else { throw UplinkShaperValidationError.bandwidth }
        guard (1280...1500).contains(targetMtu) else { throw UplinkShaperValidationError.mtu }
        guard extraHighPrioPorts.allSatisfy((1...65535).contains) else { throw UplinkShaperValidationError.port }
        let ids = Set([pipeId, highQueueId, bulkQueueId])
        guard ids.count == 3, ids.allSatisfy((1024...65535).contains) else {
            throw UplinkShaperValidationError.identifier
        }
        var result = self
        result.extraHighPrioPorts = Set(extraHighPrioPorts).sorted()
        return result
    }

    public var bandwidthKbps: Int { Int((max(0.2, min(1000, uploadLimitMbps)) * 1000).rounded()) }
    public var queueBytes: Int { max(16384, min(65536, bandwidthKbps * 125 / 20)) }
    public var queueKilobytes: Int { (queueBytes + 1023) / 1024 }
}

public struct UplinkShaperWiFiRule: Codable, Equatable, Sendable {
    public var ssid: String
    public var enabled: Bool
    public var uploadLimitMbps: Double
    public var enableMtuClamp: Bool
    public var targetMtu: Int
    public var preset: UplinkShaperPreset

    public init(
        ssid: String, enabled: Bool = true, uploadLimitMbps: Double = 3.5,
        enableMtuClamp: Bool = true, targetMtu: Int = 1380, preset: UplinkShaperPreset = .narrow5G
    ) {
        self.ssid = ssid
        self.enabled = enabled
        self.uploadLimitMbps = uploadLimitMbps
        self.enableMtuClamp = enableMtuClamp
        self.targetMtu = targetMtu
        self.preset = preset
    }

    public func applying(to config: UplinkShaperConfig) -> UplinkShaperConfig {
        var result = config
        result.uploadLimitMbps = uploadLimitMbps
        result.enableMtuClamp = enableMtuClamp
        result.targetMtu = targetMtu
        result.preset = preset
        return result
    }
}

public struct UplinkShaperConfiguration: Codable, Equatable, Sendable {
    public static let defaults = Self()
    public var autoRulesEnabled: Bool
    public var manualConfig: UplinkShaperConfig
    public var wifiRules: [UplinkShaperWiFiRule]

    public init(autoRulesEnabled: Bool = false, manualConfig: UplinkShaperConfig = .init(), wifiRules: [UplinkShaperWiFiRule] = []) {
        self.autoRulesEnabled = autoRulesEnabled
        self.manualConfig = manualConfig
        self.wifiRules = wifiRules
    }

    public func validated() throws -> Self {
        var result = self
        result.manualConfig = try manualConfig.validated()
        var names = Set<Data>()
        for rule in wifiRules {
            guard !rule.ssid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                rule.ssid != "<redacted>", rule.ssid.rangeOfCharacter(from: .controlCharacters) == nil
            else { throw UplinkShaperValidationError.ssid }
            guard names.insert(Data(rule.ssid.utf8)).inserted else { throw UplinkShaperValidationError.duplicateSSID }
            _ = try rule.applying(to: .init()).validated()
        }
        return result
    }

    private enum CodingKeys: String, CodingKey { case version, autoRulesEnabled, manualConfig, wifiRules }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        guard try values.decode(Int.self, forKey: .version) == 1 else { throw UplinkShaperValidationError.version }
        autoRulesEnabled = try values.decode(Bool.self, forKey: .autoRulesEnabled)
        manualConfig = try values.decode(UplinkShaperConfig.self, forKey: .manualConfig).migratingLegacyPipe
        wifiRules = try values.decode([UplinkShaperWiFiRule].self, forKey: .wifiRules)
        self = try validated()
    }

    public func encode(to encoder: Encoder) throws {
        let value = try validated()
        var values = encoder.container(keyedBy: CodingKeys.self)
        try values.encode(1, forKey: .version)
        try values.encode(value.autoRulesEnabled, forKey: .autoRulesEnabled)
        try values.encode(value.manualConfig, forKey: .manualConfig)
        try values.encode(value.wifiRules, forKey: .wifiRules)
    }
}

public enum UplinkShaperRules {
    /// macOS 27 parses "pipe P queue N" as queue N. All actions must be quick:
    /// leaving the com.apple/* wildcard child clears pf_test_dummynet's match.
    public static func pfRules(
        interface: String, extraHighPrioPorts: [Int] = [], highQueueId: Int = 18001, bulkQueueId: Int = 18002, pipeId: Int = UplinkShaperConfig.defaultPipeId
    ) throws -> String {
        guard UplinkShaperConfig.isPhysicalInterface(interface) else { throw UplinkShaperValidationError.interface }
        _ = try UplinkShaperConfig(
            interface: interface, extraHighPrioPorts: extraHighPrioPorts, pipeId: pipeId, highQueueId: highQueueId, bulkQueueId: bulkQueueId
        ).validated()
        let ports = Set([53, 853] + extraHighPrioPorts).sorted().map(String.init).joined(separator: ", ")
        let high = [
            "out quick on \(interface) inet proto icmp to !<uplink_shaper_lan4>",
            "out quick on \(interface) inet6 proto ipv6-icmp to !<uplink_shaper_lan6>",
            "out quick on \(interface) inet proto { udp, tcp } to !<uplink_shaper_lan4> port $high_prio_ports",
            "out quick on \(interface) inet6 proto { udp, tcp } to !<uplink_shaper_lan6> port $high_prio_ports",
        ]
        // On reinjection XNU resumes matching after the previous queue rule.
        // Stop those packets before the catch-all so they pay for one queue only.
        let enqueue = high.map { "dummynet \($0) pipe \(pipeId) queue \(highQueueId)" }
        let reentry = high.map { "no dummynet \($0)" }
        return """
            table <uplink_shaper_lan4> const { 127.0.0.0/8, 10.0.0.0/8, 172.16.0.0/12, 192.168.0.0/16, 169.254.0.0/16 }
            table <uplink_shaper_lan6> const { ::1/128, fe80::/10, fc00::/7 }
            high_prio_ports = "{ \(ports) }"

            \((enqueue + reentry).joined(separator: "\n"))
            dummynet out quick on \(interface) inet to !<uplink_shaper_lan4> pipe \(pipeId) queue \(bulkQueueId)
            dummynet out quick on \(interface) inet6 to !<uplink_shaper_lan6> pipe \(pipeId) queue \(bulkQueueId)

            """
    }
}

public struct UplinkShaperQueueStats: Equatable, Sendable, Codable {
    public var queueId: Int
    public var packets: UInt64
    public var bytes: UInt64
    public var drops: UInt64

    public init(queueId: Int, packets: UInt64, bytes: UInt64, drops: UInt64) {
        self.queueId = queueId
        self.packets = packets
        self.bytes = bytes
        self.drops = drops
    }
}

/// Two logarithmic ranges reserve the first two thirds for hotspot speeds.
public enum UplinkShaperRateScale {
    private static let split = 2.0 / 3.0

    public static func fraction(forMbps rate: Double) -> Double {
        let value = rate.isNaN ? 0.2 : min(1000, max(0.2, rate))
        if value <= 20 { return split * log(value / 0.2) / log(100) }
        return split + (1 - split) * log(value / 20) / log(50)
    }

    public static func mbps(forFraction fraction: Double) -> Double {
        let position = fraction.isNaN ? 0 : min(1, max(0, fraction))
        let rate = position <= split ? 0.2 * pow(100, position / split) : 20 * pow(50, (position - split) / (1 - split))
        return rate < 100 ? (rate * 10).rounded() / 10 : rate.rounded()
    }
}

public struct UplinkShaperStatus: Equatable, Sendable, Codable {
    public enum Phase: String, Sendable, Codable {
        case off, waiting, authorizing, applying, active, disabling, authorizationCancelled, unavailable, blocked
    }

    public var enabled: Bool
    public var activeInterface: String?
    public var uploadLimitMbps: Double?
    /// The selected rule or manual rate, including while the worker is idle.
    public var configuredLimitMbps: Double?
    public var queueSizeKB: Int?
    public var currentMtu: Int?
    public var originalMtu: Int?
    public var pfAnchorActive: Bool
    public var pfTokenPresent: Bool
    public var highQueueStats: UplinkShaperQueueStats?
    public var bulkQueueStats: UplinkShaperQueueStats?
    public var matchedSSID: String?
    public var autoTriggered: Bool
    public var phase: Phase
    public var message: String
    public var updatedAt: Date

    public init(
        enabled: Bool = false, activeInterface: String? = nil, uploadLimitMbps: Double? = nil, configuredLimitMbps: Double? = nil, queueSizeKB: Int? = nil,
        currentMtu: Int? = nil, originalMtu: Int? = nil, pfAnchorActive: Bool = false, pfTokenPresent: Bool = false,
        highQueueStats: UplinkShaperQueueStats? = nil, bulkQueueStats: UplinkShaperQueueStats? = nil,
        matchedSSID: String? = nil, autoTriggered: Bool = false, phase: Phase = .off, message: String = "", updatedAt: Date = Date()
    ) {
        self.enabled = enabled
        self.activeInterface = activeInterface
        self.uploadLimitMbps = uploadLimitMbps
        self.configuredLimitMbps = configuredLimitMbps
        self.queueSizeKB = queueSizeKB
        self.currentMtu = currentMtu
        self.originalMtu = originalMtu
        self.pfAnchorActive = pfAnchorActive
        self.pfTokenPresent = pfTokenPresent
        self.highQueueStats = highQueueStats
        self.bulkQueueStats = bulkQueueStats
        self.matchedSSID = matchedSSID
        self.autoTriggered = autoTriggered
        self.phase = phase
        self.message = message
        self.updatedAt = updatedAt
    }
}
