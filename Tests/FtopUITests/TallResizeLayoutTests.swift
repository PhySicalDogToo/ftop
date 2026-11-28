import AppKit
import Testing

@testable import FtopCore
@testable import FtopUI

@MainActor
@Suite struct TallResizeLayoutTests {
    private static let machines = [
        MachineShape(groups: [2, 4, 6]), MachineShape(groups: [8, 6]),
        MachineShape(groups: [4, 6, 4]),
    ]

    private static func model(_ machine: MachineShape, limit: Int = 24, processes: Bool = true) -> PanelModel {
        let modules: [ModuleID] =
            processes
            ? [.cpu, .memory, .processes, .network, .gpu, .power, .dns]
            : [.cpu, .memory, .network, .gpu, .power, .dns]
        let model = FitSweepTests.model(machine, modules)
        var config = model.config
        config.maxProcesses = limit
        model.apply(config)
        return model
    }

    @Test func cornerOffersEveryProcessRowUpToTheConfiguredLimit() {
        for limit in [3, 5, 24] {
            let candidates = LayoutLadder.candidates(maxProcesses: limit, showsProcesses: true)
            let rows = candidates.filter { $0.tier == .corner }.map(\.processCount)
            #expect(rows == Array((1...limit).reversed()) + [0])
        }
        #expect(LayoutLadder.candidates(maxProcesses: 24, showsProcesses: false).allSatisfy { $0.processCount == 0 })
        #expect(LayoutLadder.candidates(maxProcesses: 100, showsProcesses: true).allSatisfy { $0.processCount <= 24 })
    }

    @Test func screenshotSizeUsesTheRankingInsteadOfAShortCorner() {
        for machine in [Self.machines[0], Self.machines[1]] {
            let model = Self.model(machine)
            for width in [250.0, 258, 265] {
                let available = CGSize(width: width, height: 434)
                let choice = model.choice(for: available)
                let size = model.size(of: choice)
                // At the slightly wider end, the existing richer full layout
                // may take over with its full memory/detail rows and 3 processes.
                #expect(choice.candidate.processCount >= (width < 260 ? 6 : 3))
                #expect(size.width <= available.width && size.height <= available.height)
                #expect(size.height >= available.height - 2)
                let scene = FitSweepTests.scene(model, choice, snapshot: model.snapshot)
                #expect(scene.processes?.rows.count == choice.candidate.processCount)
                FitSweepTests.expectWellFormed(scene, "tall screenshot \(machine.groups) \(available)")
                let dns = scene.shapes.first {
                    if case .badge(.dns, _) = $0.kind { return true }
                    return false
                }
                #expect((scene.processes?.rect.minY ?? 0) > (dns?.rect.maxY ?? .greatestFiniteMagnitude))
            }
        }
    }

    @Test func tallResizeStaysInsideTheWindowAndHonorsTheRowLimit() {
        for machine in Self.machines {
            for limit in [3, 5, 24] {
                let model = Self.model(machine, limit: limit)
                for width in stride(from: 250.0, through: 300, by: 5) {
                    for height in stride(from: 250.0, through: 800, by: 25) {
                        for coarse in [true, false] {
                            let available = CGSize(width: width, height: height)
                            let choice = model.choice(for: available, coarse: coarse)
                            let size = model.size(of: choice)
                            #expect(size.width <= width + 0.5 && size.height <= height + 0.5)
                            #expect(choice.candidate.processCount <= limit)
                            if choice.candidate.tier == .corner {
                                #expect(choice.candidate.processCount > 0)
                            }
                        }
                    }
                }
            }
        }
    }

    @Test func stretchingANarrowCornerAddsRowsAndDoesNotLoseHeight() {
        let model = Self.model(Self.machines[0])
        for width in [250.0, 255, 258] {
            var previousHeight: CGFloat = 0
            var previousCount = 0
            for height in stride(from: 250.0, through: 800, by: 1) {
                let choice = model.choice(for: CGSize(width: width, height: height))
                let size = model.size(of: choice)
                #expect(size.height + 1 >= previousHeight)
                #expect(choice.candidate.processCount >= previousCount)
                previousHeight = size.height
                previousCount = choice.candidate.processCount
            }
        }
    }

    @Test func aReleasedTallCornerIsAStableResizeTarget() {
        for machine in Self.machines {
            let model = Self.model(machine)
            for width in [250.0, 258, 270, 300] {
                for height in [340.0, 433, 434, 435, 520, 650, 800] {
                    let choice = model.choice(for: CGSize(width: width, height: height))
                    let released = model.size(of: choice)
                    let again = model.choice(for: released)
                    let second = model.size(of: again)
                    #expect(second.height >= released.height - 2, "\(machine.groups) \(width)x\(height): \(choice) -> \(again)")
                    #expect(second.width >= released.width - 2)
                }
            }
        }
    }

    @Test func cornerRankingKeepsAllFourMetricsAndReadingIndependentGeometry() throws {
        let candidate = LayoutCandidate(tier: .corner, processCount: 5)
        let model = Self.model(Self.machines[0])
        let expected = model.size(of: LayoutChoice(candidate: candidate, scale: 1))
        for sort in ProcessSort.allCases {
            var builder = SceneBuilder(
                snapshot: ProcessNetworkFixture.snapshot(), machine: model.machine,
                modules: model.config.shown, style: model.style(scale: 1))
            builder.processSort = sort
            let scene = builder.build(candidate)
            #expect(scene.size == expected)
            let first = try #require(scene.processes?.rows.first)
            let name: String
            switch sort {
            case .cpu: name = "Processor app"
            case .memory: name = "Memory app"
            case .gpu: name = "GPU app"
            case .download: name = "Downloader"
            case .upload: name = "Uploader"
            }
            #expect(first.name == name)
            #expect(scene.clicks.contains { $0.action == .process(first.key) })
            #expect(scene.hovers.contains { $0.processKey == first.key })
            builder.snapshot = nil
            #expect(builder.build(candidate).size == expected)
        }
    }

    @Test func aHiddenProcessModuleNeverGrowsACornerRanking() {
        let model = Self.model(Self.machines[0], processes: false)
        for height in [250.0, 434, 800] {
            let choice = model.choice(for: CGSize(width: 258, height: height))
            let scene = FitSweepTests.scene(model, choice, snapshot: model.snapshot)
            #expect(choice.candidate.processCount == 0)
            #expect(scene.processes == nil)
        }
        // Even a previously persisted process-bearing candidate respects visibility.
        let scene = FitSweepTests.scene(
            model, LayoutChoice(candidate: LayoutCandidate(tier: .corner, processCount: 8), scale: 1), snapshot: model.snapshot)
        #expect(scene.processes == nil)
    }
}
