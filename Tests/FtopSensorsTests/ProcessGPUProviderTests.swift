import Foundation
import FtopCore
import Testing

@testable import FtopSensors

@Suite struct ProcessGPUProviderTests {
    private func counter(_ id: UInt64 = 1, pid: Int32 = 10, uniqueID: UInt64 = 100, times: [UInt64] = [100]) -> ProcessGPUCounter {
        ProcessGPUCounter(clientID: id, pid: pid, uniqueID: uniqueID, name: "Fixture \(pid)", times: times)
    }

    @Test func firstObservationIsUnknownAndStableZeroIsRealZero() throws {
        var rates = ProcessGPURates()
        let observation1 = rates.consume([counter(times: [0])], now: 1)
        #expect(observation1 == nil)
        let observation2 = rates.consume([counter(times: [0])], now: 2)
        let rows = try #require(observation2)
        #expect(rows.count == 1)
        #expect(rows.first?.percent == 0)
    }

    @Test func nanosecondDeltasCanExceedOneHundredPercentWithoutClamping() throws {
        var rates = ProcessGPURates()
        _ = rates.consume([counter(times: [100, 200])], now: 1)
        let observation3 = rates.consume([counter(times: [2_000_000_100, 1_000_000_200])], now: 3)
        let rows = try #require(observation3)
        #expect(rows.first?.percent == 150)
    }

    @Test func clientsAreDifferencedBeforeTheirProcessIsSummed() throws {
        var rates = ProcessGPURates()
        _ = rates.consume([counter(1, times: [9_000_000_000]), counter(2, times: [1_000_000_000])], now: 1)
        let observation4 = rates.consume([counter(1, times: [9_200_000_000]), counter(2, times: [1_300_000_000])], now: 2)
        let rows = try #require(observation4)
        #expect(rows.count == 1)
        #expect(rows.first?.percent == 50)
        // Closing a client cannot subtract its lifetime total or imply idle.
        let observation5 = rates.consume([counter(2, times: [1_400_000_000])], now: 3)
        let incomplete = try #require(observation5)
        #expect(incomplete.isEmpty)
        let observation6 = rates.consume([counter(2, times: [1_600_000_000])], now: 4)
        let settled = try #require(observation6)
        #expect(settled.first?.percent == 20)
    }

    @Test func newClientsDoNotInjectHistoryOrShowPartialProcessTotalsAsZero() throws {
        var rates = ProcessGPURates()
        _ = rates.consume([counter()], now: 1)
        let observation7 = rates.consume([counter(times: [100]), counter(2, times: [8_000_000_000])], now: 2)
        let new = try #require(observation7)
        #expect(new.isEmpty)
        let observation8 = rates.consume([counter(times: [100]), counter(2, times: [8_250_000_000])], now: 3)
        let ready = try #require(observation8)
        #expect(ready.first?.percent == 25)
    }

    @Test func changedCounterArraysAndRegressionsOnlyEstablishANewBaseline() throws {
        var rates = ProcessGPURates()
        _ = rates.consume([counter(times: [100, 200])], now: 1)
        let observation9 = rates.consume([counter(times: [50, 500])], now: 2)
        #expect(try #require(observation9).isEmpty)
        let observation10 = rates.consume([counter(times: [70, 520, 900])], now: 3)
        #expect(try #require(observation10).isEmpty)
        let observation11 = rates.consume([counter(times: [70, 520, 1_000_000_900])], now: 4)
        let result = try #require(observation11)
        #expect(result.first?.percent == 100)
    }

    @Test func aLingeringClientCannotBeRetaggedAfterPIDReuse() throws {
        var rates = ProcessGPURates()
        _ = rates.consume([counter(uniqueID: 100)], now: 1)
        let observation12 = rates.consume([counter(uniqueID: 200, times: [1_000_000_100])], now: 2)
        #expect(try #require(observation12).isEmpty)
        let observation13 = rates.consume([counter(uniqueID: 200, times: [2_000_000_100])], now: 3)
        #expect(try #require(observation13).isEmpty)
        _ = rates.consume([], now: 4)
        let observation14 = rates.consume([counter(2, uniqueID: 200, times: [3_000_000_000])], now: 5)
        #expect(try #require(observation14).isEmpty)
        let observation15 = rates.consume([counter(2, uniqueID: 200, times: [3_100_000_000])], now: 6)
        let ready = try #require(observation15)
        #expect(ready.first?.percent == 10)
    }

    @Test func clockGapsInvalidInputsAndDuplicateClientIDsNeverProduceRates() {
        var rates = ProcessGPURates()
        _ = rates.consume([counter()], now: 1)
        let observation16 = rates.consume([counter(times: [1_000_000_000])], now: 32)
        #expect(observation16 == nil)
        let observation17 = rates.consume([counter(times: [1_000_000_000])], now: 32)
        #expect(observation17 == nil)
        let observation18 = rates.consume([counter()], now: .nan)
        #expect(observation18 == nil)
        let observation19 = rates.consume([counter(), counter()], now: 40)
        #expect(observation19 == nil)
        let observation20 = rates.consume([counter(uniqueID: 0)], now: 41)
        #expect(observation20 == nil)
        let observation21 = rates.consume([counter(times: [])], now: 42)
        #expect(observation21 == nil)
    }

    @Test func nativeSchemaPrefersDirectTotalsAndRejectsUnknownValues() {
        #expect(NativeProcessGPUReader.times([:]) == .none)
        #expect(NativeProcessGPUReader.times(["AppUsage": []]) == .none)
        #expect(NativeProcessGPUReader.times(["AppUsage": [["accumulatedGPUTime": NSNumber(value: 123)]]]) == .values([123]))
        #expect(NativeProcessGPUReader.times(["accumulatedGPUTime": NSNumber(value: 9), "AppUsage": [["accumulatedGPUTime": NSNumber(value: 7)]]]) == .values([9]))
        for invalid: Any in [NSNumber(value: -1), NSNumber(value: 1.5), NSNumber(value: true), "100"] {
            #expect(NativeProcessGPUReader.times(["accumulatedGPUTime": invalid]) == .invalid)
        }
        #expect(NativeProcessGPUReader.times(["AppUsage": [["other": 1]]]) == .invalid)
        #expect(NativeProcessGPUReader.creator("pid 123, Metal Worker")?.pid == 123)
        #expect(NativeProcessGPUReader.creator("pid 123, Metal Worker")?.name == "Metal Worker")
        #expect(NativeProcessGPUReader.creator("123, Worker") == nil)
        #expect(NativeProcessGPUReader.creator("pid 0, Worker") == nil)
    }

    @Test func providerDoesNotDependOnCPUTopListsAndFoldsAppsBeforeTruncating() throws {
        var values: [ProcessGPUCounter] = [
            counter(1, pid: 10, uniqueID: 10, times: [0]), counter(2, pid: 11, uniqueID: 11, times: [0]), counter(3, pid: 12, uniqueID: 12, times: [0]),
        ]
        let provider = ProcessGPUProvider(
            readCounters: { .counters(values) },
            identify: { identity, name in
                ProcessGPUProcessInfo(identity: identity, name: name, appPath: identity.pid == 12 ? "/Other.app" : "/App.app")
            }, limit: 1)
        let first = try #require(provider.sample(base: .unavailable("No CPU helper"), now: 1).value)
        #expect(first.gpuStatus == .loading)
        values[0].times = [200_000_000]; values[1].times = [200_000_000]; values[2].times = [300_000_000]
        let next = try #require(provider.sample(base: .unavailable("No CPU helper"), now: 2).value)
        #expect(next.gpuStatus.isAvailable)
        #expect(next.byGPU.count == 1)
        #expect(next.byGPU.first?.appPath == "/App.app")
        #expect(next.byGPU.first?.gpuPercent == 40)
        #expect(next.byGPU.first?.members.count == 2)
        #expect(next.byGPU.first?.usageAvailable == false)
        #expect(next.top.isEmpty && next.byMemory.isEmpty)
    }

    @Test func aNewHelperCannotTurnAKnownSubtotalIntoAnAppTotal() throws {
        var counters = [counter(1, pid: 10, uniqueID: 100, times: [0])]
        let provider = ProcessGPUProvider(
            readCounters: { .counters(counters) },
            identify: { identity, name in ProcessGPUProcessInfo(identity: identity, name: name, appPath: "/App.app") })
        _ = provider.sample(base: .unavailable("none"), now: 1)
        counters = [
            counter(1, pid: 10, uniqueID: 100, times: [200_000_000]),
            counter(2, pid: 11, uniqueID: 101, times: [10_000_000_000]),
        ]
        let partial = try #require(provider.sample(base: .unavailable("none"), now: 2).value)
        let app = try #require(partial.byGPU.first)
        #expect(partial.gpuStatus.isAvailable)
        #expect(app.appPath == "/App.app")
        #expect(app.gpuPercent == nil)
        #expect(app.members.count == 2)
        #expect(app.members.filter { $0.gpuPercent == nil }.count == 1)
        #expect(app.members.contains { $0.gpuPercent == 20 })
        counters[0].times = [400_000_000]; counters[1].times = [10_100_000_000]
        let complete = try #require(provider.sample(base: .unavailable("none"), now: 3).value)
        #expect(complete.byGPU.first?.gpuPercent == 30)
    }

    @Test func aResetHelperMakesItsAppUnknownUntilEveryHelperHasANewBaseline() throws {
        var counters = [
            counter(1, pid: 10, uniqueID: 100, times: [0]),
            counter(2, pid: 11, uniqueID: 101, times: [0]),
        ]
        let provider = ProcessGPUProvider(
            readCounters: { .counters(counters) },
            identify: { identity, name in ProcessGPUProcessInfo(identity: identity, name: name, appPath: "/App.app") })
        _ = provider.sample(base: .unavailable("none"), now: 1)
        counters[0].times = [100_000_000]; counters[1].times = [200_000_000]
        let ready = try #require(provider.sample(base: .unavailable("none"), now: 2).value)
        #expect(ready.byGPU.first?.gpuPercent == 30)
        counters[0].times = [300_000_000]; counters[1].times = [0]
        let reset = try #require(provider.sample(base: .unavailable("none"), now: 3).value)
        #expect(reset.byGPU.first?.gpuPercent == nil)
        #expect(reset.byGPU.first?.members.count == 2)
        counters[0].times = [500_000_000]; counters[1].times = [50_000_000]
        let recovered = try #require(provider.sample(base: .unavailable("none"), now: 4).value)
        #expect(recovered.byGPU.first?.gpuPercent == 25)
    }

    @Test func anUnknownDifferentAppDoesNotHideACompleteAppMeasurement() throws {
        var counters = [counter(1, pid: 10, uniqueID: 100, times: [0])]
        let provider = ProcessGPUProvider(
            readCounters: { .counters(counters) },
            identify: { identity, name in
                ProcessGPUProcessInfo(identity: identity, name: name, appPath: identity.pid == 10 ? "/First.app" : "/New.app")
            })
        _ = provider.sample(base: .unavailable("none"), now: 1)
        counters = [
            counter(1, pid: 10, uniqueID: 100, times: [200_000_000]),
            counter(2, pid: 11, uniqueID: 101, times: [10_000_000_000]),
        ]
        let partial = try #require(provider.sample(base: .unavailable("none"), now: 2).value)
        #expect(partial.byGPU.first { $0.appPath == "/First.app" }?.gpuPercent == 20)
        let unknown = try #require(partial.byGPU.first { $0.appPath == "/New.app" })
        #expect(unknown.gpuPercent == nil)
    }

    @Test func identityCacheIsInvalidatedAndUnknownOwnersAreNotAssigned() throws {
        var value = counter(uniqueID: 100, times: [0])
        var identities: [UInt64] = []
        let provider = ProcessGPUProvider(
            readCounters: { .counters([value]) },
            identify: { identity, name in
                identities.append(identity.uniqueID)
                guard identity.uniqueID != 200 else { return nil }
                return ProcessGPUProcessInfo(identity: identity, name: name, appPath: "/First.app")
            })
        _ = provider.sample(base: .unavailable("none"), now: 1)
        value.times = [1_000_000_000]
        #expect(try #require(provider.sample(base: .unavailable("none"), now: 2).value).byGPU.first?.appPath == "/First.app")
        value.clientID = 2; value.uniqueID = 200
        _ = provider.sample(base: .unavailable("none"), now: 3)
        value.times = [2_000_000_000]
        #expect(try #require(provider.sample(base: .unavailable("none"), now: 4).value).byGPU.isEmpty)
        #expect(identities == [100, 200, 200])
    }

    @Test func failureStopAndLongGapsCannotReuseOldRatesAndNearbyCollectsAreThrottled() throws {
        var reads = 0
        var value = ProcessGPUReadResult.counters([counter(times: [0])])
        let provider = ProcessGPUProvider(
            readCounters: {
                reads += 1; return value
            },
            identify: { identity, name in
                ProcessGPUProcessInfo(identity: identity, name: name, appPath: nil)
            })
        _ = provider.sample(base: .unavailable("none"), now: 1)
        value = .counters([counter(times: [1_000_000_000])])
        let ready = try #require(provider.sample(base: .unavailable("none"), now: 2).value)
        #expect(ready.byGPU.first?.gpuPercent == 100)
        _ = provider.sample(base: .unavailable("none"), now: 2.05)
        #expect(reads == 2)
        value = .unavailable("Fixture failed")
        let failed = try #require(provider.sample(base: .unavailable("none"), now: 3).value)
        #expect(failed.gpuStatus == .unavailable("Fixture failed") && failed.byGPU.isEmpty)
        value = .counters([counter(times: [2_000_000_000])])
        #expect(try #require(provider.sample(base: .unavailable("none"), now: 4).value).gpuStatus == .loading)
        provider.stop()
        #expect(try #require(provider.sample(base: .unavailable("none"), now: 40).value).gpuStatus == .loading)
    }

    @Test func gpuSamplingPreservesIndependentTrafficAndBaseState() throws {
        let base = ProcessList(
            top: [], coversAllUsers: true, byDownload: [ProcessSample(pid: 1, name: "Traffic", cpuPercent: 0, memoryBytes: 0)], networkStatus: .available)
        let provider = ProcessGPUProvider(readCounters: { .unavailable("GPU unavailable") })
        let list = try #require(provider.sample(base: .value(base), now: 1).value)
        #expect(list.byDownload == base.byDownload)
        #expect(list.networkStatus == .available)
        #expect(list.coversAllUsers)
        #expect(list.gpuStatus.reason == "GPU unavailable")
    }
}
