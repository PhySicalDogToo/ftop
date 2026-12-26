import Darwin
import Foundation
import FtopCore
import LocalAuthentication
import Synchronization
import Testing

@testable import FtopSensors

@Suite struct UplinkShaperGrantTests {
    private func profile(username: String = "test.user-1", digest: String = String(repeating: "a", count: 64)) throws -> ShaperGrantIdentity {
        try .init(username: username, uid: 501, workerDigest: digest, panelDigest: String(repeating: "b", count: 40))
    }

    private func metadata(_ mode: mode_t) -> stat {
        var file = stat()
        file.st_mode = S_IFREG | mode
        file.st_nlink = 1
        return file
    }

    @Test func ruleIsOneDigestPinnedCommandWithAnchoredArguments() throws {
        let identity = try profile()
        let rule = identity.rule
        #expect(rule.hasPrefix("\"test.user-1\" ALL=(root) NOPASSWD: NOSETENV: sha256:\(identity.workerDigest) /usr/local/libexec/ftop/ftop-shaper-worker ^--socket "))
        #expect(rule.hasSuffix("/token$\n") && !rule.contains("*"))
        #expect(rule.split(whereSeparator: \.isNewline).count == 1)
        for name in ["", "ALL", "all", "guest ALL", "%wheel", "a,b", "a:b", "b\n", "é", "a\"b", "#501", "a;id", "user/*"] {
            #expect(throws: UplinkShaperError.authorizationFailed) { try profile(username: name) }
        }
        #expect(throws: UplinkShaperError.authorizationFailed) { try profile(digest: String(repeating: "z", count: 64)) }
        let url = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try Data(rule.utf8).write(to: url, options: .withoutOverwriting)
        defer { try? FileManager.default.removeItem(at: url) }
        try GrantTransaction.checkSyntax(url.path)
    }

    @Test func readinessChecksBothArtifactsAndTheActualDigest() throws {
        let identity = try profile()
        let worker = metadata(0o755)
        let rule = metadata(0o440)
        let receipt = identity.receipt(for: rule)
        func status(_ w: stat?, _ r: stat?, _ proof: Data? = nil, hash: String? = nil) -> UplinkShaperBiometricGrantStatus {
            ShaperGrantFiles.status(identity, installed: w, policy: r, receipt: proof) { hash ?? identity.workerDigest }
        }
        #expect(status(nil, nil) == .notInstalled)
        #expect(status(worker, nil) == .needsUpdate)
        #expect(status(nil, rule) == .needsUpdate)
        #expect(status(worker, rule) == .needsUpdate)
        #expect(status(worker, rule, receipt) == .ready)
        #expect(status(worker, rule, receipt, hash: "outdated") == .needsUpdate)
        for mode: mode_t in [0o4755, 0o2755, 0o775, 0o777, 0o750] {
            #expect(status(metadata(mode), rule, receipt) == .needsUpdate)
        }
        var bad = worker
        bad.st_uid = 501
        #expect(status(bad, rule, receipt) == .needsUpdate)
        bad = worker
        bad.st_gid = 20
        #expect(status(bad, rule, receipt) == .needsUpdate)
        bad = worker
        bad.st_mode = S_IFLNK | 0o755
        #expect(status(bad, rule, receipt) == .needsUpdate)
        #expect(status(worker, metadata(0o644), receipt) == .needsUpdate)
        var replaced = rule
        replaced.st_ino = 87
        #expect(status(worker, replaced, receipt) == .needsUpdate)
        let other = try profile(username: "someone")
        #expect(status(worker, rule, other.receipt(for: rule)) == .needsUpdate)
        for value in [UplinkShaperBiometricGrantStatus.ready, .notInstalled, .needsUpdate, .unavailable] {
            #expect(try JSONDecoder().decode(UplinkShaperBiometricGrantStatus.self, from: JSONEncoder().encode(value)) == value)
        }
    }

    @Test func firstEnableAndStaleBinaryUseOneAdminInstallAndStart() async throws {
        let identity = try profile()
        let rule = metadata(0o440)
        let worker = metadata(0o755)
        let stale = ShaperGrantFiles.status(identity, installed: worker, policy: rule, receipt: identity.receipt(for: rule)) { "different" }
        #expect(stale == .needsUpdate)
        for initial in [UplinkShaperBiometricGrantStatus.notInstalled, stale] {
            let trace = GrantTrace()
            let backend = trace.backend(identity, status: initial)
            #expect(await backend.biometricGrantStatus() == initial)
            #expect(!(await backend.isBiometricGrantInstalled))
            #expect(trace.events.isEmpty)
            let result = try await backend.enable(.init())
            #expect(result.enabled)
            #expect(trace.events == ["installAndStart", "enable"])
            #expect(trace.validArguments)
            try await backend.shutdown()
        }
    }

    @Test func strictArmingNeverInstallsOrFallsBackToPassword() async throws {
        let identity = try profile()
        for status: UplinkShaperBiometricGrantStatus in [.notInstalled, .needsUpdate, .unavailable, .ready] {
            let trace = GrantTrace()
            let backend: any UplinkShaperBackend = trace.backend(identity, status: status, biometricsAvailable: status != .ready)
            #expect(!(await backend.canAutoAuthenticateWithBiometrics))
            await #expect(throws: UplinkShaperError.grantUnavailable) { try await backend.setArmed(true, biometricsOnly: true) }
            #expect(trace.events.isEmpty)
        }
        let trace = GrantTrace()
        let backend: any UplinkShaperBackend = trace.backend(identity, status: .ready)
        #expect(await backend.canAutoAuthenticateWithBiometrics)
        _ = try await backend.setArmed(true, biometricsOnly: true)
        #expect(trace.events == ["biometrics", "sudo", "reconcile"])
        #expect(trace.validArguments)
        try await backend.shutdown()
    }

    @Test func strictPromptCancellationAndGrantReplacementNeverInstall() async throws {
        let identity = try profile()
        for cancelled in [true, false] {
            let trace = GrantTrace()
            let backend = trace.backend(identity, status: .ready, failure: cancelled ? .userCancel : nil, replaceDuringAuth: !cancelled)
            let expected: UplinkShaperError = cancelled ? .authorizationCancelled : .grantUnavailable
            await #expect(throws: expected) { try await backend.setArmed(true, biometricsOnly: true) }
            #expect(trace.events == ["biometrics"])
        }
    }

    @Test func readyGrantAuthenticatesOncePerSessionAndRevokesIdleWorker() async throws {
        let trace = GrantTrace()
        let backend = trace.backend(try profile(), status: .ready)
        #expect(await backend.isBiometricGrantInstalled)
        #expect(trace.events.isEmpty)
        _ = try await backend.setArmed(true)
        _ = try await backend.enable(.init())
        _ = try await backend.disable()
        try await backend.revokeBiometricGrant()
        #expect(trace.validArguments)
        #expect(trace.events == ["authenticate", "sudo", "reconcile", "enable", "disable", "shutdown", "close", "revoke"])
        #expect(await backend.biometricGrantStatus() == .notInstalled)
        try await backend.revokeBiometricGrant()
        #expect(trace.events.filter { $0 == "revoke" }.count == 1)
    }

    @Test func authenticationCancellationAndFailuresNeverLaunchOrInstall() async throws {
        let identity = try profile()
        for code in [LAError.Code.userCancel, .appCancel, .systemCancel, .authenticationFailed] {
            let trace = GrantTrace()
            let backend = trace.backend(identity, status: .ready, failure: code)
            let expected: UplinkShaperError = code == .authenticationFailed ? .authorizationFailed : .authorizationCancelled
            await #expect(throws: expected) { try await backend.enable(.init()) }
            #expect(trace.events == ["authenticate"])
        }
        let unavailable = GrantTrace()
        let backend = unavailable.backend(identity, status: .unavailable)
        await #expect(throws: UplinkShaperError.grantUnavailable) { try await backend.enable(.init()) }
        #expect(unavailable.events.isEmpty)
        await #expect(throws: UplinkShaperError.authorizationFailed) {
            try await ShaperDeviceAuthentication.evaluate(
                canEvaluate: { false },
                verify: {
                    Issue.record("An unavailable policy must never be evaluated.")
                    return true
                })
        }
        #expect(ShaperDeviceAuthentication.reason(language: "zh-Hans") == "使用触控 ID 验证以启用热点防断网上行限速")
        #expect(ShaperDeviceAuthentication.reason(language: "en") == "Authenticate with Touch ID to enable Hotspot Uplink Shaper")
    }

    @Test func rechecksIdentityAfterAuthentication() async throws {
        let trace = GrantTrace()
        let backend = trace.backend(try profile(), status: .ready, replaceDuringAuth: true)
        await #expect(throws: UplinkShaperError.grantUnavailable) { try await backend.enable(.init()) }
        #expect(trace.events == ["authenticate"])
    }

    @Test func temporaryTransactionValidatesBeforePublishingAndRollsBack() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "ftop-grant-test-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: dir) }
        let worker = dir.appending(path: "worker").path
        let rule = dir.appending(path: "policy").path
        let bytes = Data("fixture".utf8)
        let identity = try profile(digest: ShaperGrantIdentity.digest(bytes))
        var files = GrantTransaction(worker: worker, rule: rule, owner: getuid(), group: getgid())
        try files.install(identity, data: bytes)
        let existing = try #require(try ShaperGrantFiles.metadata(rule))
        #expect(existing.st_mode & 0o7777 == 0o440)
        #expect(try ShaperGrantFiles.metadata(worker)?.st_mode == S_IFREG | 0o755)
        #expect(ShaperGrantFiles.receipt(at: worker) == identity.receipt(for: existing))
        #expect(try ShaperGrantFiles.bytes(rule) == Data(identity.rule.utf8))
        let newBytes = Data("updated".utf8)
        let updated = try profile(digest: ShaperGrantIdentity.digest(newBytes))
        #expect(throws: UplinkShaperError.workerUnavailable) { try files.install(identity, data: newBytes) }
        files.validate = { _ in throw UplinkShaperError.invalidGrantRule }
        #expect(throws: UplinkShaperError.invalidGrantRule) { try files.install(updated, data: newBytes) }
        #expect(try ShaperGrantFiles.bytes(worker) == bytes)
        files.validate = GrantTransaction.checkSyntax
        files.replace = { source, destination in destination == rule ? -1 : rename(source, destination) }
        #expect(throws: UplinkShaperError.invalidGrantRule) { try files.install(updated, data: newBytes) }
        #expect(try ShaperGrantFiles.bytes(worker) == bytes)
        #expect(try ShaperGrantFiles.bytes(rule) == Data(identity.rule.utf8))
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).sorted() == ["policy", "worker"])
        try files.revoke()
        try files.revoke()
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
    }

    @Test func unrelatedSocketPeerCannotUseThePersistentGrant() throws {
        let endpoint = try ShaperEndpoint()
        defer { endpoint.remove() }
        let listener = try endpoint.openSocket(listening: true)
        let connection = try endpoint.openSocket(listening: false)
        defer { try? connection.close() }
        let incoming = accept(listener.fileDescriptor, nil, nil)
        try #require(incoming >= 0)
        defer { close(incoming) }
        let code = try ShaperGrantIdentity.peerCode(socket: connection.fileDescriptor)
        #expect(throws: UplinkShaperError.workerUnavailable) { try ShaperGrantIdentity.panelIdentity(code) }
    }
}

private final class GrantTrace: ShaperTransport {
    private let record = Mutex<[String]>([])
    private let arguments = Mutex<[String]>([])
    private let installed = Mutex<UplinkShaperBiometricGrantStatus>(.notInstalled)
    var events: [String] { record.withLock { $0 } }
    var validArguments: Bool {
        let args = arguments.withLock { $0 }
        guard args.count == 8, args[0] == "-n", args[1] == ShaperGrantIdentity.worker,
            args[2] == "--socket", args[4] == "--parent-pid", args[5] == String(getpid()), args[6] == "--token-file"
        else { return false }
        return (try? ShaperEndpoint(socket: args[3], token: args[7])) != nil
    }

    func backend(
        _ identity: ShaperGrantIdentity, status: UplinkShaperBiometricGrantStatus, failure: LAError.Code? = nil, replaceDuringAuth: Bool = false,
        biometricsAvailable: Bool = true
    ) -> UplinkShaperSessionBackend {
        installed.withLock { $0 = status }
        let auth = ShaperAuthorization(
            identity: { identity }, inspect: { [self] _ in installed.withLock { $0 } },
            biometricsAvailable: { biometricsAvailable },
            authenticate: { [self] strict in
                record.withLock { $0.append(strict ? "biometrics" : "authenticate") }
                if replaceDuringAuth { installed.withLock { $0 = .needsUpdate } }
                try await ShaperDeviceAuthentication.evaluate(canEvaluate: { true }) {
                    if let failure { throw NSError(domain: LAError.errorDomain, code: failure.rawValue) }
                    return true
                }
            },
            installAndStart: { [self] _, args in
                record.withLock { $0.append("installAndStart") }
                arguments.withLock { $0 = args }
                installed.withLock { $0 = .ready }
            },
            launch: { [self] args in
                record.withLock { $0.append("sudo") }
                arguments.withLock { $0 = args }
                return nil
            },
            revoke: { [self] in
                record.withLock { $0.append("revoke") }
                installed.withLock { $0 = .notInstalled }
            })
        return UplinkShaperSessionBackend(
            start: { [self] strict in
                let endpoint = try ShaperEndpoint()
                defer { endpoint.remove() }
                _ = try await auth.authorize(endpoint, biometricsOnly: strict)
                return self
            }, resolve: { "en0" }, hasState: { false }, authorization: auth)
    }

    func send(_ request: ShaperRequest) throws -> UplinkShaperStatus {
        record.withLock { $0.append(request.command.rawValue) }
        return .init(enabled: request.command == .enable)
    }

    func closeConnection() { record.withLock { $0.append("close") } }
}
