import CFtopSys
import Darwin
import Foundation
import FtopCore
import IOKit

struct ProcessGPUCounter: Sendable, Equatable {
    var clientID: UInt64
    var pid: Int32
    var uniqueID: UInt64
    var name: String
    /// Each independently reported cumulative execution counter, in nanoseconds.
    var times: [UInt64]
}

struct ProcessGPUIdentity: Hashable, Sendable {
    var pid: Int32
    var uniqueID: UInt64
}

struct ProcessGPURate: Sendable {
    var identity: ProcessGPUIdentity
    var name: String
    var percent: Double
}

enum ProcessGPUReadResult {
    case counters([ProcessGPUCounter])
    case unavailable(String)
}

/// Difference stable client counters before adding clients or folding apps. A
/// disappearing client can never subtract its lifetime total from another one.
struct ProcessGPURates {
    private var previous: [UInt64: ProcessGPUCounter] = [:]
    private var timestamp: TimeInterval?
    private var owners: [UInt64: ProcessGPUIdentity] = [:]

    mutating func reset() { previous = [:]; timestamp = nil; owners = [:] }

    mutating func consume(_ counters: [ProcessGPUCounter], now: TimeInterval) -> [ProcessGPURate]? {
        guard counters.count <= 4096, now.isFinite,
            counters.allSatisfy({ $0.clientID > 0 && $0.pid > 0 && $0.uniqueID > 0 && !$0.times.isEmpty && $0.times.count <= 256 }),
            Set(counters.map(\.clientID)).count == counters.count
        else { reset(); return nil }
        let old = previous
        let oldTime = timestamp
        previous = Dictionary(uniqueKeysWithValues: counters.map { ($0.clientID, $0) })
        timestamp = now
        guard let oldTime, now > oldTime, now - oldTime <= 30 else {
            owners = Dictionary(
                uniqueKeysWithValues: counters.map {
                    ($0.clientID, ProcessGPUIdentity(pid: $0.pid, uniqueID: $0.uniqueID))
                })
            return nil
        }
        let seconds = now - oldTime
        var totals: [ProcessGPUIdentity: (name: String, nanoseconds: Double)] = [:]
        var incomplete = Set<ProcessGPUIdentity>()
        let present = Set(counters.map(\.clientID))
        owners = owners.filter { present.contains($0.key) }
        for previous in old.values where !present.contains(previous.clientID) {
            incomplete.insert(ProcessGPUIdentity(pid: previous.pid, uniqueID: previous.uniqueID))
        }
        for counter in counters {
            let identity = ProcessGPUIdentity(pid: counter.pid, uniqueID: counter.uniqueID)
            if let owner = owners[counter.clientID], owner != identity {
                // A registry client cannot migrate to a new process incarnation.
                // Never retag a lingering old client after PID reuse.
                incomplete.insert(identity)
                continue
            }
            owners[counter.clientID] = identity
            guard let before = old[counter.clientID], before.pid == counter.pid,
                before.uniqueID == counter.uniqueID, before.times.count == counter.times.count,
                zip(counter.times, before.times).allSatisfy({ $0.0 >= $0.1 })
            else { incomplete.insert(identity); continue }
            let delta = zip(counter.times, before.times).reduce(0.0) { $0 + Double($1.0 - $1.1) }
            let existing = totals[identity]?.nanoseconds ?? 0
            guard delta.isFinite, (existing + delta).isFinite else { incomplete.insert(identity); continue }
            totals[identity] = (counter.name, existing + delta)
        }
        return totals.compactMap { identity, value in
            guard !incomplete.contains(identity) else { return nil }
            let percent = value.nanoseconds / (seconds * 1_000_000_000) * 100
            guard percent.isFinite, percent >= 0 else { return nil }
            return ProcessGPURate(identity: identity, name: value.name, percent: percent)
        }
    }
}

/// Public IOKit reads of driver-owned registry properties. The property schema is
/// undocumented and can change; absence or an unfamiliar format is unavailable.
/// AppUsage has no stable per-record identifier. Changed lengths or counter
/// regressions therefore reset the whole client's baseline instead of guessing.
final class NativeProcessGPUReader {
    private var acceleratorIDs = Set<UInt64>()
    private var observedUsableCounter = false
    private var clientOwners: [UInt64: ProcessGPUIdentity] = [:]

    func read() -> ProcessGPUReadResult {
        var services: io_iterator_t = 0
        guard IOServiceGetMatchingServices(kIOMainPortDefault, IOServiceMatching("IOAccelerator"), &services) == KERN_SUCCESS else {
            return .unavailable("macOS did not provide the graphics driver registry")
        }
        defer { IOObjectRelease(services) }
        var counters: [ProcessGPUCounter] = []
        var drivers = Set<UInt64>()
        var positive = false
        var clients = 0
        var visited = 0
        var identities: [Int32: UInt64] = [:]
        var presentClients = Set<UInt64>()
        while true {
            let driver = IOIteratorNext(services)
            if driver == 0 { break }
            defer { IOObjectRelease(driver) }
            var driverID: UInt64 = 0
            guard IORegistryEntryGetRegistryEntryID(driver, &driverID) == KERN_SUCCESS else { continue }
            drivers.insert(driverID)
            var descendants: io_iterator_t = 0
            // User clients need not register as services. Service matching on
            // AGXDeviceUserClient alone would silently return no counters.
            guard IORegistryEntryCreateIterator(driver, kIOServicePlane, IOOptionBits(kIORegistryIterateRecursively), &descendants) == KERN_SUCCESS else {
                return .unavailable("macOS did not provide graphics client counters")
            }
            defer { IOObjectRelease(descendants) }
            while true {
                let entry = IOIteratorNext(descendants)
                if entry == 0 { break }
                defer { IOObjectRelease(entry) }
                visited += 1
                guard visited <= 8192 else { return .unavailable("The graphics client registry exceeded its sampling limit") }
                guard IOObjectConformsTo(entry, "AGXDeviceUserClient") != 0 else { continue }
                clients += 1
                var clientID: UInt64 = 0
                guard IORegistryEntryGetRegistryEntryID(entry, &clientID) == KERN_SUCCESS else { continue }
                guard presentClients.insert(clientID).inserted else { continue }
                var properties: Unmanaged<CFMutableDictionary>?
                guard IORegistryEntryCreateCFProperties(entry, &properties, kCFAllocatorDefault, 0) == KERN_SUCCESS,
                    let values = properties?.takeRetainedValue() as? [String: Any]
                else { continue }  // A client may close during this one read.
                guard let creator = Self.creator(values["IOUserClientCreator"] as? String) else { continue }
                let times: [UInt64]
                switch Self.times(values) {
                case .none: continue  // No execution counters have been reported.
                case .invalid: return .unavailable("The graphics driver GPU counter format is unavailable")
                case .values(let reported): times = reported
                }
                positive = positive || times.contains { $0 > 0 }
                let identity = identities[creator.pid] ?? Self.processIdentity(creator.pid)
                identities[creator.pid] = identity
                guard identity > 0 else { continue }
                let owner = ProcessGPUIdentity(pid: creator.pid, uniqueID: identity)
                if let original = clientOwners[clientID], original != owner { continue }
                // A failed/incomplete traversal must retain original ownership
                // proofs. Bound that retained state without forgetting owners and
                // accidentally assigning a lingering client to a reused PID.
                guard clientOwners[clientID] != nil || clientOwners.count < 8192 else {
                    return .unavailable("The GPU process identity cache reached its safety limit; restart Ftop to retry")
                }
                clientOwners[clientID] = owner
                counters.append(ProcessGPUCounter(clientID: clientID, pid: creator.pid, uniqueID: identity, name: creator.name, times: times))
                guard counters.count <= 4096 else { return .unavailable("The graphics client registry exceeded its sampling limit") }
            }
            guard IOIteratorIsValid(descendants) != 0 else { return .unavailable("The graphics client registry changed during sampling") }
        }
        clientOwners = clientOwners.filter { presentClients.contains($0.key) }
        guard !drivers.isEmpty, clients > 0 else { return .unavailable("This graphics driver does not expose per-process GPU execution counters") }
        if drivers != acceleratorIDs {
            acceleratorIDs = drivers
            observedUsableCounter = false
        }
        observedUsableCounter = observedUsableCounter || positive
        guard observedUsableCounter else { return .unavailable("The graphics driver has not reported usable per-process GPU execution counters") }
        guard !counters.isEmpty else { return .unavailable("macOS did not provide readable GPU process identities and counters") }
        return .counters(counters)
    }

    enum CounterValues: Equatable {
        case none, invalid, values([UInt64])
    }

    static func times(_ properties: [String: Any]) -> CounterValues {
        func integer(_ raw: Any?) -> UInt64? {
            guard let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
                !["f", "d"].contains(String(cString: number.objCType)), number.int64Value >= 0
            else { return nil }
            return number.uint64Value
        }
        // Some drivers report a direct total as well as AppUsage. Never add both.
        if let raw = properties["accumulatedGPUTime"] {
            guard let value = integer(raw) else { return .invalid }
            return .values([value])
        }
        guard let raw = properties["AppUsage"] else { return .none }
        guard let records = raw as? [[String: Any]], records.count <= 256 else { return .invalid }
        if records.isEmpty { return .none }
        var values: [UInt64] = []
        for record in records {
            guard let value = integer(record["accumulatedGPUTime"]) else { return .invalid }
            values.append(value)
        }
        return .values(values)
    }

    static func creator(_ value: String?) -> (pid: Int32, name: String)? {
        guard let value, value.hasPrefix("pid "), value.utf8.count <= 1024,
            let separator = value.firstIndex(of: ","), let pid = Int32(value[value.index(value.startIndex, offsetBy: 4)..<separator]), pid > 0
        else { return nil }
        let name = value[value.index(after: separator)...].trimmingCharacters(in: .whitespacesAndNewlines)
        return (pid, name.isEmpty ? "pid \(pid)" : String(name.prefix(128)))
    }

    static func processIdentity(_ pid: Int32) -> UInt64 {
        // Keep one identity namespace for the client's full observed lifetime.
        // A temporarily unreadable kernel identity is unknown, not a different
        // BSD-birth token that would permanently invalidate a still-live owner.
        ftop_process_unique_id(pid)
    }
}

struct ProcessGPUProcessInfo {
    var identity: ProcessGPUIdentity
    var name: String
    var appPath: String?
}

/// Runs only on the existing sampler queue while the GPU ranking is requested.
/// No timer, child process, command, authorization or additional helper is used.
final class ProcessGPUProvider {
    static let note =
        "GPU execution time reported by the graphics driver. Coverage may be incomplete and counters may update late; parallel work can overlap. This is not a share of overall GPU utilization."
    private let readCounters: () -> ProcessGPUReadResult
    private let identify: (ProcessGPUIdentity, String) -> ProcessGPUProcessInfo?
    private let limit: Int
    private var rates = ProcessGPURates()
    private var processMetadata: [ProcessGPUIdentity: ProcessGPUProcessInfo] = [:]
    private var lastRead: TimeInterval?
    private var cachedRows: [ProcessSample] = []
    private var cachedStatus: ProcessGPUStatus = .notCollected

    init(
        readCounters: (() -> ProcessGPUReadResult)? = nil,
        identify: @escaping (ProcessGPUIdentity, String) -> ProcessGPUProcessInfo? = ProcessGPUProvider.processInfo,
        limit: Int = 96
    ) {
        let native = NativeProcessGPUReader()
        self.readCounters = readCounters ?? { native.read() }
        self.identify = identify
        self.limit = max(1, min(96, limit))
    }

    func stop() {
        rates.reset()
        processMetadata = [:]
        lastRead = nil
        cachedRows = []
        cachedStatus = .notCollected
    }

    func sample(base: Reading<ProcessList>, now: TimeInterval) -> Reading<ProcessList> {
        // A network grace-expiry callback can request collect again in one tick.
        // Reuse the completed GPU frame without a second registry traversal.
        if let lastRead, now.isFinite, now >= lastRead, now - lastRead < 0.1 {
            return merged(base)
        }
        lastRead = now
        switch readCounters() {
        case .unavailable(let reason):
            rates.reset(); processMetadata = [:]; cachedRows = []
            cachedStatus = .unavailable(reason)
        case .counters(let counters):
            let identities = Set(counters.map { ProcessGPUIdentity(pid: $0.pid, uniqueID: $0.uniqueID) })
            processMetadata = processMetadata.filter { identities.contains($0.key) }
            guard let values = rates.consume(counters, now: now) else {
                cachedRows = []; cachedStatus = .loading
                return merged(base)
            }
            let percentages = Dictionary(uniqueKeysWithValues: values.map { ($0.identity, $0.percent) })
            let observed = Dictionary(
                counters.map { (ProcessGPUIdentity(pid: $0.pid, uniqueID: $0.uniqueID), $0.name) },
                uniquingKeysWith: { first, _ in first })
            let ordered = observed.keys.sorted {
                $0.pid == $1.pid ? $0.uniqueID < $1.uniqueID : $0.pid < $1.pid
            }
            // Keep identifiable new/reset helpers as unknown members. Omitting
            // one would let folding advertise another helper's known subtotal as
            // the complete app GPU value. Core folds such an app to unknown.
            let rows = ordered.compactMap { identity -> ProcessSample? in
                let info: ProcessGPUProcessInfo
                if let known = processMetadata[identity] {
                    info = known
                } else {
                    guard let found = identify(identity, observed[identity]!), found.identity == identity else { return nil }
                    info = found; processMetadata[identity] = found
                }
                return ProcessSample(
                    pid: identity.pid, name: info.name, cpuPercent: 0, memoryBytes: 0, appPath: info.appPath,
                    usageAvailable: false, gpuPercent: percentages[identity])
            }
            cachedRows = Array(ProcessSample.folded(rows, by: .gpu).prefix(limit))
            if !values.isEmpty, rows.isEmpty {
                cachedStatus = .unavailable("macOS did not provide current GPU process identities")
            } else {
                cachedStatus = !counters.isEmpty && values.isEmpty ? .loading : .available
            }
        }
        return merged(base)
    }

    private func merged(_ base: Reading<ProcessList>) -> Reading<ProcessList> {
        var list = base.value ?? ProcessList(top: [], coversAllUsers: false)
        list.byGPU = cachedRows
        list.gpuStatus = cachedStatus
        list.gpuNote = Self.note
        return .value(list)
    }

    private static func processInfo(_ identity: ProcessGPUIdentity, _ reportedName: String) -> ProcessGPUProcessInfo? {
        guard identity.uniqueID > 0, NativeProcessGPUReader.processIdentity(identity.pid) == identity.uniqueID else { return nil }
        var buffer = [CChar](repeating: 0, count: 4096)
        let length = proc_pidpath(identity.pid, &buffer, UInt32(buffer.count))
        let executable = length > 0 ? buffer.withUnsafeBufferPointer { String(cString: $0.baseAddress!) } : nil
        guard NativeProcessGPUReader.processIdentity(identity.pid) == identity.uniqueID else { return nil }
        return ProcessGPUProcessInfo(identity: identity, name: reportedName, appPath: executable.flatMap(ProcessSample.appPath(ofExecutable:)))
    }
}
