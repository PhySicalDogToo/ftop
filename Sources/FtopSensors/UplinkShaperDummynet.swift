import Darwin
import Foundation
import FtopCore

/// The macOS 27 arm64 kernel reserves 184 bytes per flow but packs each flow
/// into 176 bytes. dnctl advances 184 and can stop before the next queue.
/// See docs/evidence/2026-12-25-hotspot-uplink-shaper/dev31.md.
struct ShaperDummynetSnapshot {
    var pipes: [Int: UplinkShaperParsing.Pipe] = [:]
    var queues: [Int: UplinkShaperParsing.Queue] = [:]

    /// Only the privileged worker supplies this reader. Use dnctl's public GET
    /// option on a short-lived socket. No datagrams or socket writes are needed.
    static func readIfSupported() throws -> Self? {
        #if arch(arm64)
            guard ProcessInfo.processInfo.operatingSystemVersion.majorVersion == 27 else { return nil }
            let failure = UplinkShaperError.worker("Could not verify the dummynet pipe and queue listing.")
            let fd = socket(AF_INET, SOCK_RAW, IPPROTO_RAW)
            guard fd >= 0 else { throw failure }
            defer { close(fd) }
            var capacity = 16384
            while capacity <= 8 * 1024 * 1024 {
                var data = Data(count: capacity)
                var length = socklen_t(capacity)
                let result = data.withUnsafeMutableBytes {
                    getsockopt(fd, IPPROTO_IP, IP_DUMMYNET_GET, $0.baseAddress, &length)
                }
                guard result == 0 else { throw failure }
                if length < capacity {
                    data.count = Int(length)
                    guard let snapshot = decode(data) else { throw failure }
                    return snapshot
                }
                capacity *= 2
            }
            throw failure
        #else
            return nil
        #endif
    }

    /// Reject unknown layouts and partial records. Never scan for a marker in
    /// a flow payload or infer the presence of a queue from its PF rule.
    static func decode(_ data: Data) -> Self? {
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) -> Self? in
            func u16(_ position: Int) -> Int { Int(bytes.loadUnaligned(fromByteOffset: position, as: UInt16.self)) }
            func u32(_ position: Int) -> Int { Int(bytes.loadUnaligned(fromByteOffset: position, as: UInt32.self)) }
            func u64(_ position: Int) -> UInt64 { bytes.loadUnaligned(fromByteOffset: position, as: UInt64.self) }

            let pipeBytes = 352, queueBytes = 184, flowBytes = 176, reservedPerFlow = 184
            var result = Self()
            var offset = 0
            var end = bytes.count
            while offset < end {
                guard end - offset >= queueBytes else { return nil }
                let marker = u64(offset)
                let isPipe = marker == 0x4000
                let header = isPipe ? pipeBytes : queueBytes
                guard (isPipe || marker == 0x8000), header <= end - offset else { return nil }
                let set = offset + header - queueBytes
                let count = u32(set + 0x64)
                let first = offset + header
                guard count <= (end - first) / reservedPerFlow else { return nil }
                end -= count * (reservedPerFlow - flowBytes)
                let size = u32(set + 0x20)
                let kb = u16(set + 0x0a) & 8 != 0 && size.isMultiple(of: 1024) ? size / 1024 : nil
                if isPipe {
                    let id = u32(offset + 8)
                    guard id > 0, result.pipes[id] == nil, result.queues.isEmpty else { return nil }
                    let rate = u32(offset + 0x0c)
                    result.pipes[id] = .init(bandwidthMbps: rate == 0 ? nil : Double(rate) / 1_000_000, sizeKB: kb)
                } else {
                    let id = u16(set + 8)
                    guard id > 0, result.queues[id] == nil else { return nil }
                    var stats = UplinkShaperQueueStats(queueId: id, packets: 0, bytes: 0, drops: 0)
                    for index in 0..<count {
                        let flow = first + index * flowBytes
                        let packets = stats.packets.addingReportingOverflow(u64(flow + 0x60))
                        let bytes = stats.bytes.addingReportingOverflow(u64(flow + 0x68))
                        let drops = stats.drops.addingReportingOverflow(UInt64(u32(flow + 0x70)))
                        guard !packets.overflow, !bytes.overflow, !drops.overflow else { return nil }
                        stats.packets = packets.partialValue
                        stats.bytes = bytes.partialValue
                        stats.drops = drops.partialValue
                    }
                    result.queues[id] = .init(pipe: u16(set + 0x18), weight: u32(set + 0x1c), sizeKB: kb, stats: count == 0 ? nil : stats)
                }
                offset = first + count * flowBytes
            }
            guard bytes[end...].allSatisfy({ $0 == 0 }) else { return nil }
            return result
        }
    }
}
