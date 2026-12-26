import CryptoKit
import Darwin
import Foundation
import FtopCore
import Security

/// The digest in sudoers pins the executable, not the process requesting
/// service. Also bind the root-owned installation to the exact signed panel,
/// login and rule. A different process can construct its own valid socket and
/// token, so socket ownership alone is insufficient for a persistent grant.
struct ShaperGrantIdentity: Sendable, Equatable {
    static let directory = "/usr/local/libexec/ftop"
    static let worker = directory + "/ftop-shaper-worker"
    static let rules = "/etc/sudoers.d/ftop-shaper"
    static let attribute = "dev.ftop.shaper.grant-v1"
    static let uuidPattern = "[A-F0-9]{8}-[A-F0-9]{4}-[A-F0-9]{4}-[A-F0-9]{4}-[A-F0-9]{12}"

    let username: String
    let uid: uid_t
    let workerDigest: String
    let panelDigest: String

    init(username: String, uid: uid_t, workerDigest: String, panelDigest: String) throws {
        let validName = username.utf8.allSatisfy {
            (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) || [45, 46, 95].contains($0)
        }
        guard uid != 0, !username.isEmpty, username.utf8.count <= 255, validName, username.uppercased() != "ALL",
            workerDigest.utf8.count == 64, panelDigest.utf8.count == 40,
            (workerDigest + panelDigest).utf8.allSatisfy({ (48...57).contains($0) || (97...102).contains($0) })
        else { throw UplinkShaperError.authorizationFailed }
        self.username = username
        self.uid = uid
        self.workerDigest = workerDigest
        self.panelDigest = panelDigest
    }

    var rule: String {
        let base = "/private/tmp/ftop-shaper-" + Self.uuidPattern
        let args = "^--socket \(base)/control --parent-pid [1-9][0-9]{0,9} --token-file \(base)/token$"
        return "\"\(username)\" ALL=(root) NOPASSWD: NOSETENV: sha256:\(workerDigest) \(Self.worker) \(args)\n"
    }

    /// The app cannot read a root:wheel 0440 sudoers file. A root-written
    /// extended attribute binds its inode and metadata to the expected rule.
    func receipt(for metadata: stat) -> Data {
        let record =
            "\(uid)\n\(panelDigest)\n\(rule)\(metadata.st_dev):\(metadata.st_ino):\(metadata.st_size):\(metadata.st_mtimespec.tv_sec):\(metadata.st_mtimespec.tv_nsec)"
        return Data(SHA256.hash(data: Data(record.utf8)))
    }

    static func digest(_ data: Data) -> String { hex(SHA256.hash(data: data)) }
    private static func hex(_ bytes: some Sequence<UInt8>) -> String { bytes.map { String(format: "%02x", $0) }.joined() }

    static func sibling(_ name: String) throws -> String {
        guard let executable = Bundle.main.executableURL?.resolvingSymlinksInPath() else { throw UplinkShaperError.workerUnavailable }
        return executable.deletingLastPathComponent().appending(path: name).path
    }

    static func current() throws -> Self {
        let worker = try sibling("ftop-shaper-worker")
        var code: SecCode?
        guard SecCodeCopySelf([], &code) == errSecSuccess, let code else { throw UplinkShaperError.workerUnavailable }
        return try Self(
            username: NSUserName(), uid: getuid(), workerDigest: digest(ShaperGrantFiles.bytes(worker)),
            panelDigest: panelIdentity(code))
    }

    /// Check the bundle's seal over both siblings before using either for
    /// installation. Hash comparisons in the privileged stage close the gap
    /// between this check and the owner answering the administrator prompt.
    static func verifyBundle() throws {
        var running: SecCode?
        var signed: SecStaticCode?
        let flags = SecCSFlags(rawValue: kSecCSCheckNestedCode | kSecCSStrictValidate)
        guard SecCodeCopySelf([], &running) == errSecSuccess, let running,
            SecCodeCheckValidity(running, [], nil) == errSecSuccess,
            SecCodeCopyStaticCode(running, [], &signed) == errSecSuccess, let signed,
            SecStaticCodeCheckValidity(signed, flags, nil) == errSecSuccess
        else { throw UplinkShaperError.workerUnavailable }
    }

    static func panelIdentity(_ code: SecCode) throws -> String {
        var staticCode: SecStaticCode?
        var info: CFDictionary?
        guard SecCodeCheckValidity(code, [], nil) == errSecSuccess,
            SecCodeCopyStaticCode(code, [], &staticCode) == errSecSuccess, let staticCode,
            SecCodeCopySigningInformation(staticCode, [], &info) == errSecSuccess, let info = info as? [String: Any],
            info[kSecCodeInfoIdentifier as String] as? String == "dev.ftop.app",
            let flags = info[kSecCodeInfoFlags as String] as? UInt32, flags & SecCodeSignatureFlags.runtime.rawValue != 0,
            let digest = info[kSecCodeInfoUnique as String] as? Data, digest.count == 20
        else { throw UplinkShaperError.workerUnavailable }
        return hex(digest)
    }

    /// A peer audit token selects the actual socket creator even across PID reuse.
    static func peerCode(socket: Int32) throws -> SecCode {
        var token = audit_token_t()
        var size = socklen_t(MemoryLayout.size(ofValue: token))
        guard getsockopt(socket, SOL_LOCAL, LOCAL_PEERTOKEN, &token, &size) == 0,
            size == MemoryLayout.size(ofValue: token)
        else { throw UplinkShaperError.authorizationFailed }
        let audit = withUnsafeBytes(of: token) { Data($0) }
        var code: SecCode?
        guard SecCodeCopyGuestWithAttributes(nil, [kSecGuestAttributeAudit as String: audit] as CFDictionary, [], &code) == errSecSuccess,
            let code
        else { throw UplinkShaperError.authorizationFailed }
        return code
    }

    static func validatePeer(socket: Int32, uid: uid_t) throws {
        let code = try peerCode(socket: socket)
        guard let record = getpwuid(uid) else { throw UplinkShaperError.authorizationFailed }
        let name = String(cString: record.pointee.pw_name)
        let profile = try Self(
            username: name, uid: uid, workerDigest: digest(ShaperGrantFiles.bytes(worker)),
            panelDigest: panelIdentity(code))
        guard ShaperGrantFiles.inspect(profile) == .ready,
            try ShaperGrantFiles.bytes(rules) == Data(profile.rule.utf8)
        else { throw UplinkShaperError.authorizationFailed }
    }
}

enum ShaperGrantFiles {
    typealias Identity = ShaperGrantIdentity

    static func metadata(_ path: String) throws -> stat? {
        var info = stat()
        if lstat(path, &info) == 0 { return info }
        if errno == ENOENT { return nil }
        throw UplinkShaperError.grantUnavailable
    }

    static func secure(_ file: stat, mode: mode_t) -> Bool {
        file.st_mode & S_IFMT == S_IFREG && file.st_nlink == 1 && file.st_uid == 0 && file.st_gid == 0 && file.st_mode & 0o7777 == mode
    }

    /// Only create absent grant directories. Never change ownership or modes
    /// of pre-existing directories, or follow user-controlled path components.
    static func checkDirectories(create: Bool) throws {
        for path in ["/usr", "/usr/local", "/usr/local/libexec", Identity.directory, "/private", "/private/etc", "/etc/sudoers.d"] {
            if try metadata(path) == nil {
                if !create { continue }
                guard mkdir(path, 0o755) == 0, chown(path, 0, 0) == 0, chmod(path, 0o755) == 0 else { throw UplinkShaperError.grantUnavailable }
            }
            guard let directory = try metadata(path), directory.st_mode & S_IFMT == S_IFDIR,
                directory.st_uid == 0, directory.st_mode & 0o022 == 0,
                geteuid() == 0 || access(path, W_OK) != 0
            else { throw UplinkShaperError.grantUnavailable }
        }
    }

    static func bytes(_ path: String) throws -> Data {
        let fd = open(path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { throw UplinkShaperError.workerUnavailable }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_mode & S_IFMT == S_IFREG, (1...134_217_728).contains(info.st_size),
            let data = try handle.readToEnd(), data.count == info.st_size
        else { throw UplinkShaperError.workerUnavailable }
        return data
    }

    static func inspect(_ profile: Identity) -> UplinkShaperBiometricGrantStatus {
        do {
            try checkDirectories(create: false)
            return try status(
                profile, installed: metadata(Identity.worker), policy: metadata(Identity.rules),
                receipt: receipt(at: Identity.worker), installedDigest: { try Identity.digest(bytes(Identity.worker)) })
        } catch { return .unavailable }
    }

    static func receipt(at path: String) -> Data? {
        var value = Data(count: 32)
        let size = value.withUnsafeMutableBytes {
            getxattr(path, Identity.attribute, $0.baseAddress, $0.count, 0, XATTR_NOFOLLOW)
        }
        return size == value.count ? value : nil
    }

    static func status(
        _ profile: Identity, installed: stat?, policy: stat?, receipt: Data?, installedDigest: () throws -> String
    ) rethrows -> UplinkShaperBiometricGrantStatus {
        if installed == nil && policy == nil { return .notInstalled }
        guard let installed, let policy, secure(installed, mode: 0o755), secure(policy, mode: 0o440),
            receipt == profile.receipt(for: policy), try installedDigest() == profile.workerDigest
        else { return .needsUpdate }
        return .ready
    }
}
