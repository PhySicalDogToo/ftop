import Darwin
import Foundation

/// Only the separately authorized CLI can reach the installer. The NOPASSWD
/// command is the worker, which has no install, revoke or arbitrary file verb.
package enum ShaperGrantInstaller {
    package static func manage(_ arguments: [String]) throws {
        guard getuid() == 0, geteuid() == 0 else { throw UplinkShaperError.authorizationFailed }
        umask(0o077)
        let revoke = arguments == ["revoke-shaper"]
        guard revoke || (arguments.count == 6 && arguments.first == "_install-shaper") else { throw UplinkShaperError.authorizationFailed }
        try ShaperGrantFiles.checkDirectories(create: !revoke)
        let lock = open("/var/run/dev.ftop.uplink-shaper.lock", O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard lock >= 0 else { throw UplinkShaperError.grantUnavailable }
        defer { close(lock) }
        guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw UplinkShaperError.sessionBusy }
        let files = GrantTransaction()
        if revoke {
            try files.revoke()
            return
        }
        guard let uid = uid_t(arguments[2]), let account = getpwuid(uid), String(cString: account.pointee.pw_name) == arguments[1],
            arguments[5].hasPrefix("/"), arguments[5].hasSuffix("/ftop-shaper-worker")
        else { throw UplinkShaperError.authorizationFailed }
        let identity = try ShaperGrantIdentity(username: arguments[1], uid: uid, workerDigest: arguments[3], panelDigest: arguments[4])
        let data = try ShaperGrantFiles.bytes(arguments[5])
        try files.install(identity, data: data)
    }
}

/// Staging and rollback links are on the destination filesystem. Their names
/// contain dots so sudoers' includedir never treats them as live policies.
struct GrantTransaction {
    var worker = ShaperGrantIdentity.worker
    var rule = ShaperGrantIdentity.rules
    var owner: uid_t = 0
    var group: gid_t = 0
    var validate: (String) throws -> Void = checkSyntax
    var replace: (String, String) -> Int32 = { rename($0, $1) }

    static func checkSyntax(_ file: String) throws {
        let validator = Process()
        validator.executableURL = URL(fileURLWithPath: "/usr/sbin/visudo")
        validator.arguments = ["-cf", file]
        validator.environment = ["LC_ALL": "C", "PATH": "/usr/bin:/bin:/usr/sbin:/sbin"]
        validator.standardInput = FileHandle.nullDevice
        validator.standardOutput = FileHandle.nullDevice
        validator.standardError = FileHandle.nullDevice
        do { try validator.run() } catch { throw UplinkShaperError.invalidGrantRule }
        validator.waitUntilExit()
        guard validator.terminationStatus == 0 else { throw UplinkShaperError.invalidGrantRule }
    }

    private func stage(_ data: Data, at path: String, mode: mode_t, receipt: Data? = nil) throws {
        let fd = open(path, O_CREAT | O_EXCL | O_WRONLY | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw UplinkShaperError.grantUnavailable }
        defer { close(fd) }
        try ShaperTools.writeAll(data, to: fd)
        if let receipt {
            let result = receipt.withUnsafeBytes {
                fsetxattr(fd, ShaperGrantIdentity.attribute, $0.baseAddress, $0.count, 0, XATTR_CREATE)
            }
            guard result == 0 else { throw UplinkShaperError.grantUnavailable }
        }
        guard fchown(fd, owner, group) == 0, fchmod(fd, mode) == 0, fsync(fd) == 0 else { throw UplinkShaperError.grantUnavailable }
    }

    func install(_ profile: ShaperGrantIdentity, data: Data) throws {
        guard ShaperGrantIdentity.digest(data) == profile.workerDigest else { throw UplinkShaperError.workerUnavailable }
        let suffix = "." + UUID().uuidString
        let newWorker = worker + suffix
        let newRule = rule + suffix
        let oldWorker = worker + ".old" + suffix
        defer {
            unlink(newWorker)
            unlink(newRule)
            unlink(oldWorker)
        }
        try stage(Data(profile.rule.utf8), at: newRule, mode: 0o440)
        try validate(newRule)
        guard let policy = try ShaperGrantFiles.metadata(newRule) else { throw UplinkShaperError.invalidGrantRule }
        try stage(data, at: newWorker, mode: 0o755, receipt: profile.receipt(for: policy))
        guard try ShaperGrantIdentity.digest(ShaperGrantFiles.bytes(newWorker)) == profile.workerDigest else { throw UplinkShaperError.workerUnavailable }
        let existing = try ShaperGrantFiles.metadata(worker)
        if let existing {
            guard existing.st_mode & S_IFMT == S_IFREG, link(worker, oldWorker) == 0 else { throw UplinkShaperError.grantUnavailable }
        }
        guard replace(newWorker, worker) == 0 else { throw UplinkShaperError.grantUnavailable }
        // Until the second rename the old digest cannot authorize the new worker.
        guard replace(newRule, rule) == 0 else {
            if existing != nil {
                guard rename(oldWorker, worker) == 0 else { throw UplinkShaperError.grantUnavailable }
            } else {
                unlink(worker)
            }
            throw UplinkShaperError.invalidGrantRule
        }
    }

    func revoke() throws {
        // Remove policy first so even a partial revoke grants no future launch.
        for path in [rule, worker] {
            guard unlink(path) == 0 || errno == ENOENT else { throw UplinkShaperError.grantUnavailable }
        }
    }
}
