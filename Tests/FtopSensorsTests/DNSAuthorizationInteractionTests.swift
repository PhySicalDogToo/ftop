import Testing

@testable import FtopSensors

@Suite struct DNSAuthorizationInteractionTests {
    private let foreground = DNSAuthorizationInteractionReading(
        sessionReady: true, displayReady: true, applicationActive: true)
    private let background = DNSAuthorizationInteractionReading(
        sessionReady: true, displayReady: true, applicationActive: false)

    @Test func startupNeedsForegroundOrFreshInteraction() {
        var state = DNSAuthorizationInteractionState()
        state.update(.start, reading: background)
        #expect(!state.snapshot.canAuthorize && state.snapshot.generation == 0)
        state.update(.refresh, reading: foreground)
        #expect(!state.snapshot.canAuthorize)
        state.update(.userInteraction, reading: background)
        #expect(state.snapshot.canAuthorize && state.snapshot.generation == 1)
    }

    @Test func darkWakeAndALitLockScreenDoNotPermitAuthorization() {
        var state = DNSAuthorizationInteractionState()
        state.update(.start, reading: foreground)
        #expect(state.snapshot.canAuthorize)
        // Negative events suppress authorization even before native reads catch up.
        state.update(.willSleep, reading: foreground)
        #expect(!state.snapshot.canAuthorize)
        let dark = DNSAuthorizationInteractionReading(
            sessionReady: true, displayReady: false, applicationActive: false)
        state.update(.didWake, reading: dark)
        state.update(.refresh, reading: dark)
        #expect(!state.snapshot.canAuthorize && state.snapshot.generation == 1)
        state.update(.screensDidWake, reading: foreground)
        state.update(.refresh, reading: foreground)
        #expect(!state.snapshot.canAuthorize)
        state.update(.unlocked, reading: background)
        #expect(state.snapshot.canAuthorize && state.snapshot.generation == 2)
    }

    @Test func screenSleepDiscardsOldInteractionEvidence() {
        var state = DNSAuthorizationInteractionState()
        state.update(.start, reading: foreground)
        state.update(.screensDidSleep, reading: foreground)
        state.update(.screensDidWake, reading: foreground)
        state.update(.refresh, reading: foreground)
        #expect(!state.snapshot.canAuthorize)
        state.update(.applicationActive, reading: foreground)
        #expect(state.snapshot.canAuthorize && state.snapshot.generation == 2)
    }

    @Test func knownLockRejectsActivationAndOtherAutomaticPositiveHints() {
        for recovery in [DNSAuthorizationInteractionEvent.unlocked, .userInteraction] {
            var state = DNSAuthorizationInteractionState()
            state.update(.start, reading: foreground)
            state.update(.locked, reading: foreground)
            // App activation can be delayed or unrelated to an unlock. Public
            // session/display readings may remain ready on a lit lock screen.
            for _ in 0..<3 {
                for event in [
                    DNSAuthorizationInteractionEvent.applicationActive,
                    .screensDidWake, .sessionActive, .didWake, .refresh,
                ] {
                    state.update(event, reading: foreground)
                    #expect(!state.snapshot.canAuthorize && state.snapshot.generation == 1)
                }
            }
            state.update(recovery, reading: foreground)
            #expect(state.snapshot.canAuthorize && state.snapshot.generation == 2)
        }
    }

    @Test func inactiveSessionNeedsFreshInteractionAfterBecomingActive() {
        var state = DNSAuthorizationInteractionState()
        state.update(.start, reading: foreground)
        state.update(.sessionInactive, reading: foreground)
        #expect(!state.snapshot.canAuthorize)
        state.update(.sessionActive, reading: foreground)
        #expect(!state.snapshot.canAuthorize)
        state.update(.applicationActive, reading: background)
        #expect(state.snapshot.canAuthorize)
        let unavailable = DNSAuthorizationInteractionReading(
            sessionReady: false, displayReady: true, applicationActive: true)
        state.update(.refresh, reading: unavailable)
        state.update(.refresh, reading: foreground)
        #expect(!state.snapshot.canAuthorize)
    }

    @Test func duplicateUnlockAndActivationEventsStayInOneEpisode() {
        var state = DNSAuthorizationInteractionState()
        state.update(.start, reading: foreground)
        for _ in 0..<4 {
            state.update(.unlocked, reading: foreground)
            state.update(.applicationActive, reading: foreground)
            state.update(.refresh, reading: foreground)
            state.update(.userInteraction, reading: foreground)
        }
        #expect(state.snapshot.canAuthorize && state.snapshot.generation == 1)
    }

    @Test func unlockStillRequiresAReadyDisplayAndSession() {
        var state = DNSAuthorizationInteractionState()
        state.update(.start, reading: background)
        let dark = DNSAuthorizationInteractionReading(
            sessionReady: true, displayReady: false, applicationActive: false)
        state.update(.unlocked, reading: dark)
        #expect(!state.snapshot.canAuthorize)
        // A real unlock can precede display publication; the later native read
        // completes that evidence instead of requiring a second unlock callback.
        state.update(.refresh, reading: background)
        #expect(state.snapshot.canAuthorize && state.snapshot.generation == 1)
        let noSession = DNSAuthorizationInteractionReading(
            sessionReady: false, displayReady: true, applicationActive: true)
        state.update(.userInteraction, reading: noSession)
        #expect(!state.snapshot.canAuthorize)
        state.update(.refresh, reading: foreground)
        #expect(!state.snapshot.canAuthorize)
    }

    @Test func stopRejectsLateEventsAndStartDoesNotReuseUnlockEvidence() {
        var state = DNSAuthorizationInteractionState()
        state.update(.start, reading: foreground)
        state.update(.stop, reading: foreground)
        state.update(.unlocked, reading: foreground)
        state.update(.applicationActive, reading: foreground)
        #expect(!state.snapshot.canAuthorize && state.snapshot.generation == 1)
        state.update(.start, reading: background)
        #expect(!state.snapshot.canAuthorize)
        state.update(.userInteraction, reading: background)
        #expect(state.snapshot.canAuthorize && state.snapshot.generation == 2)
    }

    @Test func knownLockSurvivesStopStartAndRequiresUnlockOrActualClick() {
        var state = DNSAuthorizationInteractionState()
        state.update(.start, reading: foreground)
        state.update(.locked, reading: foreground)
        state.update(.stop, reading: foreground)
        state.update(.unlocked, reading: foreground)
        state.update(.start, reading: foreground)
        state.update(.applicationActive, reading: foreground)
        #expect(!state.snapshot.canAuthorize && state.snapshot.generation == 1)
        state.update(.userInteraction, reading: foreground)
        #expect(state.snapshot.canAuthorize && state.snapshot.generation == 2)
    }
}
