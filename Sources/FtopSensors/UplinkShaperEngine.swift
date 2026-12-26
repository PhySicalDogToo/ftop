import Darwin
import Foundation
import FtopCore

/// The privileged journal is written before touching the network. No PF token
/// or user Wi-Fi name is included in the status returned to the app or CLI.
struct ShaperState: Codable {
    static let url = URL(fileURLWithPath: "/var/run/dev.ftop.uplink-shaper.json")
    var pfToken: UInt64?
    let activeInterface: String
    let originalMtu: Int
    var uploadLimitMbps: Double
    var queueSizeKB: Int
    let enableMtuClamp: Bool
    let targetMtu: Int
    let extraHighPrioPorts: [Int]
    let pipeId: Int
    let highQueueId: Int
    let bulkQueueId: Int
    let ownerPid: pid_t

    init(_ config: UplinkShaperConfig, originalMtu: Int, token: UInt64?, ownerPid: pid_t) {
        pfToken = token
        activeInterface = config.interface
        self.originalMtu = originalMtu
        uploadLimitMbps = config.uploadLimitMbps
        queueSizeKB = config.queueKilobytes
        enableMtuClamp = config.enableMtuClamp
        targetMtu = config.targetMtu
        extraHighPrioPorts = config.extraHighPrioPorts
        pipeId = config.pipeId
        highQueueId = config.highQueueId
        bulkQueueId = config.bulkQueueId
        self.ownerPid = ownerPid
    }

    var config: UplinkShaperConfig {
        .init(
            interface: activeInterface, uploadLimitMbps: uploadLimitMbps, enableMtuClamp: enableMtuClamp, targetMtu: targetMtu,
            extraHighPrioPorts: extraHighPrioPorts, pipeId: pipeId, highQueueId: highQueueId, bulkQueueId: bulkQueueId)
    }

    var status: UplinkShaperStatus {
        .init(
            activeInterface: activeInterface, uploadLimitMbps: uploadLimitMbps, queueSizeKB: queueSizeKB,
            originalMtu: originalMtu, pfTokenPresent: pfToken != nil)
    }

    static func load(from file: URL = url) throws -> ShaperState? {
        let data: Data
        do { data = try Data(contentsOf: file) } catch CocoaError.fileReadNoSuchFile { return nil }
        guard let state = try? JSONDecoder().decode(Self.self, from: data),
            UplinkShaperConfig.isPhysicalInterface(state.activeInterface), state.ownerPid > 1, state.pfToken != 0,
            // Validate the legacy exception without changing the IDs needed to delete the old objects.
            (1...65535).contains(state.originalMtu), let config = try? state.config.migratingLegacyPipe.validated(),
            state.queueSizeKB == config.queueKilobytes
        else { throw UplinkShaperError.invalidState }
        return state
    }

    func save(to file: URL) throws {
        try JSONEncoder().encode(self).write(to: file, options: .atomic)
    }
}

/// Used only by the non-setuid worker. A session holds an exclusive lock and
/// executes one request at a time. Tests substitute both commands and journal.
struct ShaperEngine {
    private static let anchor = ["-a", "com.apple/dev.ftop.uplink-shaper"]
    let parent: pid_t
    var file = ShaperState.url
    var run: ShaperRunner = ShaperTools.run
    var isAlive: (pid_t) -> Bool = { kill($0, 0) == 0 || errno == EPERM }
    var readSnapshot: () throws -> ShaperDummynetSnapshot? = { nil }
    var persist: (ShaperState, URL) throws -> Void = { try $0.save(to: $1) }

    func execute(_ request: ShaperRequest) throws -> UplinkShaperStatus {
        guard (request.config != nil) == (request.command == .enable),
            (request.uploadLimitMbps != nil) == (request.command == .updateBandwidth)
        else { throw UplinkShaperError.worker("Invalid shaper request.") }
        let saved = try ShaperState.load(from: file)
        if let saved, saved.ownerPid != parent, isAlive(saved.ownerPid) { throw UplinkShaperError.sessionBusy }
        switch request.command {
        case .enable:
            guard let config = try request.config?.validated(), UplinkShaperConfig.isPhysicalInterface(config.interface)
            else { throw UplinkShaperValidationError.interface }
            return try enable(config, previous: saved)
        case .updateBandwidth:
            guard let saved, saved.ownerPid == parent, saved.pfToken != nil, let rate = request.uploadLimitMbps else { throw UplinkShaperError.inactive }
            return try update(saved, rate: rate)
        case .disable, .shutdown:
            if let saved { try cleanup(saved) }
            return .init()
        case .status, .reconcile:
            guard let saved else { return .init() }
            if request.command == .reconcile && !isAlive(saved.ownerPid) {
                try cleanup(saved)
                return .init()
            }
            let result = try inspect(saved)
            if request.command == .reconcile && !result.enabled {
                try cleanup(saved)
                return .init()
            }
            return result
        }
    }

    /// Also used on EOF, NOTE_EXIT and failures while writing replies.
    func restoreOnExit() throws {
        if let saved = try ShaperState.load(from: file), saved.ownerPid == parent { try cleanup(saved) }
    }

    @discardableResult
    private func checked(_ tool: ShaperTool, _ args: [String], input: String? = nil) throws -> String {
        let result = try run(tool, args, input)
        guard result.succeeded else {
            throw UplinkShaperError.worker("The system rejected the \(tool.rawValue) operation.")
        }
        return result.output
    }

    private func tokenActive(_ state: ShaperState) throws -> Bool {
        guard let token = state.pfToken else { return false }
        let output = try checked(.pf, ["-s", "References"])
        if output.contains("No pf_enabled references") || output.contains("No pf starter references") { return false }
        // If pfctl changes its output format, fail closed. A parse failure must
        // never be interpreted as permission to acquire a second reference.
        guard let tokens = UplinkShaperParsing.referenceTokens(output) else {
            throw UplinkShaperError.worker("Could not verify the saved PF reference.")
        }
        return tokens.contains(token)
    }

    private func dummynet() throws -> ShaperDummynetSnapshot {
        let pipes = try checked(.dn, ["pipe", "show"])
        let queues = try checked(.dn, ["queue", "show"])
        // On macOS 27 dnctl skips eight extra bytes per populated flow. This can
        // hide *any* later object, including a foreign ID during preflight.
        if pipes.contains(/\b[1-9][0-9]* queues\b/) || queues.contains(/\b[1-9][0-9]* queues\b/),
            let snapshot = try readSnapshot()
        {
            return snapshot
        }
        return .init(pipes: UplinkShaperParsing.pipes(pipes), queues: UplinkShaperParsing.queues(queues))
    }

    private func inspect(_ state: ShaperState) throws -> UplinkShaperStatus {
        var status = state.status
        let rules = try checked(.pf, Self.anchor + ["-s", "dummynet"])
        status.pfAnchorActive = UplinkShaperParsing.anchorActive(rules, config: state.config)
        status.pfTokenPresent = try tokenActive(state)
        let snapshot = try dummynet()
        let pipe = snapshot.pipes[state.pipeId]
        let high = snapshot.queues[state.highQueueId]
        let bulk = snapshot.queues[state.bulkQueueId]
        status.highQueueStats = high?.stats
        status.bulkQueueStats = bulk?.stats
        status.currentMtu = try? UplinkShaperParsing.mtu(checked(.interface, [state.activeInterface]))
        status.uploadLimitMbps = pipe?.bandwidthMbps
        status.queueSizeKB = bulk?.sizeKB
        let reportedKbps = pipe?.bandwidthMbps.flatMap { Int(exactly: ($0 * 1000).rounded()) }
        var failures = [String]()
        if !status.pfAnchorActive { failures.append("pf-anchor") }
        if !status.pfTokenPresent { failures.append("pf-token") }
        if reportedKbps != state.config.bandwidthKbps || pipe?.sizeKB != state.queueSizeKB { failures.append("pipe") }
        if high?.sizeKB != 16 || high?.pipe != state.pipeId || high?.weight != 100 { failures.append("high-queue") }
        if bulk?.sizeKB != state.queueSizeKB || bulk?.pipe != state.pipeId || bulk?.weight != 10 { failures.append("bulk-queue") }
        if status.currentMtu == nil || (state.enableMtuClamp && status.currentMtu != state.targetMtu) { failures.append("mtu") }
        status.enabled = failures.isEmpty
        status.phase = status.enabled ? .active : .blocked
        if !status.enabled { status.message = "The kernel shaper state is incomplete (missing or mismatched: \(failures.joined(separator: ", ")))." }
        return status
    }

    private func checkAvailability(_ config: UplinkShaperConfig, previous: ShaperState?) throws {
        let snapshot = try dummynet()
        let owned = [previous?.highQueueId, previous?.bulkQueueId].compactMap { $0 }
        guard snapshot.pipes[config.pipeId] == nil || previous?.pipeId == config.pipeId,
            [config.highQueueId, config.bulkQueueId].allSatisfy({ id in
                guard let queue = snapshot.queues[id] else { return true }
                return owned.contains(id) && queue.pipe == previous?.pipeId
            })
        else { throw UplinkShaperError.worker("The requested dummynet IDs are already in use.") }
    }

    private func enable(_ config: UplinkShaperConfig, previous: ShaperState?) throws -> UplinkShaperStatus {
        let rules = try UplinkShaperRules.pfRules(
            interface: config.interface, extraHighPrioPorts: config.extraHighPrioPorts, highQueueId: config.highQueueId,
            bulkQueueId: config.bulkQueueId, pipeId: config.pipeId)
        try checked(.pf, Self.anchor + ["-n", "-f", "-"], input: rules)
        try checkAvailability(config, previous: previous)
        guard let current = try UplinkShaperParsing.mtu(checked(.interface, [config.interface])) else { throw UplinkShaperError.noInterface }
        var original = current
        var token: UInt64?
        if let previous {
            if try tokenActive(previous) { token = previous.pfToken }
            if previous.activeInterface == config.interface { original = previous.originalMtu }
            if previous.enableMtuClamp && (previous.activeInterface != config.interface || !config.enableMtuClamp) {
                try restoreMtu(previous)
            }
            if previous.pipeId != config.pipeId || previous.highQueueId != config.highQueueId || previous.bulkQueueId != config.bulkQueueId {
                try deleteObjects(previous)
            }
        }

        var state = ShaperState(config, originalMtu: original, token: token, ownerPid: parent)
        try persist(state, file)
        do {
            try configure(config)
            try checked(.pf, Self.anchor + ["-f", "-"], input: rules)
            if token == nil {
                guard let acquired = try UplinkShaperParsing.pfToken(checked(.pf, ["-E"])) else {
                    throw UplinkShaperError.worker("PF did not return an enable token.")
                }
                state.pfToken = acquired
                try persist(state, file)
            }
            if config.enableMtuClamp && current != config.targetMtu {
                try checked(.interface, [config.interface, "mtu", String(config.targetMtu)])
            }
            let status = try inspect(state)
            guard status.enabled else { throw UplinkShaperError.worker(status.message) }
            return status
        } catch {
            try cleanup(state)
            throw error
        }
    }

    private func configure(_ config: UplinkShaperConfig) throws {
        let pipe = String(config.pipeId)
        let size = "\(config.queueKilobytes)Kbytes"
        try checked(.dn, ["pipe", pipe, "config", "bw", "\(config.bandwidthKbps)Kbit/s", "queue", size])
        try checked(.dn, ["queue", String(config.highQueueId), "config", "pipe", pipe, "weight", "100", "queue", "16Kbytes"])
        try checked(.dn, ["queue", String(config.bulkQueueId), "config", "pipe", pipe, "weight", "10", "queue", size])
    }

    /// Inspect without reloading PF or changing MTU. Commit the atomic journal
    /// last so any verification or write failure leaves the old recovery data.
    private func update(_ previous: ShaperState, rate: Double) throws -> UplinkShaperStatus {
        var config = previous.config
        config.uploadLimitMbps = rate
        _ = try config.validated()
        let state = ShaperState(config, originalMtu: previous.originalMtu, token: previous.pfToken, ownerPid: parent)
        do {
            try configure(config)
            let status = try inspect(state)
            guard status.enabled else { throw UplinkShaperError.worker(status.message) }
            try persist(state, file)
            return status
        } catch {
            do { try configure(previous.config) } catch let rollback {
                throw UplinkShaperError.worker("\(error.localizedDescription) Rollback failed. \(rollback.localizedDescription)")
            }
            throw error
        }
    }

    private func restoreMtu(_ state: ShaperState) throws {
        guard state.enableMtuClamp else { return }
        try checked(.interface, [state.activeInterface, "mtu", String(state.originalMtu)])
    }

    private func deleteObjects(_ state: ShaperState) throws {
        let ids = [state.highQueueId, state.bulkQueueId]
        let removedQueues = try? checked(.dn, ["-q", "queue", "delete"] + ids.map(String.init))
        let removedPipe = try? checked(.dn, ["-q", "pipe", "delete", String(state.pipeId)])
        // Missing objects after a partial setup are already clean. Any objects
        // still present after a failed delete need another recovery attempt.
        if removedQueues == nil || removedPipe == nil {
            let snapshot = try dummynet()
            guard snapshot.pipes[state.pipeId] == nil, ids.allSatisfy({ snapshot.queues[$0] == nil }) else {
                throw UplinkShaperError.worker("Could not remove all shaper queues.")
            }
        }
    }

    private func cleanup(_ state: ShaperState) throws {
        var failures = [String]()
        func attempt(_ body: () throws -> Void) {
            do { try body() } catch { failures.append(error.localizedDescription) }
        }
        attempt { try checked(.pf, Self.anchor + ["-F", "all"]) }
        attempt { try deleteObjects(state) }
        attempt {
            if let token = state.pfToken {
                let released = try run(.pf, ["-X", String(token)], nil)
                if !released.succeeded, try tokenActive(state) { throw UplinkShaperError.worker("Could not release the PF reference.") }
            }
        }
        attempt { try restoreMtu(state) }
        guard failures.isEmpty else { throw UplinkShaperError.worker("Cleanup incomplete. " + failures.joined(separator: " ")) }
        try FileManager.default.removeItem(at: file)
    }
}
