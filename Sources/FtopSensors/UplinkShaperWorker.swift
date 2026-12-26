import Darwin
import Foundation

/// The executable is a thin entry point so all system API access stays here.
package enum UplinkShaperWorker {
    package static func run(arguments: [String]) {
        guard getuid() == 0, geteuid() == 0, arguments.count == 6,
            arguments[0] == "--socket", arguments[2] == "--parent-pid", arguments[4] == "--token-file",
            let parent = pid_t(arguments[3]), parent > 1, String(parent) == arguments[3]
        else { exit(EXIT_FAILURE) }
        umask(0o077)
        do {
            let endpoint = try ShaperEndpoint(socket: arguments[1], token: arguments[5])
            let socket = try endpoint.openSocket(listening: false)
            defer { try? socket.close() }
            let peer = try ShaperEndpoint.peer(socket.fileDescriptor)
            guard peer.pid == parent else { throw UplinkShaperError.transport }
            try ShaperGrantIdentity.validatePeer(socket: socket.fileDescriptor, uid: peer.uid)
            let token = try endpoint.takeToken(owner: peer.uid)
            let lock = open("/var/run/dev.ftop.uplink-shaper.lock", O_CREAT | O_RDWR | O_CLOEXEC | O_NOFOLLOW, 0o600)
            guard lock >= 0 else { throw UplinkShaperError.transport }
            defer { close(lock) }
            guard flock(lock, LOCK_EX | LOCK_NB) == 0 else { throw UplinkShaperError.sessionBusy }
            let engine = ShaperEngine(parent: parent, readSnapshot: ShaperDummynetSnapshot.readIfSupported)
            try serve(socket: socket.fileDescriptor, token: token, engine: engine)
        } catch { exit(EXIT_FAILURE) }
    }

    /// A partial JSON line must never block the parent-exit monitor. Wait for
    /// each readable chunk with the same kqueue that observes NOTE_EXIT.
    static func serve(socket: Int32, token: Data, engine: ShaperEngine) throws {
        let events = kqueue()
        guard events >= 0 else { throw UplinkShaperError.transport }
        defer { close(events) }
        var changes = [kevent64_s(), kevent64_s()]
        changes[0].ident = UInt64(socket)
        changes[0].filter = Int16(EVFILT_READ)
        changes[0].flags = UInt16(EV_ADD)
        changes[1].ident = UInt64(engine.parent)
        changes[1].filter = Int16(EVFILT_PROC)
        changes[1].flags = UInt16(EV_ADD | EV_ONESHOT)
        changes[1].fflags = UInt32(NOTE_EXIT)
        guard kevent64(events, &changes, 2, nil, 0, 0, nil) == 0 else { throw UplinkShaperError.transport }
        try ShaperWire.send(ShaperHandshake(token: token), to: socket)
        defer { try? engine.restoreOnExit() }
        var buffer = Data()
        while true {
            var event = kevent64_s()
            let count = kevent64(events, nil, 0, &event, 1, 0, nil)
            if count < 0 && errno == EINTR { continue }
            guard count == 1, event.filter == EVFILT_READ, event.flags & UInt16(EV_EOF | EV_ERROR) == 0 else { return }
            try ShaperWire.readChunk(from: socket, into: &buffer)
            while let end = buffer.firstIndex(of: 10) {
                let line = buffer.prefix(upTo: end)
                buffer.removeSubrange(...end)
                let request = try JSONDecoder().decode(ShaperRequest.self, from: line)
                let reply: ShaperReply
                do { reply = try ShaperReply(status: engine.execute(request)) } catch { reply = ShaperReply(error: error.localizedDescription) }
                try ShaperWire.send(reply, to: socket)
                if request.command == .shutdown { return }
            }
        }
    }
}
