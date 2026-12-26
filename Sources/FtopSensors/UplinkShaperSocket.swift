import Darwin
import Foundation
import FtopCore

struct ShaperHandshake: Codable { let token: Data }

/// The socket and token are temporary rendezvous points. Both are unlinked as
/// soon as the two processes have an authenticated, connected stream.
struct ShaperEndpoint: Sendable {
    let directory: String
    var path: String { directory + "/control" }
    var tokenFile: String { directory + "/token" }

    init() throws {
        directory = "/private/tmp/ftop-shaper-" + UUID().uuidString
        guard mkdir(directory, 0o700) == 0 else { throw UplinkShaperError.transport }
    }

    init(socket: String, token: String) throws {
        let prefix = "/private/tmp/ftop-shaper-"
        guard socket.hasPrefix(prefix), socket.hasSuffix("/control"),
            let uuid = UUID(uuidString: String(socket.dropFirst(prefix.count).dropLast(8)))
        else { throw UplinkShaperError.transport }
        directory = prefix + uuid.uuidString
        guard socket == path, token == tokenFile else { throw UplinkShaperError.transport }
    }

    func remove() {
        unlink(tokenFile)
        unlink(path)
        rmdir(directory)
    }

    func writeToken(_ data: Data) throws {
        let fd = open(tokenFile, O_WRONLY | O_CREAT | O_EXCL | O_CLOEXEC | O_NOFOLLOW, 0o600)
        guard fd >= 0 else { throw UplinkShaperError.transport }
        defer { close(fd) }
        try ShaperTools.writeAll(data, to: fd)
    }

    func takeToken(owner: uid_t) throws -> Data {
        let dir = open(directory, O_DIRECTORY | O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard dir >= 0 else { throw UplinkShaperError.transport }
        defer { close(dir) }
        var info = stat()
        guard fstat(dir, &info) == 0, info.st_uid == owner, info.st_mode & 0o777 == 0o700 else { throw UplinkShaperError.transport }
        let fd = openat(dir, "token", O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard fd >= 0 else { throw UplinkShaperError.transport }
        defer { close(fd) }
        var bytes = [UInt8](repeating: 0, count: 32)
        guard fstat(fd, &info) == 0, info.st_uid == owner, info.st_mode & S_IFMT == S_IFREG,
            info.st_nlink == 1, info.st_size == 32, info.st_mode & 0o777 == 0o600,
            read(fd, &bytes, 32) == 32, unlinkat(dir, "token", 0) == 0
        else { throw UplinkShaperError.transport }
        return Data(bytes)
    }

    func openSocket(listening: Bool) throws -> FileHandle {
        let fd = socket(AF_UNIX, SOCK_STREAM, 0)
        guard fd >= 0 else { throw UplinkShaperError.transport }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try ShaperTools.configureSocket(fd)
        var address = sockaddr_un()
        address.sun_family = sa_family_t(AF_UNIX)
        address.sun_len = UInt8(MemoryLayout<sockaddr_un>.size)
        let bytes = Array(path.utf8) + [0]
        guard bytes.count <= MemoryLayout.size(ofValue: address.sun_path) else { throw UplinkShaperError.transport }
        withUnsafeMutableBytes(of: &address.sun_path) { $0.copyBytes(from: bytes) }
        let length = socklen_t(address.sun_len)
        let result = withUnsafePointer(to: &address) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                listening ? bind(fd, $0, length) : connect(fd, $0, length)
            }
        }
        guard result == 0, !listening || listen(fd, 1) == 0 else { throw UplinkShaperError.transport }
        return handle
    }

    static func peer(_ socket: Int32) throws -> (uid: uid_t, pid: pid_t) {
        var uid = uid_t.max
        var gid = gid_t.max
        var pid: pid_t = 0
        var size = socklen_t(MemoryLayout.size(ofValue: pid))
        guard getpeereid(socket, &uid, &gid) == 0, getsockopt(socket, SOL_LOCAL, LOCAL_PEERPID, &pid, &size) == 0,
            pid > 1
        else { throw UplinkShaperError.transport }
        return (uid, pid)
    }
}

enum ShaperWire {
    static let limit = 512 * 1024

    static func send(_ value: some Encodable, to fd: Int32) throws {
        var data = try JSONEncoder().encode(value)
        guard data.count <= limit else { throw UplinkShaperError.transport }
        data.append(10)
        try ShaperTools.writeAll(data, to: fd)
    }

    static func readChunk(from fd: Int32, into data: inout Data) throws {
        var buffer = [UInt8](repeating: 0, count: 8192)
        var n: Int
        repeat { n = read(fd, &buffer, buffer.count) } while n < 0 && errno == EINTR
        guard n > 0, data.count + n <= limit + 1 else { throw UplinkShaperError.transport }
        data.append(contentsOf: buffer.prefix(n))
    }

    static func receive<T: Decodable>(_ type: T.Type, from fd: Int32) throws -> T {
        var data = Data()
        repeat { try readChunk(from: fd, into: &data) } while !data.contains(10)
        guard data.last == 10 else { throw UplinkShaperError.transport }
        return try JSONDecoder().decode(type, from: data)
    }
}

final class ShaperSocketSession: ShaperTransport {
    private let socket: FileHandle
    private let launcher: Process?
    init(socket: FileHandle, launcher: Process? = nil) {
        self.socket = socket
        self.launcher = launcher
    }

    static func start(authorization: ShaperAuthorization, biometricsOnly: Bool = false) async throws -> ShaperSocketSession {
        let endpoint = try ShaperEndpoint()
        defer { endpoint.remove() }
        let listener = try endpoint.openSocket(listening: true)
        var random = SystemRandomNumberGenerator()
        let token = Data((0..<32).map { _ in UInt8.random(in: .min ... .max, using: &random) })
        try endpoint.writeToken(token)
        let launcher = try await authorization.authorize(endpoint, biometricsOnly: biometricsOnly)
        do { try waitForWorker(listener.fileDescriptor) } catch { throw UplinkShaperError.grantUnavailable }
        let fd = accept(listener.fileDescriptor, nil, nil)
        guard fd >= 0 else { throw UplinkShaperError.transport }
        let socket = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        try ShaperTools.configureSocket(fd, timeout: 30)
        guard try ShaperEndpoint.peer(fd).uid == 0,
            try ShaperWire.receive(ShaperHandshake.self, from: fd).token == token
        else { throw UplinkShaperError.transport }
        return ShaperSocketSession(socket: socket, launcher: launcher)
    }

    /// An interrupted poll shares the original ten-second connection budget.
    static func waitForWorker(
        _ fd: Int32, now: () -> DispatchTime = DispatchTime.now,
        wait: (inout pollfd, Int32) -> Int32 = { poll(&$0, 1, $1) }
    ) throws {
        let deadline = (now() + .seconds(10)).uptimeNanoseconds
        while true {
            let current = now().uptimeNanoseconds
            guard current < deadline else { throw UplinkShaperError.workerUnavailable }
            let milliseconds = Int32((deadline - current + 999_999) / 1_000_000)
            var ready = pollfd(fd: fd, events: Int16(POLLIN), revents: 0)
            let result = wait(&ready, milliseconds)
            if result < 0 && errno == EINTR { continue }
            guard result == 1, ready.revents & Int16(POLLIN) != 0 else { throw UplinkShaperError.workerUnavailable }
            return
        }
    }

    func send(_ request: ShaperRequest) throws -> UplinkShaperStatus {
        try ShaperWire.send(request, to: socket.fileDescriptor)
        let reply = try ShaperWire.receive(ShaperReply.self, from: socket.fileDescriptor)
        if let error = reply.error { throw UplinkShaperError.worker(error) }
        guard let status = reply.status else { throw UplinkShaperError.transport }
        return status
    }

    func closeConnection() { try? socket.close() }
}
