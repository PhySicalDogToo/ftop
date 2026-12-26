import AppKit
import FtopCore

/// The core counts a layout is sized for. Kept apart from the live reading so the
/// layout stays the same while a reading is briefly unavailable.
public struct MachineShape: Equatable, Sendable, Codable {
    /// The number of cores of each kind, fastest first. Any number of kinds.
    public var groups: [Int]

    public init(groups: [Int]) {
        self.groups = groups
    }

    public init(performance: Int = 8, efficiency: Int = 4) {
        self.init(groups: [performance, efficiency].filter { $0 > 0 })
    }

    public init(_ cpu: CPUSample) {
        self.init(groups: cpu.groups.map(\.count))
    }

    /// The group of each core, in the order the cores are drawn.
    var layout: [Int] {
        groups.enumerated().flatMap { Array(repeating: $0.offset, count: $0.element) }
    }
}

/// Slot positions shared by the scene (numbers, hover) and `CoreBarsView` (columns),
/// so a number always sits under its column.
enum CoreBarsGeometry {
    /// Equal-width slots with `gap` between them and `groupGap` extra where the group changes.
    static func slots(groups: [Int], width: CGFloat, gap: CGFloat, groupGap: CGFloat) -> [(x: CGFloat, width: CGFloat)] {
        guard !groups.isEmpty else { return [] }
        let count = CGFloat(groups.count)
        let split = groupGap + gap
        let slot = max(1, (width - gap * (count - 1) - splitWidth(groups: groups, gap: gap, groupGap: groupGap)) / count)
        var x: CGFloat = 0
        var result: [(CGFloat, CGFloat)] = []
        for (index, group) in groups.enumerated() {
            if index > 0 {
                x += gap
                if group != groups[index - 1] { x += split }
            }
            result.append((x, slot))
            x += slot
        }
        return result
    }

    /// The extra room all the gaps between groups take together.
    static func splitWidth(groups: [Int], gap: CGFloat, groupGap: CGFloat) -> CGFloat {
        CGFloat(zip(groups, groups.dropFirst()).count(where: { $0 != $1 })) * (groupGap + gap)
    }

    static func minimumWidth(groups: [Int], column: CGFloat, gap: CGFloat, groupGap: CGFloat) -> CGFloat {
        let count = CGFloat(groups.count)
        return count * column + max(0, count - 1) * gap + splitWidth(groups: groups, gap: gap, groupGap: groupGap)
    }
}

/// Builds the scene for one layout candidate. Positions come from the widest text each
/// field can show, never from the current reading, so nothing moves as numbers change
/// and a candidate's size depends only on the machine, the settings, and the scale.
@MainActor
public struct SceneBuilder {
    public var snapshot: Snapshot?
    public var machine: MachineShape
    public var modules: [ModuleID]
    public var style: PanelStyle
    /// Numeric readings remain visible when the CPU/GPU columns are disabled.
    public var showsColumns = true
    /// What the process list is ranked by.
    public var processSort: ProcessSort = .cpu
    /// Supplied by the independent DNS configuration monitor, never by hardware sampling.
    public var dns = DNSState()
    public var shaper = UplinkShaperStatus()

    public init(snapshot: Snapshot?, machine: MachineShape, modules: [ModuleID] = ModuleID.allCases, style: PanelStyle = PanelStyle()) {
        self.snapshot = snapshot
        self.machine = machine
        self.modules = modules
        self.style = style
    }

    /// `extra` is room beyond the candidate's natural size, in points at scale 1, that
    /// goes to the parts that can grow. It is clamped to `stretchLimit`.
    public func build(_ candidate: LayoutCandidate, extraWidth: Double = 0, extraHeight: Double = 0) -> Scene {
        let limit = Self.stretchLimit(candidate, modules: modules, showsColumns: showsColumns)
        let extra = CGSize(
            width: style.points(min(max(0, extraWidth), limit.width)), height: style.points(min(max(0, extraHeight), limit.height)))
        var scene: Scene
        switch candidate.tier {
        case .micro: scene = micro()
        case .strip: scene = candidate.strip == .vertical ? verticalStrip(extra: extra) : horizontalStrip(rich: candidate.strip == .rich)
        case .corner: scene = corner(candidate, extra: extra)
        case .detailed, .full, .compact: scene = columns(candidate, extra: extra)
        }
        // Whole points, so the window that hugs the scene has whole-point edges.
        scene.size = CGSize(width: ceil(scene.size.width), height: ceil(scene.size.height))
        return scene
    }

    public func build(_ choice: LayoutChoice) -> Scene {
        build(choice.candidate, extraWidth: choice.extraWidth, extraHeight: choice.extraHeight)
    }

    /// How much wider and taller than its natural size a candidate may be drawn, at
    /// scale 1. Width goes to the core columns and the name column; height to the core
    /// columns, and only where they have a column's full height to themselves.
    public static func stretchLimit(_ candidate: LayoutCandidate, modules: [ModuleID], showsColumns: Bool = true) -> Extent {
        let canGrowColumns = showsColumns && modules.contains(.cpu)
        switch candidate.tier {
        case .micro: return Extent(width: 0, height: 0)
        case .strip: return Extent(width: 0, height: candidate.strip == .vertical && canGrowColumns ? 150 : 0)
        case .corner: return Extent(width: 90, height: canGrowColumns ? 50 : 0)
        case .detailed, .full, .compact:
            if !showsColumns { return Extent(width: candidate.memoryList && candidate.processCount > 0 ? 140 : 110, height: 0) }
            let visible = stack(candidate, modules: modules)
            let columns = min(candidate.columns, visible.count)
            if candidate.memoryList, candidate.processCount > 0 { return Extent(width: 70 * Double(min(2, visible.count) + 1), height: 0) }
            if columns <= 1 { return Extent(width: 110, height: canGrowColumns ? 150 : 0) }
            return Extent(width: 70 * Double(columns), height: 0)
        }
    }

    /// Keep the statistics in their configured order, followed by added readings and
    /// finally processes. Re-enabling a module may have appended it after processes in
    /// the saved configuration. `.gpu` stands for GPU/power detail rows, omitted in compact.
    static func stack(_ candidate: LayoutCandidate, modules: [ModuleID]) -> [ModuleID] {
        var blocks = modules.filter { ModuleID.stacked.contains($0) && $0 != .processes }
        if candidate.tier != .compact, modules.contains(.gpu) || modules.contains(.power) { blocks.append(.gpu) }
        if modules.contains(.processes), candidate.processCount > 0 { blocks.append(.processes) }
        return blocks
    }

    // MARK: Pieces

    private enum Anchor { case leading, center, trailing }

    /// What a badge is: a ring whose arc is a share of something, or a plain disc.
    private enum Dial {
        /// `nil` while the reading is unavailable: the ring is drawn empty.
        case ring(Double?, Paint)
        case disc(Paint)
    }

    private func width(_ string: String, _ font: FontSpec) -> CGFloat { Typesetter.width(string, font) }
    private func cap(_ font: FontSpec) -> CGFloat { ceil(Typesetter.metrics(font).capHeight) }

    private func text(_ string: String, _ font: FontSpec, _ paint: Paint, x: CGFloat, baseline: CGFloat, anchor: Anchor = .leading) -> TextItem {
        let measured = width(string, font)
        let left: CGFloat
        switch anchor {
        case .leading: left = x
        case .center: left = x - measured / 2
        case .trailing: left = x - measured
        }
        return TextItem(string: string, x: left, baseline: baseline, width: measured, font: font, paint: paint)
    }

    private var cpu: CPUSample? { snapshot?.cpu.value }
    private var memory: MemorySample? { snapshot?.memory.value }

    /// Live cores when they match the shape the layout was sized for.
    private var cores: [CoreSample] {
        if let cpu, MachineShape(cpu) == machine { return cpu.groups.flatMap { $0 } }
        return machine.layout.enumerated().map { index, group in
            CoreSample(id: index, group: group, number: index + 1, usage: 0, frequencyMHz: .unavailable(cpuReason), maxFrequencyMHz: nil)
        }
    }

    private var coreCount: Int { max(machine.groups.reduce(0, +), 1) }
    /// A process's processor use as it is shown: a share of the whole machine, like the title row.
    private func processShare(_ percentOfOneCore: Double) -> String { Format.processShare(percentOfOneCore: percentOfOneCore, cores: coreCount) }
    private var cpuReason: String { snapshot?.cpu.reason ?? Strings.noReading }
    private var gpu: GPUSample? { snapshot?.gpu.value }
    private var power: PowerSample? { snapshot?.power.value }
    private var showsGPU: Bool { modules.contains(.gpu) }
    private var showsPower: Bool { modules.contains(.power) }
    private var showsShaper: Bool { modules.contains(.shaper) }
    private var showsDNS: Bool { modules.contains(.dns) }
    /// The GPU has a column of its own beside the core columns wherever those are drawn full size.
    private var gpuColumn: Bool { showsGPU && modules.contains(.cpu) }
    private var cpuHover: String { cpu.map { Strings.pick("CPU usage", "处理器总占用") + " \(Format.percent($0.usage))%" } ?? cpuReason }
    private var gpuHover: String { gpu.map { Strings.gpu($0, watts: power?.gpuWatts.value) } ?? snapshot?.gpu.reason ?? Strings.noReading }
    private var powerHover: String { power.map(Strings.power) ?? snapshot?.power.reason ?? Strings.noReading }
    private var temperatureHover: String {
        let temperature = cpu?.temperature
        return temperature?.value.map(Strings.temperature) ?? temperature?.reason ?? cpuReason
    }
    private var totalText: String { memory.map { Format.gigabytesCompact($0.total) } ?? "—" }

    private var memoryHover: String {
        guard let memory else { return snapshot?.memory.reason ?? "" }
        let pressure = memory.pressure.value.map { " · " + Strings.pick("pressure", "压力") + " " + Strings.pressure($0) } ?? ""
        return Strings.pick("Memory used", "内存已用") + " \(Format.gigabytes(memory.used)) / \(Format.gigabytesCompact(memory.total)) GB" + pressure
    }

    private var cpuDial: Dial { .ring(cpu?.usage, .performance) }
    private var gpuDial: Dial { .ring(gpu?.usage, .gpu) }
    /// The memory ring is how much is used; its color is the pressure.
    private var memoryDial: Dial { .ring(memory?.usedFraction, PanelStyle.pressurePaint(memory?.pressure.value)) }

    /// A badge of the one size every badge has, with its top left at `origin`.
    private func badge(_ glyph: Glyph, _ dial: Dial, at origin: CGPoint) -> Scene {
        var scene = Scene()
        let rect = CGRect(x: origin.x, y: origin.y, width: style.badge, height: style.badge)
        switch dial {
        case .ring(let fraction, let paint):
            scene.shapes.append(ShapeItem(rect: rect, paint: paint, kind: .badge(glyph: glyph, tint: paint)))
            if let fraction { scene.arcs.append(ArcItem(rect: rect, fraction: fraction, paint: paint)) }
        case .disc(let paint):
            scene.shapes.append(ShapeItem(rect: rect, paint: paint, kind: .badge(glyph: glyph, tint: paint)))
        }
        return scene
    }

    /// Room for a badge and the widest figure after it.
    private func figureWidth(_ widest: String, unit: String = "", font: FontSpec? = nil) -> CGFloat {
        style.badge + style.badgeGap + width(widest, font ?? style.bodyStrong) + (unit.isEmpty ? 0 : style.points(3) + width(unit, style.caption))
    }

    /// A badge and its figure, centered on the line `middle`, from the left edge `x`.
    /// Room is kept for the widest value, so nothing beside it moves as the number changes.
    private func figure(
        _ glyph: Glyph, _ dial: Dial, _ value: String, unit: String = "", font: FontSpec? = nil, hover: String, x: CGFloat, middle: CGFloat
    ) -> Scene {
        let font = font ?? style.bodyStrong
        let baseline = middle + cap(font) / 2
        var scene = badge(glyph, dial, at: CGPoint(x: x, y: middle - style.badge / 2))
        let number = text(value, font, .ink, x: x + style.badge + style.badgeGap, baseline: baseline)
        scene.texts.append(number)
        var area = CGRect(x: x, y: middle - style.badge / 2, width: style.badge, height: style.badge).union(number.frame)
        if !unit.isEmpty {
            let mark = text(unit, style.caption, .secondary, x: number.x + number.width + style.points(3), baseline: baseline)
            scene.texts.append(mark)
            area = area.union(mark.frame)
        }
        scene.hovers.append(HoverRegion(rect: area, text: hover))
        return scene
    }

    /// Whose the temperature is. Some chips report sensors on the processor's own
    /// clusters; others only sensors across the whole chip, which the GPU shares.
    private var temperatureIsProcessors: Bool { cpu?.temperature.value?.source == .cpuCluster }

    /// The badge is the processor's color when the reading is the processor's, and plain when it is the whole chip's.
    private func temperatureFigure(x: CGFloat, middle: CGFloat, font: FontSpec? = nil) -> Scene {
        let value = cpu?.temperature.value.map { Format.degrees($0.celsius) } ?? "—"
        let paint: Paint = temperatureIsProcessors ? .performance : .secondary
        return figure(.temperature, .disc(paint), value, font: font, hover: temperatureHover, x: x, middle: middle)
    }

    /// Where the temperature goes in the title row.
    private enum TemperaturePlace {
        /// Right after the processor's figure: it is the processor's.
        case beside
        /// On the row's last column.
        case last
        /// Not in the title row: it is in the machine's pair below.
        case below
    }

    /// The whole chip's temperature belongs with the whole machine's watts where that pair is shown.
    private func temperaturePlace(pairs: Bool) -> TemperaturePlace {
        if temperatureIsProcessors { return .beside }
        return pairs && showsPower ? .below : .last
    }

    /// With the GPU's column in the column area, a figure above the columns stands over
    /// columns of its own, and the chip's temperature has none: it goes to a row below.
    private var temperatureLeavesTitle: Bool { gpuColumn && !temperatureIsProcessors }

    private func cpuFigure(x: CGFloat, middle: CGFloat) -> Scene {
        figure(.cpu, cpuDial, (cpu.map { Format.percent($0.usage) } ?? "—") + "%", hover: cpuHover, x: x, middle: middle)
    }

    private func gpuFigure(x: CGFloat, middle: CGFloat) -> Scene {
        let value = gpu.map { "\(Format.percent($0.usage))%" } ?? "—"
        return figure(.gpu, gpuDial, value, hover: gpuHover, x: x, middle: middle)
    }

    private func machinePowerFigure(x: CGFloat, middle: CGFloat) -> Scene {
        let value = power.map { Format.watts($0.systemWatts) + "W" } ?? "—"
        return figure(.machine, .disc(.secondary), value, hover: powerHover, x: x, middle: middle)
    }

    /// Memory as "21.5 / 36G" or "60%".
    private func memoryFigure(full: Bool, x: CGFloat, middle: CGFloat) -> (scene: Scene, width: CGFloat) {
        let value: String
        let widest: String
        if full {
            value = memory.map { "\(Format.gigabytes($0.used)) / \(Format.gigabytesCompact($0.total))G" } ?? "—"
            widest = "88.8 / 888G"
        } else {
            value = memory.map { "\(Format.percent($0.usedFraction))%" } ?? "—"
            widest = "100%"
        }
        return (figure(.memory, memoryDial, value, hover: memoryHover, x: x, middle: middle), figureWidth(widest))
    }

    private var shortRateWidth: CGFloat { figureWidth("888.8M") }

    private func shortRate(_ glyph: Glyph, _ keyPath: KeyPath<NetworkSample, Double>, x: CGFloat, middle: CGFloat) -> Scene {
        let network = snapshot?.network.value
        let value = network.map { Format.rate($0[keyPath: keyPath]).shortText } ?? "—"
        // An arrow and a rate say everything; a chip would only repeat them. It speaks only when there is no reading.
        let hover = network == nil ? snapshot?.network.reason ?? "" : ""
        return figure(glyph, .disc(.secondary), value, hover: hover, x: x, middle: middle)
    }

    /// Right-hand column shared by memory, network, the added rows, and processes; wide enough for each.
    private var side: CGFloat {
        let added = max(showsGPU ? figureWidth("88.8", unit: "GB") : 0, showsPower ? figureWidth("888.8", unit: "W") : 0)
        return max(
            style.sideColumn, labeledWidth(Strings.swap), figureWidth("888.8", unit: "MB/s"), added,
            style.processCPUWidth + style.innerGap + style.processMemoryWidth)
    }

    private func labeledWidth(_ label: String, number: String = "88.8", unit: String = "GB") -> CGFloat {
        width(label, style.caption) + style.points(4) + width(number, style.captionStrong) + style.points(4) + width(unit, style.caption)
    }

    private func bars(in rect: CGRect, mini: Bool, hoverHeight: CGFloat? = nil) -> Scene {
        var scene = Scene()
        let gap = mini ? style.miniCoreGap : style.coreGap
        let groupGap = mini ? style.miniCoreGroupGap : style.coreGroupGap
        let list = cores
        scene.bars = BarsItem(rect: rect, cores: list, showsFrequency: !mini, gap: gap, groupGap: groupGap)
        let slots = CoreBarsGeometry.slots(groups: list.map(\.group), width: rect.width, gap: gap, groupGap: groupGap)
        for (index, slot) in slots.enumerated() {
            let region = CGRect(x: rect.minX + slot.x - gap / 2, y: rect.minY, width: slot.width + gap, height: hoverHeight ?? rect.height)
            // The canvas writes a core's detail line when the pointer is on it; no need to compose all of them every sample.
            scene.hovers.append(HoverRegion(rect: region, text: cpu == nil ? cpuReason : "", coreIndex: index))
        }
        return scene
    }

    /// The GPU's one column in `rect`, with a hover over it. One column: the system reports
    /// one figure for the whole GPU. Height is its usage; the line, where shown, its frequency.
    private func gpuBar(in rect: CGRect, frequency: Bool, hoverHeight: CGFloat? = nil) -> Scene {
        var scene = Scene()
        let sample = CoreSample(
            id: 0, group: 0, number: 1, usage: gpu?.usage ?? 0, frequencyMHz: gpu?.frequencyMHz ?? .unavailable(Strings.noReading),
            maxFrequencyMHz: gpu?.maxFrequencyMHz)
        scene.gpuBar = BarsItem(rect: rect, cores: [sample], showsFrequency: frequency, gap: style.coreGap, groupGap: style.coreGroupGap, paint: .gpu)
        scene.hovers.append(HoverRegion(rect: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: hoverHeight ?? rect.height), text: gpuHover))
        return scene
    }

    private var miniBarsWidth: CGFloat {
        CoreBarsGeometry.minimumWidth(groups: machine.layout, column: style.miniCoreWidth, gap: style.miniCoreGap, groupGap: style.miniCoreGroupGap)
    }

    private func unavailable(_ reason: String, width: CGFloat, height: CGFloat) -> Scene {
        var scene = Scene()
        scene.size = CGSize(width: width, height: height)
        scene.texts.append(text("—", style.body, .secondary, x: 0, baseline: cap(style.body)))
        scene.hovers.append(HoverRegion(rect: CGRect(x: 0, y: 0, width: width, height: max(height, cap(style.body))), text: reason))
        return scene
    }

    // MARK: Modules

    /// The title row, in one type size: the processor, the temperature where `place`
    /// puts it, and the GPU where it has no row of its own. `tail` is the width of the
    /// row's last column, which in a column layout is the side column the pairs below it
    /// use; `columns` fixes each figure to a column instead. Returns the row's height.
    private func cpuHeader(
        _ scene: inout Scene, origin: CGPoint, width total: CGFloat, tail: CGFloat, gpu: Bool, place: TemperaturePlace, columns: Bool = false
    ) -> CGFloat {
        let font = style.emphasis
        let middle = origin.y + style.badge / 2
        let room = figureWidth("100", unit: "%", font: font)
        let last = total - tail
        let usage = cpu.map { Format.percent($0.usage) } ?? "—"
        scene.append(figure(.cpu, cpuDial, usage, unit: "%", font: font, hover: cpuHover, x: origin.x, middle: middle), at: .zero)
        let beside = place == .beside && !columns
        if place != .below {
            let x = beside ? room + style.points(12) : last
            scene.append(temperatureFigure(x: origin.x + x, middle: middle, font: font), at: .zero)
        }
        if gpu {
            // On the last column when the temperature sits by the processor; otherwise between the two.
            let x = beside || place == .below ? last : columns ? last / 2 : room + (last - room * 2) / 2
            let value = self.gpu.map { Format.percent($0.usage) } ?? "—"
            scene.append(figure(.gpu, gpuDial, value, unit: "%", font: font, hover: gpuHover, x: origin.x + x, middle: middle), at: .zero)
        }
        return style.badge
    }

    private func cpuHeaderWidth(tail: CGFloat, gpu: Bool) -> CGFloat {
        let room = figureWidth("100", unit: "%", font: style.emphasis) + style.points(12)
        return room * (gpu ? 2 : 1) + tail
    }

    private var temperatureRoom: CGFloat { figureWidth("100°", font: style.emphasis) }

    /// The room a percentage takes in the title row; the GPU's column is as wide as this,
    /// so its figure starts and ends where its column does.
    private var titleFigureRoom: CGFloat { figureWidth("100", unit: "%", font: style.emphasis) }

    /// `alone` is a module with nothing under it in its column. Otherwise the GPU's column
    /// takes the side column's width, so it stands on the line the rows below share.
    private func cpuModule(
        width fixedWidth: CGFloat?, height fixedHeight: CGFloat?, numbers: Bool, minimumBars: CGFloat, compact: Bool, alone: Bool
    ) -> Scene {
        var scene = Scene()
        let kinds = machine.layout
        let column = numbers ? style.coreNumberedWidth : style.coreSlimWidth
        let barsMinimum = showsColumns ? CoreBarsGeometry.minimumWidth(groups: kinds, column: column, gap: style.coreGap, groupGap: style.coreGroupGap) : 0
        let tail = max(side, temperatureRoom)
        // No memory row to carry the chip's temperature in the compact layout: it stays by the processor.
        let orphan = compact && temperatureLeavesTitle && !modules.contains(.memory)
        let place: TemperaturePlace = orphan ? .beside : temperaturePlace(pairs: !compact)
        let block = gpuColumn ? (alone ? titleFigureRoom : max(side, titleFigureRoom)) : 0
        let beside = gpuColumn ? block + style.gpuColumnGap : 0
        // Over the core columns: the processor, and its own temperature on a chip that reports one.
        let lead = titleFigureRoom + (place == .beside ? style.points(12) + temperatureRoom : 0)
        let natural = gpuColumn ? max(barsMinimum, lead) + beside : max(barsMinimum, cpuHeaderWidth(tail: tail, gpu: false))
        let total = fixedWidth ?? natural
        let coresWidth = total - beside

        let header = style.badge
        if gpuColumn {
            let middle = style.badge / 2
            let usage = cpu.map { Format.percent($0.usage) } ?? "—"
            scene.append(figure(.cpu, cpuDial, usage, unit: "%", font: style.emphasis, hover: cpuHover, x: 0, middle: middle), at: .zero)
            if place == .beside {
                scene.append(temperatureFigure(x: titleFigureRoom + style.points(12), middle: middle, font: style.emphasis), at: .zero)
            }
            let value = gpu.map { Format.percent($0.usage) } ?? "—"
            scene.append(
                figure(.gpu, gpuDial, value, unit: "%", font: style.emphasis, hover: gpuHover, x: coresWidth + style.gpuColumnGap, middle: middle),
                at: .zero)
        } else {
            _ = cpuHeader(&scene, origin: .zero, width: total, tail: tail, gpu: false, place: place)
        }

        guard showsColumns else {
            scene.size = CGSize(width: total, height: header)
            return scene
        }
        let barsTop = header + style.innerGap
        let usageBaseline = style.points(5) + cap(style.coreNumber)
        let frequencyBaseline = usageBaseline + style.points(4) + cap(style.tiny)
        let numbersHeight = numbers ? frequencyBaseline : 0
        let barsHeight = max(minimumBars, (fixedHeight ?? 0) - barsTop - numbersHeight)
        let rect = CGRect(x: 0, y: barsTop, width: coresWidth, height: barsHeight)
        scene.append(bars(in: rect, mini: false, hoverHeight: barsHeight + numbersHeight), at: .zero)

        var gpuRect: CGRect?
        if gpuColumn {
            let frame = CGRect(x: coresWidth + style.gpuColumnGap, y: barsTop, width: block, height: barsHeight)
            scene.append(gpuBar(in: frame, frequency: true, hoverHeight: barsHeight + numbersHeight), at: .zero)
            // The figure above it speaks for the column too.
            scene.hovers.append(HoverRegion(rect: CGRect(x: frame.minX, y: 0, width: block, height: barsTop), text: gpuHover))
            gpuRect = frame
        }

        if numbers {
            let list = cores
            let slots = CoreBarsGeometry.slots(groups: kinds, width: coresWidth, gap: style.coreGap, groupGap: style.coreGroupGap)
            for (index, slot) in slots.enumerated() {
                let middle = slot.x + slot.width / 2
                let usage = cpu == nil ? "—" : Format.percent(list[index].usage)
                scene.texts.append(text(usage, style.coreNumber, .ink, x: middle, baseline: rect.maxY + usageBaseline, anchor: .center))
                let frequency = list[index].frequencyMHz.value.map(Format.gigahertz) ?? "—"
                scene.texts.append(text(frequency, style.tiny, .secondary, x: middle, baseline: rect.maxY + frequencyBaseline, anchor: .center))
            }
            if let gpuRect {
                // Its usage is the figure above it; under it only what the cores also have there, the frequency.
                let frequency = gpu?.frequencyMHz.value.map(Format.gigahertz) ?? "—"
                scene.texts.append(text(frequency, style.tiny, .secondary, x: gpuRect.midX, baseline: rect.maxY + frequencyBaseline, anchor: .center))
            }
        }
        scene.size = CGSize(width: total, height: rect.maxY + numbersHeight)
        return scene
    }

    private func memoryModule(width fixed: CGFloat?, detail: Bool) -> Scene {
        var scene = Scene()
        // The compact layout has no pairs: the chip's temperature stands over the swap capsule, on the side column.
        let heat = !detail && temperatureLeavesTitle
        let pressureWidth = detail ? (Strings.pressureWords.map { width($0, style.caption) }.max() ?? 0) + style.points(8) : 0
        let totalLabel = "/ \(totalText) GB"
        let headerMinimum =
            style.badge + style.badgeLeadGap + width("88.8", style.emphasis) + style.points(5) + width("/ 888 GB", style.caption) + pressureWidth
        let barMinimum = style.points(56) + style.rowGap + side
        let detailMinimum = detail ? labeledWidth(Strings.compressed) + style.rowGap + side : 0
        let total = fixed ?? max(headerMinimum + (heat ? style.rowGap + side : 0), barMinimum, detailMinimum)
        let header = style.badge
        let middle = header / 2
        let baseline = middle + cap(style.emphasis) / 2
        let barTop = header + style.innerGap
        let barHeight = style.points(6)
        let detailBaseline = barTop + barHeight + style.points(9) + cap(style.caption)
        scene.size = CGSize(width: total, height: detail ? detailBaseline : barTop + barHeight)

        scene.append(badge(.memory, memoryDial, at: .zero), at: .zero)
        guard let memory else {
            let reason = snapshot?.memory.reason ?? Strings.noReading
            scene.texts.append(text("—", style.emphasis, .secondary, x: style.badge + style.badgeLeadGap, baseline: baseline))
            scene.hovers.append(HoverRegion(rect: CGRect(x: 0, y: 0, width: total, height: scene.size.height), text: reason))
            if heat { scene.append(temperatureFigure(x: total - side, middle: middle), at: .zero) }
            return scene
        }
        let used = text(Format.gigabytes(memory.used), style.emphasis, .ink, x: style.badge + style.badgeLeadGap, baseline: baseline)
        scene.texts.append(used)
        scene.texts.append(text(totalLabel, style.caption, .secondary, x: used.x + used.width + style.points(5), baseline: baseline))
        scene.hovers.append(HoverRegion(rect: CGRect(x: 0, y: 0, width: total, height: header), text: memoryHover))
        if heat { scene.append(temperatureFigure(x: total - side, middle: middle), at: .zero) }
        if detail, let level = memory.pressure.value {
            // The ring carries the pressure as its color; the word says it once more where there is room.
            scene.texts.append(text(Strings.pressure(level), style.caption, .secondary, x: total, baseline: baseline, anchor: .trailing))
        }

        let sideLeft = total - side
        let barRect = CGRect(x: 0, y: barTop, width: sideLeft - style.rowGap, height: barHeight)
        let paint = PanelStyle.pressurePaint(memory.pressure.value ?? .normal)
        scene.shapes.append(
            ShapeItem(
                rect: barRect, paint: .track,
                kind: .meter(
                    track: .track,
                    segments: [.init(fraction: memory.appFraction, paint: paint), .init(fraction: memory.compressedFraction, paint: .faded(paint))],
                    outline: nil)))
        scene.hovers.append(HoverRegion(rect: barRect.insetBy(dx: 0, dy: -style.points(4)), text: memoryHover))
        let swapRect = CGRect(x: sideLeft, y: barTop, width: side, height: barHeight)
        scene.shapes.append(
            ShapeItem(
                rect: swapRect, paint: .secondary,
                kind: .meter(track: nil, segments: [.init(fraction: memory.swapFraction, paint: .secondary)], outline: .faded(.secondary))))
        let swapHover = Strings.swap + " \(Format.gigabytes(memory.swapUsed)) GB"
        scene.hovers.append(HoverRegion(rect: swapRect.insetBy(dx: 0, dy: -style.points(4)), text: swapHover))

        if detail {
            let compressed = labeled(Strings.compressed, Format.gigabytes(memory.compressed), x: 0, baseline: detailBaseline)
            scene.append(compressed, at: .zero)
            scene.append(labeled(Strings.swap, Format.gigabytes(memory.swapUsed), x: sideLeft, baseline: detailBaseline), at: .zero)
        }
        return scene
    }

    /// "label 8.0 GB" with the number stronger than its label and unit.
    private func labeled(_ label: String, _ value: String, unit unitText: String = "GB", x: CGFloat, baseline: CGFloat) -> Scene {
        var scene = Scene()
        let name = text(label, style.caption, .secondary, x: x, baseline: baseline)
        let number = text(value, style.captionStrong, .ink, x: name.x + name.width + style.points(4), baseline: baseline)
        let unit = text(unitText, style.caption, .secondary, x: number.x + number.width + style.points(4), baseline: baseline)
        scene.texts += [name, number, unit]
        scene.hovers.append(HoverRegion(rect: name.frame.union(unit.frame), text: "\(label) \(value) \(unitText)"))
        return scene
    }

    /// The rows of the added readings. Every row is a pair: one figure on the left edge and
    /// one on the side column, each behind its badge. The GPU's pair is in the GPU's color;
    /// the whole machine's is plain.
    private func detailRows(width fixed: CGFloat?) -> Scene? {
        typealias Cell = (glyph: Glyph, dial: Dial, value: String, unit: String, widest: String, hover: String)
        var rows: [(left: Cell, right: Cell?)] = []
        let heat: Cell = (.temperature, .disc(.secondary), cpu?.temperature.value.map { Format.degrees($0.celsius) } ?? "—", "", "100°", temperatureHover)
        if showsGPU {
            let usage: Cell = (.gpu, gpuDial, gpu.map { Format.percent($0.usage) } ?? "—", "%", "100", gpuHover)
            let memory: Cell = (.memory, .disc(.gpu), gpu?.memoryBytes.value.map(Format.gigabytes) ?? "—", "GB", "88.8", gpuHover)
            if gpuColumn {
                // Its usage is its column and the figure above that. The pair is what it holds and what
                // it draws; without the machine's pair, the chip's temperature takes the second place.
                let watts: Cell = (.power, .disc(.gpu), power?.gpuWatts.value.map(Format.watts) ?? "—", "W", "888.8", gpuHover)
                rows.append((memory, showsPower ? watts : temperatureLeavesTitle ? heat : nil))
            } else {
                // One pair for the GPU. Its watts and its own temperature are in the hover: on the
                // panel a second temperature a few degrees from the chip's only raised the question of which was which.
                rows.append((usage, memory))
            }
        }
        if showsPower {
            let system: Cell = (.machine, .disc(.secondary), power.map { Format.watts($0.systemWatts) } ?? "—", "W", "888.8", powerHover)
            if temperaturePlace(pairs: true) == .below {
                // The machine's pair: what it draws and how hot the chip is. What the adapter delivers is in the hover.
                rows.append((system, heat))
            } else {
                let adapter: Cell = (.adapter, .disc(.secondary), power?.inputWatts.value.map(Format.watts) ?? "—", "W", "888.8", powerHover)
                rows.append((system, adapter))
            }
        }
        guard !rows.isEmpty else { return nil }
        let total = fixed ?? figureWidth("888.8", unit: "W") + style.rowGap + side
        let pitch = style.badge + style.innerGap
        var scene = Scene()
        var middle = style.badge / 2
        for row in rows {
            for (cell, x) in [(row.left, CGFloat(0)), (row.right, total - side)] {
                guard let cell else { continue }
                scene.append(
                    figure(cell.glyph, cell.dial, cell.value, unit: cell.unit, hover: cell.hover, x: x, middle: middle), at: .zero)
            }
            middle += pitch
        }
        scene.size = CGSize(width: total, height: CGFloat(rows.count) * pitch - style.innerGap)
        return scene
    }

    private func networkModule(width fixed: CGFloat?, longUnits: Bool) -> Scene {
        let total = fixed ?? figureWidth("888.8", unit: longUnits ? "MB/s" : "M") + style.rowGap + side
        var scene = Scene()
        scene.size = CGSize(width: total, height: style.badge)
        let middle = style.badge / 2
        let network = snapshot?.network.value
        for (glyph, keyPath, x) in [
            (Glyph.download, \NetworkSample.downBytesPerSecond, CGFloat(0)), (Glyph.upload, \NetworkSample.upBytesPerSecond, total - side),
        ] {
            let quantity = network.map { Format.rate($0[keyPath: keyPath]) }
            let unit = quantity.map { longUnits ? $0.unit : $0.shortUnit } ?? ""
            // No chip over a rate: it would repeat what the arrow and the number already say.
            let hover = quantity == nil ? snapshot?.network.reason ?? Strings.noReading : ""
            scene.append(
                figure(glyph, .disc(.secondary), quantity?.number ?? "—", unit: unit, hover: hover, x: x, middle: middle), at: .zero)
        }
        return scene
    }

    private func shaperBadge(iconOnly: Bool = false, inlineWidth: CGFloat? = nil) -> Scene {
        var scene = Scene()
        let paint = UplinkShaperPresentation.paint(shaper)
        let badge = CGRect(x: 0, y: 0, width: style.badge, height: style.badge)
        let details = UplinkShaperPresentation.details(shaper)
        func target(_ rect: CGRect, _ action: ClickAction) {
            scene.clicks.append(ClickRegion(rect: rect, action: action))
            let hint = UplinkShaperPresentation.hint(action, enabled: shaper.enabled)
            scene.hovers.append(HoverRegion(rect: rect, text: details + "\n" + hint))
        }

        let kind = ShapeItem.Kind.toggle(glyph: .shaper, on: paint != .secondary, paint: paint)
        scene.shapes.append(ShapeItem(rect: badge, paint: paint, kind: kind))
        target(badge, .shaperToggle)
        scene.size = badge.size
        guard !iconOnly else { return scene }

        let baseline = badge.midY + cap(style.bodyStrong) / 2
        let total = inlineWidth ?? style.shaperWidth
        scene.size.width = total
        let valueX: CGFloat
        if inlineWidth != nil {
            valueX = total - style.shaperValueWidth
            let slider = CGRect(x: badge.maxX, y: 0, width: valueX - badge.maxX, height: badge.height)
            let rate = UplinkShaperPresentation.selectedRate(shaper)
            let fraction = UplinkShaperRateScale.fraction(forMbps: rate)
            scene.shapes.append(ShapeItem(rect: slider, paint: paint, kind: .slider(fraction: fraction, active: shaper.enabled, paint: paint)))
            target(slider, .shaperSlider(style.shaperTrack(in: slider)))
            let label = UplinkShaperPresentation.compactRate(shaper.uploadLimitMbps ?? rate)
            scene.texts.append(text(label, style.bodyStrong, paint, x: total, baseline: baseline, anchor: .trailing))
        } else {
            valueX = badge.maxX
            scene.texts.append(text(UplinkShaperPresentation.badge(shaper), style.bodyStrong, paint, x: valueX + style.badgeGap, baseline: baseline))
        }
        target(CGRect(x: valueX, y: 0, width: total - valueX, height: badge.height), .shaperRate)
        return scene
    }

    /// Reserve the same natural width in both forms. Large layouts can use
    /// the full statistics column for a slider without shortening DNS.
    private func networkControls(width fixed: CGFloat?, tail: CGFloat, allowSlider: Bool = false) -> Scene {
        guard showsShaper else { return dnsModule(width: fixed) }
        let trailing = max(tail, style.shaperWidth)
        let total = fixed ?? (showsDNS ? style.dnsCountAddressRoom + style.badge + style.badgeGap + style.rowGap + trailing : style.shaperWidth)
        var scene = Scene()
        if allowSlider, total >= style.shaperInlineMinWidth {
            let offset = showsDNS ? style.badge + style.innerGap : 0
            if showsDNS { scene.append(dnsModule(width: total), at: .zero) }
            scene.append(shaperBadge(inlineWidth: total), at: CGPoint(x: 0, y: offset))
            scene.size = CGSize(width: total, height: style.badge + offset)
        } else {
            let x = showsDNS ? total - trailing : 0
            if showsDNS { scene.append(dnsModule(width: x - style.rowGap), at: .zero) }
            scene.append(shaperBadge(), at: CGPoint(x: x, y: 0))
            scene.size = CGSize(width: total, height: style.badge)
        }
        return scene
    }

    private var dnsHover: String {
        var lines = [Strings.pick("Current DNS", "当前 DNS"), DNSDetails.sourceLabel(dns.source)]
        lines += dns.servers.prefix(20)
        if dns.servers.count > 20 {
            lines.append(
                Strings.pick(
                    "More addresses: More → Wi-Fi DNS rules",
                    "更多地址：更多 → Wi-Fi DNS 规则"))
        }
        if dns.servers.isEmpty, let reason = dns.unavailableReason { lines.append(reason) }
        return lines.joined(separator: "\n")
    }

    /// A fixed row. Long addresses lose text, never space belonging to another module.
    /// The complete addresses and source are in the existing hover chip.
    private func dnsModule(width fixed: CGFloat?) -> Scene {
        let total = fixed ?? style.dnsMinimumWidth
        let start = style.badge + style.badgeGap
        let available = max(0, total - start)
        var scene = badge(.dns, .disc(.secondary), at: .zero)
        scene.size = CGSize(width: total, height: style.badge)
        scene.hovers.append(HoverRegion(rect: CGRect(origin: .zero, size: scene.size), text: dnsHover))
        guard available > 0 else { return scene }
        let font = style.bodyStrong
        let value: String
        if dns.source == .serviceReference {
            value = Strings.pick("Reference", "服务参考")
        } else if dns.source == .systemDefault, let first = dns.servers.first {
            let all = dns.servers.joined(separator: " · ")
            if width(all, font) <= available {
                value = all
            } else {
                let remainder = dns.servers.count > 1 && available >= style.dnsCountAddressRoom ? " +\(dns.servers.count - 1)" : ""
                let room = max(0, available - width(remainder, font))
                value = Typesetter.truncated(first, font, to: room) + remainder
            }
        } else {
            value = "—"
        }
        scene.texts.append(
            text(
                Typesetter.truncated(value, font, to: available), font, dns.source == .systemDefault ? .ink : .secondary,
                x: start, baseline: style.badge / 2 + cap(font) / 2))
        return scene
    }

    private func processMinimumWidth(roomy: Bool) -> CGFloat {
        let nameWidth = roomy ? style.processNameWideWidth : style.processNameWidth
        let row = style.badge + style.badgeLeadGap + nameWidth + style.rowGap + style.processFigureRoom
        return max(row, style.processControlsWidth)
    }

    /// The same compact sort buttons head every list. Their geometry is independent
    /// of current readings, row count, and whether the reader has data yet.
    private func processSortControls() -> Scene {
        var scene = Scene()
        scene.size = CGSize(width: style.processControlsWidth, height: style.processControlsHeight)
        for (index, option) in ProcessSort.allCases.enumerated() {
            let rect = CGRect(x: CGFloat(index) * (style.badge + style.badgeGap), y: 0, width: style.badge, height: style.badge)
            let paint = ProcessPresentation.paint(option)
            scene.shapes.append(ShapeItem(rect: rect, paint: paint, kind: .toggle(glyph: ProcessPresentation.glyph(option), on: option == processSort, paint: paint)))
            scene.hovers.append(HoverRegion(rect: rect.insetBy(dx: -style.badgeGap / 2, dy: 0), text: ProcessPresentation.sortHint(option)))
            scene.clicks.append(ClickRegion(rect: rect.insetBy(dx: -style.badgeGap / 2, dy: -style.processUnitGap), action: .sort(option)))
        }
        return scene
    }

    /// One ranking, continued in a second column in the large form. All four sorts
    /// reserve the same figure width and keep their selection in smaller forms.
    private func processModule(width fixed: CGFloat?, count: Int, roomy: Bool, wide: Bool) -> Scene {
        let single = processMinimumWidth(roomy: roomy)
        let total = fixed ?? (wide ? single * 2 + style.columnGap : single)
        let columnWidth = wide ? (total - style.columnGap) / 2 : total
        let pitch = style.badge + style.processRowGap
        let header = style.processControlsHeight
        let rowsHeight = style.badge + CGFloat(max(0, count - 1)) * pitch
        var scene = Scene()
        scene.size = CGSize(width: total, height: header + rowsHeight)
        let sort = processSort
        scene.append(processSortControls(), at: .zero)
        let list = snapshot?.processes.value
        let selected = list?.entries(sortedBy: sort) ?? []
        guard let list, !selected.isEmpty else {
            let placeholder = ProcessPresentation.placeholder(list, sortedBy: sort)
            scene.texts.append(
                text(
                    Typesetter.truncated(placeholder, style.body, to: columnWidth), style.body, .secondary, x: 0, baseline: header + style.badge / 2 + cap(style.body) / 2
                ))
            let reason = snapshot?.processes.reason ?? ProcessPresentation.emptyReason(list, sortedBy: sort)
            scene.hovers.append(HoverRegion(rect: CGRect(x: 0, y: header, width: total, height: rowsHeight), text: reason))
            return scene
        }

        let cpuInUse = max(cpu.map { $0.usage * Double(coreCount) * 100 } ?? 0, list.top.reduce(0) { $0 + $1.cpuPercent }, 1)
        let memoryInUse = Double(max(memory?.used ?? 0, list.byMemory.reduce(0) { $0 + $1.memoryBytes }, 1))
        func indexed(_ samples: [ProcessSample]) -> [String: ProcessSample] {
            Dictionary(samples.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        }
        let cpuEntries = indexed(list.top)
        let memoryEntries = indexed(list.byMemory)
        let networkEntries = indexed(list.byDownload + list.byUpload)
        let gpuEntries = indexed(list.byGPU)
        var rows: [ProcessRow] = []
        for entry in selected.prefix(count * (wide ? 2 : 1)) {
            // A bare PID can identify a different process in the helper's older sample.
            // Only a stable app bundle can bridge usage into a network-only entry.
            let canJoinUsage = entry.usageAvailable || entry.appPath != nil
            let cpuEntry = canJoinUsage ? (cpuEntries[entry.id] ?? entry) : entry
            let memoryEntry = canJoinUsage ? (memoryEntries[entry.id] ?? entry) : entry
            let networkEntry = entry.network != nil ? entry : (networkEntries[entry.id] ?? entry)
            // Only a stable app bundle may bridge separate GPU/usage snapshots.
            // A reused bare PID is not proof that the two readings have one owner.
            let gpuEntry = entry.gpuPercent != nil ? entry : (entry.appPath != nil ? (gpuEntries[entry.id] ?? entry) : entry)
            let gpuValue = list.gpuStatus.isAvailable ? gpuEntry.gpuPercent : nil
            let gpuFigure = ProcessPresentation.gpuFigure(gpuValue)
            let showsProcessGPU = sort == .gpu || gpuValue.map { $0.isFinite && $0 >= 0 } == true
            let percent = ProcessPresentation.figure(cpuEntry, sortedBy: .cpu, cores: coreCount)
            let held = ProcessPresentation.figure(memoryEntry, sortedBy: .memory, cores: coreCount)
            let down = list.networkStatus.isAvailable ? ProcessPresentation.figure(networkEntry, sortedBy: .download, cores: coreCount) : .unavailable
            let up = list.networkStatus.isAvailable ? ProcessPresentation.figure(networkEntry, sortedBy: .upload, cores: coreCount) : .unavailable
            let figure = ProcessPresentation.figure(entry, sortedBy: sort, cores: coreCount)
            let members = entry.members.prefix(4).map { member -> ProcessCard.Member in
                let figure = ProcessPresentation.figure(member, sortedBy: sort, cores: coreCount)
                return .init(name: member.name, value: figure.number, unit: figure.unit)
            }
            var card = ProcessCard(
                name: entry.name, appPath: entry.appPath, cpu: percent.number, cpuShare: cpuEntry.usageAvailable ? cpuEntry.cpuPercent / cpuInUse : 0,
                memory: held.number, memoryUnit: held.unit, memoryShare: memoryEntry.usageAvailable ? Double(memoryEntry.memoryBytes) / memoryInUse : 0,
                members: Array(members), download: down.number, downloadUnit: down.unit, upload: up.number, uploadUnit: up.unit,
                networkNote: [
                    list.networkStatus.isAvailable ? ProcessPresentation.overflowNote(networkEntry.network) : nil,
                    ProcessPresentation.localizedReason(list.networkStatus.reason), ProcessPresentation.localizedNote(list.networkNote),
                ]
                .compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: "\n"))
            card.gpu = showsProcessGPU ? gpuFigure.number : nil
            card.gpuNote = showsProcessGPU ? ProcessPresentation.gpuScope : nil
            rows.append(
                ProcessRow(
                    key: entry.id, name: entry.name, appPath: entry.appPath, value: figure.number, unit: figure.unit,
                    share: sort == .cpu ? card.cpuShare : (sort == .memory ? card.memoryShare : 0), card: card))
        }
        let perColumn = wide ? max(1, min(count, (rows.count + 1) / 2)) : count
        let item = ProcessRowsItem(
            rect: CGRect(x: 0, y: header, width: total, height: rowsHeight), rows: rows, perColumn: perColumn, rowHeight: style.badge,
            columnWidth: columnWidth, columnGap: style.columnGap, pitch: pitch, paint: ProcessPresentation.paint(sort))
        scene.processes = item
        for (index, row) in rows.enumerated() {
            let frame = item.frame(at: index).offsetBy(dx: 0, dy: header)
            let region = frame.insetBy(dx: 0, dy: -style.processRowGap / 2)
            scene.hovers.append(HoverRegion(rect: region, text: "", processKey: row.key))
            scene.clicks.append(ClickRegion(rect: region, action: .process(row.key)))
        }
        return scene
    }

    // MARK: Column layouts

    private func module(_ id: ModuleID, candidate: LayoutCandidate, width: CGFloat?, height: CGFloat? = nil, roomy: Bool, alone: Bool = false) -> Scene {
        switch id {
        case .cpu:
            let numbers = candidate.tier == .detailed
            let minimum = style.points(numbers || candidate.processCount > 3 ? 84 : 44)
            return cpuModule(width: width, height: height, numbers: numbers, minimumBars: minimum, compact: candidate.tier == .compact, alone: alone)
        case .memory: return memoryModule(width: width, detail: candidate.tier != .compact)
        case .network: return networkModule(width: width, longUnits: candidate.tier != .compact)
        case .processes: return processModule(width: width, count: candidate.processCount, roomy: roomy, wide: candidate.memoryList)
        // `.gpu` stands for the rows of every added reading; see `stack`.
        case .gpu: return detailRows(width: width) ?? Scene()
        case .power: return Scene()
        case .dns, .shaper:
            let large = candidate.tier == .detailed || candidate.columns >= 2 || candidate.memoryList
            return networkControls(width: width, tail: side, allowSlider: large)
        }
    }

    /// First module alone on the left, last alone on the right when there are three columns.
    private func split(_ list: [ModuleID], into count: Int) -> [[ModuleID]] {
        guard count >= 2, list.count >= count else { return [list] }
        if count == 2 { return [[list[0]], Array(list.dropFirst())] }
        return [[list[0]], Array(list.dropFirst().dropLast()), [list[list.count - 1]]]
    }

    private func columns(_ candidate: LayoutCandidate, extra: CGSize) -> Scene {
        let visible = Self.stack(candidate, modules: modules)
        let memoryList = candidate.memoryList && candidate.processCount > 0 && modules.contains(.processes)
        // The wide process list is a column group of its own, twice a list's width,
        // and everything else stacks in the first column.
        var groups: [[ModuleID]]
        if !showsColumns {
            // No tall column area remains to balance a neighboring list. Stack
            // statistics above the ranking (which can still have two columns).
            groups = [visible]
        } else if memoryList, visible.count > 1 {
            groups = [visible.filter { $0 != .processes }, [.processes]]
        } else {
            groups = split(visible, into: min(candidate.columns, visible.count))
        }
        // DNS and the shaper stay in the statistics column.
        if showsDNS || showsShaper {
            let controls: ModuleID = showsDNS ? .dns : .shaper
            if groups.isEmpty {
                groups = [[controls]]
            } else {
                let column = groups.lastIndex { $0.contains { $0 != .processes } } ?? 0
                let position = groups[column].firstIndex(of: .processes) ?? groups[column].endIndex
                groups[column].insert(controls, at: position)
            }
        }
        let roomy = groups.count > 1 || memoryList

        // The network pair and the pairs of the added readings are one grid of badges:
        // the same distance between all of its rows.
        func gap(after position: Int, in group: [ModuleID]) -> CGFloat {
            guard group.indices.contains(position + 1) else { return style.moduleGap }
            return (group[position] == .network && group[position + 1] == .gpu)
                || ([ModuleID.network, .gpu].contains(group[position]) && [ModuleID.dns, .shaper].contains(group[position + 1])) ? style.innerGap : style.moduleGap
        }

        let share = extra.width / CGFloat(groups.count + (memoryList && showsColumns ? 1 : 0))
        let widths = groups.map { group in
            // The wide list holds two columns, so it takes two shares.
            (group.map { module($0, candidate: candidate, width: nil, roomy: roomy, alone: group.count == 1).size.width }.max() ?? 0)
                + share * (memoryList && group == [.processes] ? 2 : 1)
        }
        var natural: [[Scene]] = []
        var heights: [CGFloat] = []
        for (index, group) in groups.enumerated() {
            var built = group.map { module($0, candidate: candidate, width: widths[index], roomy: roomy, alone: group.count == 1) }
            // In a single column the core columns take the extra height.
            if showsColumns, !roomy, extra.height > 0, let position = group.firstIndex(of: .cpu) {
                let taller = built[position].size.height + extra.height
                built[position] = module(.cpu, candidate: candidate, width: widths[index], height: taller, roomy: roomy, alone: group.count == 1)
            }
            natural.append(built)
            heights.append(built.reduce(0) { $0 + $1.size.height } + group.indices.dropLast().reduce(0) { $0 + gap(after: $1, in: group) })
        }
        let tallest = heights.max() ?? 0

        var scene = Scene()
        var x = style.paddingX
        for (index, group) in groups.enumerated() {
            var blocks = natural[index]
            // The core columns take whatever height their column has left, so every column ends level.
            if showsColumns, roomy, let position = group.firstIndex(of: .cpu), heights[index] < tallest || group.count == 1 {
                let taller = blocks[position].size.height + tallest - heights[index]
                blocks[position] = module(.cpu, candidate: candidate, width: widths[index], height: taller, roomy: roomy, alone: group.count == 1)
            }
            var y = style.paddingY
            for (position, block) in blocks.enumerated() {
                // A shorter middle column ends level with its neighbors: its last module sits at the bottom.
                if groups.count == 3, index == 1, blocks.count > 1, position == blocks.count - 1 {
                    y = max(y, style.paddingY + tallest - block.size.height)
                }
                scene.append(block, at: CGPoint(x: x, y: y))
                y += block.size.height + gap(after: position, in: group)
            }
            x += widths[index] + style.columnGap
        }
        scene.size = CGSize(width: x - style.columnGap + style.paddingX, height: tallest + style.paddingY * 2)
        return scene
    }

    // MARK: Corner

    /// A tall narrow panel keeps the corner's statistics and continues with a
    /// single ranking. Its width comes from fixed geometry, never live names or
    /// readings; the same process rows retain their hover, card and sort behavior.
    private func corner(_ candidate: LayoutCandidate, extra: CGSize) -> Scene {
        guard candidate.processCount > 0, modules.contains(.processes) else {
            return corner(extra: extra)
        }
        var scene = corner(extra: extra)
        let minimum = processMinimumWidth(roomy: false) + style.cornerPaddingX * 2
        // Statistics and rows share their two outer edges even when the ranking
        // needs slightly more room than a small machine's core columns. Normally
        // the corner is already wide enough, so render its live content just once.
        let widthGrowth = max(0, minimum + extra.width - scene.size.width)
        if widthGrowth > 0 {
            scene = corner(extra: CGSize(width: widthGrowth + extra.width, height: extra.height))
        }
        let rows = processModule(
            width: scene.size.width - style.cornerPaddingX * 2,
            count: candidate.processCount, roomy: false, wide: false)
        let y = scene.size.height - style.cornerPaddingY + style.moduleGap
        scene.append(rows, at: CGPoint(x: style.cornerPaddingX, y: y))
        scene.size.height = y + rows.size.height + style.cornerPaddingY
        return scene
    }

    /// The corner with the GPU's column: the large panel's two lines in small. The left
    /// edge carries the processor, the core columns, the memory bar and one figure a row;
    /// the GPU's block, as wide as a figure, carries the GPU, its column, the swap capsule
    /// and the other figure of each row.
    private func cornerPairs(extra: CGSize) -> Scene {
        var scene = Scene()
        let padX = style.cornerPaddingX
        let padY = style.cornerPaddingY
        let gap = style.innerGap
        let barsMinimum = CoreBarsGeometry.minimumWidth(
            groups: machine.layout, column: style.coreSlimWidth, gap: style.coreGap, groupGap: style.coreGroupGap)
        let cell = max(titleFigureRoom, temperatureRoom, shortRateWidth, figureWidth("888.8W"))
        let coresWidth = max(showsColumns ? barsMinimum : 0, cell) + extra.width
        let side = padX + coresWidth + style.gpuColumnGap
        let total = coresWidth + style.gpuColumnGap + cell
        var y = padY

        let middle = y + style.badge / 2
        let usage = cpu.map { Format.percent($0.usage) } ?? "—"
        scene.append(figure(.cpu, cpuDial, usage, unit: "%", font: style.emphasis, hover: cpuHover, x: padX, middle: middle), at: .zero)
        let value = gpu.map { Format.percent($0.usage) } ?? "—"
        scene.append(figure(.gpu, gpuDial, value, unit: "%", font: style.emphasis, hover: gpuHover, x: side, middle: middle), at: .zero)
        y += style.badge + gap
        if showsColumns {
            let height = style.points(34) + extra.height
            scene.append(bars(in: CGRect(x: padX, y: y, width: coresWidth, height: height), mini: false), at: .zero)
            scene.append(gpuBar(in: CGRect(x: side, y: y, width: cell, height: height), frequency: true), at: .zero)
            y += height + gap
        }

        if modules.contains(.memory) {
            let rect = CGRect(x: padX, y: y, width: coresWidth + style.gpuColumnGap - style.rowGap, height: style.points(5))
            let swap = CGRect(x: side, y: y, width: cell, height: style.points(5))
            if let memory {
                let paint = PanelStyle.pressurePaint(memory.pressure.value ?? .normal)
                scene.shapes.append(
                    ShapeItem(
                        rect: rect, paint: .track,
                        kind: .meter(
                            track: .track,
                            segments: [.init(fraction: memory.appFraction, paint: paint), .init(fraction: memory.compressedFraction, paint: .faded(paint))],
                            outline: nil)))
                scene.shapes.append(
                    ShapeItem(
                        rect: swap, paint: .secondary,
                        kind: .meter(track: nil, segments: [.init(fraction: memory.swapFraction, paint: .secondary)], outline: .faded(.secondary))))
                scene.hovers.append(
                    HoverRegion(rect: swap.insetBy(dx: 0, dy: -style.points(4)), text: Strings.swap + " \(Format.gigabytes(memory.swapUsed)) GB"))
            }
            scene.hovers.append(HoverRegion(rect: rect.insetBy(dx: 0, dy: -style.points(4)), text: memoryHover))
            y = rect.maxY + gap
        }

        // The figures without columns, two a row: the rates, then what the machine draws and how hot the chip is.
        var figures: [(CGFloat, CGFloat) -> Scene] = []
        if modules.contains(.network) {
            figures.append { self.shortRate(.download, \.downBytesPerSecond, x: $0, middle: $1) }
            figures.append { self.shortRate(.upload, \.upBytesPerSecond, x: $0, middle: $1) }
        }
        if showsPower {
            let watts = power.map { Format.watts($0.systemWatts) + "W" } ?? "—"
            figures.append { self.figure(.machine, .disc(.secondary), watts, hover: self.powerHover, x: $0, middle: $1) }
        }
        figures.append { self.temperatureFigure(x: $0, middle: $1) }
        for (index, make) in figures.enumerated() {
            scene.append(make(index % 2 == 0 ? padX : side, y + style.badge / 2), at: .zero)
            if index % 2 == 1 || index == figures.count - 1 { y += style.badge + gap }
        }
        if showsDNS || showsShaper {
            scene.append(networkControls(width: total, tail: cell), at: CGPoint(x: padX, y: y))
            y += style.badge + gap
        }
        scene.size = CGSize(width: total + padX * 2, height: y - gap + padY)
        return scene
    }

    private func corner(extra: CGSize) -> Scene {
        if gpuColumn { return cornerPairs(extra: extra) }
        var scene = Scene()
        let padX = style.cornerPaddingX
        let padY = style.cornerPaddingY
        let gap = style.innerGap
        let barsMinimum = CoreBarsGeometry.minimumWidth(
            groups: machine.layout, column: style.coreSlimWidth, gap: style.coreGap, groupGap: style.coreGroupGap)
        // The title row and the row under the memory bar share their columns, so the
        // figures line up in threes (or twos): processor, GPU, temperature over download, upload, watts.
        let top = modules.contains(.cpu) ? (showsGPU ? 3 : 2) : 0
        let bottom = (modules.contains(.network) ? 2 : 0) + (showsPower ? 1 : 0)
        let count = max(top, bottom, 2)
        let cell = max(figureWidth("100", unit: "%", font: style.emphasis), temperatureRoom, shortRateWidth, figureWidth("888.8W"))
        let total = max(showsColumns ? barsMinimum : 0, cell * CGFloat(count) + style.points(10) * CGFloat(count - 1)) + extra.width
        func column(_ index: Int) -> CGFloat { CGFloat(index) * (total - cell) / CGFloat(count - 1) }
        var y = padY

        if modules.contains(.cpu) {
            let header = cpuHeader(&scene, origin: CGPoint(x: padX, y: y), width: total, tail: cell, gpu: showsGPU, place: .last, columns: true)
            y += header + gap
            if showsColumns {
                let rect = CGRect(x: padX, y: y, width: total, height: style.points(34) + extra.height)
                scene.append(bars(in: rect, mini: false), at: .zero)
                y = rect.maxY + gap
            }
        }
        if modules.contains(.memory) {
            let rect = CGRect(x: padX, y: y, width: total, height: style.points(5))
            if let memory {
                let paint = PanelStyle.pressurePaint(memory.pressure.value ?? .normal)
                scene.shapes.append(
                    ShapeItem(
                        rect: rect, paint: .track,
                        kind: .meter(
                            track: .track,
                            segments: [.init(fraction: memory.appFraction, paint: paint), .init(fraction: memory.compressedFraction, paint: .faded(paint))],
                            outline: nil)))
            }
            scene.hovers.append(HoverRegion(rect: rect.insetBy(dx: 0, dy: -style.points(4)), text: memoryHover))
            y = rect.maxY + gap
        }
        if bottom > 0 {
            let middle = y + style.badge / 2
            var lower: [Scene] = []
            if modules.contains(.network) {
                lower.append(shortRate(.download, \.downBytesPerSecond, x: 0, middle: middle))
                lower.append(shortRate(.upload, \.upBytesPerSecond, x: 0, middle: middle))
            }
            if showsPower {
                // The whole machine's watts: the only power figure a layout this small has room for.
                let watts = power.map { Format.watts($0.systemWatts) + "W" } ?? "—"
                lower.append(figure(.machine, .disc(.secondary), watts, hover: powerHover, x: 0, middle: middle))
            }
            for (index, block) in lower.enumerated() { scene.append(block, at: CGPoint(x: padX + column(index), y: 0)) }
            y += style.badge + gap
        }
        if showsDNS || showsShaper {
            scene.append(networkControls(width: total, tail: cell), at: CGPoint(x: padX, y: y))
            y += style.badge + gap
        }
        scene.size = CGSize(width: total + padX * 2, height: y - gap + padY)
        return scene
    }

    // MARK: Strips

    private func horizontalStrip(rich: Bool) -> Scene {
        var scene = Scene()
        let padX = style.points(10)
        let padY = style.points(5)
        let gap = showsShaper && !rich ? style.innerGap : style.points(12)
        let middle = padY + style.badge / 2
        let barsHeight = style.points(14)
        var x = padX

        if modules.contains(.cpu) {
            if showsColumns {
                let rect = CGRect(x: x, y: middle - barsHeight / 2, width: miniBarsWidth, height: barsHeight)
                scene.append(bars(in: rect, mini: true), at: .zero)
                x = rect.maxX + gap
            }
            scene.append(cpuFigure(x: x, middle: middle), at: .zero)
            x += figureWidth("100%") + gap
        }
        // The plain strip has no room for the GPU; it is the first figure to go.
        // Where it is shown it reads as the processor does: its column, then its figure.
        if rich, showsGPU {
            if showsColumns {
                let rect = CGRect(x: x, y: middle - barsHeight / 2, width: style.miniGPUWidth, height: barsHeight)
                scene.append(gpuBar(in: rect, frequency: false), at: .zero)
                x = rect.maxX + gap
            }
            scene.append(gpuFigure(x: x, middle: middle), at: .zero)
            x += figureWidth("100%") + gap
        }
        // A figure with no columns of its own comes after the two that have them.
        if rich, modules.contains(.cpu) {
            scene.append(temperatureFigure(x: x, middle: middle), at: .zero)
            x += figureWidth("100°") + gap
        }
        if showsPower {
            scene.append(machinePowerFigure(x: x, middle: middle), at: .zero)
            x += figureWidth("888.8W") + gap
        }
        if modules.contains(.memory) {
            let block = memoryFigure(full: rich, x: x, middle: middle)
            scene.append(block.scene, at: .zero)
            x += block.width + gap
        }
        if modules.contains(.network) {
            scene.append(shortRate(.download, \.downBytesPerSecond, x: x, middle: middle), at: .zero)
            x += shortRateWidth + style.points(8)
            scene.append(shortRate(.upload, \.upBytesPerSecond, x: x, middle: middle), at: .zero)
            x += shortRateWidth + gap
        }
        if showsDNS {
            let room = rich ? style.dnsStripWidth : style.badge
            scene.append(dnsModule(width: room), at: CGPoint(x: x, y: padY))
            x += room + gap
        }
        if showsShaper {
            scene.append(shaperBadge(iconOnly: true), at: CGPoint(x: x, y: padY))
            x += style.badge + gap
        }
        if rich, modules.contains(.processes) {
            let nameRoom = style.processStripNameWidth
            let baseline = middle + cap(style.body) / 2
            let badge = CGRect(x: x, y: middle - style.badge / 2, width: style.badge, height: style.badge)
            let sortPaint = ProcessPresentation.paint(processSort)
            scene.shapes.append(ShapeItem(rect: badge, paint: sortPaint, kind: .badge(glyph: ProcessPresentation.glyph(processSort), tint: sortPaint)))
            let choices = ProcessSort.allCases
            let next = choices[(choices.firstIndex(of: processSort)! + 1) % choices.count]
            scene.clicks.append(ClickRegion(rect: badge.insetBy(dx: -style.badgeGap / 2, dy: 0), action: .sort(next)))
            let nameX = badge.maxX + style.badgeLeadGap
            let list = snapshot?.processes.value
            let top = list?.entries(sortedBy: processSort).first
            let numberX = nameX + nameRoom + style.processUnitGap
            if let top {
                let figure = ProcessPresentation.figure(top, sortedBy: processSort, cores: coreCount)
                scene.texts.append(text(Typesetter.truncated(top.name, style.body, to: nameRoom), style.body, .ink, x: nameX, baseline: baseline))
                scene.texts.append(text(figure.text, style.body, .secondary, x: numberX, baseline: baseline))
                let cpu = ProcessPresentation.figure(top, sortedBy: .cpu, cores: coreCount)
                let cpuText = cpu.unit.isEmpty ? cpu.number : cpu.number + cpu.unit
                let held = ProcessPresentation.figure(top, sortedBy: .memory, cores: coreCount)
                var detail = "\(top.name) · CPU \(cpuText) · " + Strings.pick("memory", "内存") + " \(held.text)"
                if processSort.isNetwork { detail += "\n" + ProcessPresentation.name(processSort) + " " + figure.text }
                if let overflow = ProcessPresentation.overflowNote(top.network) { detail += "\n" + overflow }
                if let note = ProcessPresentation.localizedNote(list?.networkNote), !note.isEmpty { detail += "\n" + note }
                scene.hovers.append(HoverRegion(rect: CGRect(x: nameX, y: padY, width: numberX + style.processFigureRoom - nameX, height: style.badge), text: detail))
            } else {
                let placeholder = ProcessPresentation.placeholder(list, sortedBy: processSort)
                scene.texts.append(
                    text(
                        Typesetter.truncated(placeholder, style.body, to: nameRoom + style.processUnitGap + style.processFigureRoom), style.body, .secondary,
                        x: nameX, baseline: baseline))
                let reason = snapshot?.processes.reason ?? ProcessPresentation.emptyReason(list, sortedBy: processSort)
                scene.hovers.append(HoverRegion(rect: CGRect(x: nameX, y: padY, width: numberX + style.processFigureRoom - nameX, height: style.badge), text: reason))
            }
            let sortHint =
                ProcessPresentation.sortHint(processSort) + "\n"
                + Strings.pick("Click to switch to ", "点击切换为：") + ProcessPresentation.name(next)
            scene.hovers.append(HoverRegion(rect: badge.insetBy(dx: -style.badgeGap / 2, dy: 0), text: sortHint))
            x = numberX + style.processFigureRoom + gap
        }
        scene.size = CGSize(width: x - gap + padX, height: style.badge + padY * 2)
        return scene
    }

    /// One figure a row, badges in one column and numbers in the next.
    private func verticalStrip(extra: CGSize) -> Scene {
        var scene = Scene()
        let padX = style.points(8)
        let padY = style.points(10)
        let gap = style.points(8)
        // The GPU's column stands at the right end of the column area, as tall as the cores.
        let beside = showsColumns && gpuColumn ? style.miniGPUGap + style.miniGPUWidth : 0
        let total = max(showsColumns ? miniBarsWidth + beside : 0, shortRateWidth, showsPower ? figureWidth("888.8W") : 0)
        var y = padY
        func row(_ block: Scene) {
            scene.append(block, at: .zero)
            y += style.badge + gap
        }

        if modules.contains(.cpu) {
            // The columns come first, so the figures under them are one list with one rhythm.
            if showsColumns {
                let rect = CGRect(x: padX, y: y, width: total - beside, height: style.points(48) + extra.height)
                scene.append(bars(in: rect, mini: true), at: .zero)
                if gpuColumn {
                    let column = CGRect(x: rect.maxX + style.miniGPUGap, y: y, width: style.miniGPUWidth, height: rect.height)
                    scene.append(gpuBar(in: column, frequency: false), at: .zero)
                }
                y = rect.maxY + gap
            }
            row(cpuFigure(x: padX, middle: y + style.badge / 2))
        }
        // In the order of the columns above: the processor, then the GPU.
        if showsGPU { row(gpuFigure(x: padX, middle: y + style.badge / 2)) }
        if modules.contains(.cpu) { row(temperatureFigure(x: padX, middle: y + style.badge / 2)) }
        if showsPower { row(machinePowerFigure(x: padX, middle: y + style.badge / 2)) }
        if modules.contains(.memory) { row(memoryFigure(full: false, x: padX, middle: y + style.badge / 2).scene) }
        if modules.contains(.network) {
            row(shortRate(.download, \.downBytesPerSecond, x: padX, middle: y + style.badge / 2))
            row(shortRate(.upload, \.upBytesPerSecond, x: padX, middle: y + style.badge / 2))
        }
        if showsDNS || showsShaper {
            let room = total - (showsShaper ? style.badge + style.innerGap : 0)
            if showsDNS {
                let width = room < style.dnsCompactAddressWidth ? style.badge : room
                scene.append(dnsModule(width: width), at: CGPoint(x: padX, y: y))
            }
            if showsShaper {
                scene.append(shaperBadge(iconOnly: true), at: CGPoint(x: padX + (showsDNS ? total - style.badge : 0), y: y))
            }
            y += style.badge + gap
        }
        scene.size = CGSize(width: total + padX * 2, height: y - gap + padY)
        return scene
    }

    /// Rings alone: how busy the processor, the GPU, and memory are, with no numbers.
    private func micro() -> Scene {
        var scene = Scene()
        let padX = style.points(7)
        let padY = style.points(5)
        let gap = style.points(6)
        var x = padX
        var rings: [(Glyph, Dial, String)] = [(.cpu, cpuDial, cpuHover)]
        if showsGPU { rings.append((.gpu, gpuDial, gpuHover)) }
        rings.append((.memory, memoryDial, memoryHover))
        if showsDNS { rings.append((.dns, .disc(.secondary), dnsHover)) }
        for (glyph, dial, hover) in rings {
            scene.append(badge(glyph, dial, at: CGPoint(x: x, y: padY)), at: .zero)
            scene.hovers.append(HoverRegion(rect: CGRect(x: x - gap / 2, y: 0, width: style.badge + gap, height: style.badge + padY * 2), text: hover))
            x += style.badge + gap
        }
        if showsShaper {
            scene.append(shaperBadge(iconOnly: true), at: CGPoint(x: x, y: padY))
            x += style.badge + gap
        }
        scene.size = CGSize(width: x - gap + padX, height: style.badge + padY * 2)
        return scene
    }
}
