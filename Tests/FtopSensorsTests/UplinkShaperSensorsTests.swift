import Darwin
import Foundation
import FtopCore
import Testing

@testable import FtopSensors

@Suite struct UplinkShaperSensorsTests {
    @Test func tokensAndDualStackAnchor() {
        #expect(UplinkShaperParsing.pfToken("No ALTQ support in kernel\nPF enabled\nToken : 18446744073709551615\n") == UInt64.max)
        #expect(UplinkShaperParsing.pfToken(" Token:\t42 \n") == 42)
        for line in ["Token : 0", "Token : -2", "Token : 23;id", "Token : 18446744073709551616", "Other Token : 4"] {
            #expect(UplinkShaperParsing.pfToken(line) == nil)
        }
        let refs =
            "PID      Process Name                 TOKEN                    TIMESTAMP\n1889     pfctl                        5678                     0 days 00:10:30"
        #expect(UplinkShaperParsing.referenceTokens(refs) == [5678])
        #expect(UplinkShaperParsing.referenceTokens("TOKENS:\nPID Process Name TOKEN TIMESTAMP\n4 pfctl unexpected") == nil)
        #expect(UplinkShaperParsing.referenceTokens("45 Another App 42 0 days 00:00:21") == [42])
        let unnamed = "2088                                  9876                     1 days 03:05:07"
        #expect(UplinkShaperParsing.referenceTokens(unnamed) == [9876])
        #expect(UplinkShaperParsing.referenceTokens(refs + "\n" + unnamed) == [5678, 9876])
        #expect(UplinkShaperParsing.referenceTokens("2088   9876 invalid days 03:05:07") == nil)
        #expect(UplinkShaperParsing.referenceTokens("2088   1 days 03:05:07") == nil)
        let anchor = """
            No ALTQ support in kernel
            ALTQ related functions disabled
            dummynet out quick on en7 inet proto icmp from any to ! <uplink_shaper_lan4> queue 18001
            dummynet out quick on en7 inet6 proto ipv6-icmp from any to ! <uplink_shaper_lan6> queue 18001
            dummynet out quick on en7 inet from any to ! <uplink_shaper_lan4> queue 18002
            dummynet out quick on en7 inet6 from any to ! <uplink_shaper_lan6> queue 18002
            """
        let config = UplinkShaperConfig(interface: "en7")
        #expect(!UplinkShaperParsing.anchorActive(anchor, config: config))
        #expect(!UplinkShaperParsing.anchorActive(anchor, config: .init(interface: "en0")))
        #expect(!UplinkShaperParsing.anchorActive(anchor.replacingOccurrences(of: "inet6", with: "inet"), config: config))
        #expect(!UplinkShaperParsing.anchorActive("dummynet-anchor \"com.apple/*\"", config: config))
    }

    @Test func fullAnchorRequiresEveryControlAndOrderedGuard() {
        let config = UplinkShaperConfig(interface: "en0")
        let rows = expandedAnchor(config)
        #expect(rows.count == 22)
        func active(_ lines: [String]) -> Bool {
            UplinkShaperParsing.anchorActive(lines.joined(separator: "\n"), config: config)
        }
        #expect(active(rows))
        let numbered = rows.enumerated().map { index, row in
            let counted = row.replacingOccurrences(of: "lan4>", with: "lan4:5>").replacingOccurrences(of: "lan6>", with: "lan6:3>")
            return "@\(index) \(counted)\n  [ Evaluations: 1257      Packets: 55        Bytes: 11336       States: 0     ]"
        }
        #expect(active(["No ALTQ support in kernel"] + numbered))
        #expect(!active(rows.filter { !$0.hasPrefix("no ") }))
        #expect(!active(rows.filter { !$0.contains("port = 853") }))
        for index in rows.indices {
            var missing = rows
            missing.remove(at: index)
            #expect(!active(missing))
            for (token, replacement) in [(" quick", ""), ("on en0", "on en1"), ("to ! ", "to "), ("uplink_shaper_lan", "wrong_lan")] {
                var invalid = rows
                invalid[index] = invalid[index].replacingOccurrences(of: token, with: replacement)
                #expect(!active(invalid))
            }
        }
        var changed = rows
        changed.swapAt(0, 10)
        #expect(!active(changed))
        changed = rows
        changed.append(changed.remove(at: 10))
        #expect(!active(changed))
        changed = rows
        changed[20] = changed[20].replacingOccurrences(of: "inet from", with: "inet proto tcp from")
        #expect(!active(changed))
        changed = rows
        changed[21] = changed[21].replacingOccurrences(of: " queue", with: " port = 443 queue")
        #expect(!active(changed))
        changed = rows
        changed[0] = changed[0].replacingOccurrences(of: "18001", with: "18002")
        #expect(!active(changed))
        changed = rows
        changed[21] = changed[21].replacingOccurrences(of: "18002", with: "18001")
        #expect(!active(changed))
        changed = rows
        changed[1] = changed[1].replacingOccurrences(of: "lan6>", with: "lan4>")
        #expect(!active(changed))
        #expect(!active(rows + [rows[0]]))
        // Families may be grouped as long as each selector's order is preserved.
        #expect(active(rows.filter { $0.contains(" inet ") } + rows.filter { $0.contains(" inet6 ") }))
    }

    @Test func customAnchorMatchesOnlyTheConfiguredPortsAndQueues() {
        let config = UplinkShaperConfig(interface: "en7", extraHighPrioPorts: [39933, 443, 5353, 443, 853], highQueueId: 19001, bulkQueueId: 19002)
        let rows = expandedAnchor(config)
        #expect(rows.count == 46)
        let output = rows.joined(separator: "\n")
        #expect(UplinkShaperParsing.anchorActive(output, config: config))
        for port in [53, 443, 853, 5353, 39933] {
            let missing = rows.filter { !$0.contains("port = \(port) ") && !$0.hasSuffix("port = \(port)") }
            #expect(!UplinkShaperParsing.anchorActive(missing.joined(separator: "\n"), config: config))
        }
        #expect(!UplinkShaperParsing.anchorActive(output.replacingOccurrences(of: "19001", with: "18001"), config: config))
        #expect(!UplinkShaperParsing.anchorActive(output.replacingOccurrences(of: "19002", with: "18002"), config: config))
        #expect(!UplinkShaperParsing.anchorActive(output.replacingOccurrences(of: "port = 443", with: "port != 443"), config: config))
        #expect(!UplinkShaperParsing.anchorActive(output.replacingOccurrences(of: "ipv6-icmp", with: "icmp"), config: config))
    }

    @Test func anchorRejectsNestedRulesButAcceptsPFDiagnostics() {
        let diagnostics = """
            No ALTQ support in kernel
            ALTQ related functions disabled
            table <uplink_shaper_lan4> const { 127.0.0.0/8 }
            high_prio_ports = "{ 53, 853 }"
            """
        let counters = """
              [ Owner : nil          Priority : 0     ]
              [ Evaluations: 1257    Packets: 55      Bytes: 11336    States: 0 ]
              [ Inserted: uid 0 pid 42 ]
            """
        for ports in [[], [443, 5353, 39933]] {
            let config = UplinkShaperConfig(interface: "en0", extraHighPrioPorts: ports)
            let rows = expandedAnchor(config)
            for numbered in [false, true] {
                func active(_ rules: [String]) -> Bool {
                    let lines = rules.enumerated().map { index, row in
                        numbered ? "@\(index) \(row)\n\(counters)" : row
                    }
                    return UplinkShaperParsing.anchorActive(([diagnostics] + lines).joined(separator: "\n"), config: config)
                }
                #expect(active(rows))
                for directive in ["dummynet-anchor", "anchor", "no dummynet-anchor", "no anchor", "no unexpected"] {
                    let extra = "\(directive) \"qa-extra\" all"
                    #expect(!active([extra] + rows))
                    #expect(!active(rows + [extra]))
                }
            }
        }
    }

    @Test func macOS27CombinedListingsAndNumberedAnchorRejectTheBuild27FalsePositive() throws {
        // Owner capture on 26A8425. Both dnctl show commands returned the same
        // combined listing. A queue with no reported flow has no counters.
        let dnctl = """
            18001:   3.500 Mbit/s    0 ms  22 KB 0 queues (1 buckets) droptail
                mask: 0x00 0x00000000/0x0000 -> 0x00000000/0x0000
            q18002: weight 10 pipe 18001  22 KB 0 queues (1 buckets) droptail
                mask: 0x00 0x00000000/0x0000 -> 0x00000000/0x0000
            q18001: weight 100 pipe 18001  16 KB 1 queues (1 buckets) droptail
                mask: 0x00 0x00000000/0x0000 -> 0x00000000/0x0000
            BKT Prot ___Source IP/port____ ____Dest. IP/port____ Tot_pkt/bytes Pkt/Byte Drp
              0 udp      192.168.5.4/60319 114.114.114.114/53      20     1174  0    0   0
            """
        let pfctl = """
            @0 dummynet out quick on en0 inet proto icmp from any to ! <uplink_shaper_lan4:5> queue 18001
              [ Evaluations: 3900      Packets: 8         Bytes: 448         States: 0     ]
            @1 dummynet out quick on en0 inet6 proto ipv6-icmp from any to ! <uplink_shaper_lan6:3> queue 18001
              [ Evaluations: 1269      Packets: 0         Bytes: 0           States: 0     ]
            @2 dummynet out quick on en0 inet proto udp from any to ! <uplink_shaper_lan4:5> port = 53 queue 18001
              [ Evaluations: 1269      Packets: 12        Bytes: 726         States: 0     ]
            ...
            @10 dummynet out on en0 inet from any to ! <uplink_shaper_lan4:5> queue 18002
              [ Evaluations: 1257      Packets: 1198      Bytes: 205169      States: 0     ]
            @11 dummynet out on en0 inet6 from any to ! <uplink_shaper_lan6:3> queue 18002
              [ Evaluations: 1257      Packets: 55        Bytes: 11336       States: 0     ]
            ---
            @0 dummynet-anchor "com.apple/*" all
              [ Evaluations: 2496550   Packets: 0         Bytes: 0           States: 0     ]
            """
        let pipe = try #require(UplinkShaperParsing.pipes(dnctl)[18001])
        #expect(pipe.bandwidthMbps == 3.5 && pipe.sizeKB == 22)
        let stats = UplinkShaperQueueStats(queueId: 18001, packets: 20, bytes: 1174, drops: 0)
        let queues = UplinkShaperParsing.queues(dnctl)
        #expect(queues.count == 2 && queues[18001]?.stats == stats && queues[18002]?.stats == nil)
        #expect(queues[18002]?.pipe == 18001 && queues[18002]?.weight == 10 && queues[18002]?.sizeKB == 22)
        let headers = dnctl.split(separator: "\n").suffix(3).prefix(2).joined(separator: "\n")
        let doubled = dnctl.replacingOccurrences(of: headers, with: headers + "\n" + headers)
        #expect(UplinkShaperParsing.queues(doubled)[18001]?.stats == stats)
        try withKernel { kernel, engine in
            try seedLegacy(kernel, engine)
            kernel.combinedListing = dnctl
            kernel.rules = pfctl
            let broken = try engine.execute(.init(command: .status))
            #expect(!broken.enabled && !broken.pfAnchorActive && broken.phase == .blocked)
            #expect(broken.highQueueStats == stats && broken.bulkQueueStats == nil)
            kernel.rules = pfctl.replacingOccurrences(of: "dummynet out on", with: "dummynet out quick on")
            #expect(try engine.execute(.init(command: .status)).phase == .blocked)
            let rows = expandedAnchor(.init(interface: "en0"))
            kernel.rules = rows.enumerated().map { "@\($0.offset) \($0.element)" }.joined(separator: "\n")
            let fixed = try engine.execute(.init(command: .status))
            #expect(fixed.enabled && fixed.pfAnchorActive && fixed.highQueueStats == stats && fixed.bulkQueueStats == nil)
            #expect(kernel.operations.contains(["-a", "com.apple/dev.ftop.uplink-shaper", "-s", "dummynet"]))
            kernel.rules = kernel.rules.replacingOccurrences(of: "@21 dummynet out quick", with: "@21 dummynet out")
            #expect(try engine.execute(.init(command: .status)).phase == .blocked)
        }
    }

    @Test func dnctlParsesNumericPipeUnitsAndIsolatesQueueCounters() throws {
        let input = """
            00008:  250.000 Kbit/s    0 ms   16 KB 0 queues (1 buckets) droptail
            18001:    3.500 Mbit/s    0 ms   22 KB 1 queues (1 buckets) droptail
                mask: 0x00 0x00000000/0x0000 -> 0x00000000/0x0000
              0 ip             0.0.0.0/0             0.0.0.0/0        5    10000  0    0   1
            q18001: weight 100 pipe 18001 16 KB 2 queues (1 buckets) droptail
                mask: 0x00 0x00000000/0x0000 -> 0x00000000/0x0000
            BKT Prot ___Source IP/port____ ____Dest. IP/port____ Tot_pkt/bytes Pkt/Byte Drp
              0 udp        192.0.2.1/1343        203.0.113.4/53     123 82343452  6  200   2
            BKT ___Prot___ _flow-id_ ______________Source IPv6/port_______________ _______________Dest. IPv6/port_______________ Tot_pkt/bytes Pkt/Byte Drp
              1 tcp 0 2001:db8::1/1285 2001:db8::2/853  5678901234 98433643212 3 99 4
            q18002: weight 10 pipe 18001 22 KB 1 queues (1 buckets) droptail
              0 ip             0.0.0.0/0             0.0.0.0/0        5    10000  4    8   1
            q18003: weight 5 pipe 18001 16 KB 0 queues (1 buckets) droptail
            q18004: weight 5 pipe 18001 16 KB 1 queues (1 buckets) droptail
              0 ip 0.0.0.0/0 0.0.0.0/0 broken 3 4 3 4
            """
        let pipes = UplinkShaperParsing.pipes(input)
        #expect(pipes.count == 2)
        #expect(pipes[8]?.bandwidthMbps == 0.25)
        #expect(pipes[18001]?.bandwidthMbps == 3.5 && pipes[18001]?.sizeKB == 22)
        let queues = UplinkShaperParsing.queues(input)
        #expect(queues[18001]?.pipe == 18001 && queues[18001]?.weight == 100)
        #expect(queues[18001]?.stats == .init(queueId: 18001, packets: 5678901357, bytes: 98515986664, drops: 6))
        #expect(queues[18002]?.stats == .init(queueId: 18002, packets: 5, bytes: 10000, drops: 1))
        #expect(queues[18003]?.stats == nil && queues[18004]?.stats == nil)
        #expect(UplinkShaperParsing.queues("dnctl: Operation not permitted").isEmpty)
    }

    @Test func physicalInterfaceHandlesTunnelsInactiveDevicesAndIPv6() {
        let services: [UplinkShaperParsing.Service] = [
            .init(name: "lo0", wifi: false), .init(name: "awdl0", wifi: true), .init(name: "bridge0", wifi: false),
            .init(name: "utun0", wifi: false), .init(name: "en4", wifi: false), .init(name: "en7", wifi: true),
        ]
        #expect(UplinkShaperParsing.physicalInterface(primary: ["utun0", "utun4"], activeServices: services) == "en7")
        #expect(UplinkShaperParsing.physicalInterface(primary: ["utun9", "en4"], activeServices: services) == "en4")
        #expect(UplinkShaperParsing.physicalInterface(primary: ["en0"], activeServices: Array(services.dropLast())) == "en4")
        #expect(UplinkShaperParsing.physicalInterface(primary: ["en0"], activeServices: Array(services.dropLast(2))) == nil)
        let mac = "en7: flags=8863<UP,BROADCAST,SMART,RUNNING,SIMPLEX,MULTICAST> mtu 1380\n\toptions=400<CHANNEL_IO>\n\tstatus: active"
        #expect(UplinkShaperParsing.mtu(mac) == 1380)
        #expect(UplinkShaperParsing.mtu("no such interface") == nil)
        #expect(UplinkShaperParsing.mtu("en0: flags=0 mtu 0\n\tmtu 1500") == nil)
    }

    @Test func atomicStoreRejectsCorruptOrInvalidDataWithoutReplacingIt() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "config.json")
        let store = UplinkShaperStore(url: file)
        #expect(try store.load() == .defaults)
        #expect(!FileManager.default.fileExists(atPath: file.path))
        var config = UplinkShaperConfiguration(autoRulesEnabled: true, manualConfig: .init(extraHighPrioPorts: [123, 99, 99]), wifiRules: [.init(ssid: "手机")])
        try store.save(config)
        #expect(try store.load() == config.validated())
        let previous = try Data(contentsOf: file)
        config.manualConfig.interface = "utun1"
        #expect(throws: UplinkShaperValidationError.interface) { try store.save(config) }
        #expect(try Data(contentsOf: file) == previous)
        let damaged = Data("broken".utf8)
        try damaged.write(to: file)
        #expect(throws: UplinkShaperStoreError.invalidStoredData) { try store.load() }
        #expect(try Data(contentsOf: file) == damaged)
        try store.save(.defaults)
        #expect(try store.load() == .defaults)
        #expect(try FileManager.default.contentsOfDirectory(atPath: directory.path) == ["config.json"])
    }

    @Test func legacyStoreMigratesOnLoadAndPersistsOnlyOnExplicitSave() throws {
        let directory = temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        let file = directory.appending(path: "config.json")
        let store = UplinkShaperStore(url: file)
        let expected = UplinkShaperConfiguration(autoRulesEnabled: true, wifiRules: [.init(ssid: "Phone", uploadLimitMbps: 8)])
        let json = String(decoding: try JSONEncoder().encode(expected), as: UTF8.self)
        let legacy = Data(json.replacingOccurrences(of: "18000", with: "18001").utf8)
        try legacy.write(to: file)
        let migrated = try store.load()
        #expect(migrated == expected)
        #expect(try Data(contentsOf: file) == legacy)
        try store.save(migrated)
        let saved = try String(contentsOf: file, encoding: .utf8)
        #expect(saved.contains("18000"))
        #expect(try store.load() == expected)
    }

    @Test func backendAuthorizesOnDemandAndKeepsArmedSession() async throws {
        let mock = Transport()
        let backend: any UplinkShaperBackend = UplinkShaperSessionBackend(start: { _ in mock.start() }, resolve: { "en4" }, hasState: { false })
        _ = try await backend.reconcile()
        _ = try await backend.disable()
        #expect(mock.starts == 0)
        let armed = try await backend.setArmed(true)
        #expect(armed.phase == .waiting && mock.starts == 1)
        let enabled = try await backend.enable(.init())
        #expect(enabled.activeInterface == "en4")
        _ = try await backend.updateBandwidth(8)
        let waiting = try await backend.disable()
        #expect(waiting.phase == .waiting && mock.closes == 0)
        _ = try await backend.enable(.init(interface: "en8"))
        _ = try await backend.setArmed(false)
        #expect(mock.starts == 1 && mock.closes == 0)
        _ = try await backend.disable()
        #expect(mock.closes == 1)
        #expect(mock.commands == [.reconcile, .enable, .updateBandwidth, .disable, .enable, .status, .disable, .shutdown])
        _ = try await backend.enable(.init())
        try await backend.shutdown()
        #expect(mock.starts == 2 && mock.closes == 2 && mock.commands.last == .shutdown)
    }

    @Test func backendRejectsBeforeAuthorizationAndDistinguishesCancellation() async throws {
        let backend = UplinkShaperSessionBackend(start: { _ in throw UplinkShaperError.authorizationCancelled }, resolve: { nil }, hasState: { false })
        await #expect(throws: UplinkShaperValidationError.interface) { try await backend.enable(.init(interface: "lo0")) }
        await #expect(throws: UplinkShaperError.noInterface) { try await backend.enable(.init()) }
        await #expect(throws: UplinkShaperError.inactive) { try await backend.updateBandwidth(3) }
        await #expect(throws: UplinkShaperError.authorizationCancelled) { try await backend.setArmed(true) }
        await #expect(throws: UplinkShaperError.authorizationCancelled) { try await backend.enable(.init(interface: "en1")) }
        try await backend.shutdown()
        let rejected = Transport(reject: .reconcile)
        let idle = UplinkShaperSessionBackend(start: { _ in rejected.start() }, resolve: { nil }, hasState: { true })
        await #expect(throws: UplinkShaperError.worker("Rejected")) { try await idle.setArmed(true) }
        #expect(rejected.closes == 1)
    }

    @Test func decimalRatesVerifyAtIntegerKilobits() throws {
        for (rate, reading) in [(0.3, "300.000 Kbit/s"), (1.15, "1.150 Mbit/s"), (2.345, "2.345 Mbit/s"), (2.35, "2.350 Mbit/s"), (0.3, "300.001 Kbit/s")] {
            try withKernel { kernel, engine in
                let config = UplinkShaperConfig(interface: "en0", uploadLimitMbps: rate, preset: .custom)
                kernel.pipeRate = reading
                kernel.queueKB = 16
                let result = try engine.execute(.init(command: .enable, config: config))
                #expect(result.enabled && result.phase == .active)
                #expect(!kernel.operations.contains(["-X", "5678"]))
                kernel.pipeRate = "\(config.bandwidthKbps + 1).000 Kbit/s"
                #expect(try engine.execute(.init(command: .status)).phase == .blocked)
                _ = try engine.execute(.init(command: .disable))
            }
        }
    }

    @Test func legacyJournalKeepsOriginalIdsForCleanupAndMigration() throws {
        for command: ShaperRequest.Command in [.disable, .reconcile, .enable] {
            try withKernel { kernel, original in
                try seedLegacy(kernel, original)
                #expect(try ShaperState.load(from: original.file)?.pipeId == 18001)
                var engine = original
                if command == .reconcile {
                    engine = ShaperEngine(parent: 200, file: original.file, run: kernel.run, isAlive: { _ in false })
                }
                let result = try engine.execute(.init(command: command, config: command == .enable ? .init(interface: "en0") : nil))
                let changes = kernel.operations.filter { $0.contains("delete") || $0.contains("config") }
                #expect(changes.prefix(2) == [["-q", "queue", "delete", "18001", "18002"], ["-q", "pipe", "delete", "18001"]])
                if command == .enable {
                    #expect(result.enabled && result.originalMtu == 1500 && result.currentMtu == 1380)
                    #expect(!kernel.operations.contains(["-E"]) && !kernel.operations.contains(["-X", "5678"]))
                    #expect(changes.dropFirst(2).first == ["pipe", "18000", "config", "bw", "3500Kbit/s", "queue", "22Kbytes"])
                    #expect(try ShaperState.load(from: engine.file)?.pipeId == 18000)
                    _ = try engine.execute(.init(command: .disable))
                }
                #expect(!kernel.pipe && !kernel.queues && !kernel.token && kernel.mtu["en0"] == 1500)
                #expect(try ShaperState.load(from: engine.file) == nil)
            }
        }
    }

    @Test func migrationRejectsForeignPipeAndNondefaultJournalCollisions() throws {
        try withKernel { kernel, engine in
            try seedLegacy(kernel, engine)
            kernel.combinedListing = "18000: 3.500 Mbit/s 0 ms 22 KB 0 queues (1 buckets) droptail"
            #expect(throws: UplinkShaperError.self) { try engine.execute(.init(command: .enable, config: .init(interface: "en0"))) }
            #expect(!kernel.operations.contains { $0.contains("delete") || $0.contains("config") })
            #expect(try ShaperState.load(from: engine.file)?.pipeId == 18001)
            for config in [
                UplinkShaperConfig(interface: "en0", pipeId: 18002), .init(interface: "en0", pipeId: 18001, bulkQueueId: 19002),
                .init(interface: "en0", uploadLimitMbps: 0, pipeId: 18001),
            ] {
                try ShaperState(config, originalMtu: 1500, token: 5678, ownerPid: 100).save(to: engine.file)
                #expect(throws: UplinkShaperError.invalidState) { try ShaperState.load(from: engine.file) }
            }
        }
    }

    @Test func verifiedRateChangeReturnsLiveMTUWithoutClamp() throws {
        try withKernel { kernel, engine in
            _ = try engine.execute(.init(command: .enable, config: .init(interface: "en0", enableMtuClamp: false)))
            kernel.mtu["en0"] = 1460
            let result = try engine.execute(.init(command: .updateBandwidth, uploadLimitMbps: 2.35))
            #expect(result.currentMtu == 1460 && result.originalMtu == 1500)
            #expect(result.enabled && result.uploadLimitMbps == 2.35 && result.highQueueStats?.packets == 7 && result.bulkQueueStats?.drops == 2)
            #expect(try ShaperState.load(from: engine.file)?.uploadLimitMbps == 2.35)
        }
    }

    @Test func updateFailureRestoresBothQueuesAndOriginalJournal() throws {
        for failure in ["configure", "missing high", "inspect", "save"] {
            try withKernel { kernel, original in
                var engine = original
                _ = try engine.execute(.init(command: .enable, config: .init(interface: "en0")))
                let before = try Data(contentsOf: engine.file)
                kernel.operations.removeAll()
                switch failure {
                case "configure": kernel.reject = ["queue", "18002", "config", "pipe", "18000", "weight", "10", "queue", "62Kbytes"]
                case "missing high": kernel.loseHighOnce = true
                case "inspect": kernel.reject = ["-s", "References"]
                default: engine.persist = { _, _ in throw UplinkShaperError.worker("Journal unavailable.") }
                }
                do {
                    _ = try engine.execute(.init(command: .updateBandwidth, uploadLimitMbps: 10))
                    Issue.record("Unexpected success for \(failure)")
                } catch let error as UplinkShaperError {
                    if failure == "missing high" { #expect(error.localizedDescription.contains("high-queue")) }
                }
                #expect(
                    kernel.operations.suffix(3) == [
                        ["pipe", "18000", "config", "bw", "3500Kbit/s", "queue", "22Kbytes"],
                        ["queue", "18001", "config", "pipe", "18000", "weight", "100", "queue", "16Kbytes"],
                        ["queue", "18002", "config", "pipe", "18000", "weight", "10", "queue", "22Kbytes"],
                    ])
                #expect(try Data(contentsOf: engine.file) == before)
                kernel.reject = nil
                #expect(try engine.execute(.init(command: .status)).enabled)
            }
        }
    }

    @Test func reportsEveryFailedKernelCheck() throws {
        try withKernel { kernel, engine in
            _ = try engine.execute(.init(command: .enable, config: .init(interface: "en0")))
            kernel.rules = ""
            kernel.token = false
            kernel.combinedListing = ""
            kernel.mtu["en0"] = 1500
            let result = try engine.execute(.init(command: .status))
            #expect(!result.enabled && result.phase == .blocked)
            #expect(result.message.contains("pf-anchor, pf-token, pipe, high-queue, bulk-queue, mtu"))
        }
    }

    @Test func macOS27BulkTrafficCanHideHighFromTheTextListing() throws {
        // Owner's dev30 combined listing. The 22 expanded PF rows below are
        // from this host's -vn dry run, matching the reported live selectors.
        let listing = """
            18001:   3.500 Mbit/s    0 ms  22 KB 0 queues (1 buckets) droptail
                mask: 0x00 0x00000000/0x0000 -> 0x00000000/0x0000
            q18002: weight 10 pipe 18001  22 KB 1 queues (1 buckets) droptail
                mask: 0x00 0x00000000/0x0000 -> 0x00000000/0x0000
            BKT Prot ___Source IP/port____ ____Dest. IP/port____ Tot_pkt/bytes Pkt/Byte Drp
              0 tcp      192.168.5.4/56745  117.184.223.74/8443  69198 66742051  0    0 3414
            """
        let pf = """
            dummynet out quick on en0 inet proto icmp from any to ! <uplink_shaper_lan4> queue 18001
            dummynet out quick on en0 inet6 proto ipv6-icmp from any to ! <uplink_shaper_lan6> queue 18001
            dummynet out quick on en0 inet proto udp from any to ! <uplink_shaper_lan4> port = 53 queue 18001
            dummynet out quick on en0 inet proto udp from any to ! <uplink_shaper_lan4> port = 853 queue 18001
            dummynet out quick on en0 inet proto tcp from any to ! <uplink_shaper_lan4> port = 53 queue 18001
            dummynet out quick on en0 inet proto tcp from any to ! <uplink_shaper_lan4> port = 853 queue 18001
            dummynet out quick on en0 inet6 proto udp from any to ! <uplink_shaper_lan6> port = 53 queue 18001
            dummynet out quick on en0 inet6 proto udp from any to ! <uplink_shaper_lan6> port = 853 queue 18001
            dummynet out quick on en0 inet6 proto tcp from any to ! <uplink_shaper_lan6> port = 53 queue 18001
            dummynet out quick on en0 inet6 proto tcp from any to ! <uplink_shaper_lan6> port = 853 queue 18001
            no dummynet out quick on en0 inet proto icmp from any to ! <uplink_shaper_lan4>
            no dummynet out quick on en0 inet6 proto ipv6-icmp from any to ! <uplink_shaper_lan6>
            no dummynet out quick on en0 inet proto udp from any to ! <uplink_shaper_lan4> port = 53
            no dummynet out quick on en0 inet proto udp from any to ! <uplink_shaper_lan4> port = 853
            no dummynet out quick on en0 inet proto tcp from any to ! <uplink_shaper_lan4> port = 53
            no dummynet out quick on en0 inet proto tcp from any to ! <uplink_shaper_lan4> port = 853
            no dummynet out quick on en0 inet6 proto udp from any to ! <uplink_shaper_lan6> port = 53
            no dummynet out quick on en0 inet6 proto udp from any to ! <uplink_shaper_lan6> port = 853
            no dummynet out quick on en0 inet6 proto tcp from any to ! <uplink_shaper_lan6> port = 53
            no dummynet out quick on en0 inet6 proto tcp from any to ! <uplink_shaper_lan6> port = 853
            dummynet out quick on en0 inet from any to ! <uplink_shaper_lan4> queue 18002
            dummynet out quick on en0 inet6 from any to ! <uplink_shaper_lan6> queue 18002
            """
        let bulk = UplinkShaperQueueStats(queueId: 18002, packets: 69198, bytes: 66742051, drops: 3414)
        try withKernel { kernel, original in
            var engine = original
            try seedLegacy(kernel, engine)
            kernel.combinedListing = listing
            kernel.rules = pf
            let missing = try engine.execute(.init(command: .status))
            #expect(!missing.enabled && missing.phase == .blocked && missing.pfAnchorActive && missing.pfTokenPresent)
            #expect(missing.highQueueStats == nil && missing.bulkQueueStats == bulk && missing.currentMtu == 1380)
            #expect(missing.message == "The kernel shaper state is incomplete (missing or mismatched: high-queue).")

            let both = dummynetFixture(pipe: 18001)
            engine.readSnapshot = { ShaperDummynetSnapshot.decode(both) }
            let verified = try engine.execute(.init(command: .status))
            #expect(verified.enabled && verified.phase == .active && verified.message.isEmpty)
            #expect(verified.bulkQueueStats == bulk && verified.highQueueStats == nil)
            let absent = dummynetFixture(pipe: 18001, includeHigh: false)
            engine.readSnapshot = { ShaperDummynetSnapshot.decode(absent) }
            #expect(try engine.execute(.init(command: .status)).message == missing.message)
        }
    }

    @Test func packedSnapshotUsesKernelStrideAndRejectsIncompleteOrUnknownLayouts() throws {
        let data = dummynetFixture(highFlow: true)
        let snapshot = try #require(ShaperDummynetSnapshot.decode(data))
        #expect(snapshot.pipes[18000]?.bandwidthMbps == 3.5 && snapshot.pipes[18000]?.sizeKB == 22)
        #expect(snapshot.queues[18002]?.stats == .init(queueId: 18002, packets: 69198, bytes: 66742051, drops: 3414))
        #expect(snapshot.queues[18001]?.stats == .init(queueId: 18001, packets: 20, bytes: 1174, drops: 0))
        #expect(snapshot.queues[18001]?.pipe == 18000 && snapshot.queues[18001]?.weight == 100 && snapshot.queues[18001]?.sizeKB == 16)
        for end in [1, 351, 535, 711, 895, data.count - 1] {
            #expect(ShaperDummynetSnapshot.decode(data.prefix(end)) == nil)
        }
        var malformed = data
        malformed[0] = 1
        #expect(ShaperDummynetSnapshot.decode(malformed) == nil)
        malformed = data
        malformed[352 + 0x64 + 3] = 0xff
        #expect(ShaperDummynetSnapshot.decode(malformed) == nil)
        malformed = data
        malformed[712 + 8] = data[352 + 8]  // Duplicate Bulk ID at the real High header.
        #expect(ShaperDummynetSnapshot.decode(malformed) == nil)
        malformed = data
        malformed[data.count - 1] = 1
        #expect(ShaperDummynetSnapshot.decode(malformed) == nil)
    }

    @Test func hiddenForeignQueueStopsPreflightBeforeAnyChanges() throws {
        try withKernel { kernel, original in
            var engine = original
            kernel.combinedListing = "q19002: weight 10 pipe 19000 22 KB 1 queues (1 buckets) droptail"
            let hidden = dummynetFixture(pipe: 19000)
            engine.readSnapshot = { ShaperDummynetSnapshot.decode(hidden) }
            #expect(throws: UplinkShaperError.self) { try engine.execute(.init(command: .enable, config: .init(interface: "en0"))) }
            #expect(!kernel.operations.contains { $0.contains("delete") || $0.contains("config") })
            let saved = try ShaperState.load(from: engine.file)
            #expect(saved == nil)
        }
    }

    @Test func repeatedEnableHotUpdateSwitchAndCleanup() throws {
        try withKernel { kernel, engine in
            let first = try engine.execute(.init(command: .enable, config: .init(interface: "en0")))
            #expect(first.enabled && first.currentMtu == 1380 && first.originalMtu == 1500)
            #expect(first.highQueueStats?.packets == 7)
            _ = try engine.execute(.init(command: .enable, config: .init(interface: "en0", targetMtu: 1350)))
            #expect(kernel.operations.filter { $0 == ["-E"] }.count == 1)
            #expect(try ShaperState.load(from: engine.file)?.originalMtu == 1500)
            kernel.operations.removeAll()
            let hot = try engine.execute(.init(command: .updateBandwidth, uploadLimitMbps: 10))
            #expect(hot.uploadLimitMbps == 10 && hot.queueSizeKB == 62)
            #expect(hot.enabled && hot.pfAnchorActive && hot.pfTokenPresent && hot.currentMtu == 1350)
            #expect(hot.highQueueStats?.packets == 7 && hot.bulkQueueStats?.bytes == 2048)
            #expect(
                kernel.operations == [
                    ["pipe", "18000", "config", "bw", "10000Kbit/s", "queue", "62Kbytes"],
                    ["queue", "18001", "config", "pipe", "18000", "weight", "100", "queue", "16Kbytes"],
                    ["queue", "18002", "config", "pipe", "18000", "weight", "10", "queue", "62Kbytes"],
                    ["-a", "com.apple/dev.ftop.uplink-shaper", "-s", "dummynet"], ["-s", "References"],
                    ["pipe", "show"], ["queue", "show"], ["en0"],
                ])
            let switched = try engine.execute(.init(command: .enable, config: .init(interface: "en9")))
            #expect(switched.originalMtu == 1492 && kernel.mtu["en0"] == 1500 && kernel.mtu["en9"] == 1380)
            #expect(!kernel.operations.contains(["-E"]))
            let disabled = try engine.execute(.init(command: .disable))
            #expect(!disabled.enabled && kernel.mtu["en9"] == 1492)
            #expect(kernel.operations.contains(["-a", "com.apple/dev.ftop.uplink-shaper", "-F", "all"]))
            #expect(kernel.operations.contains(["-q", "queue", "delete", "18001", "18002"]))
            #expect(kernel.operations.contains(["-q", "pipe", "delete", "18000"]))
            #expect(kernel.operations.contains(["-X", "5678"]))
            #expect(try ShaperState.load(from: engine.file) == nil)
            #expect(!kernel.operations.contains(["-d"]) && !kernel.operations.contains(["-F", "all"]))
        }
    }

    @Test func refusesInvalidCommandsStateAndForeignObjects() throws {
        try withKernel { kernel, engine in
            for request in [
                ShaperRequest(command: .enable, config: .init(interface: "auto")), .init(command: .enable, config: .init(interface: "en0;id")),
                .init(command: .enable, config: .init(interface: "en0", uploadLimitMbps: 1001)), .init(command: .disable, uploadLimitMbps: 2),
            ] {
                #expect(throws: (any Error).self) { try engine.execute(request) }
            }
            try Data("broken".utf8).write(to: engine.file)
            #expect(throws: UplinkShaperError.invalidState) { try engine.execute(.init(command: .reconcile)) }
            #expect(kernel.operations.isEmpty)
            try FileManager.default.removeItem(at: engine.file)
            kernel.pipe = true
            #expect(throws: UplinkShaperError.self) { try engine.execute(.init(command: .enable, config: .init(interface: "en0"))) }
            #expect(!kernel.operations.contains { $0.contains("config") || $0.contains("delete") })
        }
    }

    @Test func failuresRollBackAndOrphansReconcile() throws {
        try withKernel { kernel, engine in
            kernel.reject = ["en0", "mtu", "1380"]
            #expect(throws: UplinkShaperError.self) { try engine.execute(.init(command: .enable, config: .init(interface: "en0"))) }
            #expect(!kernel.token && !kernel.pipe && !kernel.queues && kernel.mtu["en0"] == 1500)
            kernel.reject = nil
            _ = try engine.execute(.init(command: .enable, config: .init(interface: "en0")))
            kernel.reject = ["queue", "18002", "config", "pipe", "18000", "weight", "10", "queue", "62Kbytes"]
            #expect(throws: UplinkShaperError.self) { try engine.execute(.init(command: .updateBandwidth, uploadLimitMbps: 10)) }
            #expect(try ShaperState.load(from: engine.file)?.uploadLimitMbps == 3.5)
            #expect(kernel.operations.contains(["pipe", "18000", "config", "bw", "3500Kbit/s", "queue", "22Kbytes"]))
            let next = ShaperEngine(parent: 200, file: engine.file, run: kernel.run, isAlive: { _ in true })
            #expect(throws: UplinkShaperError.sessionBusy) { try next.execute(.init(command: .reconcile)) }
            try next.restoreOnExit()
            #expect(kernel.token)
            let orphan = ShaperEngine(parent: 200, file: engine.file, run: kernel.run, isAlive: { _ in false })
            kernel.reject = ["en0", "mtu", "1500"]
            #expect(throws: UplinkShaperError.self) { try orphan.execute(.init(command: .reconcile)) }
            #expect(try ShaperState.load(from: engine.file) != nil)
            kernel.reject = nil
            _ = try orphan.execute(.init(command: .reconcile))
            #expect(!kernel.token && !kernel.pipe && !kernel.queues && kernel.mtu["en0"] == 1500)
            #expect(try ShaperState.load(from: engine.file) == nil)
        }
    }

    @Test func staleKernelAndClampToggle() throws {
        try withKernel { kernel, engine in
            _ = try engine.execute(.init(command: .enable, config: .init(interface: "en0")))
            kernel.malformedReferences = true
            #expect(throws: UplinkShaperError.self) { try engine.execute(.init(command: .enable, config: .init(interface: "en0"))) }
            #expect(kernel.operations.filter { $0 == ["-E"] }.count == 1)
            kernel.malformedReferences = false
            kernel.token = false
            _ = try engine.execute(.init(command: .enable, config: .init(interface: "en0", enableMtuClamp: false)))
            #expect(kernel.operations.filter { $0 == ["-E"] }.count == 2)
            #expect(kernel.mtu["en0"] == 1500)
            kernel.pipeRate = "0.500 Mbit/s"
            #expect(try engine.execute(.init(command: .status)).phase == .blocked)
            kernel.pipeRate = "3.500 Mbit/s"
            kernel.rules = ""
            #expect(try engine.execute(.init(command: .status)).phase == .blocked)
            #expect(try engine.execute(.init(command: .reconcile)).phase == .off)
            #expect(!kernel.token && !kernel.pipe && !kernel.queues)
        }
    }

    @Test func interruptedPollRetriesWithOnlyTheRemainingTime() throws {
        var time = DispatchTime(uptimeNanoseconds: 1_000_000)
        var timeouts: [Int32] = []
        try ShaperSocketSession.waitForWorker(7, now: { time }) { ready, timeout in
            timeouts.append(timeout)
            if timeouts.count == 1 {
                time = time + .milliseconds(3750)
                errno = EINTR
                return -1
            }
            ready.revents = Int16(POLLIN)
            return 1
        }
        #expect(timeouts == [10000, 6250])

        timeouts.removeAll()
        #expect(throws: UplinkShaperError.workerUnavailable) {
            try ShaperSocketSession.waitForWorker(7, now: { time }) { _, timeout in
                timeouts.append(timeout)
                time = time + .seconds(6)
                errno = EINTR
                return -1
            }
        }
        #expect(timeouts == [10000, 4000])
    }

    @Test func privateRendezvousConsumesTokenExactlyOnce() throws {
        let endpoint = try ShaperEndpoint()
        defer { endpoint.remove() }
        let token = Data(repeating: 42, count: 32)
        try endpoint.writeToken(token)
        let peer = try ShaperEndpoint(socket: endpoint.path, token: endpoint.tokenFile)
        let listener = try endpoint.openSocket(listening: true)
        let connection = try peer.openSocket(listening: false)
        defer { try? connection.close() }
        try ShaperSocketSession.waitForWorker(listener.fileDescriptor)
        let incoming = accept(listener.fileDescriptor, nil, nil)
        try #require(incoming >= 0)
        defer { close(incoming) }
        #expect(try ShaperEndpoint.peer(connection.fileDescriptor).pid == getpid())
        #expect(try ShaperEndpoint.peer(incoming).uid == getuid())
        #expect(try peer.takeToken(owner: getuid()) == token)
        #expect(!FileManager.default.fileExists(atPath: endpoint.tokenFile))
        #expect(throws: UplinkShaperError.transport) { try peer.takeToken(owner: getuid()) }
        #expect(throws: UplinkShaperError.transport) { try ShaperEndpoint(socket: endpoint.path, token: "/tmp/unrelated") }
    }

    @Test(arguments: [false, true])
    func kqueueCleansOnDisconnectOrParentExit(parentExit: Bool) throws {
        let directory = temporaryDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = directory.appending(path: "journal")
        let process = Process()
        let input = Pipe()
        process.executableURL = URL(fileURLWithPath: "/bin/cat")
        process.standardInput = input
        process.standardOutput = FileHandle.nullDevice
        try process.run()
        defer { try? input.fileHandleForWriting.close() }
        let parent = process.processIdentifier
        var pair = [Int32](repeating: -1, count: 2)
        try #require(socketpair(AF_UNIX, SOCK_STREAM, 0, &pair) == 0)
        let (client, worker) = (pair[0], pair[1])
        defer { close(client) }
        try ShaperTools.configureSocket(client, timeout: 3)
        try ShaperTools.configureSocket(worker, timeout: 3)
        let done = DispatchSemaphore(value: 0)
        let token = Data(repeating: 93, count: 32)
        DispatchQueue.global().async {
            defer {
                close(worker)
                done.signal()
            }
            let fake = FakeKernel()
            let engine = ShaperEngine(parent: parent, file: file, run: fake.run)
            try? UplinkShaperWorker.serve(socket: worker, token: token, engine: engine)
            #expect(!fake.token && !fake.pipe && !fake.queues && fake.mtu["en0"] == 1500)
        }
        #expect(try ShaperWire.receive(ShaperHandshake.self, from: client).token == token)
        try ShaperWire.send(ShaperRequest(command: .enable, config: .init(interface: "en0")), to: client)
        let reply = try ShaperWire.receive(ShaperReply.self, from: client)
        #expect(reply.status?.enabled == true)
        #expect(try ShaperState.load(from: file) != nil)
        if parentExit {
            try ShaperTools.writeAll(Data("{".utf8), to: client)
            // The test owns this otherwise idle /bin/cat child.
            try #require(kill(parent, SIGKILL) == 0)
        } else {
            shutdown(client, SHUT_RDWR)
        }
        #expect(done.wait(timeout: .now() + 3) == .success)
        #expect(try ShaperState.load(from: file) == nil)
    }

    private func temporaryDirectory() -> URL {
        FileManager.default.temporaryDirectory.appending(path: "ftop-shaper-test-" + UUID().uuidString)
    }

    private func seedLegacy(_ kernel: FakeKernel, _ engine: ShaperEngine) throws {
        let config = UplinkShaperConfig(interface: "en0", pipeId: 18001)
        try ShaperState(config, originalMtu: 1500, token: 5678, ownerPid: engine.parent).save(to: engine.file)
        kernel.pipeId = "18001"
        kernel.pipe = true
        kernel.high = true
        kernel.bulk = true
        kernel.token = true
        kernel.mtu["en0"] = 1380
        kernel.rules = expandedAnchor(config).joined(separator: "\n")
    }

    private func withKernel(_ operation: (FakeKernel, ShaperEngine) throws -> Void) throws {
        let directory = temporaryDirectory()
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let kernel = FakeKernel()
        let engine = ShaperEngine(parent: 100, file: directory.appending(path: "journal"), run: kernel.run, isAlive: { _ in true })
        try operation(kernel, engine)
    }
}

/// pfctl expands protocol and port macros into separate rules on readback.
private func expandedAnchor(_ config: UplinkShaperConfig) -> [String] {
    let ports = Set([53, 853] + config.extraHighPrioPorts).sorted()
    let families = [("inet", "icmp", "lan4"), ("inet6", "ipv6-icmp", "lan6")]
    let prefix = "dummynet out quick on \(config.interface)"
    var control = families.map { family, icmp, table in
        "\(prefix) \(family) proto \(icmp) from any to ! <uplink_shaper_\(table)>"
    }
    for (family, _, table) in families {
        for transport in ["udp", "tcp"] {
            for port in ports {
                control.append("\(prefix) \(family) proto \(transport) from any to ! <uplink_shaper_\(table)> port = \(port)")
            }
        }
    }
    let bulk = families.map { family, _, table in "\(prefix) \(family) from any to ! <uplink_shaper_\(table)> queue \(config.bulkQueueId)" }
    return control.map { "\($0) queue \(config.highQueueId)" } + control.map { "no \($0)" } + bulk
}

/// Synthetic 64-bit GET buffer, independent of the production decoder.
/// Bulk is in bucket 1 and High in bucket 2. With one Bulk flow the next
/// header is at 712. dnctl checks 720, where the queue ID sits instead.
private func dummynetFixture(pipe: UInt16 = 18000, includeHigh: Bool = true, highFlow: Bool = false) -> Data {
    var data = Data(count: 352 + 184 * (2 + (includeHigh ? 1 : 0) + (highFlow ? 1 : 0)))
    func put<T: FixedWidthInteger>(_ offset: Int, _ value: T) {
        withUnsafeBytes(of: value.littleEndian) { data.replaceSubrange(offset..<(offset + $0.count), with: $0) }
    }
    func queue(_ offset: Int, _ id: UInt16, weight: UInt32, kb: UInt32, populated: Bool) {
        put(offset, UInt64(0x8000))
        put(offset + 8, id)
        put(offset + 10, UInt16(8))
        put(offset + 24, pipe)
        put(offset + 28, weight)
        put(offset + 32, kb * 1024)
        put(offset + 100, UInt32(populated ? 1 : 0))
    }
    put(0, UInt64(0x4000))
    put(8, UInt32(pipe))
    put(12, UInt32(3_500_000))
    put(178, UInt16(8))
    put(200, UInt32(22528))
    queue(352, 18002, weight: 10, kb: 22, populated: true)
    put(536 + 96, UInt64(69198))
    put(536 + 104, UInt64(66742051))
    put(536 + 112, UInt32(3414))
    if includeHigh {
        queue(712, 18001, weight: 100, kb: 16, populated: highFlow)
        if highFlow {
            put(896 + 96, UInt64(20))
            put(896 + 104, UInt64(1174))
        }
    }
    return data
}

private final class FakeKernel {
    var operations: [[String]] = []
    var mtu = ["en0": 1500, "en9": 1492]
    var token = false
    var malformedReferences = false
    var pipe = false
    var pipeId = "18000"
    var pipeRate: String?
    var configuredRate = "3500 Kbit/s"
    var queueKB = 22
    var high = false
    var bulk = false
    var loseHighOnce = false
    var queues: Bool { high || bulk }
    var combinedListing: String?
    var rules = ""
    var reject: [String]?

    func run(_ tool: ShaperTool, _ args: [String], _ input: String?) -> ShaperToolResult {
        operations.append(args)
        if args == reject { return .init(output: "", succeeded: false) }
        var output = ""
        switch tool {
        case .interface:
            if args.count == 3 { mtu[args[0]] = Int(args[2]) }
            output = "\(args[0]): flags=8863<UP> mtu \(mtu[args[0]] ?? 0)"
        case .pf:
            if args == ["-E"] {
                token = true
                output = "PF enabled\nToken : 5678\n"
            } else if args == ["-X", "5678"] {
                token = false
            } else if args == ["-s", "References"] {
                output = token ? "TOKENS:\nPID Process Name TOKEN TIMESTAMP\n300 pfctl 5678 1 days" : "No pf_enabled references"
                if malformedReferences { output = "TOKENS:\n300 pfctl unreadable 1 days" }
            } else if args.contains("-F") {
                rules = ""
            } else if args.last == "dummynet" {
                output = rules
            } else if let input, !args.contains("-n"),
                let name = mtu.keys.first(where: { input.contains("on \($0) ") })
            {
                rules = expandedAnchor(.init(interface: name)).joined(separator: "\n")
            }
        case .dn:
            if args.last == "show", let combinedListing { return .init(output: combinedListing) }
            if args == ["pipe", "show"], pipe { output = "\(pipeId): \(pipeRate ?? configuredRate) 0 ms \(queueKB) KB 0 queues (1 buckets) droptail" }
            if args == ["queue", "show"] {
                if high { output += "q18001: weight 100 pipe \(pipeId) 16 KB 1 queues (1 buckets) droptail\n  0 ip 0.0.0.0/0 0.0.0.0/0 7 750 0 0 0\n" }
                if bulk { output += "q18002: weight 10 pipe \(pipeId) \(queueKB) KB 1 queues (1 buckets) droptail\n  0 tcp 0.0.0.0/0 0.0.0.0/0 11 2048 0 0 2\n" }
            }
            if args.contains("config") {
                if args[0] == "pipe" {
                    pipe = true
                    pipeId = args[1]
                    configuredRate = args[4].replacingOccurrences(of: "Kbit/s", with: " Kbit/s")
                    queueKB = Int(args[6].prefix(while: \.isNumber)) ?? 0
                } else if args[1] == "18001" {
                    high = !loseHighOnce
                    loseHighOnce = false
                } else if args[1] == "18002" {
                    bulk = true
                }
            } else if args.contains("delete") {
                if args[1] == "pipe", args.last == pipeId { pipe = false }
                if args[1] == "queue" {
                    if args.contains("18001") { high = false }
                    if args.contains("18002") { bulk = false }
                }
            }
        }
        return .init(output: output)
    }
}

private final class Transport: ShaperTransport, @unchecked Sendable {
    private let reject: ShaperRequest.Command?
    init(reject: ShaperRequest.Command? = nil) { self.reject = reject }
    private let lock = NSLock()
    private var launches = 0
    private var closed = 0
    private var requests = [ShaperRequest.Command]()
    private var current = UplinkShaperStatus()
    var starts: Int { lock.withLock { launches } }
    var closes: Int { lock.withLock { closed } }
    var commands: [ShaperRequest.Command] { lock.withLock { requests } }

    func start() -> Transport {
        lock.withLock { launches += 1 }
        return self
    }

    func send(_ request: ShaperRequest) throws -> UplinkShaperStatus {
        try lock.withLock {
            requests.append(request.command)
            if request.command == reject { throw UplinkShaperError.worker("Rejected") }
            switch request.command {
            case .enable: current = .init(enabled: true, activeInterface: request.config?.interface, phase: .active)
            case .updateBandwidth: current.uploadLimitMbps = request.uploadLimitMbps
            case .disable, .shutdown: current = .init()
            case .reconcile, .status: break
            }
            return current
        }
    }

    func closeConnection() { lock.withLock { closed += 1 } }
}
