import AppKit
import Testing

@testable import FtopCore
@testable import FtopUI

@MainActor
@Suite struct RankingControlsTests {
    private static func scene(
        _ candidate: LayoutCandidate, sort: ProcessSort = .cpu,
        snapshot: Snapshot? = ProcessNetworkFixture.snapshot(), scale: Double = 1,
        modules: [ModuleID] = ModuleID.allCases
    ) -> Scene {
        var builder = SceneBuilder(
            snapshot: snapshot, machine: MachineShape(performance: 10, efficiency: 4), modules: modules,
            style: PanelStyle(scale: scale, motion: false))
        builder.processSort = sort
        return builder.build(candidate)
    }

    private static func controls(_ scene: Scene) -> [ClickRegion] {
        scene.clicks.filter {
            if case .sort = $0.action { return true }; return false
        }
    }

    @Test func everyProcessListHasAllSortControlsAboveItsRows() throws {
        for candidate in LayoutLadder.candidates(maxProcesses: 24, showsProcesses: true) where candidate.processCount > 0 {
            for scale in [0.76, 1, 1.3] {
                for sort in ProcessSort.allCases {
                    let scene = Self.scene(candidate, sort: sort, scale: scale)
                    let buttons = Self.controls(scene)
                    #expect(buttons.map(\.action) == ProcessSort.allCases.map(ClickAction.sort))
                    let rows = try #require(scene.processes)
                    let bounds = CGRect(origin: .zero, size: scene.size).insetBy(dx: -0.5, dy: -0.5)
                    for (button, option) in zip(buttons, ProcessSort.allCases) {
                        #expect(bounds.contains(button.rect))
                        #expect(button.rect.maxY < rows.rect.minY)
                        let center = CGPoint(x: button.rect.midX, y: button.rect.midY)
                        #expect(scene.click(at: center)?.action == .sort(option))
                        #expect(scene.hover(at: center)?.text == ProcessPresentation.sortHint(option))
                    }
                    let selected = scene.shapes.filter {
                        if case .toggle(_, let on, _) = $0.kind { return on }
                        return false
                    }
                    #expect(selected.count == 1)
                    FitSweepTests.expectWellFormed(scene, "ranking controls \(candidate) \(sort) x\(scale)")
                }
            }
        }
    }

    @Test func emptyLoadingAndUnavailableReadingsRetainWorkingControls() {
        let candidates = [
            LayoutCandidate(tier: .corner, processCount: 1),
            LayoutCandidate(tier: .compact, processCount: 3),
            LayoutCandidate(tier: .full, processCount: 5),
            LayoutCandidate(tier: .full, columns: 2, processCount: 7, memoryList: true),
        ]
        var empty = ProcessNetworkFixture.snapshot()
        empty.processes = .value(ProcessList(top: [], coversAllUsers: false))
        for candidate in candidates {
            let expected = Self.scene(candidate).size
            for snapshot in [nil, empty, ProcessNetworkFixture.snapshot(status: .loading), ProcessNetworkFixture.snapshot(unavailable: true)] {
                let scene = Self.scene(candidate, snapshot: snapshot)
                #expect(scene.size == expected)
                #expect(Self.controls(scene).map(\.action) == ProcessSort.allCases.map(ClickAction.sort))
                for button in Self.controls(scene) {
                    #expect(scene.click(at: CGPoint(x: button.rect.midX, y: button.rect.midY))?.action == button.action)
                }
            }
        }
    }

    @Test func richStripCyclesThroughEverySortFromItsCurrentGlyph() throws {
        let candidate = LayoutCandidate(tier: .strip, strip: .rich)
        let sorts = ProcessSort.allCases
        for (index, sort) in sorts.enumerated() {
            let scene = Self.scene(candidate, sort: sort)
            let button = try #require(Self.controls(scene).first)
            let next = sorts[(index + 1) % sorts.count]
            #expect(Self.controls(scene).count == 1)
            #expect(button.action == .sort(next))
            let center = CGPoint(x: button.rect.midX, y: button.rect.midY)
            let hint = try #require(scene.hover(at: center)?.text)
            #expect(hint.hasPrefix(ProcessPresentation.sortHint(sort)))
            #expect(hint.contains(ProcessPresentation.name(next)))
            #expect(scene.click(at: center)?.action == .sort(next))
            FitSweepTests.expectWellFormed(scene, "rich strip switching \(sort)")
        }
    }

    @Test func hiddenProcessesAndUnrankedSmallFormsHaveNoUnusedControls() {
        for candidate in [
            LayoutCandidate(tier: .micro), LayoutCandidate(tier: .corner),
            LayoutCandidate(tier: .strip, strip: .plain), LayoutCandidate(tier: .strip, strip: .vertical),
        ] {
            #expect(Self.controls(Self.scene(candidate)).isEmpty)
        }
        let modules = ModuleID.allCases.filter { $0 != .processes }
        for candidate in [LayoutCandidate(tier: .corner, processCount: 5), LayoutCandidate(tier: .strip, strip: .rich)] {
            #expect(Self.controls(Self.scene(candidate, modules: modules)).isEmpty)
        }
    }

    @Test func chosenNarrowTallAndWideListsRetainVisibleReachableControls() throws {
        let model = FitSweepTests.model(MachineShape(groups: [2, 4, 6]), ModuleID.allCases)
        var config = model.config
        config.maxProcesses = 24
        model.apply(config)
        for (width, height) in [(250.0, 434.0), (258, 650), (300, 420), (660, 340), (1000, 500), (1700, 1000)] {
            let choice = model.choice(for: CGSize(width: width, height: height))
            let scene = FitSweepTests.scene(model, choice, snapshot: model.snapshot)
            _ = try #require(scene.processes, "\(width)x\(height) retains a ranking")
            #expect(Self.controls(scene).count == ProcessSort.allCases.count)
            #expect(scene.size.width <= width && scene.size.height <= height)
        }
    }
}

private let rankingControlRenderDirectory =
    ProcessInfo.processInfo.environment["FTOP_RANKING_CONTROLS_RENDER_DIR"]
    ?? ProcessInfo.processInfo.environment["FTOP_RENDER_DIR"]

@MainActor
@Suite struct RankingControlsRenderTests {
    @Test(.enabled(if: rankingControlRenderDirectory != nil))
    func writeRankingControlReferences() throws {
        let directory = URL(fileURLWithPath: rankingControlRenderDirectory!)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let previousLanguage = Strings.language
        defer { Strings.language = previousLanguage }
        for language in [Language.en, .zh] {
            for dark in [false, true] {
                for sort in ProcessSort.allCases {
                    for (label, width, height) in [
                        ("narrow", 250.0, 434.0), ("tall", 258, 650),
                        ("two-column", 660, 340), ("wide", 1000, 500), ("strip", 1600, 35),
                    ] {
                        let model = PanelModel()
                        var config = Config()
                        config.motion = false
                        config.language = language
                        config.processSort = sort
                        config.maxProcesses = 24
                        model.apply(config)
                        model.ingest(ProcessNetworkFixture.snapshot())
                        model.setDNS(DNSState(servers: ["114.114.114.114"], source: .systemDefault))
                        model.setChoice(model.choice(for: CGSize(width: width, height: height)))
                        try Self.write(
                            model, dark: dark,
                            to: directory.appending(path: "ranking-controls-\(label)-\(sort.rawValue)-\(language.rawValue)-\(dark ? "dark" : "light").png"))
                    }
                }
            }
        }
    }

    private static func write(_ model: PanelModel, dark: Bool, to destination: URL) throws {
        let frame = CGRect(origin: .zero, size: model.hugSize)
        let window = NSWindow(contentRect: frame, styleMask: [.borderless], backing: .buffered, defer: false)
        window.appearance = NSAppearance(named: dark ? .darkAqua : .aqua)
        let backdrop = NSView(frame: frame)
        backdrop.wantsLayer = true
        backdrop.layer?.backgroundColor = (dark ? NSColor(white: 0.16, alpha: 1) : NSColor(white: 0.9, alpha: 1)).cgColor
        model.canvas.frame = frame
        backdrop.addSubview(model.canvas)
        window.contentView = backdrop
        model.render()
        window.layoutIfNeeded()
        backdrop.displayIfNeeded()
        RunLoop.main.run(until: Date().addingTimeInterval(0.03))
        let scale: CGFloat = 2
        let bitmap = try #require(
            NSBitmapImageRep(
                bitmapDataPlanes: nil, pixelsWide: Int(frame.width * scale), pixelsHigh: Int(frame.height * scale), bitsPerSample: 8,
                samplesPerPixel: 4, hasAlpha: true, isPlanar: false, colorSpaceName: .deviceRGB, bytesPerRow: 0, bitsPerPixel: 0))
        bitmap.size = frame.size
        let context = try #require(NSGraphicsContext(bitmapImageRep: bitmap))
        backdrop.layer?.render(in: context.cgContext)
        try #require(bitmap.representation(using: .png, properties: [:])).write(to: destination)
        #expect(!window.isVisible)
    }
}
