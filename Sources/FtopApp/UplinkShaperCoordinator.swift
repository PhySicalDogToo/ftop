import Foundation
import FtopCore
import FtopSensors
import FtopUI

@MainActor
protocol ShaperPresenting: AnyObject {
    var isShown: Bool { get }
    var isBusy: Bool { get }
    var onSaveConfiguration: (@MainActor (UplinkShaperConfiguration) async throws -> UplinkShaperConfiguration)? { get set }
    var onToggle: (@MainActor (UplinkShaperConfig?) async throws -> Void)? { get set }
    var onBandwidth: (@MainActor (Double, UplinkShaperPreset) async throws -> Void)? { get set }
    var onRequestWiFiAccess: (@MainActor () async throws -> Void)? { get set }
    var onReadCurrentSSID: (@MainActor () async throws -> String)? { get set }
    var onRevokeBiometricGrant: (@MainActor () async throws -> Void)? { get set }
    var onClosed: (() -> Void)? { get set }
    func present(
        configuration: UplinkShaperConfiguration, status: UplinkShaperStatus, grantStatus: UplinkShaperBiometricGrantStatus, accessHint: String, palette: PaletteID,
        busy: Bool)
    func refresh(
        configuration: UplinkShaperConfiguration, status: UplinkShaperStatus, grantStatus: UplinkShaperBiometricGrantStatus, accessHint: String, palette: PaletteID,
        busy: Bool)
}

extension UplinkShaperPanel: ShaperPresenting {}

/// The worker never receives an SSID. Association ownership, the user's
/// original "auto" interface choice and the authorization latch live here.
@MainActor
final class UplinkShaperCoordinator {
    var palette: (() -> PaletteID)?
    var onStatus: ((UplinkShaperStatus) -> Void)?
    var canMutate: (() -> Bool)?
    var isShown: Bool { panel?.isShown == true }
    var isBusy: Bool { badgePending || mutating || panel?.isBusy == true }
    private(set) var grantStatus = UplinkShaperBiometricGrantStatus.unavailable
    private(set) var status = UplinkShaperStatus(configuredLimitMbps: UplinkShaperConfiguration.defaults.manualConfig.uploadLimitMbps)
    private(set) var configuration = UplinkShaperConfiguration.defaults
    private(set) var appliedConfig: UplinkShaperConfig?
    private let backend: any UplinkShaperBackend
    private let store: UplinkShaperStore
    private let wifi: any DNSWiFiRulesMonitoring
    private let readWiFi: @Sendable (DNSWiFiPermission) async -> DNSWiFiReading
    private let debounce: Duration
    private let pollInterval: Duration
    private let makePanel: () -> any ShaperPresenting
    private var panel: (any ShaperPresenting)?
    private var polling: Task<Void, Never>?
    private var event: Task<Void, Never>?
    private var pendingEvent = false
    private var badgePending = false
    // The rate queue resumes from onStatus when this transaction finishes.
    private(set) var mutating = false
    private var needsGrantRefresh = false
    private var live = false
    private var revision: UInt64 = 0
    private var started = false
    private var interactiveStarted = false
    private var canAutoArm = false
    private var stopped = false
    private var invalidFile = false
    private var armed = false
    private var denied = false
    private var deniedAssociation: DNSWiFiReading?
    private var interruptedSession: (config: UplinkShaperConfig, ssid: String?)?
    private var previewRate: (target: ShaperRateTarget, rate: Double, preset: UplinkShaperPreset)?
    private var stale = false
    private var accessHint = ""
    private var association: DNSWiFiReading?
    private var suppressed: DNSWiFiReading?

    init(
        backend: any UplinkShaperBackend = UplinkShaperSessionBackend(),
        store: UplinkShaperStore = UplinkShaperStore(),
        wifi: any DNSWiFiRulesMonitoring = WiFiEventSource.shared.observer(),
        readWiFi: @escaping @Sendable (DNSWiFiPermission) async -> DNSWiFiReading = { permission in
            await Task.detached(priority: .utility) { DNSWiFiReader.read(permission: permission) }.value
        },
        debounce: Duration = .milliseconds(350), pollInterval: Duration = .milliseconds(1500),
        makePanel: @escaping () -> any ShaperPresenting = { UplinkShaperPanel() }
    ) {
        self.backend = backend
        self.store = store
        self.wifi = wifi
        self.readWiFi = readWiFi
        self.debounce = debounce
        self.pollInterval = pollInterval
        self.makePanel = makePanel
        wifi.onChange = { [weak self] in self?.networkChanged() }
    }

    func start(interactive: Bool = false) async {
        guard !started, !stopped else { return }
        started = true
        interactiveStarted = interactive
        do { configuration = try store.load() } catch { invalidFile = true }
        try? await perform {
            await refreshGrant()
            try ensureRunning()
            accept(try await backend.status())
            try ensureRunning()
            if interactive {
                let permission = await wifi.checkPermission()
                try ensureRunning()
                accessHint = Self.permissionHint(permission)
                if permission == .notDetermined { wifi.requestStartupAccess() }
            }
            guard !invalidFile else {
                status = .init(
                    phase: .blocked,
                    message: Strings.pick(
                        "Could not read uplink-shaper.json. The original is intact. Repair it or save new settings.",
                        "无法读取 uplink-shaper.json，原文件已保留。请修复文件或重新保存设置。"))
                return
            }
            observeIfNeeded()
            guard interactive, canAutoArm else {
                if interactive || configuration.autoRulesEnabled { showManualAuthorizationHint() }
                return
            }
            try await arm(biometricsOnly: true)
            if configuration.autoRulesEnabled { try await evaluate(configuration) }
        }
    }

    func show() {
        guard !stopped else { return }
        if panel == nil {
            let view = makePanel()
            view.onToggle = { [weak self] config in
                guard let self else { throw CancellationError() }
                if let config { try await enable(config) } else { try await disable() }
            }
            view.onSaveConfiguration = { [weak self] draft in
                guard let self else { throw CancellationError() }
                return try await save(draft)
            }
            view.onBandwidth = { [weak self] rate, preset in try await self?.updateBandwidth(rate, preset: preset) }
            view.onRequestWiFiAccess = { [weak self] in try await self?.requestAccess() }
            view.onReadCurrentSSID = { [weak self] in
                guard let self else { throw CancellationError() }
                return try await readCurrentSSID()
            }
            view.onRevokeBiometricGrant = { [weak self] in
                guard let self else { throw CancellationError() }
                try await revokeBiometricGrant()
            }
            view.onClosed = { [weak self] in
                guard let self else { return }
                polling?.cancel()
                polling = nil
                panel = nil
                observeIfNeeded()
            }
            panel = view
        }
        panel?.present(
            configuration: configuration, status: status, grantStatus: grantStatus, accessHint: accessHint, palette: palette?() ?? .sea, busy: mutating && !live)
        observeIfNeeded()
        guard isShown, polling == nil else { return }
        polling = Task { [weak self, pollInterval] in
            await self?.refreshGrant()
            guard !Task.isCancelled else { return }
            self?.refreshPanel()
            await self?.refreshPermission()
            while !Task.isCancelled, self?.isShown == true {
                await self?.refreshStats()
                do { try await Task.sleep(for: pollInterval) } catch { break }
            }
        }
    }

    func shutdown() async {
        guard !stopped else { return }
        stopped = true
        revision &+= 1
        event?.cancel()
        polling?.cancel()
        wifi.stop()
        do { try await backend.shutdown() } catch {
            log.error("Uplink shaper cleanup failed: \(error.localizedDescription, privacy: .public)")
        }
    }

    /// Latch synchronously so two mouse-up events in the same run-loop turn
    /// cannot queue opposite operations before perform() claims the session.
    func toggleFromBadge() {
        guard started, !stopped, !isBusy else { return }
        badgePending = true
        let turnOff = status.enabled
        Task {
            defer { badgePending = false }
            guard !mutating, panel?.isBusy != true, !stopped else { return }
            if turnOff { try? await disable() } else { try? await enable() }
        }
    }

    func enable(_ requested: UplinkShaperConfig? = nil) async throws {
        let config = try (requested ?? configuration.manualConfig).validated()
        try await perform {
            previewRate = nil
            resetDenial()
            interruptedSession = nil
            suppressed = nil
            if (configuration.autoRulesEnabled || interactiveStarted), !armed { try await arm() }
            var desired = configuration
            desired.manualConfig = config
            try await apply(desired, override: true)
            // Keep the badge and editor in sync for this session.
            configuration.manualConfig = config
        }
    }

    func disable() async throws {
        try await perform {
            previewRate = nil
            interruptedSession = nil
            let stoppedAssociation = association
            try await apply(configuration, override: false)
            if configuration.autoRulesEnabled {
                suppressed = stoppedAssociation
                showWaitingState()
            }
        }
    }

    private func ruleIndex(for ssid: String?) -> Int? {
        guard let ssid else { return nil }
        return configuration.wifiRules.firstIndex { $0.ssid.utf8.elementsEqual(ssid.utf8) }
    }

    var currentRateTarget: ShaperRateTarget {
        guard let ssid = status.matchedSSID ?? interruptedSession?.ssid, ruleIndex(for: ssid) != nil else { return .manual }
        return .wifiRule(ssid)
    }

    private func syncConfiguredLimit() {
        let target = currentRateTarget
        if previewRate?.target != target { previewRate = nil }
        if let previewRate {
            status.configuredLimitMbps = previewRate.rate
        } else if case .wifiRule(let ssid) = target, let index = ruleIndex(for: ssid) {
            status.configuredLimitMbps = configuration.wifiRules[index].uploadLimitMbps
        } else {
            status.configuredLimitMbps = configuration.manualConfig.uploadLimitMbps
        }
    }

    private func selectingRate(_ rate: Double, preset: UplinkShaperPreset, target: ShaperRateTarget) -> UplinkShaperConfiguration {
        var selected = configuration
        switch target {
        case .manual:
            selected.manualConfig.uploadLimitMbps = rate
            selected.manualConfig.preset = preset
        case .wifiRule(let ssid):
            guard let index = ruleIndex(for: ssid) else { return selected }
            selected.wifiRules[index].uploadLimitMbps = rate
            selected.wifiRules[index].preset = preset
        }
        return selected
    }

    private static func sessionDropped(_ error: Error) -> Bool {
        guard let error = error as? UplinkShaperError else { return false }
        return error == .inactive || error == .workerUnavailable || error == .transport
    }

    private func rememberInterruptedSession() {
        guard status.enabled else { return }
        interruptedSession = (appliedConfig ?? configuration.manualConfig, status.matchedSSID)
    }

    /// The editor previews an active rate without persisting the rest of its draft.
    func updateBandwidth(_ rate: Double, preset: UplinkShaperPreset = .custom) async throws {
        guard status.enabled else { throw UplinkShaperError.inactive }
        try await setRateFromPanel(rate, preset: preset, commit: false)
    }

    /// Drag previews are immediate. Only a commit may write preferences or
    /// recover a dropped worker, and recovery cannot invoke the installer.
    func setRateFromPanel(_ rate: Double, preset: UplinkShaperPreset = .custom, commit: Bool, target: ShaperRateTarget? = nil) async throws {
        let target = target ?? currentRateTarget
        guard target == currentRateTarget else {
            changed()
            return
        }
        guard (0.2...1000).contains(rate) else {
            previewRate = nil
            changed()
            throw UplinkShaperValidationError.bandwidth
        }
        try await perform(.liveRate) {
            let wasActive = status.enabled
            previewRate = commit ? nil : (target, rate, preset)
            if commit { syncConfiguredLimit() } else { changed() }
            if wasActive {
                do {
                    var applied = appliedConfig ?? configuration.manualConfig
                    // Mouse-up can arrive after the worker serving the last
                    // preview disconnected. Verify an otherwise no-op commit.
                    if commit, status.uploadLimitMbps == rate {
                        let fresh = try await backend.status()
                        guard fresh.enabled else { throw UplinkShaperError.inactive }
                        accept(fresh)
                    }
                    if status.uploadLimitMbps != rate {
                        let result = try await backend.updateBandwidth(rate)
                        guard result.enabled else { throw UplinkShaperError.inactive }
                        accept(result)
                    }
                    applied.uploadLimitMbps = rate
                    applied.preset = preset
                    appliedConfig = applied
                    interruptedSession = nil
                } catch let error where Self.sessionDropped(error) {
                    rememberInterruptedSession()
                    armed = false
                    guard commit else { throw error }
                }
            }
            guard commit, !invalidFile, target == currentRateTarget else { return }
            try ensureRunning()
            let selected = selectingRate(rate, preset: preset, target: target)
            try store.save(selected)
            configuration = selected
            changed()
            guard !denied || wasActive else { return }
            if !armed {
                await refreshGrant()
                try ensureRunning()
                guard canAutoArm else {
                    if interruptedSession != nil { throw UplinkShaperError.grantUnavailable }
                    showManualAuthorizationHint()
                    return
                }
                if wasActive {
                    rememberInterruptedSession()
                    resetDenial()
                }
                try await arm(biometricsOnly: true)
            }
            if let resume = interruptedSession {
                if resume.ssid != nil {
                    try await evaluate(configuration)
                } else {
                    var desired = configuration
                    desired.manualConfig = resume.config
                    desired.manualConfig.uploadLimitMbps = rate
                    desired.manualConfig.preset = preset
                    try await apply(desired, override: true)
                }
                interruptedSession = nil
            }
        }
    }

    private func refreshGrant() async {
        let token = revision
        let value = await backend.biometricGrantStatus()
        let available = value == .ready ? await backend.canAutoAuthenticateWithBiometrics : false
        guard !Task.isCancelled, !stopped, token == revision else { return }
        grantStatus = value
        canAutoArm = available
        if !mutating { observeIfNeeded() }
    }

    func revokeBiometricGrant() async throws {
        try await perform(.revoke) {
            previewRate = nil
            // Persist only the disarm. Session-local slider edits and any
            // unsaved editor draft must not become saved preferences here.
            if !invalidFile {
                var saved = try store.load()
                saved.autoRulesEnabled = false
                try store.save(saved)
            }
            configuration.autoRulesEnabled = false
            event?.cancel()
            event = nil
            pendingEvent = false
            observeIfNeeded()
            armed = false
            appliedConfig = nil
            suppressed = nil
            association = nil
            resetDenial()
            interruptedSession = nil
            transition(.disabling)
            // The backend shuts down even if the subsequent removal is
            // cancelled. perform() rereads both states on every error path.
            try await backend.revokeBiometricGrant()
            accept(try await backend.status())
        }
    }

    @discardableResult
    func save(_ draft: UplinkShaperConfiguration) async throws -> UplinkShaperConfiguration {
        let valid = try draft.validated()
        try await perform {
            previewRate = nil
            resetDenial()
            interruptedSession = nil
            needsGrantRefresh = true
            if stale && (!valid.autoRulesEnabled || wifi.permission != .authorized) {
                transition(.authorizing)
                accept(try await backend.reconcile())
            }
            if valid.autoRulesEnabled {
                try await evaluate(valid, saving: true)
            } else {
                if status.autoTriggered { try await apply(valid, override: false) }
                if armed && !(interactiveStarted && canAutoArm) {
                    try ensureRunning()
                    accept(try await backend.setArmed(false))
                    armed = false
                }
                if status.enabled { try await apply(valid, override: true) }
                if !status.enabled, !stale { status = .init() }
                suppressed = nil
            }
            try ensureRunning()
            try store.save(valid)
            configuration = valid
            invalidFile = false
            observeIfNeeded()
        }
        return valid
    }

    private var shouldObserve: Bool {
        !stopped && (isShown || status.enabled || configuration.autoRulesEnabled || (interactiveStarted && canAutoArm && !invalidFile))
    }

    private func observeIfNeeded() {
        if shouldObserve { wifi.start() } else { wifi.stop() }
    }

    private func networkChanged() {
        guard shouldObserve else { return }
        guard !mutating else {
            pendingEvent = true
            return
        }
        event?.cancel()
        event = Task { [weak self, debounce] in
            do { try await Task.sleep(for: debounce) } catch { return }
            guard let self, shouldObserve, !Task.isCancelled else { return }
            event = nil
            if mutating {
                pendingEvent = true
            } else if !invalidFile && (interactiveStarted || armed) && (configuration.autoRulesEnabled || canAutoArm || armed) {
                try? await perform { try await handleNetworkChange() }
            } else if isShown {
                await refreshPermission()
            }
        }
    }

    private func refreshPermission() async {
        let permission = await wifi.checkPermission()
        guard !stopped, !Task.isCancelled else { return }
        accessHint = Self.permissionHint(permission)
        refreshPanel()
    }

    func readCurrentSSID() async throws -> String {
        let permission = await wifi.checkPermission()
        try ensureRunning()
        accessHint = Self.permissionHint(permission)
        refreshPanel()
        guard permission == .authorized else { throw failure(accessHint) }

        let reading = await readWiFi(.authorized)
        try ensureRunning()
        guard wifi.permission == .authorized, reading.permission == .authorized else {
            accessHint = Self.permissionHint(wifi.permission == .authorized ? reading.permission : wifi.permission)
            refreshPanel()
            throw failure(accessHint)
        }
        guard reading.connected, reading.connectionKnown, let ssid = reading.ssid,
            !ssid.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
            ssid != "<redacted>", ssid.rangeOfCharacter(from: .controlCharacters) == nil
        else {
            throw failure(Strings.pick("No identifiable Wi-Fi or hotspot is currently connected.", "当前未连接到可识别的 Wi-Fi 或热点。"))
        }
        // SSID matching is exact, including significant leading/trailing spaces.
        return ssid
    }

    private func requestAccess() async throws {
        let permission = await wifi.checkPermission()
        guard !stopped else { return }
        accessHint = Self.permissionHint(permission)
        refreshPanel()
        switch permission {
        case .authorized: networkChanged()
        case .notDetermined: wifi.requestAccess()
        case .denied, .restricted, .locationServicesDisabled:
            if await !wifi.openLocationSettings() {
                throw failure(
                    Strings.pick(
                        "Open System Settings → Privacy & Security → Location Services.",
                        "请手动打开「系统设置 → 隐私与安全 → 定位服务」。"))
            }
        }
    }

    private static func permissionHint(_ permission: DNSWiFiPermission) -> String {
        switch permission {
        case .authorized: ""
        case .locationServicesDisabled:
            Strings.pick(
                "Click Wi-Fi Access… to turn on Location Services, then allow Ftop to read the Wi-Fi name.",
                "点「Wi-Fi 权限…」打开定位服务，开启总开关，再允许 Ftop 读取 Wi-Fi 名称。")
        default:
            Strings.pick(
                "Click Wi-Fi Access… to let Ftop read the current Wi-Fi or hotspot name.",
                "点「Wi-Fi 权限…」允许 Ftop 读取当前 Wi-Fi 或热点名称。")
        }
    }

    private func showManualAuthorizationHint() {
        guard !status.enabled, !stale, status.phase != .blocked else { return }
        status.phase = configuration.autoRulesEnabled ? .waiting : .off
        status.message = Strings.pick(
            "Use Enable or Save & Apply to set up or refresh authorization. Automatic startup requires Touch ID.",
            "请点「启用限速」或「保存并应用」设置或更新授权。自动启动需要可用的触控 ID。")
    }

    private func resetDenial() {
        denied = false
        deniedAssociation = nil
    }

    private static func sameAssociation(_ first: DNSWiFiReading, _ second: DNSWiFiReading) -> Bool {
        first.connected && second.connected && first.ssid.map { Data($0.utf8) } == second.ssid.map { Data($0.utf8) }
            && first.interfaceName == second.interfaceName && (first.bssid == nil || second.bssid == nil || first.bssid == second.bssid)
    }

    private func currentAssociation() async throws -> DNSWiFiReading? {
        let permission = await wifi.checkPermission()
        try ensureRunning()
        accessHint = Self.permissionHint(permission)
        guard permission == .authorized else { return nil }
        let reading = await readWiFi(permission)
        try ensureRunning()
        guard wifi.permission == .authorized, reading.permission == .authorized, reading.connectionKnown else { return nil }
        if reading.connected {
            guard let name = reading.ssid, !name.isEmpty, name != "<redacted>" else { return nil }
        }
        return reading
    }

    private func handleNetworkChange() async throws {
        if denied {
            // A cancelled prompt is scoped to a known connection. A duplicate
            // event, missing SSID or disconnect alone cannot request another.
            guard let prior = deniedAssociation, let next = try await currentAssociation() else { return }
            guard next.connected, prior.connectionKnown else {
                deniedAssociation = next
                return
            }
            guard !Self.sameAssociation(prior, next) else { return }
            resetDenial()
        }
        if armed {
            do {
                let fresh = try await backend.status()
                try ensureRunning()
                if fresh.phase == .off || fresh.phase == .unavailable {
                    rememberInterruptedSession()
                    armed = false
                }
                accept(fresh)
            } catch let error where Self.sessionDropped(error) {
                rememberInterruptedSession()
                armed = false
            }
        }
        if !armed {
            guard interactiveStarted else { return }
            await refreshGrant()
            try ensureRunning()
            guard canAutoArm else { showManualAuthorizationHint(); return }
            try await arm(biometricsOnly: true)
        }
        if configuration.autoRulesEnabled {
            try await evaluate(configuration)
        } else if isShown {
            await refreshPermission()
        }
    }

    private func arm(biometricsOnly: Bool = false) async throws {
        try ensureRunning()
        if biometricsOnly {
            // Capture the prompt's association, then read again after success
            // before applying any automatic rule.
            association = try await currentAssociation() ?? DNSWiFiReading(connectionKnown: false, permission: wifi.permission)
        }
        transition(.authorizing)
        let result = try await backend.setArmed(true, biometricsOnly: biometricsOnly)
        armed = true
        accept(result)
        try ensureRunning()
    }

    private func evaluate(_ desired: UplinkShaperConfiguration, saving: Bool = false) async throws {
        guard !denied else { return }
        let permission = await wifi.checkPermission()
        try ensureRunning()
        accessHint = Self.permissionHint(permission)
        guard permission == .authorized else {
            if status.autoTriggered { try await apply(desired, override: false) }
            if !status.enabled, !stale { status = .init(phase: .waiting, message: accessHint) }
            if saving, permission == .notDetermined { wifi.requestAccess() }
            if saving, status.enabled { try await apply(desired, override: true) }
            return
        }

        if !armed { try await arm(biometricsOnly: !saving) }
        // Always read after authorization, never apply a pre-prompt association.
        let reading = await readWiFi(permission)
        try ensureRunning()
        guard wifi.permission == .authorized else { pendingEvent = true; return }
        if reading.connectionKnown, !reading.connected || reading.ssid != nil {
            if let prior = suppressed, !Self.sameAssociation(prior, reading) {
                suppressed = nil
            }
            association = reading.connected ? reading : nil
        }
        let ssid = reading.connected && reading.connectionKnown ? reading.ssid : nil
        let associationTarget = ssid.map(ShaperRateTarget.wifiRule) ?? .manual
        if let interruptedSSID = interruptedSession?.ssid, reading.connectionKnown, !reading.connected || ssid != nil,
            associationTarget != .wifiRule(interruptedSSID)
        {
            interruptedSession = nil
        }
        if let target = previewRate?.target, target != .manual, target != associationTarget { previewRate = nil }
        let manual: Bool? = suppressed != nil ? false : saving && status.enabled && !status.autoTriggered ? true : nil
        // Duplicate link notifications must not undo a live drag. Overlay
        // only the same SSID on a temporary policy input, never on preferences.
        if !saving, let previewRate, previewRate.target == associationTarget, ssid != nil {
            let preview = selectingRate(previewRate.rate, preset: previewRate.preset, target: previewRate.target)
            try await apply(preview, ssid: ssid, override: manual)
        } else {
            try await apply(desired, ssid: ssid, override: manual)
        }
        showWaitingState()
    }

    private func showWaitingState() {
        if !status.enabled, !stale {
            status.phase = suppressed == nil ? .waiting : .off
            status.message =
                suppressed == nil
                ? ""
                : Strings.pick(
                    "Off for this connection. Reconnect or enable manually to resume.", "本次连接已暂停。重连热点或手动启用可恢复。")
        }
    }

    private func apply(_ desired: UplinkShaperConfiguration, ssid: String? = nil, override: Bool?) async throws {
        try ensureRunning()
        let decision = try UplinkShaperPolicy.decide(
            configuration: desired, ssid: ssid, status: status, appliedConfig: appliedConfig, manualOverride: override)
        switch decision {
        case .unchanged:
            if status.enabled { status.phase = .active; status.message = "" }
        case .disable:
            transition(.disabling)
            accept(try await backend.disable())
        case .enable(let config, let match):
            transition(armed || status.enabled ? .applying : .authorizing)
            let result = try await backend.enable(config)
            accept(result)
            appliedConfig = config
            interruptedSession = nil
            status.matchedSSID = match
            status.autoTriggered = match != nil
            syncConfiguredLimit()
        case .updateBandwidth(let rate):
            transition(.applying)
            accept(try await backend.updateBandwidth(rate))
            if let name = status.matchedSSID, let rule = desired.wifiRules.first(where: { $0.ssid.utf8.elementsEqual(name.utf8) }) {
                appliedConfig = rule.applying(to: desired.manualConfig)
            } else {
                appliedConfig = desired.manualConfig
            }
        }
    }

    /// Ignore a read that began before a new mutation, panel close or shutdown.
    private func refreshStats() async {
        guard !mutating, !stopped, !invalidFile else { return }
        let token = revision
        do {
            let result = try await backend.status()
            guard !Task.isCancelled, !stopped, token == revision else { return }
            let prior = status
            if armed, result.phase == .off || result.phase == .unavailable {
                rememberInterruptedSession()
                armed = false
            }
            accept(result)
            if denied || prior.phase == .blocked && result.phase != .blocked {
                status.phase = prior.phase
                status.message = prior.message
            } else if !status.enabled, !stale, configuration.autoRulesEnabled, status.phase == .off || status.phase == .waiting {
                status.phase = suppressed == nil ? .waiting : .off
                status.message = prior.message
            } else if interactiveStarted, !armed, !canAutoArm {
                showManualAuthorizationHint()
            }
            var comparable = prior
            comparable.updatedAt = status.updatedAt
            if comparable != status { changed() }
        } catch {
            guard !Task.isCancelled, !stopped, token == revision, !denied else { return }
            report(error)
            changed()
        }
    }

    private func accept(_ result: UplinkShaperStatus) {
        var value = result
        if value.enabled {
            value.autoTriggered = status.autoTriggered
            value.matchedSSID = status.matchedSSID
        } else {
            appliedConfig = nil
            if !configuration.autoRulesEnabled, value.phase == .waiting { value.phase = .off }
        }
        stale = value.phase == .unavailable
        if stale {
            value.message = Strings.pick(
                "Previous session unverified. Use Save & Apply to check and restore it.",
                "上次会话状态未确认，点「保存并应用」检查并恢复。")
        }
        status = value
        syncConfiguredLimit()
    }

    private func ensureRunning() throws {
        guard !stopped, !Task.isCancelled else { throw CancellationError() }
    }

    private enum Operation { case standard, liveRate, revoke }

    /// Only one operation may make policy decisions at a time. Hints received
    /// during an operation cause a fresh evaluation after it completes.
    private func perform(_ operation: Operation = .standard, _ body: () async throws -> Void) async throws {
        try ensureRunning()
        guard !mutating, canMutate?() ?? true else { throw UplinkShaperError.sessionBusy }
        let wasArmed = armed
        mutating = true
        live = operation == .liveRate
        needsGrantRefresh = false
        revision &+= 1
        defer {
            mutating = false
            self.live = false
            observeIfNeeded()
            changed()
            if pendingEvent {
                pendingEvent = false
                networkChanged()
            }
        }
        do {
            try await body()
            if needsGrantRefresh { await refreshGrant() }
        } catch {
            guard !stopped else { throw error }
            if Self.sessionDropped(error) { rememberInterruptedSession() }
            // Never leave a newly authorized idle worker armed for a draft
            // that could not be applied or persisted.
            if !wasArmed, armed, !configuration.autoRulesEnabled {
                if status.autoTriggered { _ = try? await backend.disable() }
                if !stopped, let result = try? await backend.setArmed(false) {
                    armed = false
                    accept(result)
                }
            }
            if let fresh = try? await backend.status() {
                accept(fresh)
            } else if operation == .revoke {
                // There is no verified live session to present after shutdown.
                status = .init()
            }
            await refreshGrant()
            report(error, revoking: operation == .revoke)
            throw error
        }
    }

    private func report(_ error: Error, revoking: Bool = false) {
        previewRate = nil
        let reason = error as? UplinkShaperError
        if Self.sessionDropped(error) {
            rememberInterruptedSession()
            armed = false
        }
        if reason == .authorizationCancelled || reason == .authorizationFailed || reason == .invalidGrantRule || reason == .grantUnavailable {
            interruptedSession = nil
            denied = true
            deniedAssociation = reason == .authorizationCancelled && !revoking ? association : nil
            armed = false
        }
        if reason == .authorizationCancelled {
            status.phase = .authorizationCancelled
            status.message =
                revoking
                ? Strings.pick("Revocation cancelled. Automatic Wi-Fi rules remain off.", "已取消撤销指纹授权，Wi-Fi 自动规则保持关闭。")
                : Strings.pick("Use Enable or Save & Apply to retry.", "点「启用限速」或「保存并应用」重新授权。")
        } else if reason == .invalidGrantRule || reason == .grantUnavailable {
            status.phase = .blocked
            status.message =
                reason == .invalidGrantRule
                ? Strings.pick(
                    "Touch ID setup could not validate the authorization rule. Check the installation and retry manually.",
                    "触控 ID 授权规则校验失败。请检查安装后手动重试。")
                : Strings.pick(
                    "Touch ID authorization is unavailable. Check the signed app and retry manually.",
                    "触控 ID 授权不可用。请检查应用签名后手动重试。")
        } else {
            status.phase = .blocked
            status.message = Strings.pick("Check settings and retry. ", "请检查设置后重试。") + String(error.localizedDescription.prefix(300))
        }
    }

    private func transition(_ phase: UplinkShaperStatus.Phase) {
        needsGrantRefresh = true
        status.phase = phase
        status.message = ""
        changed()
    }

    private func changed() {
        guard !stopped else { return }
        syncConfiguredLimit()
        onStatus?(status)
        refreshPanel()
    }

    func refreshPanel() {
        panel?.refresh(
            configuration: configuration, status: status, grantStatus: grantStatus, accessHint: accessHint, palette: palette?() ?? .sea, busy: mutating && !live)
    }

    private func failure(_ message: String) -> NSError {
        NSError(domain: "dev.ftop.shaper", code: 1, userInfo: [NSLocalizedDescriptionKey: message])
    }
}
