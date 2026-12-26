import FtopCore
import FtopSensors
import Testing

@testable import FtopApp

@MainActor
@Suite struct ShaperRateQueueTests {
    private struct Change: Equatable {
        let rate: Double
        let preset: UplinkShaperPreset
        let commit: Bool

        init(_ rate: Double, _ preset: UplinkShaperPreset = .custom, commit: Bool = false) {
            self.rate = rate
            self.preset = preset
            self.commit = commit
        }
    }

    @Test func queuedCommitsBelongToTheirExactProfile() async throws {
        var ready = false
        var current = ShaperRateTarget.wifiRule("Road")
        var writes = [Double]()
        var refreshes = 0
        let queue = ShaperRateQueue(ready: { ready }, currentTarget: { current }) { rate, _, commit, target in
            #expect(commit && target == current)
            writes.append(rate)
        }
        queue.onResult = { error in
            #expect(error == nil)
            refreshes += 1
        }
        queue.submit(4.4, commit: false, target: current)
        queue.submit(6.7, commit: true, target: current)
        queue.submit(2, preset: .weak4G, commit: true, target: current)
        current = .wifiRule("Office")
        ready = true
        queue.resume()
        try await eventually { !queue.isBusy }
        #expect(writes.isEmpty && refreshes == 1)
        ready = false
        queue.submit(8.1, commit: true, target: current)
        queue.submit(8.2, commit: true, target: current)
        ready = true
        queue.resume()
        try await eventually { !queue.isBusy }
        #expect(writes == [8.1, 8.2] && refreshes == 2)
        #expect(ShaperRateTarget.wifiRule("é") != .wifiRule("e\u{301}"))
        #expect(ShaperRateTarget.wifiRule("Road") != .wifiRule("road"))
    }

    @Test func dragRetainsItsStartingTargetEvenAfterPreviewDrains() async throws {
        var current = ShaperRateTarget.wifiRule("Road")
        var writes = [Double]()
        let queue = ShaperRateQueue(ready: { true }, currentTarget: { current }) { rate, _, _, _ in writes.append(rate) }
        queue.submit(4.4, commit: false, target: current)
        try await eventually { !queue.isBusy }
        current = .wifiRule("Office")
        queue.submit(6.7, commit: false, target: current)
        queue.submit(6.7, commit: true, target: current)
        try await eventually { !queue.isBusy }
        #expect(writes == [4.4])
        queue.submit(9, commit: true, target: current)
        try await eventually { !queue.isBusy }
        #expect(writes == [4.4, 9])
    }

    @Test func oneWriterCombinesDragSamplesAndPreservesCommitsAcrossGestures() async throws {
        var hold: CheckedContinuation<Void, Never>?
        var writes: [Change] = []
        var active = 0
        let queue = ShaperRateQueue(ready: { true }, currentTarget: { .manual }) { rate, preset, commit, _ in
            active += 1
            #expect(active == 1)
            defer { active -= 1 }
            writes.append(Change(rate, preset, commit: commit))
            if writes.count <= 2 { await withCheckedContinuation { hold = $0 } }
        }
        queue.submit(1, commit: false, target: .manual)
        try await eventually { hold != nil }
        for n in 2...6 { queue.submit(Double(n), commit: false, target: .manual) }
        let releaseFirst = try #require(hold)
        hold = nil
        releaseFirst.resume()
        try await eventually { hold != nil }
        #expect(writes == [Change(1), Change(6)])
        queue.submit(7, commit: false, target: .manual)
        queue.submit(8, commit: true, target: .manual)
        queue.submit(10, preset: .fastHotspot, commit: true, target: .manual)
        queue.submit(12, commit: false, target: .manual)
        queue.submit(12, commit: true, target: .manual)
        hold?.resume()
        try await eventually { !queue.isBusy }
        #expect(writes == [Change(1), Change(6), Change(8, commit: true), Change(10, .fastHotspot, commit: true), Change(12, commit: true)])
    }

    @Test func externalMutationDefersFinalCommitAndCancellationIsReportedOnlyOnce() async throws {
        var ready = false
        var writes: [Double] = []
        var errors: [UplinkShaperError] = []
        let queue = ShaperRateQueue(ready: { ready }, currentTarget: { .manual }) { rate, _, commit, _ in
            writes.append(rate)
            #expect(commit)
            throw UplinkShaperError.authorizationCancelled
        }
        queue.onResult = { if let error = $0 as? UplinkShaperError { errors.append(error) } }
        queue.submit(2, commit: false, target: .manual)
        queue.submit(3.5, preset: .narrow5G, commit: true, target: .manual)
        #expect(writes.isEmpty && queue.isBusy)
        ready = true
        queue.resume()
        try await eventually { !queue.isBusy }
        queue.resume()
        #expect(writes == [3.5])
        #expect(errors == [.authorizationCancelled])
    }

    private func eventually(_ condition: @MainActor () -> Bool) async throws {
        for _ in 0..<500 {
            if condition() { return }
            try await Task.sleep(for: .milliseconds(2))
        }
        try #require(condition())
    }
}
