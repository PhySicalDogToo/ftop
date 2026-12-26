import FtopCore
import Foundation

@MainActor
public enum UplinkShaperPresentation {
    public static var title: String { Strings.pick("Hotspot Uplink Shaper", "热点防断网") }

    public static func phase(_ value: UplinkShaperStatus.Phase) -> String {
        switch value {
        case .off: Strings.pick("Off", "已关闭")
        case .waiting: Strings.pick("Waiting for hotspot", "等待热点连接")
        case .active: Strings.pick("Active", "已启用")
        case .authorizing: Strings.pick("Authorizing…", "正在授权…")
        case .applying: Strings.pick("Applying…", "正在应用…")
        case .disabling: Strings.pick("Restoring…", "正在恢复…")
        case .authorizationCancelled: Strings.pick("Authorization cancelled", "已取消授权")
        case .blocked: Strings.pick("Action required", "需要处理")
        case .unavailable: Strings.pick("Unverified session", "会话状态未确认")
        }
    }

    static func paint(_ status: UplinkShaperStatus) -> Paint {
        switch status.phase {
        case .blocked, .authorizationCancelled, .unavailable: .warning
        case .active: .normal
        default: .secondary
        }
    }

    static func badge(_ status: UplinkShaperStatus) -> String {
        switch status.phase {
        case .off: return "Off"
        case .waiting: return "Auto"
        case .applying, .authorizing, .disabling: return "…"
        case .blocked, .authorizationCancelled, .unavailable: return "!"
        case .active:
            guard let rate = status.uploadLimitMbps else { return "—" }
            return compactRate(rate)
        }
    }

    static func selectedRate(_ status: UplinkShaperStatus) -> Double {
        status.configuredLimitMbps ?? status.uploadLimitMbps ?? UplinkShaperConfiguration.defaults.manualConfig.uploadLimitMbps
    }

    static func number(_ rate: Double) -> String {
        guard (0.2...1000).contains(rate) else { return "—" }
        return rate == rate.rounded() ? String(Int(rate)) : String(rate)
    }

    static func compactRate(_ rate: Double) -> String {
        guard (0.2...1000).contains(rate) else { return "—" }
        return number(rate < 100 ? (rate * 10).rounded() / 10 : rate.rounded()) + "M"
    }

    public static func summary(_ status: UplinkShaperStatus) -> String {
        var parts = [phase(status.phase)]
        if let interface = status.activeInterface { parts.append(interface) }
        if let rate = status.uploadLimitMbps { parts.append("\(rate) Mbps") }
        if status.autoTriggered, let ssid = status.matchedSSID { parts.append("Wi-Fi “\(ssid)”") }
        return parts.joined(separator: " · ")
    }

    static func mtu(_ status: UplinkShaperStatus) -> String {
        let current = status.currentMtu.map(String.init) ?? "—"
        let original = status.originalMtu.map(String.init) ?? "—"
        return Strings.pick("MTU \(current) (original \(original))", "MTU \(current)（原值 \(original)）")
    }

    static func details(_ status: UplinkShaperStatus) -> String {
        var lines = [title + " · " + summary(status)]
        let buffer = status.queueSizeKB.map { "\($0) KB" } ?? "—"
        lines.append(mtu(status) + " · " + Strings.pick("Buffer ", "浅缓冲 ") + buffer)
        for (name, queue) in [(Strings.pick("High", "高优先级"), status.highQueueStats), (Strings.pick("Bulk", "普通"), status.bulkQueueStats)] {
            if let queue {
                lines.append(name + " · " + Strings.pick("\(queue.packets) packets · \(queue.drops) drops", "\(queue.packets) 包 · 丢包 \(queue.drops)"))
            }
        }
        if !status.message.isEmpty { lines.append(status.message) }
        if let configured = status.configuredLimitMbps, status.uploadLimitMbps != configured {
            lines.append(Strings.pick("Selected limit", "设定限速") + " \(number(configured)) Mbps")
        }
        return lines.joined(separator: "\n")
    }

    static func hint(_ action: ClickAction, enabled: Bool) -> String {
        switch action {
        case .shaperToggle:
            let toggle = enabled ? Strings.pick("Click the arrow to turn off", "点击箭头关闭限速") : Strings.pick("Click the arrow to turn on", "点击箭头启用限速")
            return toggle + " · " + Strings.pick("Right-click → Hotspot Shaper for settings", "右键 → 热点防断网")
        case .shaperRate: return Strings.pick("Click to adjust the upload limit", "点击数值调整上行限速")
        case .shaperSlider: return Strings.pick("Drag to adjust the upload limit. Release to save.", "拖动调整上行限速，松开保存。")
        default: return ""
        }
    }
}
