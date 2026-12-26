import FtopSensors

/// CoreWLAN has one shared delegate. Each consumer gets its own start/stop
/// lifetime and callback, backed by a single monitor for all event sources.
@MainActor
final class WiFiEventSource {
    static let shared = WiFiEventSource(DNSWiFiMonitor())

    private let monitor: any DNSWiFiRulesMonitoring
    private var observers: [ObjectIdentifier: () -> Void] = [:]
    private var requestedStartupAccess = false

    init(_ monitor: any DNSWiFiRulesMonitoring) {
        self.monitor = monitor
        monitor.onChange = { [weak self] in
            guard let self else { return }
            for notify in observers.values { notify() }
        }
    }

    func observer() -> any DNSWiFiRulesMonitoring { Observer(self) }

    private final class Observer: DNSWiFiRulesMonitoring {
        let source: WiFiEventSource
        var onChange: (() -> Void)?

        init(_ source: WiFiEventSource) { self.source = source }
        var permission: DNSWiFiPermission { source.monitor.permission }
        func checkPermission() async -> DNSWiFiPermission { await source.monitor.checkPermission() }
        func requestStartupAccess() {
            guard !source.requestedStartupAccess, permission == .notDetermined else { return }
            source.requestedStartupAccess = true
            source.monitor.requestAccess()
        }
        func requestAccess() { source.monitor.requestAccess() }
        func openLocationSettings() async -> Bool { await source.monitor.openLocationSettings() }

        func start() {
            let first = source.observers.isEmpty
            source.observers[ObjectIdentifier(self)] = { [weak self] in self?.onChange?() }
            if first { source.monitor.start() }
        }

        func stop() {
            guard source.observers.removeValue(forKey: ObjectIdentifier(self)) != nil else { return }
            if source.observers.isEmpty { source.monitor.stop() }
        }
    }
}
