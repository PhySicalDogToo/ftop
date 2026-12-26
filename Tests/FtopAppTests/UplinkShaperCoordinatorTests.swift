import AppKit
import Foundation
import FtopCore
import FtopSensors
import Testing

@testable import FtopApp
@testable import FtopUI

@MainActor
@Suite struct UplinkShaperCoordinatorTests {
    /// Match the app's popover and queue callbacks without ordering a window.
    private func prepareRatePopover(_ coordinator: UplinkShaperCoordinator, onCommit: @escaping (ShaperRateTarget) -> Void) -> (ShaperRatePopover, ShaperRateQueue) {
        let queue = ShaperRateQueue(ready: { !coordinator.mutating }, currentTarget: { coordinator.currentRateTarget }) { rate, preset, commit, target in
            try await coordinator.setRateFromPanel(rate, preset: preset, commit: commit, target: target)
        }
        let popover = ShaperRatePopover()
        popover.prepare(
            coordinator.status, targetSSID: coordinator.currentRateTarget.ssid, anchor: .init(x: 200, y: 220, width: 40, height: 20),
            visibleFrame: .init(x: 0, y: 0, width: 800, height: 600))
        let face = popover.face
        queue.onResult = { error in
            #expect(error == nil)
            face.update(coordinator.status, targetSSID: coordinator.currentRateTarget.ssid, palette: .sea, updateRate: true)
        }
        coordinator.onStatus = { [weak queue] status in
            guard let queue else { return }
            face.update(status, targetSSID: coordinator.currentRateTarget.ssid, palette: .sea, updateRate: !queue.isBusy)
            queue.resume()
        }
        popover.onRateChange = { rate, preset, commit in
            let target = coordinator.currentRateTarget
            if commit { onCommit(target) }
            queue.submit(rate, preset: preset, commit: commit, target: target)
        }
        return (popover, queue)
    }

    enum RateInput: CaseIterable { case drag, enter, preset, control }

    @Test(arguments: RateInput.allCases)
    func qa32OffscreenPopoverDuringRoam(action: RateInput) async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let fixture = try ShaperFixture(auto: true)
        defer { fixture.remove() }
        let coordinator = fixture.coordinator
        let base = UplinkShaperConfiguration(
            autoRulesEnabled: true, manualConfig: .init(uploadLimitMbps: 2, preset: .weak4G),
            wifiRules: [.init(ssid: "Road", uploadLimitMbps: 3.5), .init(ssid: "Office", uploadLimitMbps: 10, preset: .fastHotspot)])
        try fixture.store.save(base)
        await coordinator.start(interactive: true)
        defer { coordinator.onStatus = nil }
        try #require(coordinator.currentRateTarget == .wifiRule("Road") && coordinator.status.enabled)
        var commits: [ShaperRateTarget] = []
        let (popover, queue) = prepareRatePopover(coordinator) { commits.append($0) }
        let face = popover.face
        func drag(_ rate: Double) {
            face.slider.doubleValue = UplinkShaperRateScale.fraction(forMbps: rate)
            _ = face.slider.sendAction(face.slider.action, to: face.slider.target)
        }
        if action == .control || action == .drag {
            face.slider.beginTrackingRate()
            drag(4.4)
            try await eventually { !queue.isBusy && coordinator.status.uploadLimitMbps == 4.4 }
            #expect(coordinator.status.configuredLimitMbps == 4.4)
            #expect(coordinator.configuration == base)
            #expect(try fixture.store.load() == base)
        } else if action == .enter {
            _ = popover.makeFirstResponder(face.field)
            let editor = try #require(face.field.currentEditor() as? NSTextView)
            editor.selectAll(nil)
            editor.insertText("6.7", replacementRange: editor.selectedRange())
            #expect(face.draft)
        }
        if action != .control {
            await fixture.backend.holdNextEnable()
            fixture.monitor.select("Office")
            try await eventually { await fixture.backend.enablePending }
        }
        switch action {
        case .drag, .control:
            drag(6.7)
            face.slider.endTrackingRate()
        case .enter:
            (face.field.currentEditor() as? NSTextView)?.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        case .preset:
            _ = face.presetButtons[0].sendAction(face.presetButtons[0].action, to: face.presetButtons[0].target)
        }
        #expect(!popover.isVisible && queue.isBusy)
        #expect(commits == [.wifiRule("Road")])
        if action != .control { await fixture.backend.releaseEnable() }
        try await eventually { !queue.isBusy && !coordinator.isBusy }
        let saved = try fixture.store.load()
        #expect(saved == coordinator.configuration)
        #expect(saved.manualConfig == base.manualConfig && saved.wifiRules[1] == base.wifiRules[1])
        if action == .control {
            #expect(saved.wifiRules[0].uploadLimitMbps == 6.7 && saved.wifiRules[0].preset == .custom)
            #expect(coordinator.status.matchedSSID == "Road" && coordinator.status.uploadLimitMbps == 6.7)
        } else {
            #expect(saved == base)
            #expect(coordinator.status.matchedSSID == "Office" && coordinator.status.uploadLimitMbps == 10)
            #expect(coordinator.status.configuredLimitMbps == 10)
            #expect(face.field.stringValue == UplinkShaperPresentation.number(10))
            #expect(await fixture.backend.calls.last == .enable(10))
        }
        await coordinator.shutdown()
    }

    enum DraftChange: CaseIterable { case existing, unicode, manualToRule, ruleToManual, fresh, unchanged, drag }

    @Test(arguments: DraftChange.allCases)
    func qa33CompletedChangeBeforeReturn(action: DraftChange) async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let fixture = try ShaperFixture(auto: true)
        defer { fixture.remove() }
        let coordinator = fixture.coordinator
        let first = action == .unicode ? "Caf\u{e9}" : "Road"
        let second = action == .unicode ? "Cafe\u{301}" : "Office"
        let base = UplinkShaperConfiguration(
            autoRulesEnabled: true, manualConfig: .init(uploadLimitMbps: 2, preset: .weak4G),
            wifiRules: [
                .init(ssid: first, uploadLimitMbps: 3.5, preset: .narrow5G),
                .init(ssid: second, uploadLimitMbps: 10, preset: .fastHotspot),
            ])
        try fixture.store.save(base)
        let old: ShaperRateTarget = action == .manualToRule ? .manual : .wifiRule(first)
        let next: ShaperRateTarget = action == .ruleToManual ? .manual : action == .unchanged ? old : .wifiRule(second)
        fixture.monitor.name = old == .manual ? "Other" : first
        await coordinator.start(interactive: true)
        defer { coordinator.onStatus = nil }
        try #require(coordinator.currentRateTarget == old)
        var commits: [ShaperRateTarget] = []
        let (popover, queue) = prepareRatePopover(coordinator) { commits.append($0) }
        let face = popover.face
        func typeField() throws {
            _ = popover.makeFirstResponder(face.field)
            let editor = try #require(face.field.currentEditor() as? NSTextView)
            editor.selectAll(nil)
            editor.insertText("6.7", replacementRange: editor.selectedRange())
            try #require(face.draft && face.field.stringValue == "6.7")
        }
        func drag(_ rate: Double) {
            face.slider.doubleValue = UplinkShaperRateScale.fraction(forMbps: rate)
            _ = face.slider.sendAction(face.slider.action, to: face.slider.target)
        }
        if action == .drag {
            face.slider.beginTrackingRate()
            drag(4.4)
            try await eventually { !queue.isBusy && coordinator.status.uploadLimitMbps == 4.4 }
        } else if action != .fresh {
            try typeField()
        }
        try #require(!queue.isBusy && commits.isEmpty)
        let reads = fixture.monitor.reads
        fixture.monitor.select(next == .manual ? "Other" : action == .unchanged ? first : second)
        try await eventually { fixture.monitor.reads > reads && !coordinator.isBusy && !queue.isBusy && coordinator.currentRateTarget == next }
        try #require(try fixture.store.load() == base)
        let previousRate = coordinator.status.uploadLimitMbps
        if action == .fresh { try typeField() }
        let before = await fixture.backend.calls
        if action == .drag {
            drag(6.7)
            face.slider.endTrackingRate()
        } else {
            let editor = try #require(face.field.currentEditor() as? NSTextView)
            let expected = action == .fresh || action == .unchanged ? "6.7" : next == .manual ? "2" : "10"
            #expect(editor.string == expected && face.field.stringValue == expected)
            editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        }
        try await eventually { !queue.isBusy && !coordinator.isBusy }
        let saved = try fixture.store.load()
        let calls = await fixture.backend.calls
        #expect(!popover.isVisible && saved == coordinator.configuration)
        #expect(await fixture.backend.armModes == [true])
        if action == .fresh || action == .unchanged {
            #expect(commits == [next] && coordinator.status.uploadLimitMbps == 6.7)
            #expect(saved.wifiRules[action == .fresh ? 1 : 0].uploadLimitMbps == 6.7 && saved.manualConfig == base.manualConfig)
        } else {
            if action != .drag { #expect(commits.isEmpty) }
            #expect(saved == base && calls == before && previousRate == coordinator.status.uploadLimitMbps)
        }
        await coordinator.shutdown()
    }

    enum InterruptedDraft: CaseIterable {
        case ruleManual, existing, normalManual, transportManual, droppedManual, transportOffice, transportSame
    }

    @Test(arguments: InterruptedDraft.allCases)
    func qa34InterruptedTarget(action: InterruptedDraft) async throws {
        _ = NSApplication.shared
        NSApp.setActivationPolicy(.prohibited)
        let fixture = try ShaperFixture(auto: true)
        defer { fixture.remove() }
        let coordinator = fixture.coordinator
        let base = UplinkShaperConfiguration(
            autoRulesEnabled: true, manualConfig: .init(uploadLimitMbps: 2, preset: .weak4G),
            wifiRules: [
                .init(ssid: "Road", uploadLimitMbps: 3.5, preset: .narrow5G),
                .init(ssid: "Office", uploadLimitMbps: 10, preset: .fastHotspot),
            ])
        try fixture.store.save(base)
        let road = ShaperRateTarget.wifiRule("Road")
        await coordinator.start(interactive: true)
        defer { coordinator.onStatus = nil }
        try #require(coordinator.currentRateTarget == road && coordinator.status.enabled && coordinator.status.matchedSSID == "Road")
        switch action {
        case .normalManual: break
        case .ruleManual, .existing:
            let reads = await fixture.backend.grantReads
            await fixture.backend.disconnect()
            await fixture.backend.setBiometrics(false)
            fixture.monitor.select("Road")
            try await eventually { await fixture.backend.grantReads > reads && !coordinator.isBusy }
        case .transportManual, .droppedManual, .transportOffice, .transportSame:
            let reads = await fixture.backend.reads
            if action == .droppedManual {
                await fixture.backend.disconnect()
            } else {
                await fixture.backend.dropOnNextPoll()
            }
            coordinator.show()
            let required = reads + (action == .droppedManual ? 1 : 2)
            try await eventually { await fixture.backend.reads >= required && !coordinator.isBusy && !coordinator.status.enabled }
            fixture.view.close()
        }
        if action != .normalManual {
            try #require(!coordinator.isShown && !coordinator.status.enabled && coordinator.status.matchedSSID == nil)
            try #require(coordinator.currentRateTarget == road && coordinator.status.configuredLimitMbps == 3.5)
        }

        var commits: [ShaperRateTarget] = []
        let (popover, queue) = prepareRatePopover(coordinator) { commits.append($0) }
        let face = popover.face
        _ = popover.makeFirstResponder(face.field)
        let editor = try #require(face.field.currentEditor() as? NSTextView)
        editor.selectAll(nil)
        editor.insertText("6.7", replacementRange: editor.selectedRange())
        try #require(face.draft && editor.string == "6.7" && commits.isEmpty)

        let next: ShaperRateTarget
        let expectedRate: Double
        switch action {
        case .existing, .transportOffice: (next, expectedRate) = (.wifiRule("Office"), 10)
        case .transportSame: (next, expectedRate) = (road, 3.5)
        default: (next, expectedRate) = (.manual, 2)
        }
        await fixture.backend.setBiometrics(true)
        let reads = fixture.monitor.reads
        fixture.monitor.select(next == .manual ? "Other" : next == road ? "Road" : "Office")
        try await eventually { fixture.monitor.reads > reads && !coordinator.isBusy && !queue.isBusy && coordinator.currentRateTarget == next }
        try #require(coordinator.status.configuredLimitMbps == expectedRate)
        try #require(try fixture.store.load() == base)
        let expectedText = next == road ? "6.7" : UplinkShaperPresentation.number(expectedRate)
        #expect(face.draft == (next == road))
        #expect(editor.string == expectedText && face.field.stringValue == expectedText)
        let before = await fixture.backend.calls
        let liveRate = coordinator.status.uploadLimitMbps
        editor.doCommand(by: #selector(NSResponder.insertNewline(_:)))
        try await eventually { !queue.isBusy && !coordinator.isBusy }
        let saved = try fixture.store.load()
        #expect(!popover.isVisible && saved == coordinator.configuration)
        if next == road {
            #expect(commits == [road] && coordinator.status.uploadLimitMbps == 6.7)
            #expect(saved.wifiRules[0].uploadLimitMbps == 6.7 && saved.wifiRules[0].preset == .custom)
            #expect(saved.manualConfig == base.manualConfig && saved.wifiRules[1] == base.wifiRules[1])
        } else {
            #expect(commits.isEmpty && saved == base && coordinator.status.uploadLimitMbps == liveRate)
            #expect(await fixture.backend.calls == before)
        }
        await coordinator.shutdown()
    }

    @Test func interactiveStartupSharesOneLocationRequestBetweenFeatures() async throws {
        let fixture = try ShaperFixture()
        defer { fixture.remove() }
        let domain = "dev.ftop.tests.startup.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        fixture.monitor.permission = .notDetermined
        let dns = DNSWiFiRulesCoordinator(
            runtime: OfflineDNS(), wifi: fixture.source.observer(), store: DNSWiFiRulesStore(defaults: defaults), interaction: OfflineInteraction(),
            readWiFi: { .init(permission: $0) }, readDNS: { DNSState() })
        dns.start(interactive: true)
        await fixture.coordinator.start(interactive: true)
        await fixture.coordinator.start(interactive: true)
        try await eventually { fixture.monitor.requests == 1 }
        #expect(fixture.monitor.settings == 0)
        #expect(await fixture.backend.calls == [.status])
        dns.shutdown()
        await fixture.coordinator.shutdown()
    }

    @Test func startupChecksLocationWithoutOpeningSettings() async throws {
        for permission: DNSWiFiPermission in [.notDetermined, .denied, .restricted, .locationServicesDisabled] {
            let fixture = try ShaperFixture()
            defer { fixture.remove() }
            fixture.monitor.permission = permission
            await fixture.coordinator.start(interactive: true)
            fixture.coordinator.show()
            #expect(!fixture.view.hint.isEmpty && fixture.monitor.settings == 0)
            #expect(fixture.monitor.requests == (permission == .notDetermined ? 1 : 0))
            #expect(await fixture.backend.armModes.isEmpty)
            fixture.view.close()
            await fixture.coordinator.shutdown()
        }
    }

    @Test func hiddenLaunchAndItsNetworkHintsStayPassive() async throws {
        let fixture = try ShaperFixture(auto: true)
        defer { fixture.remove() }
        fixture.monitor.permission = .notDetermined
        await fixture.coordinator.start(interactive: false)
        fixture.monitor.permission = .authorized
        fixture.monitor.select("Road")
        try await Task.sleep(for: .milliseconds(30))
        #expect(fixture.monitor.requests == 0 && fixture.monitor.settings == 0)
        #expect(await fixture.backend.calls == [.status])
        #expect(fixture.coordinator.grantStatus == .ready && fixture.coordinator.status.configuredLimitMbps == 3.5)
        await fixture.coordinator.shutdown()
    }

    @Test func startupAndRoamWithNoUsableGrantNeverInvokeTheInstaller() async throws {
        for grant: UplinkShaperBiometricGrantStatus in [.notInstalled, .needsUpdate, .unavailable, .ready] {
            let fixture = try ShaperFixture(auto: true)
            defer { fixture.remove() }
            await fixture.backend.setGrant(grant)
            await fixture.backend.setBiometrics(grant != .ready)
            await fixture.coordinator.start(interactive: true)
            let before = await fixture.backend.grantReads
            fixture.monitor.select("Office")
            try await eventually { await fixture.backend.grantReads > before && !fixture.coordinator.isBusy }
            #expect(await fixture.backend.calls == [.status])
            #expect(fixture.coordinator.status.phase == .waiting && !fixture.coordinator.status.message.isEmpty)
            #expect(fixture.coordinator.status.configuredLimitMbps == 3.5)
            try await fixture.coordinator.save(fixture.coordinator.configuration)
            #expect(await fixture.backend.armModes == [false])
            await fixture.coordinator.shutdown()
        }
    }

    @Test func interactiveLaunchKeepsAnIdleBiometricSessionAndRearmsAfterDrop() async throws {
        let fixture = try ShaperFixture()
        defer { fixture.remove() }
        await fixture.backend.setGrant(.ready)
        let coordinator = fixture.coordinator
        await coordinator.start(interactive: true)
        #expect(await fixture.backend.calls == [.status, .arm(true)])
        #expect(await fixture.backend.armModes == [true])
        #expect(!coordinator.status.enabled && coordinator.status.phase == .off)
        #expect(fixture.monitor.starts == 1)
        try await coordinator.enable()
        try await coordinator.disable()
        try await coordinator.save(coordinator.configuration)
        #expect(await fixture.backend.armModes == [true])
        await fixture.backend.disconnect()
        fixture.monitor.select("Office")
        try await eventually { await fixture.backend.armModes == [true, true] && !coordinator.isBusy }
        #expect(!coordinator.status.enabled)
        await coordinator.shutdown()
        #expect(fixture.monitor.stops == 1)
    }

    @Test func cancelledStartupOnlyRetriesForANewKnownAssociation() async throws {
        let fixture = try ShaperFixture(auto: true)
        defer { fixture.remove() }
        await fixture.backend.failNextMutation(.authorizationCancelled)
        let coordinator = fixture.coordinator
        await coordinator.start(interactive: true)
        #expect(coordinator.status.phase == .authorizationCancelled)
        for name in ["Road", "<redacted>", "Road"] {
            let before = fixture.monitor.reads
            fixture.monitor.select(name)
            try await eventually { fixture.monitor.reads > before && !coordinator.isBusy }
        }
        #expect(await fixture.backend.armModes == [true])
        await fixture.backend.failNextMutation(.authorizationCancelled)
        fixture.monitor.select("Office")
        try await eventually { await fixture.backend.armModes.count == 2 && !coordinator.isBusy }
        #expect(coordinator.status.phase == .authorizationCancelled)
        await fixture.backend.setGrant(.needsUpdate)
        fixture.monitor.select("Road")
        try await eventually { coordinator.grantStatus == .needsUpdate && !coordinator.isBusy }
        #expect(await fixture.backend.armModes == [true, true])
        #expect(coordinator.status.phase == .waiting)
        await fixture.backend.setGrant(.ready)
        fixture.monitor.select("Road")
        try await eventually { coordinator.status.enabled && !coordinator.isBusy }
        #expect(await fixture.backend.armModes == [true, true, true])
        #expect(coordinator.status.autoTriggered && coordinator.status.matchedSSID == "Road")
        await coordinator.shutdown()
    }

    @Test func panelRatePreviewAndCommitWhileOffPersistWithoutEnabling() async throws {
        let fixture = try ShaperFixture()
        defer { fixture.remove() }
        let coordinator = fixture.coordinator
        var reported: [Double] = []
        coordinator.onStatus = { if let rate = $0.configuredLimitMbps { reported.append(rate) } }
        await coordinator.start()
        for rate in [Double.nan, .infinity, 0.199, 1000.1] {
            await #expect(throws: UplinkShaperValidationError.bandwidth) { try await coordinator.setRateFromPanel(rate, commit: true) }
        }
        try await coordinator.setRateFromPanel(10, preset: .fastHotspot, commit: false)
        #expect(reported.last == 10 && coordinator.status.configuredLimitMbps == 10 && coordinator.status.uploadLimitMbps == nil)
        #expect(try fixture.store.load() == .defaults)
        #expect(await fixture.backend.armModes.isEmpty)
        await fixture.backend.setGrant(.ready)
        try await coordinator.setRateFromPanel(10, preset: .fastHotspot, commit: true)
        let saved = try fixture.store.load()
        #expect(saved.manualConfig.uploadLimitMbps == 10 && saved.manualConfig.preset == .fastHotspot)
        #expect(await fixture.backend.armModes == [true])
        #expect(!coordinator.status.enabled && coordinator.status.configuredLimitMbps == 10)
        await coordinator.shutdown()
    }

    @Test func panelCommitWithStaleGrantSavesWithoutAuthentication() async throws {
        let fixture = try ShaperFixture()
        defer { fixture.remove() }
        await fixture.backend.setGrant(.needsUpdate)
        await fixture.coordinator.start(interactive: true)
        try await fixture.coordinator.setRateFromPanel(12.5, commit: true)
        #expect(try fixture.store.load().manualConfig.uploadLimitMbps == 12.5)
        #expect(await fixture.backend.calls == [.status])
        await fixture.coordinator.shutdown()
    }

    @Test func panelRateOnlyChangesMatchedRuleAndPersistsOnceCommitted() async throws {
        let fixture = try ShaperFixture(auto: true)
        defer { fixture.remove() }
        let coordinator = fixture.coordinator
        await coordinator.start(interactive: true)
        #expect(await fixture.backend.armModes == [true])
        #expect(coordinator.status.matchedSSID == "Road")
        try await coordinator.setRateFromPanel(5.2, commit: false)
        #expect(coordinator.status.configuredLimitMbps == 5.2 && coordinator.status.uploadLimitMbps == 5.2)
        #expect(try fixture.store.load().wifiRules[0].uploadLimitMbps == 3.5)
        try await coordinator.setRateFromPanel(5.2, commit: true)
        let saved = try fixture.store.load()
        #expect(saved.manualConfig.uploadLimitMbps == 3.5 && saved.wifiRules[0].uploadLimitMbps == 5.2)
        #expect(saved.wifiRules[0].preset == .custom)
        #expect(await fixture.backend.calls.filter { $0 == .rate(5.2) }.count == 1)
        try await coordinator.disable()
        #expect(coordinator.status.configuredLimitMbps == 3.5)
        await coordinator.shutdown()
    }

    @Test func panelCommitRecoversLostActiveSessionUsingBiometricsOnly() async throws {
        for automatic in [false, true] {
            let fixture = try ShaperFixture(auto: automatic)
            defer { fixture.remove() }
            let coordinator = fixture.coordinator
            await fixture.backend.setGrant(.ready)
            await coordinator.start(interactive: true)
            if !automatic { try await coordinator.enable() }
            await fixture.backend.disconnect()
            try await coordinator.setRateFromPanel(6.7, commit: true)
            #expect(coordinator.status.enabled && coordinator.status.autoTriggered == automatic)
            #expect(coordinator.status.configuredLimitMbps == 6.7 && coordinator.status.uploadLimitMbps == 6.7)
            #expect(await fixture.backend.armModes == [true, true])
            #expect(await fixture.backend.calls.last == .enable(6.7))
            let saved = try fixture.store.load()
            #expect((automatic ? saved.wifiRules[0].uploadLimitMbps : saved.manualConfig.uploadLimitMbps) == 6.7)
            await coordinator.shutdown()
        }
    }

    @Test func panelDragDoesNotPromptAndCancelledStartupStaysLatchedOnCommit() async throws {
        let fixture = try ShaperFixture()
        defer { fixture.remove() }
        let coordinator = fixture.coordinator
        await fixture.backend.setGrant(.ready)
        await fixture.backend.failNextMutation(.authorizationCancelled)
        await coordinator.start(interactive: true)
        try await coordinator.setRateFromPanel(4.5, commit: true)
        #expect(await fixture.backend.armModes == [true])
        try await coordinator.enable()
        await fixture.backend.disconnect()
        await #expect(throws: UplinkShaperError.inactive) { try await coordinator.setRateFromPanel(5, commit: false) }
        #expect(await fixture.backend.armModes == [true, false])
        try await coordinator.setRateFromPanel(5.6, commit: true)
        #expect(await fixture.backend.armModes == [true, false, true])
        #expect(coordinator.status.enabled && coordinator.status.configuredLimitMbps == 5.6)
        await coordinator.shutdown()
    }

    @Test func workerDropBetweenPreviewAndMouseUpIsRechecked() async throws {
        let fixture = try ShaperFixture(auto: true)
        defer { fixture.remove() }
        let coordinator = fixture.coordinator
        await coordinator.start(interactive: true)
        try await coordinator.setRateFromPanel(8, commit: false)
        await fixture.backend.disconnect()
        try await coordinator.setRateFromPanel(8, commit: true)
        #expect(await fixture.backend.armModes == [true, true])
        #expect(await fixture.backend.calls.last == .enable(8))
        #expect(coordinator.status.enabled && coordinator.status.matchedSSID == "Road")
        #expect(try fixture.store.load().wifiRules[0].uploadLimitMbps == 8)
        await coordinator.shutdown()
    }

    @Test func lostWorkerCannotInstallOnCommitOrRestartAStaleSSID() async throws {
        for needsUpdate in [false, true] {
            let fixture = try ShaperFixture(auto: true)
            defer { fixture.remove() }
            let coordinator = fixture.coordinator
            await coordinator.start(interactive: true)
            await fixture.backend.disconnect()
            fixture.monitor.name = "Office"
            if needsUpdate {
                await fixture.backend.setGrant(.needsUpdate)
                await #expect(throws: UplinkShaperError.grantUnavailable) { try await coordinator.setRateFromPanel(4.1, commit: true) }
                #expect(await fixture.backend.armModes == [true])
            } else {
                try await coordinator.setRateFromPanel(4.1, commit: true)
                #expect(await fixture.backend.armModes == [true, true])
            }
            #expect(!coordinator.status.enabled && coordinator.status.configuredLimitMbps == 3.5)
            #expect(try fixture.store.load().wifiRules[0].uploadLimitMbps == 4.1)
            #expect(await !fixture.backend.calls.contains(.enable(4.1)))
            await coordinator.shutdown()
        }
    }

    @Test func corruptSettingsRemainUntouchedOnPanelCommit() async throws {
        let fixture = try ShaperFixture()
        defer { fixture.remove() }
        let data = Data("damaged".utf8)
        try data.write(to: fixture.url)
        await fixture.backend.setGrant(.ready)
        await fixture.coordinator.start(interactive: true)
        try await fixture.coordinator.setRateFromPanel(7.1, commit: true)
        #expect(try Data(contentsOf: fixture.url) == data)
        #expect(await fixture.backend.calls == [.status])
        await fixture.coordinator.shutdown()
    }

    @Test func cancellationFollowsTheAccessPointEvenWithoutAutomaticRules() async throws {
        let fixture = try ShaperFixture()
        defer { fixture.remove() }
        await fixture.backend.setGrant(.ready)
        await fixture.backend.failNextMutation(.authorizationCancelled)
        await fixture.coordinator.start(interactive: true)
        fixture.monitor.bssid = nil
        fixture.monitor.select("Road")
        try await eventually { fixture.monitor.reads >= 2 && !fixture.coordinator.isBusy }
        #expect(await fixture.backend.armModes == [true])
        fixture.monitor.bssid = "different-ap"
        for _ in 0..<5 { fixture.monitor.select("Road") }
        try await eventually { await fixture.backend.armModes == [true, true] && !fixture.coordinator.isBusy }
        #expect(!fixture.coordinator.status.enabled && fixture.coordinator.status.phase == .off)
        await fixture.coordinator.shutdown()
    }

    @Test func stalePanelEditsCannotRetargetAnAlreadyCompletedRoam() async throws {
        let fixture = try ShaperFixture(auto: true)
        defer { fixture.remove() }
        var base = try fixture.store.load()
        base.manualConfig.uploadLimitMbps = 2
        base.wifiRules.append(.init(ssid: "Office", uploadLimitMbps: 10))
        try fixture.store.save(base)
        let coordinator = fixture.coordinator
        await coordinator.start(interactive: true)
        let road = coordinator.currentRateTarget
        try await coordinator.setRateFromPanel(4.4, commit: false, target: road)
        #expect(coordinator.configuration == base)
        fixture.monitor.select("Office")
        try await eventually { coordinator.currentRateTarget == .wifiRule("Office") && !coordinator.isBusy }
        let before = await fixture.backend.calls
        for target in [road, .manual, .wifiRule("office")] {
            try await coordinator.setRateFromPanel(6.7, commit: false, target: target)
            try await coordinator.setRateFromPanel(6.7, commit: true, target: target)
        }
        #expect(await fixture.backend.calls == before)
        #expect(coordinator.configuration == base)
        #expect(try fixture.store.load() == base)
        #expect(coordinator.status.uploadLimitMbps == 10 && coordinator.status.configuredLimitMbps == 10)
        fixture.monitor.select("Road")
        try await eventually { coordinator.currentRateTarget == road && !coordinator.isBusy }
        #expect(coordinator.status.configuredLimitMbps == 3.5 && coordinator.status.uploadLimitMbps == 3.5)
        await coordinator.shutdown()
    }

    @Test func transientRateDoesNotLeakIntoAnotherSaveAndClearsOnFailureOrStop() async throws {
        let fixture = try ShaperFixture(auto: true)
        defer { fixture.remove() }
        let coordinator = fixture.coordinator
        await coordinator.start(interactive: true)
        let road = coordinator.currentRateTarget
        try await coordinator.setRateFromPanel(4.4, commit: false, target: road)
        var draft = coordinator.configuration
        draft.manualConfig.uploadLimitMbps = 2
        try await coordinator.save(draft)
        #expect(try fixture.store.load().wifiRules[0].uploadLimitMbps == 3.5)
        #expect(coordinator.status.configuredLimitMbps == 3.5 && coordinator.status.uploadLimitMbps == 3.5)
        try await coordinator.setRateFromPanel(4.4, commit: false, target: road)
        await fixture.backend.failNextMutation(.worker("rejected"))
        await #expect(throws: UplinkShaperError.worker("rejected")) {
            try await coordinator.setRateFromPanel(6.7, commit: true, target: road)
        }
        #expect(coordinator.status.configuredLimitMbps == 3.5 && coordinator.configuration == draft)
        try await coordinator.setRateFromPanel(5.4, commit: false, target: road)
        try await coordinator.disable()
        #expect(coordinator.currentRateTarget == .manual && coordinator.status.configuredLimitMbps == 2)
        try await coordinator.setRateFromPanel(9.4, commit: false, target: .manual)
        #expect(coordinator.status.configuredLimitMbps == 9.4 && coordinator.configuration == draft)
        try await coordinator.revokeBiometricGrant()
        #expect(coordinator.status.configuredLimitMbps == 2)
        draft.autoRulesEnabled = false
        #expect(try fixture.store.load() == draft)
        await coordinator.shutdown()
    }

    @Test func interruptedRuleKeepsItsTargetOnlyUntilAConfirmedRoam() async throws {
        let fixture = try ShaperFixture(auto: true)
        defer { fixture.remove() }
        let coordinator = fixture.coordinator
        await coordinator.start(interactive: true)
        let road = coordinator.currentRateTarget
        await fixture.backend.disconnect()
        await #expect(throws: UplinkShaperError.inactive) {
            try await coordinator.setRateFromPanel(4.4, commit: false, target: road)
        }
        #expect(coordinator.currentRateTarget == road && coordinator.status.configuredLimitMbps == 3.5)
        fixture.monitor.select("Other")
        try await eventually { coordinator.currentRateTarget == .manual && !coordinator.isBusy }
        try await coordinator.setRateFromPanel(6.7, commit: true, target: road)
        #expect(try fixture.store.load().wifiRules[0].uploadLimitMbps == 3.5)
        #expect(coordinator.status.configuredLimitMbps == 3.5 && !coordinator.status.enabled)
        await coordinator.shutdown()
    }

    @Test func defaultLaunchAndStaleJournalArePassiveUntilExplicitSave() async throws {
        let fixture = try ShaperFixture()
        defer { fixture.remove() }
        await fixture.backend.setStatus(.init(phase: .unavailable))
        await fixture.coordinator.start()
        #expect(await fixture.backend.calls == [.status])
        #expect(fixture.coordinator.status.phase == .unavailable)
        #expect(!fixture.coordinator.status.message.isEmpty)
        #expect(fixture.monitor.starts == 0)
        try await fixture.coordinator.save(.defaults)
        #expect(await fixture.backend.calls == [.status, .reconcile])
        #expect(fixture.coordinator.status.phase == .off)
        await fixture.coordinator.shutdown()
    }

    @Test func badSettingsSurviveStartupAndPanelReads() async throws {
        let fixture = try ShaperFixture()
        defer { fixture.remove() }
        let data = Data("unreadable".utf8)
        try data.write(to: fixture.url)
        await fixture.coordinator.start()
        fixture.coordinator.show()
        try await Task.sleep(for: .milliseconds(40))
        #expect(fixture.coordinator.status.phase == .blocked)
        #expect(try Data(contentsOf: fixture.url) == data)
        #expect(await fixture.backend.calls == [.status])
        fixture.view.close()
        await fixture.coordinator.shutdown()
    }

    @Test func badgeUsesSavedAndCurrentSettingsAndIgnoresRepeatedClicksWhileBusy() async throws {
        let fixture = try ShaperFixture()
        defer { fixture.remove() }
        let coordinator = fixture.coordinator
        try fixture.store.save(.init(manualConfig: .init(uploadLimitMbps: 4.7, preset: .custom)))
        await coordinator.start()
        coordinator.show()
        fixture.view.isBusy = true
        coordinator.toggleFromBadge()
        fixture.view.close()
        fixture.view.isBusy = false
        #expect(!coordinator.isBusy && !coordinator.status.enabled)
        await fixture.backend.holdNextEnable()
        coordinator.toggleFromBadge()
        #expect(coordinator.isBusy)
        coordinator.toggleFromBadge()
        try await eventually { await fixture.backend.enablePending }
        coordinator.toggleFromBadge()
        await fixture.backend.releaseEnable()
        try await eventually { !coordinator.isBusy }
        #expect(coordinator.status.enabled && coordinator.status.uploadLimitMbps == 4.7)
        #expect(coordinator.status.activeInterface == "en0")
        #expect(coordinator.appliedConfig?.interface == "auto")
        try await coordinator.updateBandwidth(10, preset: .fastHotspot)
        #expect(coordinator.status.uploadLimitMbps == 10)
        try await coordinator.updateBandwidth(6.1)
        #expect(coordinator.appliedConfig?.uploadLimitMbps == 6.1)
        var desired = coordinator.configuration
        desired.manualConfig.uploadLimitMbps = 7.5
        try await coordinator.save(desired)
        #expect(try fixture.store.load() == desired)
        coordinator.toggleFromBadge()
        coordinator.toggleFromBadge()
        try await eventually { !coordinator.isBusy }
        #expect(!coordinator.status.enabled)
        coordinator.toggleFromBadge()
        try await eventually { !coordinator.isBusy }
        #expect(coordinator.status.enabled && coordinator.status.uploadLimitMbps == 7.5)
        await coordinator.shutdown()
        await coordinator.shutdown()
        #expect(await fixture.backend.calls == [.status, .enable(4.7), .rate(10), .rate(6.1), .rate(7.5), .disable, .enable(7.5), .shutdown])
    }

    @Test func currentNetworkNameIsExactAndChecksAccessWithoutPrompting() async throws {
        let fixture = try ShaperFixture()
        defer { fixture.remove() }
        let coordinator = fixture.coordinator
        await coordinator.start()
        coordinator.show()
        let read = try #require(fixture.view.onReadCurrentSSID)
        fixture.monitor.name = " Road Wi-Fi "
        #expect(try await read() == " Road Wi-Fi ")
        for name: String? in [nil, "<redacted>", "", " \t ", "Bad\nWi-Fi"] {
            fixture.monitor.name = name
            do {
                _ = try await read()
                Issue.record("An unidentified SSID was returned")
            } catch {
                #expect(error.localizedDescription.contains("No identifiable") || error.localizedDescription.contains("当前未连接"))
            }
        }
        let beforeDenial = fixture.monitor.reads
        for permission: DNSWiFiPermission in [.denied, .locationServicesDisabled, .notDetermined, .restricted] {
            fixture.monitor.permission = permission
            do {
                _ = try await coordinator.readCurrentSSID()
                Issue.record("A denied lookup should present Wi-Fi access guidance")
            } catch {
                #expect(error.localizedDescription == fixture.view.hint)
                #expect(fixture.view.hint.contains("Wi-Fi Access") || fixture.view.hint.contains("Wi-Fi 权限"))
            }
        }
        #expect(fixture.monitor.reads == beforeDenial)
        #expect(fixture.monitor.requests == 0 && fixture.monitor.settings == 0)
        #expect(!coordinator.configuration.autoRulesEnabled)
        fixture.view.close()
        await coordinator.shutdown()
    }

    @Test func grantIsReadOnLaunchOpenAndMutationButNeverByStatsPolling() async throws {
        let fixture = try ShaperFixture()
        defer { fixture.remove() }
        let coordinator = fixture.coordinator
        await coordinator.start()
        #expect(coordinator.grantStatus == .notInstalled)
        #expect(await fixture.backend.grantReads == 1)
        await fixture.backend.setGrant(.needsUpdate)
        coordinator.show()
        try await eventually { fixture.view.grantStatus == .needsUpdate }
        try await eventually { await fixture.backend.reads >= 4 }
        #expect(await fixture.backend.grantReads == 2)
        await fixture.backend.setGrant(.ready)
        try await coordinator.enable()
        #expect(coordinator.grantStatus == .ready && fixture.view.grantStatus == .ready)
        #expect(await fixture.backend.grantReads == 3)
        await fixture.backend.setGrant(.unavailable)
        try await coordinator.disable()
        #expect(fixture.view.grantStatus == .unavailable)
        #expect(await fixture.backend.grantReads == 4)
        fixture.view.close()
        await coordinator.shutdown()
    }

    @Test func revocationDisarmsAndRefreshesBothStatesEvenWhenCancelled() async throws {
        for failure: UplinkShaperError? in [nil, .authorizationCancelled, .grantUnavailable] {
            let fixture = try ShaperFixture(auto: true)
            defer { fixture.remove() }
            let coordinator = fixture.coordinator
            await fixture.backend.setGrant(.ready)
            await coordinator.start(interactive: true)
            #expect(coordinator.status.autoTriggered)
            let original = try fixture.store.load()
            try await coordinator.updateBandwidth(5.1)
            coordinator.show()
            try await eventually { await fixture.backend.reads >= 2 }
            let before = await fixture.backend.grantReads
            if let failure { await fixture.backend.failNextMutation(failure) }
            let revoke = try #require(fixture.view.onRevokeBiometricGrant)
            do {
                try await revoke()
                #expect(failure == nil)
            } catch {
                #expect((error as? UplinkShaperError) == failure)
            }
            let saved = try fixture.store.load()
            #expect(!saved.autoRulesEnabled && !coordinator.configuration.autoRulesEnabled)
            #expect(saved.wifiRules == original.wifiRules)
            #expect(!coordinator.status.enabled && coordinator.appliedConfig == nil)
            #expect(!coordinator.status.autoTriggered && coordinator.status.matchedSSID == nil)
            #expect(coordinator.grantStatus == (failure == nil ? .notInstalled : .ready))
            #expect(fixture.view.grantStatus == coordinator.grantStatus)
            #expect(await fixture.backend.grantReads == before + 1)
            #expect(await fixture.backend.calls.filter { $0 != .status }.last == .revoke)
            let expected: UplinkShaperStatus.Phase = failure == nil ? .off : failure == .authorizationCancelled ? .authorizationCancelled : .blocked
            #expect(coordinator.status.phase == expected)
            if failure == .authorizationCancelled {
                #expect(coordinator.status.message.contains("remain off") || coordinator.status.message.contains("保持关闭"))
            }
            fixture.monitor.onChange?()
            try await Task.sleep(for: .milliseconds(25))
            #expect(await fixture.backend.calls.filter { $0 == .arm(true) }.count == 1)
            #expect(await fixture.backend.calls.filter { $0 == .revoke }.count == 1)
            fixture.view.close()
            await coordinator.shutdown()
        }
    }

    @Test func grantErrorsSuppressAutomaticRetriesUntilExplicitAction() async throws {
        for failure: UplinkShaperError in [.invalidGrantRule, .grantUnavailable] {
            let fixture = try ShaperFixture(auto: true)
            defer { fixture.remove() }
            let coordinator = fixture.coordinator
            await fixture.backend.failNextMutation(failure)
            await coordinator.start(interactive: true)
            #expect(coordinator.status.phase == .blocked)
            #expect(!coordinator.status.message.isEmpty)
            fixture.monitor.onChange?()
            try await Task.sleep(for: .milliseconds(25))
            #expect(await fixture.backend.calls.filter { $0 == .arm(true) }.count == 1)
            try await coordinator.save(coordinator.configuration)
            #expect(coordinator.status.enabled && coordinator.status.autoTriggered)
            await coordinator.shutdown()
        }
    }

    @Test func autoSessionKeepsSSIDAcrossPollAndRateChangeThenStopsOnDisconnect() async throws {
        let fixture = try ShaperFixture(auto: true)
        defer { fixture.remove() }
        let coordinator = fixture.coordinator
        await coordinator.start(interactive: true)
        #expect(await fixture.backend.calls == [.status, .arm(true), .enable(3.5)])
        coordinator.show()
        try await eventually { await fixture.backend.reads >= 3 }
        #expect(coordinator.status.matchedSSID == "Road")
        #expect(coordinator.status.autoTriggered)
        try await coordinator.updateBandwidth(10, preset: .fastHotspot)
        #expect(coordinator.appliedConfig?.interface == "auto")
        #expect(coordinator.status.matchedSSID == "Road")
        #expect(coordinator.status.autoTriggered)
        fixture.view.close()
        fixture.monitor.onChange?()
        try await eventually { fixture.monitor.reads >= 3 && !coordinator.isBusy }
        #expect(coordinator.status.uploadLimitMbps == 10)
        fixture.monitor.select("road")
        try await eventually { coordinator.status.phase == .waiting }
        #expect(!coordinator.status.autoTriggered && coordinator.status.matchedSSID == nil)
        fixture.monitor.select("Road")
        // The reconnect publishes enabled before its final asynchronous grant refresh.
        try await eventually { coordinator.status.enabled && !coordinator.isBusy }
        try await coordinator.save(.defaults)
        #expect(coordinator.status.phase == .off)
        #expect(await fixture.backend.calls.last == .disable)
        #expect(fixture.monitor.stops == 0)
        await coordinator.shutdown()
        #expect(fixture.monitor.stops == 1)
    }

    @Test func manualStopSuppressesThatAssociationUntilReconnect() async throws {
        let fixture = try ShaperFixture(auto: true)
        defer { fixture.remove() }
        let coordinator = fixture.coordinator
        await coordinator.start(interactive: true)
        try await coordinator.disable()
        #expect(coordinator.status.phase == .off)
        for _ in 0..<6 { fixture.monitor.onChange?() }
        try await eventually { fixture.monitor.reads >= 3 && !coordinator.isBusy }
        #expect(!coordinator.status.enabled)
        #expect(await fixture.backend.calls.filter { $0 != .status } == [.arm(true), .enable(3.5), .disable])
        fixture.monitor.select(nil)
        try await eventually { fixture.monitor.reads >= 4 && !coordinator.isBusy }
        fixture.monitor.select("Road")
        try await eventually { coordinator.status.enabled && !coordinator.isBusy }
        try await coordinator.disable()
        try await coordinator.enable()
        #expect(coordinator.status.enabled && !coordinator.status.autoTriggered)
        fixture.monitor.select(nil)
        try await eventually { fixture.monitor.reads >= 6 && !coordinator.isBusy }
        #expect(coordinator.status.enabled)
        try await coordinator.save(.defaults)
        #expect(coordinator.status.enabled)
        await coordinator.shutdown()
        #expect(await fixture.backend.calls.last == .shutdown)
    }

    @Test func cancellationIsLatchedUntilAnExplicitRetryEvenAcrossPollingAndEvents() async throws {
        let fixture = try ShaperFixture(auto: true)
        defer { fixture.remove() }
        let coordinator = fixture.coordinator
        await fixture.backend.failNextMutation(.authorizationCancelled)
        await coordinator.start(interactive: true)
        #expect(coordinator.status.phase == .authorizationCancelled)
        coordinator.show()
        for _ in 0..<4 { fixture.monitor.onChange?() }
        try await eventually { await fixture.backend.reads >= 3 }
        #expect(coordinator.status.phase == .authorizationCancelled)
        #expect(await fixture.backend.calls.filter { $0 != .status } == [.arm(true)])
        fixture.view.close()
        try await coordinator.save(coordinator.configuration)
        #expect(coordinator.status.phase == .active)
        #expect(coordinator.status.autoTriggered)
        await coordinator.shutdown()
    }

    @Test func statsOnlyWhileShownAndAccessActionIsExplicit() async throws {
        let fixture = try ShaperFixture()
        defer { fixture.remove() }
        fixture.monitor.permission = .locationServicesDisabled
        let coordinator = fixture.coordinator
        await coordinator.start()
        try await Task.sleep(for: .milliseconds(40))
        #expect(await fixture.backend.reads == 1)
        coordinator.show()
        coordinator.show()
        try await eventually { await fixture.backend.reads >= 3 }
        #expect(!fixture.view.hint.isEmpty && fixture.monitor.settings == 0)
        try await fixture.view.onRequestWiFiAccess?()
        #expect(fixture.monitor.settings == 1 && fixture.monitor.requests == 0)
        fixture.monitor.permission = .notDetermined
        try await fixture.view.onRequestWiFiAccess?()
        #expect(fixture.monitor.requests == 1)
        fixture.view.close()
        let stoppedAt = await fixture.backend.reads
        try await Task.sleep(for: .milliseconds(50))
        #expect(await fixture.backend.reads == stoppedAt)
        #expect(fixture.monitor.stops == 1)
        await coordinator.shutdown()
    }

    @Test func failedSaveDoesNotAdvanceTheAppliedConfigOrReplaceSavedRules() async throws {
        let fixture = try ShaperFixture(auto: true)
        defer { fixture.remove() }
        let coordinator = fixture.coordinator
        await coordinator.start(interactive: true)
        let original = coordinator.configuration
        var draft = original
        draft.wifiRules[0].uploadLimitMbps = 7
        await fixture.backend.failNextMutation(.worker("rejected"))
        await #expect(throws: UplinkShaperError.worker("rejected")) { try await coordinator.save(draft) }
        #expect(coordinator.status.phase == .blocked)
        #expect(coordinator.status.matchedSSID == "Road")
        #expect(coordinator.appliedConfig?.uploadLimitMbps == 3.5)
        #expect(try fixture.store.load() == original)
        try await coordinator.save(draft)
        #expect(coordinator.appliedConfig?.uploadLimitMbps == 7)
        #expect(try fixture.store.load() == draft)
        await coordinator.shutdown()
    }

    @Test func dnsAndShaperShareEventsUntilTheLastConsumerStops() async throws {
        let fixture = try ShaperFixture(auto: true)
        defer { fixture.remove() }
        let domain = "dev.ftop.tests.shaper.\(UUID())"
        let defaults = try #require(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let store = DNSWiFiRulesStore(defaults: defaults)
        try store.save(.init(enabled: true))
        let dns = DNSWiFiRulesCoordinator(
            runtime: OfflineDNS(), wifi: fixture.source.observer(), store: store, interaction: OfflineInteraction(),
            readWiFi: { .init(permission: $0) }, readDNS: { DNSState() }, debounce: .zero)
        let coordinator = fixture.coordinator
        dns.start()
        await coordinator.start(interactive: true)
        try await eventually { !dns.isBusy }
        #expect(fixture.monitor.starts == 1 && coordinator.status.enabled)
        fixture.monitor.permission = .denied
        fixture.monitor.onChange?()
        try await eventually { dns.status.phase == .needsWiFiAccess && !coordinator.status.enabled }
        dns.shutdown()
        #expect(fixture.monitor.stops == 0)
        fixture.monitor.permission = .authorized
        fixture.monitor.select("Road")
        try await eventually { coordinator.status.enabled }
        await coordinator.shutdown()
        #expect(fixture.monitor.stops == 1)
    }

    private func eventually(_ test: @MainActor () async -> Bool) async throws {
        for _ in 0..<500 {
            if await test() { return }
            try await Task.sleep(for: .milliseconds(2))
        }
        _ = try #require(await test())
    }
}

@MainActor
private final class ShaperFixture {
    let monitor = ShaperMonitor()
    let backend: ShaperBackend
    let view = OfflinePanel()
    let source: WiFiEventSource
    let url = FileManager.default.temporaryDirectory.appending(path: "ftop-shaper-\(UUID()).json")
    let store: UplinkShaperStore
    let coordinator: UplinkShaperCoordinator

    init(auto: Bool = false) throws {
        backend = ShaperBackend(grant: auto ? .ready : .notInstalled)
        store = UplinkShaperStore(url: url)
        if auto { try store.save(.init(autoRulesEnabled: true, wifiRules: [.init(ssid: "Road")])) }
        source = WiFiEventSource(monitor)
        coordinator = UplinkShaperCoordinator(
            backend: backend, store: store, wifi: source.observer(),
            readWiFi: { [monitor] permission in await monitor.read(permission) }, debounce: .milliseconds(2),
            pollInterval: .milliseconds(10), makePanel: { [view] in view })
    }

    func remove() { try? FileManager.default.removeItem(at: url) }
}

private actor ShaperBackend: UplinkShaperBackend {
    enum Call: Equatable { case status, arm(Bool), enable(Double), rate(Double), disable, reconcile, revoke, shutdown }
    private var current = UplinkShaperStatus()
    private var armed = false
    private var failure: UplinkShaperError?
    private(set) var calls: [Call] = []
    var reads: Int { calls.filter { $0 == .status }.count }
    func setStatus(_ status: UplinkShaperStatus) { current = status }
    func failNextMutation(_ error: UplinkShaperError) { failure = error }
    private var grant: UplinkShaperBiometricGrantStatus
    private var biometricHardware = true
    private(set) var armModes: [Bool] = []
    init(grant: UplinkShaperBiometricGrantStatus) { self.grant = grant }
    var canAutoAuthenticateWithBiometrics: Bool { get async { grant == .ready && biometricHardware } }
    func setBiometrics(_ available: Bool) { biometricHardware = available }
    func disconnect() {
        armed = false
        current = .init()
    }
    private(set) var grantReads = 0
    func setGrant(_ value: UplinkShaperBiometricGrantStatus) { grant = value }
    func biometricGrantStatus() -> UplinkShaperBiometricGrantStatus {
        grantReads += 1
        return grant
    }
    func revokeBiometricGrant() throws {
        armed = false
        current = .init()
        try record(.revoke)
        grant = .notInstalled
    }
    private func record(_ call: Call) throws {
        calls.append(call)
        if let failure {
            self.failure = nil
            throw failure
        }
    }
    private var dropPending = false
    func dropOnNextPoll() { dropPending = true }
    func status() throws -> UplinkShaperStatus {
        calls.append(.status)
        if dropPending {
            dropPending = false
            disconnect()
            throw UplinkShaperError.transport
        }
        return current
    }
    func setArmed(_ armed: Bool, biometricsOnly: Bool) throws -> UplinkShaperStatus {
        if armed { armModes.append(biometricsOnly) }
        try record(.arm(armed))
        self.armed = armed
        if !current.enabled { current = .init(phase: armed ? .waiting : .off) }
        return current
    }
    private var hold = false
    private var continuation: CheckedContinuation<Void, Never>?
    var enablePending: Bool { continuation != nil }
    func holdNextEnable() { hold = true }
    func releaseEnable() {
        continuation?.resume()
        continuation = nil
    }
    func enable(_ config: UplinkShaperConfig) async throws -> UplinkShaperStatus {
        try record(.enable(config.uploadLimitMbps))
        if hold {
            hold = false
            await withCheckedContinuation { continuation = $0 }
        }
        current = .init(enabled: true, activeInterface: "en0", uploadLimitMbps: config.uploadLimitMbps, phase: .active)
        return current
    }
    func updateBandwidth(_ rate: Double) throws -> UplinkShaperStatus {
        try record(.rate(rate))
        guard current.enabled else { throw UplinkShaperError.inactive }
        current.uploadLimitMbps = rate
        return current
    }
    func disable() throws -> UplinkShaperStatus {
        try record(.disable)
        current = .init(phase: armed ? .waiting : .off)
        return current
    }
    func reconcile() throws -> UplinkShaperStatus {
        try record(.reconcile)
        current = .init()
        return current
    }
    func shutdown() { calls.append(.shutdown) }
}

@MainActor
private final class ShaperMonitor: DNSWiFiRulesMonitoring {
    var permission = DNSWiFiPermission.authorized
    var onChange: (() -> Void)?
    var starts = 0
    var stops = 0
    var reads = 0
    var requests = 0
    var settings = 0
    var name: String? = "Road"
    var bssid: String? = "ap"
    func start() { starts += 1 }
    func stop() { stops += 1 }
    func requestAccess() { requests += 1 }
    func checkPermission() async -> DNSWiFiPermission { permission }
    func openLocationSettings() async -> Bool { settings += 1; return true }
    func select(_ name: String?) { self.name = name; onChange?() }
    func read(_ permission: DNSWiFiPermission) -> DNSWiFiReading {
        reads += 1
        return .init(ssid: name, bssid: bssid, interfaceName: "en0", connected: name != nil, permission: permission)
    }
}

@MainActor
private final class OfflinePanel: ShaperPresenting {
    var isShown = false
    var isBusy = false
    var hint = ""
    var onSaveConfiguration: (@MainActor (UplinkShaperConfiguration) async throws -> UplinkShaperConfiguration)?
    var onToggle: (@MainActor (UplinkShaperConfig?) async throws -> Void)?
    var onBandwidth: (@MainActor (Double, UplinkShaperPreset) async throws -> Void)?
    var onRequestWiFiAccess: (@MainActor () async throws -> Void)?
    var grantStatus = UplinkShaperBiometricGrantStatus.unavailable
    var onReadCurrentSSID: (@MainActor () async throws -> String)?
    var onRevokeBiometricGrant: (@MainActor () async throws -> Void)?
    var onClosed: (() -> Void)?
    func present(
        configuration: UplinkShaperConfiguration, status: UplinkShaperStatus, grantStatus: UplinkShaperBiometricGrantStatus, accessHint: String, palette: PaletteID,
        busy: Bool
    ) {
        isShown = true
        self.grantStatus = grantStatus
        hint = accessHint
    }
    func refresh(
        configuration: UplinkShaperConfiguration, status: UplinkShaperStatus, grantStatus: UplinkShaperBiometricGrantStatus, accessHint: String, palette: PaletteID,
        busy: Bool
    ) {
        self.grantStatus = grantStatus
        hint = accessHint
    }
    func close() { isShown = false; onClosed?() }
}

@MainActor
private final class OfflineInteraction: DNSAuthorizationInteractionMonitoring {
    let snapshot = DNSAuthorizationInteractionSnapshot(canAuthorize: false, generation: 1)
    var onChange: (() -> Void)?
    func start() {}
    func stop() {}
    func refresh() {}
    func confirmUserInteraction() {}
}

private struct OfflineDNS: DNSWiFiRulesRunning {
    func requestStop() {}
    func operationRevision() -> UInt64 { 0 }
    func hasAuthorizedSession() async -> Bool { false }
    func authorize(expectedRevision: UInt64?) async throws { throw CancellationError() }
    func pause() async {}
    func observation() async throws -> DNSWiFiRulesObservation { throw CancellationError() }
    func observation(confirming target: DNSEditTarget) async throws -> DNSWiFiRulesObservation { throw CancellationError() }
    func apply(mode: DNSManualMode, expectedSSID: String, permission: DNSWiFiPermission, expected: DNSWiFiRulesObservation) async throws -> DNSWriteResult {
        throw CancellationError()
    }
}
