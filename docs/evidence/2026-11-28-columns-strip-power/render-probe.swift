import AppKit
import FtopCore
import FtopUI

@main struct ColumnRenderProbe {
    @MainActor static func main() throws {
        NSApplication.shared.setActivationPolicy(.prohibited)
        let machine = MachineShape(groups: [2, 4, 6])
        let choice = LayoutChoice(candidate: LayoutCandidate(tier: .detailed, processCount: 5), scale: 1)
        var records: [[String: Any]] = []
        for columns in [true, false, false, true] {
            let model = PanelModel()
            var config = Config()
            config.columns = columns
            config.motion = true
            model.apply(config)
            model.setMachine(machine)
            model.setChoice(choice)
            let window = NSWindow(contentRect: .init(origin: .zero, size: model.hugSize), styleMask: [.borderless], backing: .buffered, defer: false)
            let backdrop = NSView(frame: .init(origin: .zero, size: model.hugSize))
            backdrop.wantsLayer = true
            model.canvas.frame = backdrop.frame
            backdrop.addSubview(model.canvas)
            window.contentView = backdrop
            window.layoutIfNeeded()
            var snapshot = Snapshot.sample(groups: machine.groups)
            let initial = Date()
            var milliseconds: [Double] = []
            for frame in 0..<180 {
                let variation = Double(frame % 2) * 0.35
                if var cpu = snapshot.cpu.value {
                    for i in cpu.cores.indices { cpu.cores[i].usage = 0.15 + variation }
                    snapshot.cpu = .value(cpu)
                }
                if var gpu = snapshot.gpu.value {
                    gpu.usage = 0.2 + variation
                    snapshot.gpu = .value(gpu)
                }
                snapshot.time = initial.addingTimeInterval(Double(frame))
                let start = ContinuousClock.now
                model.ingest(snapshot)
                model.render()
                let elapsed = start.duration(to: .now).components
                if frame >= 20 { milliseconds.append(Double(elapsed.seconds) * 1000 + Double(elapsed.attoseconds) / 1e15) }
            }
            func tree(_ layer: CALayer) -> [CALayer] { [layer] + (layer.sublayers ?? []).flatMap(tree) }
            func views(_ view: NSView) -> [NSView] { [view] + view.subviews.flatMap(views) }
            var seen: Set<ObjectIdentifier> = []
            let layers = views(model.canvas).flatMap { $0.layer.map(tree) ?? [] }.filter { seen.insert(ObjectIdentifier($0)).inserted }
            let columnLayers = views(model.canvas).filter { String(describing: type(of: $0)) == "CoreBarsView" }.flatMap { $0.layer?.sublayers ?? [] }.flatMap(tree)
            let sorted = milliseconds.sorted()
            records.append([
                "columns": columns, "updates": milliseconds.count,
                "mean_ms": milliseconds.reduce(0,+) / Double(milliseconds.count),
                "p95_ms": sorted[Int(Double(sorted.count - 1) * 0.95)],
                "view_layers": layers.count,
                "column_layers": columnLayers.count,
                "animations": layers.reduce(0) { $0 + ($1.animationKeys()?.count ?? 0) },
                "width": model.hugSize.width, "height": model.hugSize.height,
                "visible_window": window.isVisible
            ])
            precondition(!window.isVisible)
            window.contentView = nil
        }
        let output: [String: Any] = [
            "scope": "release, isolated hidden native UI, 160 measured updates/run, alternating CPU/GPU readings, motion on; no sensors or render-server performance measurement",
            "records": records
        ]
        let data = try JSONSerialization.data(withJSONObject: output, options: [.prettyPrinted, .sortedKeys])
        try data.write(to: URL(fileURLWithPath: CommandLine.arguments[1]))
        print(String(decoding: data, as: UTF8.self))
    }
}
