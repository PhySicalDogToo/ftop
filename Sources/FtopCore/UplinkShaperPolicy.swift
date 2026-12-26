import Foundation

/// Keep the last successfully applied config in the coordinator. A failed write
/// must not advance the policy or suppress a later retry. Nil override follows
/// the current session (a manual session stays manual until explicitly stopped).
public enum UplinkShaperPolicy {
    public enum Decision: Sendable, Equatable {
        case unchanged, disable
        case enable(UplinkShaperConfig, matchedSSID: String?)
        case updateBandwidth(Double)
    }

    public static func decide(
        configuration: UplinkShaperConfiguration, ssid: String?, status: UplinkShaperStatus,
        appliedConfig: UplinkShaperConfig? = nil, manualOverride: Bool? = nil
    ) throws -> Decision {
        if manualOverride == false { return status.enabled ? .disable : .unchanged }
        if manualOverride == nil && status.enabled && !status.autoTriggered { return .unchanged }
        let valid = try configuration.validated()
        let desired: UplinkShaperConfig
        let match: String?
        if manualOverride == true {
            desired = valid.manualConfig
            match = nil
        } else {
            guard valid.autoRulesEnabled, let ssid, ssid != "<redacted>",
                let rule = valid.wifiRules.first(where: { $0.enabled && $0.ssid.utf8.elementsEqual(ssid.utf8) })
            else { return status.enabled && status.autoTriggered ? .disable : .unchanged }
            desired = rule.applying(to: valid.manualConfig)
            match = rule.ssid
        }

        if status.enabled, status.autoTriggered == (match != nil), status.matchedSSID?.utf8.map({ $0 }) == match?.utf8.map({ $0 }),
            var previous = appliedConfig
        {
            previous.uploadLimitMbps = desired.uploadLimitMbps
            previous.preset = desired.preset
            if previous == desired {
                let reportedKbps = status.uploadLimitMbps.flatMap { Int(exactly: ($0 * 1000).rounded()) }
                return reportedKbps == desired.bandwidthKbps ? .unchanged : .updateBandwidth(desired.uploadLimitMbps)
            }
        }
        return .enable(desired, matchedSSID: match)
    }
}
