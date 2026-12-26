import Foundation
import FtopCore
import SystemConfiguration

public enum UplinkShaperError: LocalizedError, Equatable, Sendable {
    case authorizationCancelled, authorizationFailed, workerUnavailable, transport, noInterface, inactive, invalidState, sessionBusy
    case grantUnavailable, invalidGrantRule
    case worker(String)

    public var errorDescription: String? {
        switch self {
        case .authorizationCancelled: "Uplink shaper authorization was cancelled."
        case .authorizationFailed: "Could not authorize the uplink shaper."
        case .grantUnavailable: "The restricted shaper grant could not be verified or applied. Check the installation and sudoers permissions."
        case .invalidGrantRule: "The restricted shaper rule could not be validated with visudo or installed."
        case .workerUnavailable: "The bundled uplink shaper worker is unavailable."
        case .transport: "The uplink shaper connection failed."
        case .noInterface: "No active physical network interface was found."
        case .inactive: "The uplink shaper is not running."
        case .invalidState: "The saved system shaper state is invalid. No changes were made."
        case .sessionBusy: "Another shaper session is already running."
        case .worker(let message): message
        }
    }
}

public protocol UplinkShaperBackend: Sendable {
    var canAutoAuthenticateWithBiometrics: Bool { get async }
    func biometricGrantStatus() async -> UplinkShaperBiometricGrantStatus
    func revokeBiometricGrant() async throws
    func setArmed(_ armed: Bool, biometricsOnly: Bool) async throws -> UplinkShaperStatus
    func enable(_ config: UplinkShaperConfig) async throws -> UplinkShaperStatus
    func updateBandwidth(_ uploadLimitMbps: Double) async throws -> UplinkShaperStatus
    func disable() async throws -> UplinkShaperStatus
    func status() async throws -> UplinkShaperStatus
    func reconcile() async throws -> UplinkShaperStatus
    func shutdown() async throws
}

extension UplinkShaperBackend {
    public var canAutoAuthenticateWithBiometrics: Bool { get async { false } }

    public func setArmed(_ armed: Bool) async throws -> UplinkShaperStatus {
        try await setArmed(armed, biometricsOnly: false)
    }

    public var isBiometricGrantInstalled: Bool {
        get async { await biometricGrantStatus() == .ready }
    }
}

struct ShaperRequest: Codable, Sendable, Equatable {
    enum Command: String, Codable { case enable, updateBandwidth, disable, status, reconcile, shutdown }
    var command: Command
    var config: UplinkShaperConfig?
    var uploadLimitMbps: Double?
}

struct ShaperReply: Codable {
    var status: UplinkShaperStatus?
    var error: String?
}

protocol ShaperTransport: AnyObject, Sendable {
    func send(_ request: ShaperRequest) throws -> UplinkShaperStatus
    func closeConnection()
}

/// Authorization may suspend. Only one opening task is allowed, and every
/// request/reply pair remains synchronous on this actor.
public actor UplinkShaperSessionBackend: UplinkShaperBackend {
    private var session: (any ShaperTransport)?
    private var armed = false
    private var active = false
    private var opening: Task<any ShaperTransport, Error>?
    private let start: @Sendable (Bool) async throws -> any ShaperTransport
    private let authorization: ShaperAuthorization
    private let resolve: @Sendable () -> String?
    private let hasState: @Sendable () -> Bool

    public init() {
        let authorization = ShaperAuthorization()
        self.authorization = authorization
        start = { try await ShaperSocketSession.start(authorization: authorization, biometricsOnly: $0) }
        resolve = UplinkShaperInspector.physicalInterface
        hasState = { FileManager.default.fileExists(atPath: ShaperState.url.path) }
    }

    init(
        start: @escaping @Sendable (Bool) async throws -> any ShaperTransport,
        resolve: @escaping @Sendable () -> String?, hasState: @escaping @Sendable () -> Bool,
        authorization: ShaperAuthorization = .init()
    ) {
        self.authorization = authorization
        self.start = start
        self.resolve = resolve
        self.hasState = hasState
    }

    public func biometricGrantStatus() -> UplinkShaperBiometricGrantStatus { authorization.status() }
    public var canAutoAuthenticateWithBiometrics: Bool { authorization.canAutoAuthenticateWithBiometrics }

    public func revokeBiometricGrant() throws {
        guard opening == nil else { throw UplinkShaperError.sessionBusy }
        try shutdown()
        guard authorization.status() != .notInstalled else { return }
        try authorization.revoke()
    }

    private func ensureSession(biometricsOnly: Bool = false) async throws {
        if session != nil { return }
        guard opening == nil else { throw UplinkShaperError.sessionBusy }
        let task = Task.detached(priority: .userInitiated) { [start] in try await start(biometricsOnly) }
        opening = task
        defer { opening = nil }
        let opened = try await withTaskCancellationHandler {
            try await task.value
        } onCancel: {
            task.cancel()
        }
        guard !task.isCancelled else {
            opened.closeConnection()
            throw UplinkShaperError.authorizationCancelled
        }
        session = opened
    }

    @discardableResult
    public func setArmed(_ armed: Bool, biometricsOnly: Bool) async throws -> UplinkShaperStatus {
        if armed {
            try await ensureSession(biometricsOnly: biometricsOnly)
            let result = try perform(.init(command: .reconcile))
            self.armed = true
            return presenting(result)
        }
        self.armed = false
        if !active {
            try shutdown()
            return .init()
        }
        return try status()
    }

    public func enable(_ config: UplinkShaperConfig) async throws -> UplinkShaperStatus {
        var config = try config.validated()
        if config.interface == "auto" {
            guard let interface = resolve(), UplinkShaperConfig.isPhysicalInterface(interface) else { throw UplinkShaperError.noInterface }
            config.interface = interface
        }
        try await ensureSession(biometricsOnly: armed)
        return try perform(.init(command: .enable, config: config))
    }

    public func updateBandwidth(_ uploadLimitMbps: Double) throws -> UplinkShaperStatus {
        _ = try UplinkShaperConfig(uploadLimitMbps: uploadLimitMbps).validated()
        guard session != nil, active else { throw UplinkShaperError.inactive }
        return try perform(.init(command: .updateBandwidth, uploadLimitMbps: uploadLimitMbps))
    }

    public func disable() async throws -> UplinkShaperStatus {
        opening?.cancel()
        guard session != nil || hasState() else { return presenting(.init()) }
        try await ensureSession(biometricsOnly: armed)
        let result = try perform(.init(command: .disable))
        if !armed { try shutdown() }
        return presenting(result)
    }

    /// Passive polling and initial inspection never launch an administrator dialog.
    public func status() throws -> UplinkShaperStatus {
        guard session != nil else { return UplinkShaperInspector.readReadOnlyStatus() }
        return presenting(try perform(.init(command: .status)))
    }

    public func reconcile() async throws -> UplinkShaperStatus {
        guard session != nil || hasState() else { return .init() }
        try await ensureSession()
        let result = try perform(.init(command: .reconcile))
        if !armed && !active { try shutdown() }
        return presenting(result)
    }

    public func shutdown() throws {
        opening?.cancel()
        armed = false
        defer { disconnect() }
        if session != nil { _ = try perform(.init(command: .shutdown)) }
    }

    private func disconnect() {
        session?.closeConnection()
        session = nil
        active = false
    }

    private func perform(_ request: ShaperRequest) throws -> UplinkShaperStatus {
        guard let session else { throw UplinkShaperError.transport }
        do {
            let status = try session.send(request)
            active = status.enabled
            return status
        } catch UplinkShaperError.worker(let message) {
            // A rejected preflight can leave the old session active, whereas
            // a failed setup rolls it back. Re-read before deciding to close.
            if request.command == .enable && active {
                active = (try? session.send(.init(command: .status)))?.enabled == true
            }
            if !armed && !active { disconnect() }
            throw UplinkShaperError.worker(message)
        } catch {
            disconnect()
            throw error
        }
    }

    private func presenting(_ status: UplinkShaperStatus) -> UplinkShaperStatus {
        var value = status
        if armed && value.phase == .off { value.phase = .waiting }
        return value
    }
}

public enum UplinkShaperInspector {
    /// Read active service addresses in the current service order. A tunnel may
    /// own the global default while Wi-Fi still carries the outer connection.
    public static func physicalInterface() -> String? {
        guard let store = SCDynamicStoreCreate(nil, "dev.ftop.shaper" as CFString, nil, nil) else { return nil }
        let keys = ["State:/Network/Global/IPv4", "State:/Network/Global/IPv6", "Setup:/Network/Global/IPv4"]
        let patterns = ["State:/Network/Service/[^/]+/IPv[46]", "Setup:/Network/Service/[^/]+/Interface"]
        guard let records = SCDynamicStoreCopyMultiple(store, keys as CFArray, patterns as CFArray) as? [String: [String: Any]] else { return nil }
        let primary = keys.prefix(2).compactMap { records[$0]?["PrimaryInterface"] as? String }
        let order = records[keys[2]]?["ServiceOrder"] as? [String] ?? []
        let all = records.keys.compactMap { key -> String? in
            let parts = key.split(separator: "/")
            return parts.count == 5 && parts[4] == "Interface" ? String(parts[3]) : nil
        }
        let services = (order + all.filter { !order.contains($0) }.sorted()).compactMap { id -> UplinkShaperParsing.Service? in
            guard let info = records["Setup:/Network/Service/\(id)/Interface"],
                let type = info["Type"] as? String, ["Ethernet", "IEEE80211"].contains(type),
                let name = info["DeviceName"] as? String
            else { return nil }
            let available = ["IPv4", "IPv6"].contains { family in
                guard let state = records["State:/Network/Service/\(id)/\(family)"],
                    let addresses = state["Addresses"] as? [String], state["InterfaceName"] as? String == name
                else { return false }
                return addresses.contains { !$0.hasPrefix("fe80:") && !$0.hasPrefix("169.254.") }
            }
            return available ? .init(name: name, wifi: type == "IEEE80211") : nil
        }
        return UplinkShaperParsing.physicalInterface(primary: primary, activeServices: services)
    }

    public static func readReadOnlyStatus() -> UplinkShaperStatus {
        var result = UplinkShaperStatus()
        do {
            if let state = try ShaperState.load() {
                result = state.status
                result.phase = .unavailable
                result.message = "Saved session only. Kernel rules have not been verified."
            }
        } catch {
            result.phase = .unavailable
            result.message = "A session file exists but its contents are unavailable."
        }
        if let name = result.activeInterface ?? physicalInterface(),
            let reading = try? ShaperTools.run(.interface, [name]), reading.succeeded
        {
            result.currentMtu = UplinkShaperParsing.mtu(reading.output)
        }
        return result
    }
}
