import FtopCore

/// SSIDs are byte-exact, including canonically equivalent Unicode spellings.
enum ShaperRateTarget: Equatable, Sendable {
    case manual
    case wifiRule(String)

    var ssid: String? {
        switch self {
        case .manual: nil
        case .wifiRule(let name): name
        }
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        switch (lhs, rhs) {
        case (.manual, .manual): true
        case (.wifiRule(let a), .wifiRule(let b)): a.utf8.elementsEqual(b.utf8)
        default: false
        }
    }
}

/// Both rate controls feed one writer. Only previews from the same gesture
/// are disposable. Commits retain their order within the current profile.
@MainActor
final class ShaperRateQueue {
    private struct Request {
        let rate: Double
        let preset: UplinkShaperPreset
        let commit: Bool
        let target: ShaperRateTarget
    }

    private var pending: [Request] = []
    private var dragTarget: ShaperRateTarget?
    private var sending = false
    private let ready: () -> Bool
    private let currentTarget: () -> ShaperRateTarget
    private let write: @MainActor (Double, UplinkShaperPreset, Bool, ShaperRateTarget) async throws -> Void
    var onResult: ((Error?) -> Void)?
    var isBusy: Bool { sending || !pending.isEmpty }

    init(
        ready: @escaping () -> Bool, currentTarget: @escaping () -> ShaperRateTarget,
        write: @escaping @MainActor (Double, UplinkShaperPreset, Bool, ShaperRateTarget) async throws -> Void
    ) {
        self.ready = ready
        self.currentTarget = currentTarget
        self.write = write
    }

    func submit(_ rate: Double, preset: UplinkShaperPreset = .custom, commit: Bool, target: ShaperRateTarget) {
        // A roam can finish between the first preview and mouse-up, even
        // when the writer had already drained every preview.
        let destination = dragTarget ?? target
        dragTarget = commit ? nil : destination
        if pending.last?.commit == false { pending.removeLast() }
        pending.append(Request(rate: rate, preset: preset, commit: commit, target: destination))
        resume()
    }

    /// A Wi-Fi evaluation or settings action can already own the coordinator.
    /// Its completion notifies us through onStatus. There is no retry timer.
    func resume() {
        guard !sending, !pending.isEmpty, ready() else { return }
        sending = true
        Task {
            defer { sending = false }
            while !pending.isEmpty, ready() {
                let next = pending.removeFirst()
                guard next.target == currentTarget() else {
                    if pending.isEmpty { onResult?(nil) }
                    continue
                }
                do {
                    try await write(next.rate, next.preset, next.commit, next.target)
                    if pending.isEmpty { onResult?(nil) }
                } catch {
                    if next.commit || pending.isEmpty { onResult?(error) }
                }
            }
        }
    }
}
