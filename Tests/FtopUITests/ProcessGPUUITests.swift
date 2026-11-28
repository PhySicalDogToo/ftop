import AppKit
import Testing
@testable import FtopCore
@testable import FtopUI

@MainActor
@Suite struct ProcessGPUUITests {
    @Test func figuresPreserveUnknownZeroAndOverlappingWork() {
        #expect(ProcessPresentation.gpuFigure(nil) == .unavailable)
        #expect(ProcessPresentation.gpuFigure(.nan) == .unavailable)
        #expect(ProcessPresentation.gpuFigure(-1) == .unavailable)
        #expect(ProcessPresentation.gpuFigure(0).number == "0.0")
        #expect(ProcessPresentation.gpuFigure(0.02).number == "<0.1")
        #expect(ProcessPresentation.gpuFigure(125).number == "125")
        #expect(ProcessPresentation.gpuFigure(2000).number == ">999")
    }

    @Test func cardIncludesGPUAsASeparateMetricAndExplainsItsScope() throws {
        let scene = ProcessNetworkUITests.scene(.gpu, candidate: LayoutCandidate(tier: .corner, processCount: 3))
        let row = try #require(scene.processes?.rows.first)
        #expect(row.name == "GPU app" && row.value == "38" && row.share == 0)
        #expect(row.card.cpu == "—" && row.card.memory == "—")
        #expect(row.card.gpu == "38" && row.card.gpuNote?.isEmpty == false)
        let layout = ProcessCardLayout(row.card)
        #expect(layout.metricFrames.count == 5)
        let bounds = CGRect(origin: .zero, size: layout.size)
        for frame in layout.metricFrames + layout.memberFrames + layout.noteFrames { #expect(bounds.contains(frame)) }
        for (index, first) in layout.metricFrames.enumerated() {
            for second in layout.metricFrames.dropFirst(index + 1) { #expect(!first.intersects(second)) }
        }
    }

    @Test func missingGPUIsNeverReplacedWithCPUOrAnOldCardValue() throws {
        var snapshot = ProcessNetworkFixture.snapshot()
        var list = try #require(snapshot.processes.value)
        list.gpuStatus = .unavailable("GPU counter absent")
        snapshot.processes = .value(list)
        let scene = ProcessNetworkUITests.scene(.gpu, candidate: .init(tier: .corner, processCount: 3), snapshot: snapshot)
        #expect(scene.processes == nil)
        #expect(
            scene.clicks.filter {
                if case .sort = $0.action { return true }; return false
            }.count == ProcessSort.allCases.count)
        var old = list.top[0]
        old.gpuPercent = 90
        list.top = [old]
        snapshot.processes = .value(list)
        let cpu = ProcessNetworkUITests.scene(.cpu, candidate: .init(tier: .corner, processCount: 3), snapshot: snapshot)
        #expect(cpu.processes?.rows.first?.card.gpu == nil)
    }

    @Test func aReusedBarePIDCannotBorrowAnotherIncarnationsGPU() {
        var snapshot = ProcessNetworkFixture.snapshot()
        let old = ProcessSample(pid: 42, name: "Previous process", cpuPercent: 40, memoryBytes: 1024)
        let new = ProcessSample(pid: 42, name: "New GPU process", cpuPercent: 0, memoryBytes: 0, usageAvailable: false, gpuPercent: 90)
        snapshot.processes = .value(ProcessList(top: [old], coversAllUsers: false, byGPU: [new], gpuStatus: .available))
        let cpu = ProcessNetworkUITests.scene(.cpu, candidate: .init(tier: .corner, processCount: 3), snapshot: snapshot)
        #expect(cpu.processes?.rows.first?.card.gpu == nil)
        let gpu = ProcessNetworkUITests.scene(.gpu, candidate: .init(tier: .corner, processCount: 3), snapshot: snapshot)
        #expect(gpu.processes?.rows.first?.card.gpu == "90")
        #expect(gpu.processes?.rows.first?.card.cpu == "—")
    }

    @Test func fullGPUDescriptionFitsTheRealTooltipCell() throws {
        let previous = Strings.language
        defer { Strings.language = previous }
        let chip = ChipWindow()
        for language in [Language.zh, .en] {
            Strings.language = language
            let text = ProcessPresentation.sortHint(.gpu)
            for screen in [NSRect(x: 0, y: 24, width: 1440, height: 850), NSRect(x: -400, y: -100, width: 400, height: 600)] {
                let presentation = ChipWindow.presentation(text, above: .init(x: screen.maxX, y: screen.maxY), visibleFrame: screen)
                #expect(presentation.text == text && presentation.omittedLines == 0)
                chip.prepare(presentation)
                let label = chip.label
                let cell = try #require(label.cell)
                let needed = cell.cellSize(forBounds: .init(x: 0, y: 0, width: label.bounds.width, height: .greatestFiniteMagnitude))
                #expect(ceil(needed.height) <= label.bounds.height)
                #expect(!chip.isVisible)
            }
        }
    }

    @Test func GPUSelectionInvalidatesPreviousSamplesUntilARealReading() throws {
        let model = PanelModel()
        model.ingest(ProcessNetworkFixture.snapshot())
        var config = model.config
        config.processSort = .gpu
        model.apply(config)
        #expect(model.snapshot?.processes.value?.gpuStatus == .loading)
        #expect(model.snapshot?.processes.value?.byGPU.isEmpty == true)
        model.ingest(ProcessNetworkFixture.snapshot())
        #expect(model.snapshot?.processes.value?.byGPU.isEmpty == false)
        config.processSort = .cpu
        model.apply(config)
        #expect(model.snapshot?.processes.value?.gpuStatus == .notCollected)
        #expect(model.snapshot?.processes.value?.byGPU.isEmpty == true)
    }
}
