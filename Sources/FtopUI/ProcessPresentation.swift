import AppKit
import FtopCore

/// Presentation shared by the list, its compact form, the card and the control block.
@MainActor
enum ProcessPresentation {
    /// Fixed collector scope, separate from its dynamic diagnostic reasons.
    private static let legacySocketScope =
        "TCP/UDP socket activity, including local and proxy connections. TUN may appear under both app and proxy; totals are not physical-interface throughput. Other userland providers may be unavailable."
    static let socketScope = legacySocketScope + " Only sampled connections are counted; first observations or very short-lived connections may be missed."

    static func localizedNote(_ note: String?) -> String? {
        guard note == socketScope || note == legacySocketScope else { return note }
        return Strings.pick(note ?? socketScope, "TCP/UDP 套接字活动，包含本地与代理连接。TUN 流量可能同时出现在应用和代理下，合计不等于物理网卡吞吐量。部分应用连接可能无法统计。仅统计已采样连接，首次观察或很短暂的连接可能遗漏。")
    }

    static func localizedReason(_ reason: String?) -> String? {
        guard reason == ProcessNetworkStatus.notCollected.reason else { return reason }
        return nil
    }

    static var loadingText: String { Strings.pick("Reading data…", "数据读取中") }

    /// Uses the list's existing reserved row; a status never changes layout geometry.
    static func placeholder(_ list: ProcessList?, sortedBy sort: ProcessSort) -> String {
        (sort.isNetwork && list?.networkStatus.isLoading == true) || (sort == .gpu && list?.gpuStatus.isLoading == true) ? loadingText : "—"
    }
    struct Figure: Equatable {
        var number: String
        var unit: String
        var text: String { unit.isEmpty ? number : number + (unit == "%" ? "" : " ") + unit }
        static let unavailable = Figure(number: "—", unit: "")
    }

    static func name(_ sort: ProcessSort) -> String {
        switch sort {
        case .cpu: "CPU"
        case .memory: Strings.pick("Memory", "内存")
        case .gpu: "GPU"
        case .download: Strings.pick("Download", "下载")
        case .upload: Strings.pick("Upload", "上传")
        }
    }

    static func glyph(_ sort: ProcessSort) -> Glyph {
        switch sort {
        case .cpu: .cpu
        case .memory: .memory
        case .gpu: .gpu
        case .download: .download
        case .upload: .upload
        }
    }

    static func paint(_ sort: ProcessSort) -> Paint {
        switch sort {
        case .cpu: .performance
        case .memory: PanelStyle.pressurePaint(.normal)
        case .gpu: .gpu
        case .download, .upload: .secondary
        }
    }

    static var gpuScope: String {
        Strings.pick(
            "Driver-reported GPU execution time per second. Coverage may be incomplete and counters may update late; parallel work can overlap. Totals are not a share of overall GPU utilization.",
            "按系统可见的 GPU 执行时间统计；部分应用可能无法读取，计数可能延后更新。并行任务可叠加，合计不等于全机 GPU 利用率。")
    }

    static func sortHint(_ sort: ProcessSort) -> String {
        switch sort {
        case .cpu: Strings.pick("Rank by CPU usage", "按 CPU 占用排序")
        case .memory: Strings.pick("Rank by memory usage", "按内存占用排序")
        case .gpu: Strings.pick("Rank by GPU execution time", "按 GPU 执行时间排序") + "\n" + gpuScope
        case .download: Strings.pick("Rank by download speed", "按下载速度排序")
        case .upload: Strings.pick("Rank by upload speed", "按上传速度排序")
        }
    }

    static func gpuFigure(_ percent: Double?) -> Figure {
        guard let percent, percent.isFinite, percent >= 0 else { return .unavailable }
        let number: String
        if percent > 999 {
            number = ">999"
        } else if percent > 0 && percent < 0.1 {
            number = "<0.1"
        } else if percent < 10 {
            number = String(format: "%.1f", percent)
        } else {
            number = String(format: "%.0f", percent)
        }
        return Figure(number: number, unit: "%")
    }

    static func rate(_ value: Double?) -> Figure {
        guard let value, value.isFinite, value >= 0 else { return .unavailable }
        // Keep the number bounded even for malformed or implausibly large samples.
        let quantity = Format.compactRate(min(value, 999_000_000_000))
        return Figure(number: value >= 999_500_000_000 ? ">999" : quantity.number, unit: quantity.unit)
    }

    static func overflowNote(_ network: ProcessNetworkSample?) -> String? {
        guard let network else { return nil }
        let values: [(ProcessSort, Double)] = [(.download, network.downloadBytesPerSecond), (.upload, network.uploadBytesPerSecond)]
        let lines = values.compactMap { sort, value -> String? in
            guard value.isFinite, value >= 999_500_000_000 else { return nil }
            return name(sort) + ": " + String(value) + " B/s"
        }
        return lines.isEmpty ? nil : lines.joined(separator: "\n")
    }

    static func figure(_ entry: ProcessSample, sortedBy sort: ProcessSort, cores: Int) -> Figure {
        figure(
            cpu: entry.cpuPercent, memory: entry.memoryBytes, usageAvailable: entry.usageAvailable, network: entry.network, gpu: entry.gpuPercent, sortedBy: sort,
            cores: cores)
    }

    static func figure(_ member: ProcessMember, sortedBy sort: ProcessSort, cores: Int) -> Figure {
        figure(
            cpu: member.cpuPercent, memory: member.memoryBytes, usageAvailable: member.usageAvailable, network: member.network, gpu: member.gpuPercent, sortedBy: sort,
            cores: cores)
    }

    private static func figure(cpu: Double, memory: UInt64, usageAvailable: Bool, network: ProcessNetworkSample?, gpu: Double?, sortedBy sort: ProcessSort, cores: Int)
        -> Figure
    {
        switch sort {
        case .cpu:
            return usageAvailable ? Figure(number: Format.processShare(percentOfOneCore: cpu, cores: cores), unit: "%") : .unavailable
        case .memory:
            guard usageAvailable else { return .unavailable }
            let text = Format.processMemory(memory)
            return Figure(number: String(text.dropLast()), unit: String(text.suffix(1)))
        case .gpu: return gpuFigure(gpu)
        case .download: return rate(network?.downloadBytesPerSecond)
        case .upload: return rate(network?.uploadBytesPerSecond)
        }
    }

    static func emptyReason(_ list: ProcessList?, sortedBy sort: ProcessSort) -> String {
        guard let list else { return Strings.noReading }
        if sort == .gpu {
            if list.gpuStatus.isLoading { return loadingText }
            let reason: String
            if list.gpuStatus.isAvailable {
                reason = Strings.pick("No measured GPU process activity in this sample", "本次采样没有可用的 GPU 进程活动")
            } else if list.gpuStatus.reason?.contains("identity cache reached") == true {
                reason = Strings.pick("GPU identity tracking reached its limit. Restart Ftop to retry.", "GPU 进程身份记录已达到上限，请重启 Ftop 后重试。")
            } else {
                reason = Strings.pick("Per-process GPU activity is unavailable", "当前无法读取逐进程 GPU 活动")
            }
            return reason + "\n" + gpuScope
        }
        if sort.isNetwork {
            if list.networkStatus.isLoading { return loadingText }
            if list.networkStatus == .notCollected { return Strings.noReading }
            let reason = localizedReason(list.networkStatus.reason) ?? Strings.pick("No process network activity in this sample", "本次采样没有进程网络活动")
            return [reason, localizedNote(list.networkNote)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n")
        }
        return Strings.pick("This process ranking is unavailable", "此进程排行暂不可用")
    }
}
