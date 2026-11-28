import Foundation
import Testing
@testable import FtopCore

@Suite struct ProcessGPUTests {
    @Test func GPUCollectionDemandFollowsVisibleProcessCompositions() {
        for tier in [Tier.detailed, .full, .compact, .corner] {
            #expect(LayoutCandidate(tier: tier, processCount: 1).showsProcessRanking)
            #expect(!LayoutCandidate(tier: tier).showsProcessRanking)
        }
        #expect(LayoutCandidate(tier: .strip, strip: .rich).showsProcessRanking)
        #expect(!LayoutCandidate(tier: .strip, strip: .plain).showsProcessRanking)
        #expect(!LayoutCandidate(tier: .strip, strip: .vertical).showsProcessRanking)
        #expect(!LayoutCandidate(tier: .micro, processCount: 8).showsProcessRanking)
    }

    @Test func oldSnapshotsKeepGPUUnknownAndNewSortRoundTrips() throws {
        let sample = try JSONDecoder().decode(ProcessSample.self, from: Data(#"{"pid":7,"name":"old","cpuPercent":10,"memoryBytes":100}"#.utf8))
        #expect(sample.gpuPercent == nil)
        let list = try JSONDecoder().decode(ProcessList.self, from: Data(#"{"top":[],"coversAllUsers":false}"#.utf8))
        #expect(list.byGPU.isEmpty && list.gpuStatus == .notCollected)
        let config = try Config.decode(Data(#"{processSort:"gpu"}"#.utf8))
        #expect(config.processSort == .gpu && !config.processSort.isNetwork)
        #expect(try Config.decode(JSONEncoder().encode(config)).processSort == .gpu)
    }

    @Test func GPUCandidatesFoldBeforeTruncationWithoutBorrowingCPU() throws {
        let path = "/Applications/Renderer.app"
        let helpers = (1...100).map { ProcessSample(pid: Int32($0), name: "helper", cpuPercent: 0, memoryBytes: 0, appPath: path, usageAvailable: false, gpuPercent: 2) }
        let cpu = ProcessSample(pid: 500, name: "CPU only", cpuPercent: 999, memoryBytes: 999)
        let entries = ProcessSample.folded(helpers + [cpu], by: .gpu)
        let app = try #require(entries.first)
        #expect(app.gpuPercent == 200)
        #expect(!app.usageAvailable && app.members.count == 100)
        #expect(app.members.allSatisfy { $0.gpuPercent == 2 })
        #expect(entries.last?.pid == 500 && entries.last?.gpuPercent == nil)
        let converted = ProcessList(top: [cpu], coversAllUsers: false, byGPU: entries, gpuStatus: .available).asShareOfMachine(cores: 10)
        #expect(converted.byGPU.first?.gpuPercent == 200)
        #expect(converted.byGPU.first?.members.first?.gpuPercent == 2)
        #expect(converted.entries(sortedBy: .gpu).first?.appPath == path)
    }

    @Test func unknownMemberOrOverflowCannotBecomeACompleteGPUValue() throws {
        let path = "/Applications/Mixed.app"
        let known = ProcessSample(pid: 1, name: "known", cpuPercent: 0, memoryBytes: 0, appPath: path, gpuPercent: 10)
        let missing = ProcessSample(pid: 2, name: "missing", cpuPercent: 0, memoryBytes: 0, appPath: path)
        #expect(try #require(ProcessSample.folded([known, missing], by: .gpu).first).gpuPercent == nil)
        var huge = known
        huge.gpuPercent = Double.greatestFiniteMagnitude
        #expect(try #require(ProcessSample.folded([huge, huge], by: .gpu).first).gpuPercent == nil)
        let zero = ProcessSample(pid: 3, name: "zero", cpuPercent: 0, memoryBytes: 0, gpuPercent: 0)
        #expect(ProcessSample.folded([missing, zero], by: .gpu).first?.pid == 3)
    }

    @Test func GPUOrderHasIndependentSteadyStateAndClearsStaleValues() {
        var cpu = SteadyRanking.cpu
        var memory = SteadyRanking.memory
        var gpu = SteadyRanking.gpu
        var down = SteadyRanking.download
        var up = SteadyRanking.upload
        let first = ProcessSample(pid: 1, name: "GPU", cpuPercent: 0, memoryBytes: 0, gpuPercent: 80)
        let second = ProcessSample(pid: 2, name: "CPU", cpuPercent: 90, memoryBytes: 0, gpuPercent: 5)
        var list = ProcessList(top: [second, first], coversAllUsers: false, byGPU: [first, second], gpuStatus: .available)
        func ordered() -> ProcessList { list.steadied(cpu: &cpu, memory: &memory, gpu: &gpu, download: &down, upload: &up, elapsed: 1, hold: false) }
        #expect(ordered().byGPU.first?.pid == 1)
        list.gpuStatus = .unavailable("counter missing")
        #expect(ordered().byGPU.isEmpty)
        list.gpuStatus = .available
        list.byGPU[0].gpuPercent = 1
        list.byGPU[1].gpuPercent = 6
        let resumed = ordered()
        #expect(resumed.byGPU.first?.pid == 2)
        #expect(resumed.top.first?.pid == 2)
    }
}
