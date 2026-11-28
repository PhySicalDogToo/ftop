import AppKit
import Testing

@testable import FtopCore
@testable import FtopUI

/// Geometry and layer lifetime checks for the optional CPU/GPU columns. These
/// build Scenes and hidden views only; no hardware or network configuration is used.
@MainActor
@Suite struct ColumnsAndStripPowerTests {
    private static let machines = [
        MachineShape(groups: [4, 4]), MachineShape(groups: [10, 4]), MachineShape(groups: [2, 4, 6]),
    ]
    private static let moduleSets: [[ModuleID]] = [
        ModuleID.allCases, [.cpu, .memory, .network, .power, .dns], [.cpu, .memory, .processes], [.memory, .network, .gpu, .power, .dns],
    ]

    private static func builder(
        _ machine: MachineShape = machines[1], modules: [ModuleID] = ModuleID.allCases,
        columns: Bool = false, snapshot: Snapshot? = nil, scale: Double = 1
    ) -> SceneBuilder {
        var builder = SceneBuilder(
            snapshot: snapshot, machine: machine, modules: modules, style: PanelStyle(scale: scale, motion: false))
        builder.showsColumns = columns
        builder.dns = DNSState(servers: ["114.114.114.114", "2001:4860:4860::8888"], source: .systemDefault)
        return builder
    }

    private static func badges(_ glyph: Glyph, in scene: Scene) -> [ShapeItem] {
        scene.shapes.filter {
            if case .badge(let value, _) = $0.kind { return value == glyph }
            return false
        }
    }

    private static func scene(_ model: PanelModel, choice: LayoutChoice) -> Scene {
        var builder = Self.builder(
            model.machine, modules: model.config.shown, columns: model.config.columns,
            snapshot: model.snapshot, scale: choice.scale)
        builder.processSort = model.config.processSort
        return builder.build(choice)
    }

    @Test func disabledColumnsAreAbsentInEveryFormAndDoNotLeaveCoreHoverTargets() {
        for machine in Self.machines {
            for modules in Self.moduleSets {
                let candidates = LayoutLadder.candidates(maxProcesses: 12, showsProcesses: modules.contains(.processes))
                for scale in [0.76, 1.3] {
                    let builder = Self.builder(machine, modules: modules, snapshot: Snapshot.sample(groups: machine.groups), scale: scale)
                    for candidate in candidates {
                        let limit = SceneBuilder.stretchLimit(candidate, modules: modules, showsColumns: false)
                        let scene = builder.build(candidate, extraWidth: limit.width, extraHeight: 150)
                        #expect(scene.bars == nil && scene.gpuBar == nil)
                        #expect(scene.hovers.allSatisfy { $0.coreIndex == nil })
                        #expect(scene.texts.allSatisfy { $0.font != builder.style.tiny }, "Frequency labels need their columns")
                        #expect(limit.height == 0)
                        FitSweepTests.expectWellFormed(scene, "columns off \(machine.groups) \(modules) \(candidate) x\(scale)")
                    }
                }
            }
        }
    }

    @Test func disablingColumnsKeepsFiguresMemoryMetersDNSAndRankingControls() throws {
        let snapshot = ProcessNetworkFixture.snapshot()
        let candidates = [
            LayoutCandidate(tier: .detailed, processCount: 5), LayoutCandidate(tier: .full, columns: 2, processCount: 5),
            LayoutCandidate(tier: .compact, processCount: 3), LayoutCandidate(tier: .corner, processCount: 5),
        ]
        for candidate in candidates {
            let before = Self.builder(columns: true, snapshot: snapshot).build(candidate)
            let after = Self.builder(snapshot: snapshot).build(candidate)
            #expect(!Self.badges(.cpu, in: after).isEmpty)
            #expect(!Self.badges(.gpu, in: after).isEmpty)
            #expect(!Self.badges(.dns, in: after).isEmpty)
            let meters: (Scene) -> Int = { scene in
                scene.shapes.filter {
                    if case .meter = $0.kind { return true }; return false
                }.count
            }
            #expect(meters(after) == meters(before) && meters(after) > 0)
            #expect(after.processes?.rows == before.processes?.rows)
            #expect(
                after.clicks.filter {
                    if case .sort = $0.action { return true }; return false
                }.map(\.action) == ProcessSort.allCases.map(ClickAction.sort))
            let rows = try #require(after.processes)
            let dns = try #require(Self.badges(.dns, in: after).first)
            if candidate.columns == 1 { #expect(rows.rect.minY > dns.rect.maxY) }
        }
        let detailed = LayoutCandidate(tier: .detailed, processCount: 5)
        #expect(Self.builder(snapshot: snapshot).build(detailed).size.height < Self.builder(columns: true, snapshot: snapshot).build(detailed).size.height)
    }

    @Test func togglingColumnsInvalidatesMeasuredSizesAndCanRestoreThem() {
        let model = FitSweepTests.model(Self.machines[1], ModuleID.allCases)
        let choice = LayoutChoice(candidate: LayoutCandidate(tier: .detailed, processCount: 5), scale: 1)
        let original = model.size(of: choice)
        _ = model.choice(for: CGSize(width: 500, height: 650))
        var config = model.config
        config.columns = false
        #expect(model.apply(config))
        #expect(model.size(of: choice).height < original.height)
        let available = CGSize(width: 258, height: 650)
        let chosen = model.choice(for: available)
        let scene = Self.scene(model, choice: chosen)
        #expect(scene.size == model.size(of: chosen))
        #expect(scene.size.width <= available.width && scene.size.height <= available.height)
        #expect(scene.bars == nil && scene.gpuBar == nil)
        config.columns = true
        #expect(model.apply(config))
        #expect(model.size(of: choice) == original)
    }

    @Test func aWideRankingUsesAllRequestedWidthWithoutAnEmptyStatisticsColumn() throws {
        let builder = Self.builder(snapshot: ProcessNetworkFixture.snapshot())
        let candidate = LayoutCandidate(tier: .full, columns: 2, processCount: 12, memoryList: true)
        let natural = builder.build(candidate)
        let stretched = builder.build(candidate, extraWidth: 80, extraHeight: 150)
        #expect(stretched.size.width == natural.size.width + 80)
        #expect(stretched.size.height == natural.size.height)
        let rows = try #require(stretched.processes)
        #expect(abs(rows.rect.width - (rows.columnWidth * 2 + rows.columnGap)) < 0.01)
        let dns = try #require(Self.badges(.dns, in: stretched).first)
        #expect(dns.rect.maxY < rows.rect.minY)
        FitSweepTests.expectWellFormed(stretched, "wide ranking without columns")
    }

    @Test func stripPowerIsWholeMachinePowerAndUnavailableIsNotZero() throws {
        var snapshot = Snapshot.sample(groups: Self.machines[1].groups)
        snapshot.power = .value(PowerSample(systemWatts: 88.4, inputWatts: .value(91.2), gpuWatts: .value(3.1)))
        for columns in [false, true] {
            for strip in [StripStyle.rich, .plain, .vertical] {
                let candidate = LayoutCandidate(tier: .strip, strip: strip)
                var builder = Self.builder(columns: columns, snapshot: snapshot)
                let scene = builder.build(candidate)
                let badge = try #require(Self.badges(.machine, in: scene).first)
                #expect(Self.badges(.machine, in: scene).count == 1)
                #expect(scene.texts.contains { $0.string == "88.4W" })
                #expect(!scene.texts.contains { $0.string == "3.1W" || $0.string == "91.2W" })
                let hint = try #require(scene.hover(at: CGPoint(x: badge.rect.midX, y: badge.rect.midY))?.text)
                #expect(hint == Strings.power(try #require(snapshot.power.value)))
                snapshot.power = .unavailable("power unavailable")
                builder.snapshot = snapshot
                let missing = builder.build(candidate)
                #expect(missing.size == scene.size)
                #expect(!missing.texts.contains { $0.string.hasSuffix("W") })
                let missingBadge = try #require(Self.badges(.machine, in: missing).first)
                #expect(missing.hover(at: CGPoint(x: missingBadge.rect.midX, y: missingBadge.rect.midY))?.text == "power unavailable")
                snapshot.power = .value(PowerSample(systemWatts: 88.4, inputWatts: .value(91.2), gpuWatts: .value(3.1)))
                builder.modules.removeAll { $0 == .power }
                #expect(Self.badges(.machine, in: builder.build(candidate)).isEmpty)
            }
        }
    }

    @Test func thinWideWindowsActuallyChooseAStripWithPower() throws {
        for machine in Self.machines {
            for columns in [false, true] {
                let model = FitSweepTests.model(machine, ModuleID.allCases)
                var config = model.config
                config.columns = columns
                model.apply(config)
                for width in [915.0, 950, 1200, 1800, 4096] {
                    for height in [24.0, 29, 30, 36] {
                        let available = CGSize(width: width, height: height)
                        let choice = model.choice(for: available)
                        #expect(choice.candidate.tier == .strip)
                        let scene = Self.scene(model, choice: choice)
                        _ = try #require(Self.badges(.machine, in: scene).first, "\(width)x\(height) \(choice)")
                        #expect(scene.size.width <= width + 0.5 && scene.size.height <= height + 0.5)
                        FitSweepTests.expectWellFormed(scene, "thin power \(columns) \(available)")
                    }
                }
            }
        }
    }

    @Test func columnSettingKeepsGeometryIndependentOfReadings() {
        for columns in [false, true] {
            let machine = Self.machines[1]
            var busy = Snapshot.sample(groups: machine.groups)
            busy.power = .value(PowerSample(systemWatts: 888.8, inputWatts: .unavailable("x"), gpuWatts: .value(88.8)))
            busy.network = .value(NetworkSample(downBytesPerSecond: 999_400_000, upBytesPerSecond: 888_800_000))
            for candidate in LayoutLadder.candidates(maxProcesses: 12, showsProcesses: true) {
                let empty = Self.builder(columns: columns).build(candidate)
                let full = Self.builder(columns: columns, snapshot: busy).build(candidate)
                #expect(full.size == empty.size)
                FitSweepTests.expectWellFormed(full, "stable columns \(columns) \(candidate)")
            }
        }
    }

    @Test func columnModesFitSmallNarrowWideAndLargeWindows() {
        for machine in Self.machines {
            for modules in [ModuleID.allCases, [.cpu, .memory, .network, .processes, .power]] {
                let model = FitSweepTests.model(machine, modules)
                for columns in [true, false] {
                    var config = model.config
                    config.columns = columns
                    model.apply(config)
                    for width in stride(from: 70.0, through: 2000, by: 137) {
                        for height in stride(from: 20.0, through: 1000, by: 113) {
                            let available = CGSize(width: width, height: height)
                            let choice = model.choice(for: available)
                            let size = model.size(of: choice)
                            if choice.candidate.tier == .micro, choice.scale <= LayoutLadder.minimumMicroScale { continue }
                            #expect(size.width <= width + 0.5 && size.height <= height + 0.5, "\(columns) \(machine.groups) \(available) \(choice)")
                        }
                    }
                }
            }
        }
    }

    @Test func removedColumnLayersAndAnimationsAreReleasedAndCanBeRebuilt() throws {
        let candidate = LayoutCandidate(tier: .full)
        let scene = Self.builder(columns: true, snapshot: Snapshot.sample(groups: Self.machines[1].groups)).build(candidate)
        let item = try #require(scene.bars)
        let view = CoreBarsView(frame: item.rect)
        view.update(item, style: PanelStyle(motion: true))
        let detached = view.layer?.sublayers ?? []
        #expect(detached.count == item.cores.count)
        let previousLayers = detached.flatMap { [$0] + ($0.sublayers ?? []) }
        // Pending animations stand for track dimming and in-progress fill/tick
        // follow moves at toggle time. Detached descendants must stop as well.
        for layer in previousLayers {
            let animation = CABasicAnimation(keyPath: "opacity")
            animation.duration = 10
            layer.add(animation, forKey: "test")
        }
        view.clear()
        #expect(view.layer?.sublayers?.isEmpty != false)
        #expect(detached.allSatisfy { $0.superlayer == nil })
        #expect(previousLayers.allSatisfy { $0.animationKeys()?.isEmpty != false })
        view.clear()
        view.update(item, style: PanelStyle(motion: false))
        #expect(view.layer?.sublayers?.count == item.cores.count)
    }
}

private let columnsPowerRenderDirectory = ProcessInfo.processInfo.environment["FTOP_RENDER_DIR"]

@MainActor
@Suite struct ColumnsAndStripPowerRenderTests {
    @Test(.enabled(if: columnsPowerRenderDirectory != nil))
    func writeColumnModesAndStripPowerReferences() throws {
        let directory = URL(fileURLWithPath: columnsPowerRenderDirectory!)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        for columns in [true, false] {
            for dark in [true, false] {
                for (label, width, height) in [
                    ("small", 270.0, 150.0), ("narrow", 250, 434), ("tall", 258, 650),
                    ("wide", 1000, 500), ("large", 1700, 1000), ("strip", 1800, 30), ("thin", 950, 24), ("owner-strip", 915, 29),
                ] {
                    let model = FitSweepTests.model(MachineShape(groups: [2, 4, 6]), ModuleID.allCases)
                    var config = model.config
                    config.columns = columns
                    config.motion = false
                    config.language = .zh
                    model.apply(config)
                    model.setChoice(model.choice(for: CGSize(width: width, height: height)))
                    try Self.write(model, dark: dark, to: directory.appending(path: "columns-\(columns ? "on" : "off")-\(label)-\(dark ? "dark" : "light").png"))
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
