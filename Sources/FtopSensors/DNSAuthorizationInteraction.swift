import AppKit
import CoreGraphics
import Foundation

public struct DNSAuthorizationInteractionSnapshot: Sendable, Equatable {
    public var canAuthorize: Bool
    /// Changes only when a new interactive episode becomes available.
    public var generation: UInt64

    public init(canAuthorize: Bool = false, generation: UInt64 = 0) {
        self.canAuthorize = canAuthorize
        self.generation = generation
    }
}

struct DNSAuthorizationInteractionReading: Sendable {
    var sessionReady: Bool
    var displayReady: Bool
    var applicationActive: Bool
}

enum DNSAuthorizationInteractionEvent: Sendable {
    case start, stop, refresh, userInteraction, applicationActive
    case willSleep, didWake, screensDidSleep, screensDidWake
    case sessionInactive, sessionActive, locked, unlocked
}

/// Pure event reduction keeps dark wake and a lit lock screen noninteractive.
/// Session/display reads are necessary but do not themselves prove an unlock.
struct DNSAuthorizationInteractionState {
    private(set) var snapshot = DNSAuthorizationInteractionSnapshot()
    private var running = false
    private var interactionConfirmed = false
    private var sleeping = false
    private var screenBlocked = false
    private var sessionBlocked = false
    private var knownLocked = false

    mutating func update(
        _ event: DNSAuthorizationInteractionEvent,
        reading: DNSAuthorizationInteractionReading
    ) {
        switch event {
        case .start:
            running = true
            sleeping = false
            screenBlocked = false
            sessionBlocked = false
            interactionConfirmed = reading.applicationActive
        case .stop:
            running = false
            interactionConfirmed = false
        default:
            guard running else { return }
            switch event {
            case .willSleep:
                sleeping = true
                interactionConfirmed = false
            case .screensDidSleep:
                screenBlocked = true
                interactionConfirmed = false
            case .sessionInactive:
                sessionBlocked = true
                interactionConfirmed = false
            case .locked:
                knownLocked = true
                interactionConfirmed = false
            case .didWake:
                sleeping = false
            case .screensDidWake:
                screenBlocked = false
            case .sessionActive:
                sessionBlocked = false
            case .userInteraction, .unlocked:
                knownLocked = false
                interactionConfirmed = true
                sleeping = false
                screenBlocked = false
                sessionBlocked = false
            case .applicationActive:
                interactionConfirmed = true
                sleeping = false
                screenBlocked = false
                sessionBlocked = false
            case .refresh, .start, .stop:
                break
            }
        }
        // A missing/inactive session invalidates old unlock evidence. A native
        // wake/read by itself can therefore never revive an old authorization.
        if !reading.sessionReady { interactionConfirmed = false }
        let ready =
            running && interactionConfirmed && !sleeping && !screenBlocked
            && !sessionBlocked && !knownLocked && reading.sessionReady && reading.displayReady
        if ready && !snapshot.canAuthorize { snapshot.generation &+= 1 }
        snapshot.canAuthorize = ready
    }
}

/// Read-only, notification-driven guard for presenting native authorization UI.
/// There is no permission request, power assertion, timer, or DNS operation here.
///
/// CoreGraphics publicly reports console/login/display availability, not whether
/// the console is locked. The screenIsLocked/Unlocked distributed notifications
/// are compatibility hints rather than a documented delivery guarantee. A known
/// lock stays latched until an unlock hint or an explicit user action, including
/// across stop/start; activation cannot clear it. Without a known lock, activation
/// can confirm interactivity. A plain refresh never infers an unlock from light.
@MainActor
public final class DNSAuthorizationInteractionMonitor {
    public var onChange: (() -> Void)?
    public var snapshot: DNSAuthorizationInteractionSnapshot { state.snapshot }

    private var state = DNSAuthorizationInteractionState()
    private var monitoring = false
    private var workspaceObservers: [NSObjectProtocol] = []
    private var applicationObservers: [NSObjectProtocol] = []
    private var distributedObservers: [NSObjectProtocol] = []
    private var lifetime: UInt64 = 0

    public init() {}

    public func start() {
        guard !monitoring else { return }
        monitoring = true
        lifetime &+= 1
        let currentLifetime = lifetime
        let workspace = NSWorkspace.shared.notificationCenter
        for (name, event) in [
            (NSWorkspace.willSleepNotification, DNSAuthorizationInteractionEvent.willSleep),
            (NSWorkspace.didWakeNotification, .didWake),
            (NSWorkspace.screensDidSleepNotification, .screensDidSleep),
            (NSWorkspace.screensDidWakeNotification, .screensDidWake),
            (NSWorkspace.sessionDidResignActiveNotification, .sessionInactive),
            (NSWorkspace.sessionDidBecomeActiveNotification, .sessionActive),
        ] {
            workspaceObservers.append(
                workspace.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                    self?.received(event, lifetime: currentLifetime)
                })
        }
        applicationObservers.append(
            NotificationCenter.default.addObserver(
                forName: NSApplication.didBecomeActiveNotification, object: nil, queue: .main
            ) { [weak self] _ in
                self?.received(.applicationActive, lifetime: currentLifetime)
            })
        for (name, event) in [
            ("com.apple.screenIsLocked", DNSAuthorizationInteractionEvent.locked),
            ("com.apple.screenIsUnlocked", .unlocked),
        ] {
            distributedObservers.append(
                DistributedNotificationCenter.default().addObserver(
                    forName: Notification.Name(name), object: nil, queue: .main
                ) { [weak self] _ in
                    self?.received(event, lifetime: currentLifetime)
                })
        }
        update(.start)
    }

    public func stop() {
        guard monitoring else { return }
        monitoring = false
        lifetime &+= 1
        for observer in workspaceObservers { NSWorkspace.shared.notificationCenter.removeObserver(observer) }
        for observer in applicationObservers { NotificationCenter.default.removeObserver(observer) }
        for observer in distributedObservers { DistributedNotificationCenter.default().removeObserver(observer) }
        workspaceObservers.removeAll()
        applicationObservers.removeAll()
        distributedObservers.removeAll()
        update(.stop)
    }

    public func refresh() {
        guard monitoring else { return }
        update(.refresh)
    }

    /// Call only from an actual, explicit user action, never a background retry.
    public func confirmUserInteraction() {
        guard monitoring else { return }
        update(.userInteraction)
    }

    private nonisolated func received(_ event: DNSAuthorizationInteractionEvent, lifetime: UInt64) {
        Task { @MainActor [weak self] in
            guard let self, self.monitoring, self.lifetime == lifetime else { return }
            self.update(event)
        }
    }

    private func update(_ event: DNSAuthorizationInteractionEvent) {
        let old = state.snapshot
        state.update(event, reading: read())
        if state.snapshot != old { onChange?() }
    }

    private func read() -> DNSAuthorizationInteractionReading {
        let session = CGSessionCopyCurrentDictionary() as? [String: Any]
        let sessionReady =
            session?[kCGSessionOnConsoleKey as String] as? Bool == true
            && session?[kCGSessionLoginDoneKey as String] as? Bool == true
        var count: UInt32 = 0
        var displayReady = false
        if CGGetOnlineDisplayList(0, nil, &count) == .success, count > 0 {
            var displays = [CGDirectDisplayID](repeating: 0, count: Int(count))
            if CGGetOnlineDisplayList(count, &displays, &count) == .success {
                displayReady = displays.prefix(Int(count)).contains {
                    CGDisplayIsActive($0) != 0 && CGDisplayIsAsleep($0) == 0
                }
            }
        }
        return DNSAuthorizationInteractionReading(
            sessionReady: sessionReady, displayReady: displayReady,
            applicationActive: NSApp?.isActive == true)
    }
}
