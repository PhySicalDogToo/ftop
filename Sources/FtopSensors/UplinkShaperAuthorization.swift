import Foundation
import FtopCore
import LocalAuthentication

/// Session creation is the only operation that may prompt for enablement.
struct ShaperAuthorization: Sendable {
    var identity: @Sendable () throws -> ShaperGrantIdentity = ShaperGrantIdentity.current
    var inspect: @Sendable (ShaperGrantIdentity) -> UplinkShaperBiometricGrantStatus = ShaperGrantFiles.inspect
    var biometricsAvailable: @Sendable () -> Bool = {
        LAContext().canEvaluatePolicy(.deviceOwnerAuthenticationWithBiometrics, error: nil)
    }
    var authenticate: @Sendable (Bool) async throws -> Void = ShaperDeviceAuthentication.authenticate
    var installAndStart: @Sendable (ShaperGrantIdentity, [String]) throws -> Void = ShaperAdministrator.installAndStart
    var launch: @Sendable ([String]) throws -> Process? = startInstalled
    var revoke: @Sendable () throws -> Void = ShaperAdministrator.revoke

    func status() -> UplinkShaperBiometricGrantStatus {
        guard let profile = try? identity() else { return .unavailable }
        return inspect(profile)
    }

    var canAutoAuthenticateWithBiometrics: Bool { status() == .ready && biometricsAvailable() }

    func authorize(_ endpoint: ShaperEndpoint, biometricsOnly: Bool = false) async throws -> Process? {
        let profile: ShaperGrantIdentity
        do { profile = try identity() } catch {
            if biometricsOnly { throw UplinkShaperError.grantUnavailable }
            throw error
        }
        let arguments = [
            "-n", ShaperGrantIdentity.worker, "--socket", endpoint.path, "--parent-pid", String(getpid()), "--token-file", endpoint.tokenFile,
        ]
        guard !Task.isCancelled else { throw UplinkShaperError.authorizationCancelled }
        let grant = inspect(profile)
        if biometricsOnly {
            guard grant == .ready, biometricsAvailable() else { throw UplinkShaperError.grantUnavailable }
        }
        switch grant {
        case .ready:
            try await authenticate(biometricsOnly)
            guard !Task.isCancelled else { throw UplinkShaperError.authorizationCancelled }
            // The installation might have changed while the system sheet was open.
            guard inspect(profile) == .ready else { throw UplinkShaperError.grantUnavailable }
            return try launch(arguments)
        case .notInstalled, .needsUpdate:
            try installAndStart(profile, arguments)
            return nil
        case .unavailable:
            throw UplinkShaperError.grantUnavailable
        }
    }

    private static func startInstalled(_ arguments: [String]) throws -> Process? {
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/sudo")
        task.arguments = arguments
        task.environment = ["PATH": "/usr/bin:/bin:/usr/sbin:/sbin", "LC_ALL": "C"]
        task.standardInput = FileHandle.nullDevice
        task.standardOutput = FileHandle.nullDevice
        task.standardError = FileHandle.nullDevice
        do { try task.run() } catch { throw UplinkShaperError.grantUnavailable }
        return task
    }
}

enum ShaperDeviceAuthentication {
    static func reason(language: String) -> String {
        language.hasPrefix("zh") ? "使用触控 ID 验证以启用热点防断网上行限速" : "Authenticate with Touch ID to enable Hotspot Uplink Shaper"
    }

    static func authenticate(biometricsOnly: Bool) async throws {
        let context = LAContext()
        let policy: LAPolicy = biometricsOnly ? .deviceOwnerAuthenticationWithBiometrics : .deviceOwnerAuthentication
        if biometricsOnly { context.localizedFallbackTitle = "" }
        let prompt = reason(language: Bundle.main.preferredLocalizations.first ?? Locale.preferredLanguages.first ?? "en")
        try await evaluate {
            var error: NSError?
            guard context.canEvaluatePolicy(policy, error: &error) else {
                if let error { throw error }
                return false
            }
            return true
        } verify: {
            try await context.evaluatePolicy(policy, localizedReason: prompt)
        }
    }

    static func evaluate(canEvaluate: () throws -> Bool, verify: () async throws -> Bool) async throws {
        do {
            guard try canEvaluate(), try await verify() else { throw UplinkShaperError.authorizationFailed }
        } catch {
            if let failure = error as? LAError, [.userCancel, .appCancel, .systemCancel].contains(failure.code) {
                throw UplinkShaperError.authorizationCancelled
            }
            if error is CancellationError { throw UplinkShaperError.authorizationCancelled }
            throw UplinkShaperError.authorizationFailed
        }
    }
}

enum ShaperAdministrator {
    /// The administrator prompt may outlive the original bundle path. Stage the
    /// CLI privately and verify the pre-prompt hash before executing any of it.
    /// The worker is copied from verified bytes by the CLI, never run from here.
    static let stage = #"""
        set -eu
        umask 077
        work=$(/usr/bin/mktemp -d /private/var/root/.ftop-shaper.XXXXXXXX)
        trap '/bin/rm -f "$work/ftop"; /bin/rmdir "$work"' EXIT
        /usr/bin/install -o root -g wheel -m 0700 "$1" "$work/ftop"
        digest=$(/usr/bin/shasum -a 256 "$work/ftop" | /usr/bin/cut -d ' ' -f 1)
        [ "$digest" = "$2" ] || exit 1
        shift 2
        "$work/ftop" "$@"
        """#

    /// No dynamic values enter AppleScript source. Quote every argv item.
    /// Only installation/revocation runs elevated. The second command starts
    /// sudo -n as the original login, in the very same one-prompt operation.
    static let script = """
        on run argv
            set lastAdmin to (item 2 of argv) as integer
            set adminCommand to "set --"
            repeat with i from 3 to lastAdmin
                set adminCommand to adminCommand & " " & quoted form of (item i of argv)
            end repeat
            do shell script (adminCommand & linefeed & (item 1 of argv)) with administrator privileges
            if (count of argv) > lastAdmin then
                set launchCommand to "/usr/bin/sudo"
                repeat with i from (lastAdmin + 1) to (count of argv)
                    set launchCommand to launchCommand & " " & quoted form of (item i of argv)
                end repeat
                do shell script (launchCommand & " </dev/null >/dev/null 2>&1 &")
            end if
        end run
        """

    static func installAndStart(_ profile: ShaperGrantIdentity, _ arguments: [String]) throws {
        let worker = try ShaperGrantIdentity.sibling("ftop-shaper-worker")
        try run(["_install-shaper", profile.username, String(profile.uid), profile.workerDigest, profile.panelDigest, worker], launch: arguments)
    }

    static func revoke() throws { try run(["revoke-shaper"], launch: []) }

    private static func run(_ command: [String], launch: [String]) throws {
        let cli = try ShaperGrantIdentity.sibling("ftop")
        let digest = try ShaperGrantIdentity.digest(ShaperGrantFiles.bytes(cli))
        try ShaperGrantIdentity.verifyBundle()
        let admin = [cli, digest] + command
        let task = Process()
        task.executableURL = URL(fileURLWithPath: "/usr/bin/osascript")
        task.arguments = ["-e", script, stage, String(admin.count + 2)] + admin + launch
        let errors = Pipe()
        task.standardError = errors
        task.standardOutput = FileHandle.nullDevice
        task.standardInput = FileHandle.nullDevice
        do { try task.run() } catch { throw UplinkShaperError.authorizationFailed }
        let output = String(decoding: errors.fileHandleForReading.readDataToEndOfFile(), as: UTF8.self)
        task.waitUntilExit()
        guard task.terminationStatus == 0 else {
            if output.contains("(-128)") { throw UplinkShaperError.authorizationCancelled }
            if output.contains("visudo") { throw UplinkShaperError.invalidGrantRule }
            throw UplinkShaperError.grantUnavailable
        }
    }
}
