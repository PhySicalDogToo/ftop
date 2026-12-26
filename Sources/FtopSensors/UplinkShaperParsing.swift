import Foundation
import FtopCore

enum UplinkShaperParsing {
    static func pfToken(_ output: String) -> UInt64? {
        for line in output.split(whereSeparator: \.isNewline) {
            let parts = line.split(separator: ":", maxSplits: 1)
            guard parts.count == 2, parts[0].trimmingCharacters(in: .whitespaces) == "Token",
                let token = UInt64(parts[1].trimmingCharacters(in: .whitespaces)), token > 0
            else { continue }
            return token
        }
        return nil
    }

    /// pfctl -s References prints PID, process name, numeric token, age.
    static func referenceTokens(_ references: String) -> Set<UInt64>? {
        var tokens = Set<UInt64>()
        for line in references.split(whereSeparator: \.isNewline) {
            let fields = line.split(whereSeparator: \.isWhitespace)
            guard let first = fields.first, Int(first) != nil else { continue }
            // Process names may be empty or contain spaces. The timestamp starts with a
            // day count and is followed by "days" and a clock value.
            guard let days = fields.lastIndex(of: "days"), days >= 3, Int(fields[days - 1]) != nil,
                let token = UInt64(fields[days - 2])
            else { return nil }
            tokens.insert(token)
        }
        return tokens.isEmpty ? nil : tokens
    }

    /// pfctl expands macros on readback. Within each family a control packet
    /// must encounter its queue, then its reentry guard, then the catch-all.
    static func anchorActive(_ output: String, config: UplinkShaperConfig) -> Bool {
        let ports = Set([53, 853] + config.extraHighPrioPorts)
        var ipv4 = AnchorFamily(icmp: "icmp", table: "uplink_shaper_lan4", ports: ports)
        var ipv6 = AnchorFamily(icmp: "ipv6-icmp", table: "uplink_shaper_lan6", ports: ports)
        for line in output.split(whereSeparator: \.isNewline) {
            var fields = line.split(whereSeparator: \.isWhitespace)[...]
            if let label = fields.first, label.first == "@" {
                guard UInt(label.dropFirst()) != nil else { return false }
                fields = fields.dropFirst()
            }
            let reentry = fields.first == "no"
            if reentry { fields = fields.dropFirst() }
            guard fields.first == "dummynet" else {
                // A child anchor can change packet handling even when all expected rules are present.
                if reentry || fields.first == "dummynet-anchor" || fields.first == "anchor" { return false }
                continue  // tables, macros, counters and tool diagnostics
            }
            guard fields.starts(with: ["dummynet", "out", "quick", "on"]) else { return false }
            fields = fields.dropFirst(4)
            guard let interface = fields.popFirst(), interface == config.interface else { return false }
            switch fields.popFirst() {
            case "inet": guard ipv4.accept(fields, reentry: reentry, config: config) else { return false }
            case "inet6": guard ipv6.accept(fields, reentry: reentry, config: config) else { return false }
            default: return false
            }
        }
        return ipv4.complete && ipv6.complete
    }

    private struct AnchorFamily {
        private let target: String
        private var missingHigh: Set<String>
        private var missingGuard = Set<String>()
        private(set) var complete = false

        init(icmp: String, table: String, ports: Set<Int>) {
            target = "from any to ! <\(table)>"
            missingHigh = ["proto \(icmp) \(target)"]
            for port in ports {
                missingHigh.insert("proto udp \(target) port = \(port)")
                missingHigh.insert("proto tcp \(target) port = \(port)")
            }
        }

        mutating func accept(_ fields: ArraySlice<Substring>, reentry: Bool, config: UplinkShaperConfig) -> Bool {
            guard !complete else { return false }
            var selector = fields
            let queue: Int?
            if reentry {
                queue = nil
            } else {
                guard let value = selector.popLast(), let id = Int(value), selector.popLast() == "queue" else { return false }
                queue = id
            }
            // Verbose output appends the table's address count, including :0
            // in parse-only mode. Normalize only this optional numeric suffix.
            let body = selector.joined(separator: " ").replacing(/:[0-9]+>/, with: ">")
            if reentry { return missingGuard.remove(body) != nil }
            if queue == config.bulkQueueId {
                complete = body == target && missingHigh.isEmpty && missingGuard.isEmpty
                return complete
            }
            guard queue == config.highQueueId, missingHigh.remove(body) != nil else { return false }
            missingGuard.insert(body)
            return true
        }
    }

    static func mtu(_ output: String) -> Int? {
        guard let header = output.split(whereSeparator: \.isNewline).first else { return nil }
        let fields = header.split(whereSeparator: \.isWhitespace)
        guard let index = fields.firstIndex(of: "mtu"), index + 1 < fields.count,
            let value = Int(fields[index + 1]), (1...65535).contains(value)
        else { return nil }
        return value
    }

    struct Service {
        let name: String
        let wifi: Bool
    }

    static func physicalInterface(primary: [String], activeServices: [Service]) -> String? {
        let active = activeServices.filter { UplinkShaperConfig.isPhysicalInterface($0.name) }
        return primary.first { name in active.contains { $0.name == name } }
            ?? active.first(where: \.wifi)?.name ?? active.first?.name
    }

    struct Pipe {
        let bandwidthMbps: Double?
        let sizeKB: Int?
    }

    struct Queue {
        let pipe: Int
        let weight: Int
        let sizeKB: Int?
        var stats: UplinkShaperQueueStats?
    }

    private static func sizeKB(_ fields: [Substring]) -> Int? {
        guard let index = fields.firstIndex(of: "KB"), index > 0 else { return nil }
        return Int(fields[index - 1])
    }

    static func pipes(_ output: String) -> [Int: Pipe] {
        var result = [Int: Pipe]()
        for line in output.split(whereSeparator: \.isNewline) {
            let fields = line.split(whereSeparator: \.isWhitespace)
            guard let first = fields.first, first.last == ":", let id = Int(first.dropLast()) else { continue }
            var speed: Double?
            if fields.count >= 3, let value = Double(fields[1]), value.isFinite {
                switch fields[2] {
                case "Mbit/s": speed = value
                case "Kbit/s": speed = value / 1000
                case "bit/s": speed = value / 1_000_000
                default: break
                }
            }
            result[id] = Pipe(bandwidthMbps: speed, sizeKB: sizeKB(fields))
        }
        return result
    }

    /// dnctl prints one flow per row. The final five columns are cumulative
    /// packets/bytes, current backlog packets/bytes and drops, for both families.
    static func queues(_ output: String) -> [Int: Queue] {
        var result = [Int: Queue]()
        var current: Int?
        var invalid = Set<Int>()
        for line in output.split(whereSeparator: \.isNewline) {
            let fields = line.split(whereSeparator: \.isWhitespace)
            guard let first = fields.first else { continue }
            if first.last == ":", first.first == "q" || Int(first.dropLast()) != nil {
                current = nil
                guard first.first == "q", let id = Int(first.dropFirst().dropLast()), fields.count >= 5,
                    fields[1] == "weight", let weight = Int(fields[2]), fields[3] == "pipe", let pipe = Int(fields[4])
                else { continue }
                result[id] = Queue(pipe: pipe, weight: weight, sizeKB: sizeKB(fields))
                current = id
                continue
            }
            guard let id = current, !invalid.contains(id), Int(first) != nil else { continue }
            let counts = fields.suffix(5).compactMap { UInt64($0) }
            var stats = result[id]?.stats ?? .init(queueId: id, packets: 0, bytes: 0, drops: 0)
            guard fields.count >= 9, counts.count == 5,
                !stats.packets.addingReportingOverflow(counts[0]).overflow,
                !stats.bytes.addingReportingOverflow(counts[1]).overflow,
                !stats.drops.addingReportingOverflow(counts[4]).overflow
            else {
                invalid.insert(id)
                result[id]?.stats = nil
                continue
            }
            stats.packets += counts[0]
            stats.bytes += counts[1]
            stats.drops += counts[4]
            result[id]?.stats = stats
        }
        return result
    }
}
