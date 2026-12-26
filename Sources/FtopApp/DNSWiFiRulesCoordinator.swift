import AppKit
import FtopCore
import FtopSensors
import FtopUI

/// Injectable boundaries keep authorization and network reads out of coordinator tests.
protocol DNSWiFiRulesRunning: Sendable {
    func requestStop()
    func operationRevision() -> UInt64
    func hasAuthorizedSession() async -> Bool
    func authorize(expectedRevision: UInt64?) async throws
    func pause() async
    func observation() async throws -> DNSWiFiRulesObservation
    func observation(confirming target: DNSEditTarget) async throws -> DNSWiFiRulesObservation
    func apply(
        mode: DNSManualMode, expectedSSID: String, permission: DNSWiFiPermission,
        expected: DNSWiFiRulesObservation
    ) async throws -> DNSWriteResult
}

extension DNSWiFiRulesRuntime: DNSWiFiRulesRunning {}

@MainActor
protocol DNSWiFiRulesMonitoring: AnyObject {
    var permission: DNSWiFiPermission { get }
    var onChange: (() -> Void)? { get set }
    func start()
    func stop()
    func requestAccess()
    func requestStartupAccess()
    func checkPermission() async -> DNSWiFiPermission
    func openLocationSettings() async -> Bool
}

extension DNSWiFiRulesMonitoring {
    func requestStartupAccess() {
        if permission == .notDetermined { requestAccess() }
    }
}

extension DNSWiFiMonitor: DNSWiFiRulesMonitoring {}

@MainActor
protocol DNSAuthorizationInteractionMonitoring: AnyObject {
    var snapshot: DNSAuthorizationInteractionSnapshot { get }
    var onChange: (() -> Void)? { get set }
    func start()
    func stop()
    func refresh()
    func confirmUserInteraction()
}

extension DNSAuthorizationInteractionMonitor: DNSAuthorizationInteractionMonitoring {}

/// Connects exact-name Wi-Fi events to the existing verified DNS transaction.
/// Authorization always ends at a new read boundary, never at an old write target.
@MainActor
final class DNSWiFiRulesCoordinator {
    var canMutate: (() -> Bool)?
    var palette: (() -> PaletteID)?
    var onDNSChanged: ((DNSState) -> Void)?

    private(set) var isShown = false
    var isBusy: Bool {
        actions > 0 || evaluation != nil || panel?.isBusy == true
    }

    private let runtime: any DNSWiFiRulesRunning
    private let wifi: any DNSWiFiRulesMonitoring
    private let interaction: any DNSAuthorizationInteractionMonitoring
    private let store: DNSWiFiRulesStore
    private let readWiFi: @Sendable (DNSWiFiPermission) -> DNSWiFiReading
    private let readDNS: @Sendable () -> DNSState
    private let debounce: Duration
    private let clock: @Sendable () -> TimeInterval
    private var configuration = DNSWiFiRulesConfiguration.defaults
    private(set) var status = DNSWiFiRulesStatus()
    private var configurationLoaded = true
    private var policy = DNSWiFiRulePolicy()
    private var panel: DNSWiFiRulesPanel?
    private var evaluation: Task<Void, Never>?
    private var evaluationToken: UUID?
    private var passiveRead: Task<Void, Never>?
    private var epoch: UInt64 = 0
    private var actions = 0
    private var pendingEvent = false
    private var stopped = false
    private var sessionInvalidated = false
    private var authorizationCancelled = false
    private var hiddenStartupGeneration: UInt64?
    private var failedAuthorizationGeneration: UInt64?
    private var authorizationFailure: String?

    init(
        runtime: any DNSWiFiRulesRunning = DNSWiFiRulesRuntime(),
        wifi: any DNSWiFiRulesMonitoring = WiFiEventSource.shared.observer(),
        store: DNSWiFiRulesStore = DNSWiFiRulesStore(),
        interaction: any DNSAuthorizationInteractionMonitoring = DNSAuthorizationInteractionMonitor(),
        readWiFi: @escaping @Sendable (DNSWiFiPermission) -> DNSWiFiReading = DNSWiFiReader.read,
        readDNS: @escaping @Sendable () -> DNSState = DNSReader.read,
        debounce: Duration = .milliseconds(350),
        clock: (@Sendable () -> TimeInterval)? = nil
    ) {
        self.runtime = runtime
        self.wifi = wifi
        self.store = store
        self.interaction = interaction
        self.readWiFi = readWiFi
        self.readDNS = readDNS
        self.debounce = debounce
        // ContinuousClock includes system sleep, so old contention cannot remain
        // inside a 60-second window after the Mac wakes. Wall-clock edits do not
        // affect this budget either.
        let origin = ContinuousClock.now
        self.clock =
            clock ?? {
                let elapsed = origin.duration(to: .now).components
                return Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
            }
        do {
            configuration = try store.load()
            status = initialStatus(configuration)
        } catch {
            configurationLoaded = false
            status = DNSWiFiRulesStatus(
                phase: .blocked,
                message: Strings.pick(
                    "Saved Wi-Fi DNS rules could not be read. Their original data is retained; review and save a new rule set.",
                    "已保存的 Wi-Fi DNS 规则无法读取，原数据已保留；请检查后保存新的规则。"
                ))
        }
        wifi.onChange = { [weak self] in self?.networkChanged() }
        interaction.onChange = { [weak self] in self?.interactionChanged() }
    }

    func start(interactive: Bool = false) {
        stopped = false
        if interactive, wifi.permission == .notDetermined {
            Task { [weak self] in
                guard let self, await wifi.checkPermission() == .notDetermined, !stopped else { return }
                wifi.requestStartupAccess()
            }
        }
        guard configurationLoaded, rulesActive else {
            if isShown { wifi.start() } else { wifi.stop() }
            interaction.stop()
            refreshPassive()
            return
        }
        interaction.start()
        // A hidden restart must wait for the next interactive episode or an explicit action.
        hiddenStartupGeneration = interactive ? nil : interaction.snapshot.generation
        wifi.start()
        if wifi.permission != .authorized {
            status = needsWiFiAccessStatus()
        }
        requestEvaluation()
    }

    func show() {
        hiddenStartupGeneration = nil
        if rulesActive { interaction.start() }
        interaction.confirmUserInteraction()
        if panel?.isShown != true {
            let view = DNSWiFiRulesPanel()
            view.onSaveConfiguration = { [weak self] draft in
                guard let self else { throw CancellationError() }
                return try await save(draft)
            }
            view.onRequestWiFiAccess = { [weak self] in
                try await self?.requestWiFiAccess()
            }
            view.onClosed = { [weak self] in self?.editorVisibilityChanged(false) }
            panel = view
        }
        panel?.present(
            configuration: configuration, status: status,
            palette: palette?() ?? .sea, busy: actions > 0 || evaluation != nil)
        editorVisibilityChanged(true)
        if rulesActive { requestEvaluation() }
    }

    /// Permission changes arrive asynchronously even when the owner has not
    /// enabled any rules. The open editor needs a read-only subscription too.
    func editorVisibilityChanged(_ visible: Bool) {
        isShown = visible
        guard !stopped, !rulesActive else { return }
        if visible {
            wifi.start()
            refreshPassive()
        } else {
            passiveRead?.cancel()
            wifi.stop()
        }
    }

    func shutdown() {
        stopped = true
        epoch &+= 1
        pendingEvent = false
        evaluation?.cancel()
        evaluation = nil
        evaluationToken = nil
        passiveRead?.cancel()
        passiveRead = nil
        runtime.requestStop()
        wifi.stop()
        interaction.stop()
        Task { [runtime] in await runtime.pause() }
    }

    private var rulesActive: Bool {
        configuration.enabled
    }

    func save(
        _ draft: DNSWiFiRulesConfiguration
    ) async throws -> DNSWiFiRulesConfiguration {
        guard actions == 0, evaluation == nil else {
            throw failure(
                "Wait for the current automatic DNS operation to finish.",
                "请等待当前自动 DNS 操作完成。")
        }
        let saved = try draft.validated()
        actions += 1
        changed()
        defer {
            actions -= 1
            resumeAfterOperation()
        }

        epoch &+= 1
        passiveRead?.cancel()
        authorizationCancelled = false
        hiddenStartupGeneration = nil
        failedAuthorizationGeneration = nil
        authorizationFailure = nil
        pendingEvent = false
        runtime.requestStop()
        await runtime.pause()
        try Task.checkCancellation()
        guard !stopped else { throw CancellationError() }
        policy.reset()
        try store.save(saved)
        configuration = saved
        configurationLoaded = true

        guard rulesActive else {
            if isShown { wifi.start() } else { wifi.stop() }
            interaction.stop()
            let dns = await Task.detached(priority: .utility) { [readDNS] in readDNS() }
                .value
            status = DNSWiFiRulesStatus(
                phase: .off, servers: dns.servers,
                message: Strings.pick(
                    "No automatic DNS rule is active. Existing service DNS is unchanged.",
                    "没有启用的自动 DNS 规则，当前网络服务 DNS 保持不变。"))
            return saved
        }

        interaction.start()
        interaction.confirmUserInteraction()
        wifi.start()
        await evaluate(prepareSession: true)
        if Task.isCancelled || stopped {
            pendingEvent = false
            runtime.requestStop()
            await runtime.pause()
            throw CancellationError()
        }
        return saved
    }

    func requestWiFiAccess() async throws {
        hiddenStartupGeneration = nil
        interaction.confirmUserInteraction()
        let token = epoch
        let permission = await wifi.checkPermission()
        try Task.checkCancellation()
        guard !stopped, token == epoch else { return }
        switch permission {
        case .authorized:
            if rulesActive { requestEvaluation() } else { refreshPassive() }
        case .notDetermined:
            status = needsWiFiAccessStatus()
            changed()
            wifi.requestAccess()
        case .denied, .restricted, .locationServicesDisabled:
            status = needsWiFiAccessStatus(permission)
            changed()
            if await !wifi.openLocationSettings() {
                throw failure(
                    "Open System Settings → Privacy & Security → Location Services.",
                    "请手动打开「系统设置 → 隐私与安全 → 定位服务」。")
            }
        }
    }

    private func interactionChanged() {
        guard !stopped, rulesActive else { return }
        if !interaction.snapshot.canAuthorize {
            // Stop future mutation checkpoints synchronously. Keep the evaluation
            // alive to classify any in-flight saved/unknown transaction result.
            runtime.requestStop()
            sessionInvalidated = true
        }
        requestEvaluation()
    }

    private func networkChanged() {
        if rulesActive { requestEvaluation() } else { refreshPassive() }
    }

    /// An operation can cancel the in-flight passive read or outlive a roam
    /// or permission change. Use the final mode even on failure or cancellation.
    private func resumeAfterOperation() {
        changed()
        if rulesActive {
            if pendingEvent { requestEvaluation() }
        } else {
            pendingEvent = false
            if !stopped && isShown { refreshPassive() }
        }
    }

    /// Coalesce a burst of link/SSID/BSSID notifications. Unlike polling, this
    /// schedules exactly one fresh evaluation for the observed event burst.
    private func requestEvaluation() {
        guard !stopped, configurationLoaded, rulesActive else { return }
        passiveRead?.cancel()
        guard actions == 0, evaluation == nil else {
            pendingEvent = true
            return
        }
        pendingEvent = false
        let token = epoch
        let taskToken = UUID()
        evaluationToken = taskToken
        evaluation = Task { [weak self] in
            guard let self else { return }
            try? await Task.sleep(for: debounce)
            guard !Task.isCancelled, token == epoch else {
                if evaluationToken == taskToken {
                    evaluation = nil
                    evaluationToken = nil
                    resumeAfterOperation()
                }
                return
            }
            await evaluate()
            guard evaluationToken == taskToken else { return }
            evaluation = nil
            evaluationToken = nil
            resumeAfterOperation()
        }
        changed()
    }

    private func evaluate(prepareSession: Bool = false) async {
        guard !stopped, configurationLoaded, rulesActive else { return }
        guard canMutate?() ?? true else {
            status.message = Strings.pick(
                "Automatic DNS is waiting for the app update to finish.",
                "自动 DNS 正在等待应用更新完成。")
            changed()
            return
        }
        let token = epoch
        if sessionInvalidated {
            await runtime.pause()
            guard !stopped, !Task.isCancelled, token == epoch else { return }
            sessionInvalidated = false
        }
        if wifi.permission != .authorized {
            let permission = await wifi.checkPermission()
            if permission != .authorized {
                let servers =
                    panel?.isShown == true
                    ? await Task.detached(priority: .utility) { [readDNS] in readDNS().servers }.value
                    : nil
                guard !stopped, !Task.isCancelled, token == epoch else { return }
                status = needsWiFiAccessStatus(permission, servers: servers)
                changed()
                if prepareSession, permission == .notDetermined { wifi.requestAccess() }
                return
            }
        }

        var didAuthorize = false
        var needsAuthorization = false
        var authorizationContext: DNSWiFiRuleContext?
        var authorizationPolicy: DNSWiFiRulePolicy?
        // At most one authorization per evaluation. Its continuation starts with
        // new Wi-Fi, service, connection, DNS and policy inputs, not recursion.
        for _ in 0..<2 {
            guard isCurrent(token) else { return }
            let previousPolicy = policy
            var context: DNSWiFiRuleContext?
            var enteredTransaction = false
            var writeReturned = false
            var requestingAuthorization = false
            do {
                if needsAuthorization {
                    interaction.refresh()
                    guard isCurrent(token) else { return }
                    guard canRequestAuthorization else {
                        showAuthorizationWait()
                        changed()
                        return
                    }
                    didAuthorize = true
                    failedAuthorizationGeneration = interaction.snapshot.generation
                    // Release the expired native session, including any staged
                    // preferences. The continuation below reads everything anew.
                    runtime.requestStop()
                    await runtime.pause()
                    guard isCurrent(token) else { return }
                    guard !sessionInvalidated, interaction.snapshot.canAuthorize else {
                        showAuthorizationWait()
                        changed()
                        return
                    }
                    status.phase = .needsNetworkAuthorization
                    status.message = Strings.pick(
                        "Waiting for macOS network authorization. DNS will be rechecked afterward.",
                        "等待 macOS 网络授权，完成后会重新检查当前网络与 DNS。")
                    changed()
                    let revision = runtime.operationRevision()
                    requestingAuthorization = true
                    try await runtime.authorize(expectedRevision: revision)
                    requestingAuthorization = false
                    guard isCurrent(token), !sessionInvalidated else { return }
                    failedAuthorizationGeneration = nil
                    authorizationFailure = nil
                }
                let permission = wifi.permission
                guard permission == .authorized else {
                    status = needsWiFiAccessStatus()
                    changed()
                    return
                }
                let (reading, dns) = await Task.detached(priority: .utility) { [readWiFi, readDNS] in
                    (readWiFi(permission), readDNS())
                }.value
                guard isCurrent(token) else { return }
                // Publish a complete new presentation together. Never pair a fresh
                // SSID with the preceding association's rule or error.
                status = snapshotStatus(reading, dns: dns)
                guard reading.connected, let ssid = reading.ssid else {
                    let disconnected = reading.connectionKnown && !reading.connected
                    _ = policy.decide(
                        at: clock(),
                        configuration: configuration,
                        context: DNSWiFiRuleContext(
                            network: disconnected ? .disconnected : .unknownSSID))
                    changed()
                    return
                }

                let observation = try await runtime.observation()
                guard isCurrent(token) else { return }
                guard observation.target.interfaceName == reading.interfaceName else {
                    _ = policy.decide(
                        at: clock(),
                        configuration: configuration,
                        context: DNSWiFiRuleContext(network: .nonWiFi))
                    changed()
                    return
                }

                let before = makeContext(reading, observation)
                context = before
                // A tentative decision must not establish an external-change
                // baseline while an administrator sheet is still outstanding.
                var candidatePolicy = policy
                let decision = candidatePolicy.decide(
                    at: clock(),
                    configuration: configuration, context: before)
                let requiresSession: Bool
                switch decision {
                case .apply: requiresSession = true
                case .unchanged: requiresSession = prepareSession
                default: requiresSession = false
                }
                // A matching rule is reported from the real configuration even
                // after a previous authorization failure. Only mutation/session
                // preparation is gated, never the read-only rule decision.
                if requiresSession, !interaction.snapshot.canAuthorize {
                    showAuthorizationWait()
                    changed()
                    return
                }
                if requiresSession, await !runtime.hasAuthorizedSession() {
                    guard isCurrent(token) else { return }
                    guard !didAuthorize else {
                        throw DNSChangeError(code: .permissionDenied, message: authorizationMessage)
                    }
                    guard canRequestAuthorization else {
                        showAuthorizationWait()
                        changed()
                        return
                    }
                    authorizationContext = before
                    authorizationPolicy = candidatePolicy
                    needsAuthorization = true
                    // Discard every tentative value above. No failed-write record,
                    // stale rule or pre-authorization target reaches apply().
                    continue
                }
                guard isCurrent(token) else { return }
                policy = candidatePolicy
                switch decision {
                case .off:
                    status = initialStatus(configuration)
                case .waiting:
                    break
                case .blocked(let reason):
                    let match = configuration.match(forSSID: ssid)
                    status = DNSWiFiRulesStatus(
                        phase: .blocked, ssid: ssid,
                        matchedSSID: match?.matchedSSID,
                        usesDefault: match?.usesDefault == true,
                        servers: dns.servers,
                        message: blockedMessage(reason))
                case .unchanged(let match):
                    policy.recordApplied(context: before)
                    status = activeStatus(
                        ssid: ssid, match: match, servers: dns.servers,
                        changed: false)
                    if authorizationCancelled {
                        status.message = Strings.pick(
                            "The current DNS matches the rule. Authorization was cancelled; use Save & Apply before future changes.",
                            "当前 DNS 已符合规则；授权已取消，后续修改需点「保存并应用」。")
                    }
                case .apply(let match):
                    status = DNSWiFiRulesStatus(
                        phase: .applying, ssid: ssid,
                        matchedSSID: match.matchedSSID,
                        usesDefault: match.usesDefault,
                        servers: dns.servers,
                        message: match.usesDefault
                            ? Strings.pick(
                                "Applying and verifying the default DNS rule…",
                                "正在应用并验证默认 DNS 规则…")
                            : Strings.pick(
                                "Applying and verifying this Wi-Fi rule…",
                                "正在应用并验证此 Wi-Fi 规则…"))
                    changed()

                    enteredTransaction = true
                    let result = try await runtime.apply(
                        mode: match.mode, expectedSSID: ssid,
                        permission: permission, expected: observation)
                    writeReturned = true
                    guard isCurrent(token) else { return }
                    let after = try await runtime.observation(
                        confirming: result.target)
                    let fresh = await Task.detached(priority: .utility) { [readWiFi] in
                        readWiFi(permission)
                    }.value
                    guard isCurrent(token) else { return }
                    let completed = makeContext(fresh, after)
                    guard completed.network == before.network else {
                        status = snapshotStatus(fresh, dns: result.state)
                        pendingEvent = true
                        changed()
                        return
                    }
                    policy.recordApplied(context: completed)
                    status = activeStatus(
                        ssid: ssid, match: match,
                        servers: result.state.servers,
                        changed: result.didChange)
                    onDNSChanged?(result.state)
                }
                changed()
            } catch {
                guard isCurrent(token) else { return }
                let change = error as? DNSChangeError
                let unchanged = change?.persistence == .unchanged || change == nil
                if sessionInvalidated, requestingAuthorization, unchanged,
                    change?.code != .authorizationCancelled
                {
                    // No transaction has begun. Discard a late grant/system
                    // denial, but never discard an explicit user cancellation.
                    return
                }
                if sessionInvalidated, enteredTransaction, !writeReturned,
                    let change = error as? DNSChangeError,
                    change.code == .conflict, change.persistence == .unchanged
                {
                    // The native latch/transaction confirmed no persistence.
                    // Never take this recovery path for saved/unknown results.
                    policy = previousPolicy
                    showAuthorizationWait()
                    changed()
                    return
                }
                if enteredTransaction, !writeReturned, !didAuthorize,
                    let change = error as? DNSChangeError,
                    change.code == .permissionDenied, change.persistence == .unchanged
                {
                    // A retained object is not proof of valid credentials. Only
                    // a confirmed no-write denial may reopen authorization, once.
                    // Do not spend the policy budget or retain this stale target.
                    authorizationPolicy = policy
                    policy = previousPolicy
                    authorizationContext = context
                    needsAuthorization = true
                    continue
                }
                let authorizationRejected =
                    (error as? DNSChangeError).map {
                        $0.persistence == .unchanged
                            && ($0.code == .permissionDenied || $0.code == .authorizationCancelled)
                    } == true
                if (requestingAuthorization && unchanged) || (!writeReturned && authorizationRejected) {
                    authorizationCancelled = (error as? DNSChangeError)?.code == .authorizationCancelled
                    failedAuthorizationGeneration = interaction.snapshot.generation
                    authorizationFailure =
                        authorizationRejected
                        ? authorizationMessage
                        : errorMessage(error) + "\n"
                            + Strings.pick(
                                "Use Save & Apply to try authorization again.",
                                "请点“保存并应用”重新授权。")
                    runtime.requestStop()
                    await runtime.pause()
                    guard isCurrent(token) else { return }
                    showAuthorizationWait()
                } else if !enteredTransaction,
                    let change = error as? DNSChangeError,
                    change.code == .noPhysicalService
                {
                    // An association may precede DHCP/service readiness. Native
                    // service/IP/link notifications will request another fresh read.
                    status.phase = .waiting
                } else {
                    if requestingAuthorization, let authorizationPolicy {
                        // Retain the old association only as a stop marker for an
                        // impossible/unsafe backend result, never as a write target.
                        policy = authorizationPolicy
                    }
                    if let failedContext = context ?? authorizationContext {
                        policy.recordFailure(context: failedContext)
                    }
                    status = DNSWiFiRulesStatus(
                        phase: .blocked, ssid: status.ssid,
                        matchedSSID: status.matchedSSID,
                        usesDefault: status.usesDefault,
                        servers: status.servers,
                        message: errorMessage(error))
                }
                changed()
            }
            return
        }
    }

    private func isCurrent(_ token: UInt64) -> Bool {
        !stopped && !Task.isCancelled && token == epoch && rulesActive && wifi.permission == .authorized
    }

    private var canRequestAuthorization: Bool {
        interaction.snapshot.canAuthorize && !authorizationCancelled && hiddenStartupGeneration != interaction.snapshot.generation
            && failedAuthorizationGeneration != interaction.snapshot.generation
    }

    private func showAuthorizationWait() {
        if authorizationCancelled {
            status.phase = .authorizationCancelled
            status.message = Strings.pick(
                "Authorization cancelled. Use Save & Apply when you want to resume.",
                "已取消本次授权，点「保存并应用」可继续。")
        } else if !interaction.snapshot.canAuthorize || authorizationFailure == nil {
            status.phase = .waitingForAuthorizationInteraction
            status.message = Strings.pick(
                "DNS will be checked again when the Mac is ready for authorization. Use Save & Apply to retry.",
                "等待唤醒或解锁后重新检查 DNS；也可点「保存并应用」重试。")
        } else {
            status.phase = .needsNetworkAuthorization
            status.message = authorizationFailure ?? authorizationMessage
        }
    }

    private var authorizationMessage: String {
        Strings.pick(
            "Network authorization was not granted. Rules remain saved; use Save & Apply to authorize this app session.",
            "未获得网络授权。规则已保存；请再次点“保存并应用”授权本次运行。")
    }

    private func snapshotStatus(_ reading: DNSWiFiReading, dns: DNSState) -> DNSWiFiRulesStatus {
        let match = reading.connected ? configuration.match(forSSID: reading.ssid) : nil
        return DNSWiFiRulesStatus(
            phase: .waiting, ssid: reading.ssid,
            matchedSSID: match?.matchedSSID, usesDefault: match?.usesDefault == true,
            servers: dns.servers,
            message: Strings.pick(
                "Waiting for network readiness. Network changes will recheck DNS.",
                "等待网络就绪，DNS 保持不变；网络信息更新后会重新检查。"))
    }

    private func refreshPassive() {
        guard !stopped, isShown, actions == 0, evaluation == nil else { return }
        passiveRead?.cancel()
        let token = epoch
        passiveRead = Task { [weak self, readWiFi, readDNS] in
            guard let self else { return }
            let permission = await wifi.checkPermission()
            guard !Task.isCancelled, !stopped, isShown, token == epoch else { return }
            let (reading, dns) = await Task.detached(priority: .utility) { [readWiFi, readDNS] in
                (
                    readWiFi(permission), readDNS()
                )
            }.value
            guard !Task.isCancelled, !stopped, isShown, token == epoch,
                actions == 0, evaluation == nil
            else { return }
            status = initialStatus(configuration)
            status.ssid = reading.ssid
            status.servers = dns.servers
            if permission == .locationServicesDisabled {
                status = needsWiFiAccessStatus(permission, servers: dns.servers)
            }
            changed()
        }
    }

    private func makeContext(
        _ reading: DNSWiFiReading,
        _ observation: DNSWiFiRulesObservation
    ) -> DNSWiFiRuleContext {
        guard reading.connected, let ssid = reading.ssid,
            reading.interfaceName == observation.target.interfaceName
        else { return DNSWiFiRuleContext(network: .unknownSSID) }
        var association = observation.connectionID
        association.append(0)
        association.append(contentsOf: (reading.bssid ?? "").utf8)
        return DNSWiFiRuleContext(
            network: .wifi(
                ssid: ssid, locationID: observation.target.locationID,
                serviceID: observation.target.serviceID,
                connectionID: association),
            manualServers: observation.target.manualServers,
            hasManualAddressKey: observation.hasManualAddressKey,
            dnsFingerprint: observation.configurationFingerprint)
    }

    private func activeStatus(
        ssid: String, match: DNSWiFiRuleMatch, servers: [String], changed: Bool
    ) -> DNSWiFiRulesStatus {
        DNSWiFiRulesStatus(
            phase: .active, ssid: ssid,
            matchedSSID: match.matchedSSID,
            usesDefault: match.usesDefault,
            servers: servers,
            message: changed
                ? match.usesDefault
                    ? Strings.pick(
                        "The default DNS rule was applied and verified.",
                        "默认 DNS 规则已应用并验证。")
                    : Strings.pick(
                        "The exact Wi-Fi DNS rule was applied and verified.",
                        "精确 Wi-Fi DNS 规则已应用并验证。")
                : match.usesDefault
                    ? Strings.pick(
                        "The current service already matches the default DNS rule. No write was needed.",
                        "当前网络服务已符合默认 DNS 规则，无需写入。")
                    : Strings.pick(
                        "The current service already matches the exact rule. No write was needed.",
                        "当前网络服务已符合精确 Wi-Fi 规则，无需写入。"))
    }

    private func initialStatus(
        _ configuration: DNSWiFiRulesConfiguration
    ) -> DNSWiFiRulesStatus {
        if !configuration.enabled {
            return DNSWiFiRulesStatus(
                phase: .off,
                message: Strings.pick(
                    "Automatic switching is off. Existing DNS is unchanged.",
                    "自动切换已关闭，现有 DNS 保持不变。"))
        }
        return DNSWiFiRulesStatus(
            phase: .waiting,
            message: Strings.pick(
                "Waiting for a Wi-Fi event. Exact rules override the default DNS rule.",
                "正在等待 Wi-Fi 事件；精确规则优先于默认 DNS 规则。"))
    }

    private func needsWiFiAccessStatus(
        _ permission: DNSWiFiPermission = .notDetermined,
        servers: [String]? = nil
    ) -> DNSWiFiRulesStatus {
        if permission == .locationServicesDisabled {
            return DNSWiFiRulesStatus(
                phase: .locationServicesDisabled,
                servers: servers ?? status.servers,
                message: Strings.pick(
                    "Use Wi-Fi Access to turn on Location Services, then allow Ftop to read the Wi-Fi name.",
                    "点「Wi-Fi 权限…」打开定位服务，开启总开关，再允许 Ftop 读取 Wi-Fi 名称。"))
        }
        return DNSWiFiRulesStatus(
            phase: .needsWiFiAccess,
            servers: servers ?? status.servers,
            message: Strings.pick(
                "macOS location permission is used only to read the connected Wi-Fi name. No DNS is changed without it.",
                "macOS 定位权限仅用于读取当前 Wi-Fi 名称；没有该权限不会修改 DNS。"))
    }

    private func blockedMessage(
        _ reason: DNSWiFiRuleDecision.BlockedReason
    ) -> String {
        switch reason {
        case .externalConfigurationChange:
            Strings.pick(
                "DNS changed over 5 times in 60 s. Keeping external DNS until reconnect or Save & Apply.",
                "60 秒内 DNS 被改写超过 5 次，已保留外部设置；重连或重新保存规则可恢复。")
        case .invalidConfiguration:
            Strings.pick(
                "The saved rule set is invalid. Review and save it again.",
                "已保存规则无效，请检查后重新保存。")
        case .writeFailed:
            Strings.pick(
                "The last write could not be verified. Automatic retries are stopped for this connection.",
                "上次写入无法确认；此连接不会自动重试。")
        }
    }

    private func errorMessage(_ error: Error) -> String {
        if error is DNSChangeError {
            return DNSChangePresentation.message(for: error) + "\n"
                + String(error.localizedDescription.prefix(300))
        }
        return String(error.localizedDescription.prefix(500))
    }

    private func changed() {
        panel?.refresh(
            configuration: configuration, status: status,
            palette: palette?() ?? .sea,
            busy: actions > 0 || evaluation != nil)
    }

    private func failure(_ english: String, _ chinese: String) -> NSError {
        NSError(
            domain: "dev.ftop.dns.wifi-rules", code: 1,
            userInfo: [
                NSLocalizedDescriptionKey: Strings.pick(english, chinese)
            ])
    }
}
