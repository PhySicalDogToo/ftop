import Darwin
import Foundation

enum ShaperTool: String {
    case pf = "/sbin/pfctl"
    case dn = "/usr/sbin/dnctl"
    case interface = "/sbin/ifconfig"
}

struct ShaperToolResult {
    var output: String
    var succeeded = true
}

typealias ShaperRunner = (ShaperTool, [String], String?) throws -> ShaperToolResult

/// A single connected stream carries stdin and the combined stdout/stderr
/// (including pfctl's enable token). No shell, PATH lookup or inherited IPC fds.
enum ShaperTools {
    static func run(_ tool: ShaperTool, _ arguments: [String], _ input: String? = nil) throws -> ShaperToolResult {
        var pair = [Int32](repeating: -1, count: 2)
        guard socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0 else { throw UplinkShaperError.transport }
        defer {
            close(pair[0])
            if pair[1] >= 0 { close(pair[1]) }
        }
        try configureSocket(pair[0])
        var actions: posix_spawn_file_actions_t?
        var attributes: posix_spawnattr_t?
        guard posix_spawn_file_actions_init(&actions) == 0 else { throw UplinkShaperError.transport }
        defer { posix_spawn_file_actions_destroy(&actions) }
        guard posix_spawnattr_init(&attributes) == 0 else { throw UplinkShaperError.transport }
        defer { posix_spawnattr_destroy(&attributes) }
        guard posix_spawnattr_setflags(&attributes, Int16(POSIX_SPAWN_CLOEXEC_DEFAULT)) == 0 else { throw UplinkShaperError.transport }
        for descriptor in [STDIN_FILENO, STDOUT_FILENO, STDERR_FILENO] {
            guard posix_spawn_file_actions_adddup2(&actions, pair[1], descriptor) == 0 else { throw UplinkShaperError.transport }
        }
        var argv = ([tool.rawValue] + arguments).map { strdup($0) } + [nil]
        var env = [strdup("LC_ALL=C"), nil]
        defer {
            argv.forEach { free($0) }
            env.forEach { free($0) }
        }
        var pid: pid_t = 0
        guard argv.dropLast().allSatisfy({ $0 != nil }),
            posix_spawn(&pid, tool.rawValue, &actions, &attributes, &argv, &env) == 0
        else { throw UplinkShaperError.transport }
        close(pair[1])
        pair[1] = -1
        var output = Data()
        do {
            if let input { try writeAll(Data(input.utf8), to: pair[0]) }
            shutdown(pair[0], SHUT_WR)
            var buffer = [UInt8](repeating: 0, count: 8192)
            while true {
                let n = read(pair[0], &buffer, buffer.count)
                if n < 0 && errno == EINTR { continue }
                if n == 0 { break }
                guard n > 0, output.count + n <= 8 * 1024 * 1024 else { throw UplinkShaperError.transport }
                output.append(contentsOf: buffer.prefix(n))
            }
        } catch {
            kill(pid, SIGKILL)
            while waitpid(pid, nil, 0) < 0 && errno == EINTR {}
            throw error
        }
        var status: Int32 = 0
        while waitpid(pid, &status, 0) < 0 {
            if errno != EINTR { throw UplinkShaperError.transport }
        }
        return .init(output: String(decoding: output, as: UTF8.self), succeeded: status == 0)
    }

    static func configureSocket(_ fd: Int32, timeout: Int = 10) throws {
        var one: Int32 = 1
        var time = timeval(tv_sec: timeout, tv_usec: 0)
        let size = socklen_t(MemoryLayout.size(ofValue: time))
        guard fcntl(fd, F_SETFD, FD_CLOEXEC) == 0,
            setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &one, socklen_t(MemoryLayout.size(ofValue: one))) == 0,
            setsockopt(fd, SOL_SOCKET, SO_RCVTIMEO, &time, size) == 0,
            setsockopt(fd, SOL_SOCKET, SO_SNDTIMEO, &time, size) == 0
        else { throw UplinkShaperError.transport }
    }

    static func writeAll(_ data: Data, to fd: Int32) throws {
        try data.withUnsafeBytes { bytes in
            guard let base = bytes.baseAddress else { return }
            var offset = 0
            while offset < data.count {
                let n = write(fd, base.advanced(by: offset), data.count - offset)
                if n < 0 && errno == EINTR { continue }
                guard n > 0 else { throw UplinkShaperError.transport }
                offset += n
            }
        }
    }
}
