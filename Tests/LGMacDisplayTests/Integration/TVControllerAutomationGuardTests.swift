import AppKit
import Testing
import Foundation
@testable import LGMacDisplay

/// Loop guards and "do not disturb the viewer" rules in the controller.
@Suite("TVController automation guards")
@MainActor
struct TVControllerAutomationGuardTests {

    private struct Harness {
        let controller: TVController
        let webOS: MockWebOSClient
        let wol: MockWOLService
        let power: MockPowerManager
        let mediaKeys: MockMediaKeyManager
        let diagnostics: MockDiagnosticLogger
    }

    private func makeHarness(
        reachable: Bool?,
        config: TVConfiguration,
        probe: TVReachabilityProbing? = nil,
        idle: (@MainActor () -> TimeInterval)? = nil,
        wakePortWait: Duration = .milliseconds(20)
    ) throws -> Harness {
        let webOS = MockWebOSClient()
        let wol = MockWOLService()
        let power = MockPowerManager()
        let mediaKeys = MockMediaKeyManager()
        let diagnostics = MockDiagnosticLogger()
        let controller = TVController(
            webOSClient: webOS,
            wolService: wol,
            powerManager: power,
            keychainManager: MockKeychainManager(),
            mediaKeyManager: mediaKeys,
            launchAtLoginManager: MockLaunchAtLoginManager(),
            diagnosticLogger: diagnostics,
            reachabilityProbe: probe ?? reachable.map { StubReachabilityProbe(reachable: $0) },
            userIdleSeconds: idle,
            sleepDebounceInterval: 0,
            wakeConnectInitialDelay: .milliseconds(5),
            wakeConnectRetryDelay: .milliseconds(5),
            wakeConnectMaxAttempts: 3,
            wakePortWait: wakePortWait
        )
        try controller.saveConfiguration(config)
        return Harness(controller: controller, webOS: webOS, wol: wol, power: power, mediaKeys: mediaKeys, diagnostics: diagnostics)
    }

    private func config(switchInputOnWake: Bool = true) -> TVConfiguration {
        TVConfiguration(
            name: "Test TV", ipAddress: "192.168.1.100", macAddress: "AA:BB:CC:DD:EE:FF", preferredInput: "HDMI_1",
            wakeWithMac: true, sleepWithMac: true, switchInputOnWake: switchInputOnWake
        )
    }

    private func count(_ webOS: MockWebOSClient, _ matches: (WebOSCommand) -> Bool) -> Int {
        webOS.sendCommandCalls.filter { matches($0.command) }.count
    }

    private func isSetInput(_ command: WebOSCommand) -> Bool {
        if case .setInput = command { return true }
        return false
    }

    private func isPowerOff(_ command: WebOSCommand) -> Bool {
        if case .powerOff = command { return true }
        return false
    }

    @Test("One strip wake across display, Mac and unlock, including an already active TV",
          arguments: ["Screen Off", "Active Standby", "Active"])
    func stripWake(_ status: String) async throws {
        let harness = try makeHarness(reachable: true, config: config(switchInputOnWake: false))
        let strip = RecordingStrip()
        let light = DeskLightController(defaults: nil, client: strip)
        harness.controller.lighting = LightingStore(initial: [light])
        light.settings = DeskLightSettings(target: .init(host: "192.168.1.8", deviceID: nil),
                                          wake: true, wakeColor: .fixed, rgb: 0x123456)
        harness.webOS.powerStatusResults = [.success(TVPowerStatus(state: status)), .success(TVPowerStatus(state: "Active"))]
        harness.power.simulateScreenWakeEvent()
        harness.power.simulateWakeEvent()
        harness.power.simulateScreenUnlockEvent()
        for _ in 0..<200 where light.busy {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await strip.changes == [LightChange(power: true, rgb: 0x123456)])
    }

    @Test("an unreachable light does not delay independent mixed-brand wake and sleep")
    func mixedLightWakeAndSleep() async throws {
        let harness = try makeHarness(reachable: false, config: config())
        let offline = RecordingStrip(failures: 99)
        let desk = RecordingStrip()
        let monitor = RecordingStrip()
        let a = DeskLightController(defaults: nil, client: offline)
        let b = DeskLightController(defaults: nil, client: desk)
        let c = DeskLightController(defaults: nil, client: monitor)
        a.settings = .init(target: .init(host: "10.0.0.2", deviceID: "bad", provider: .hue), wake: true)
        b.settings = .init(target: .init(host: "10.0.0.3", deviceID: "0x1"), wake: true, sleep: true,
                           overrideBrightness: true, brightness: 38)
        c.settings = .init(target: .init(host: "10.0.0.4", deviceID: "LED", provider: .govee), wake: true,
                           sleep: false, wakeColor: .fixed, rgb: 0x112233)
        let store = LightingStore(initial: [a, b, c])
        harness.controller.lighting = store
        harness.power.simulateWakeEvent()
        for _ in 0..<200 where b.state == nil || c.state == nil || !a.busy {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(a.busy)
        #expect(await desk.changes == [LightChange(power: true, brightness: 38)])
        #expect(await monitor.changes == [LightChange(power: true, rgb: 0x112233)])
        store.remove(a)
        #expect(!a.busy)
        harness.power.simulateSleepEvent()
        for _ in 0..<200 where b.state?.on != false { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await desk.changes.last == LightChange(power: false))
        #expect(await monitor.changes.count == 1)
        #expect(c.state?.on == true)
    }

    @Test("Display sleep starts before TV commands and Mac sleep coalesces")
    func stripSleep() async throws {
        let harness = try makeHarness(reachable: nil, config: config())
        let strip = RecordingStrip()
        let light = DeskLightController(defaults: nil, client: strip)
        harness.controller.lighting = LightingStore(initial: [light])
        light.settings = DeskLightSettings(target: .init(host: "192.168.1.8", deviceID: nil), sleep: true)
        try await harness.controller.connect()
        harness.webOS.simulateInputChange(.hdmi1)
        harness.power.simulateScreenSleepEvent()
        harness.power.simulateSleepEvent()
        for _ in 0..<200 {
            if await !strip.changes.isEmpty { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(await strip.changes == [LightChange(power: false)])
    }

    @Test("Mac sleep and wake work without the TV, unattended wakes wait for unlock", arguments: [true, false])
    func stripMacCycle(dark: Bool) async throws {
        var tv = config()
        tv.sleepWithMac = false
        tv.wakeWithMac = false
        var idle: (@MainActor () -> TimeInterval)?
        if dark { idle = { 600 } }
        let harness = try makeHarness(reachable: false, config: tv, idle: idle)
        let strip = RecordingStrip()
        let light = DeskLightController(defaults: nil, client: strip)
        harness.controller.lighting = LightingStore(initial: [light])
        light.settings = DeskLightSettings(target: .init(host: "192.168.1.8", deviceID: nil), wake: true, sleep: true)
        harness.power.simulateSleepEvent()
        for _ in 0..<200 where light.busy { try await Task.sleep(for: .milliseconds(10)) }
        #expect(light.state?.on == false)
        harness.power.simulateWakeEvent()
        if dark {
            #expect(!light.busy)
            harness.power.simulateScreenUnlockEvent()
        }
        for _ in 0..<200 where light.busy { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await strip.changes == [LightChange(power: false), LightChange(power: true)])
    }

    @Test("Display requirement applies to both automatic wakes and leaves manual controls available",
          arguments: ["missing", "other", "selected", "builtIn"])
    func connectedDisplayGate(_ source: String) async throws {
        var tv = config()
        #expect(!tv.requireConnectedDisplay)
        tv.requireConnectedDisplay = true
        tv.displayLock.displayUUID = "selected"
        let harness = try makeHarness(reachable: false, config: tv)
        let controller = harness.controller
        controller.displayWakeRetries = 0
        controller.wakeDisplays = {
            source == "missing" ? [] : [DisplayInfo(displayID: 5, uuid: source == "other" ? source : "selected",
                name: "Test", vendorID: DisplayInfo.lgVendorID, isBuiltIn: source == "builtIn",
                currentMode: nil, hdrSupported: false, hdrEnabled: false)]
        }
        let strip = RecordingStrip()
        let light = DeskLightController(defaults: nil, client: strip)
        controller.lighting = LightingStore(initial: [light])
        light.settings = DeskLightSettings(target: .init(host: "192.168.1.8", deviceID: nil), wake: true, sleep: true)
        harness.webOS.mockPowerStatus = TVPowerStatus(state: "Active")
        harness.power.simulateScreenWakeEvent()
        await controller.startWakeRecovery(reason: "screenWake").value
        for _ in 0..<100 where light.busy { try await Task.sleep(for: .milliseconds(10)) }
        let allowed = source == "selected"
        #expect(harness.wol.wakeCalls.isEmpty == !allowed)
        #expect(await strip.changes.isEmpty == !allowed)
        if !allowed {
            await controller.ensureTVAwake(reason: "manualWake", requiresWakePreference: false)
            #expect(!harness.wol.wakeCalls.isEmpty)
        }
        harness.power.simulateScreenSleepEvent()
        for _ in 0..<100 where light.busy { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await strip.changes.last == LightChange(power: false))
    }

    private var externalLG: DisplayInfo {
        DisplayInfo(displayID: 5, uuid: "desk", name: "TV", vendorID: DisplayInfo.lgVendorID,
                    isBuiltIn: false, currentMode: nil, hdrSupported: false, hdrEnabled: false)
    }

    @Test("Unplug during the TV power query blocks both ordinary and fallback screen on",
          arguments: ["Screen Off", "unknown", "error", "Off"])
    func unplugDuringPowerQuery(_ status: String) async throws {
        var tv = config()
        tv.requireConnectedDisplay = true
        let harness = try makeHarness(reachable: true, config: tv)
        try await harness.controller.connect()
        let client = harness.webOS
        let initial = client.getPowerStatusCallCount
        harness.controller.displayWakeRetries = 0
        harness.controller.wakeDisplays = { client.getPowerStatusCallCount == initial ? [externalLG] : [] }
        client.powerStatusResults = status == "error" ? [.failure(LGTVError.commandFailed("test"))]
            : [.success(TVPowerStatus(state: status))]

        await harness.controller.ensureTVAwake(reason: "screenUnlock")

        #expect(client.getPowerStatusCallCount > initial)
        #expect(count(client) { if case .screenOn = $0 { true } else { false } } == 0)
        #expect(count(client, isSetInput) == 0)
        #expect(harness.wol.wakeCalls.isEmpty)
    }

    @Test("Unplug after a rejected screen command prevents a privileged retry")
    func unplugBeforePrivilegedRetry() async throws {
        var tv = config()
        tv.requireConnectedDisplay = true
        let harness = try makeHarness(reachable: true, config: tv)
        let client = harness.webOS
        try await harness.controller.connect()
        client.mockPowerStatus = TVPowerStatus(state: "Screen Off")
        client.commandErrors[.screenOn] = LGTVError.commandFailed("401")
        harness.controller.wakeDisplays = {
            client.sendCommandCalls.contains { if case .screenOn = $0.command { true } else { false } } ? [] : [externalLG]
        }
        await harness.controller.ensureTVAwake(reason: "systemWake")
        #expect(count(client) { if case .screenOn = $0 { true } else { false } } == 1)
        #expect(!client.requestCalls.contains { $0.uri.hasSuffix("createAlert") })
    }

    @Test("A queued light command and its retry both require the display", arguments: [false, true])
    func unplugBeforeLightCommand(retry: Bool) async throws {
        var tv = config()
        tv.requireConnectedDisplay = true
        tv.wakeWithMac = false
        let harness = try makeHarness(reachable: true, config: tv)
        let strip = RecordingStrip(failures: retry ? 1 : 0)
        let light = DeskLightController(defaults: nil, client: strip)
        light.settings = .init(target: .init(host: "10.0.0.3", deviceID: nil), wake: true)
        harness.controller.lighting = LightingStore(initial: [light])
        harness.controller.wakeDisplays = { [externalLG] }
        harness.power.simulateScreenWakeEvent()
        #expect(light.busy)
        if retry {
            for _ in 0..<200 {
                if await !strip.changes.isEmpty { break }
                try await Task.sleep(for: .milliseconds(10))
            }
        }
        harness.controller.wakeDisplays = { [] }
        for _ in 0..<300 where light.busy { try await Task.sleep(for: .milliseconds(10)) }
        #expect(!light.busy)
        #expect(light.problem == nil)
        #expect(await strip.changes.count == (retry ? 1 : 0))
    }

    @Test("Manual screen and light controls still work without the selected display")
    func manualScreenWithoutDisplay() async throws {
        var tv = config()
        tv.requireConnectedDisplay = true
        let harness = try makeHarness(reachable: true, config: tv)
        let controller = harness.controller
        controller.wakeDisplays = { [] }
        let strip = RecordingStrip()
        let light = DeskLightController(defaults: nil, client: strip)
        light.settings = .init(target: .init(host: "10.0.0.3", deviceID: nil), wake: true)
        controller.lighting = LightingStore(initial: [light])
        try await controller.connect()
        try await controller.setScreenFromMenu(on: true)
        for _ in 0..<200 where light.busy { try await Task.sleep(for: .milliseconds(10)) }
        #expect(count(harness.webOS) { if case .screenOn = $0 { true } else { false } } == 1)
        #expect(await strip.changes == [LightChange(power: true)])
    }

    @Test("Unplug alone leaves devices on, automatic wake stays blocked and Mac sleep still powers off")
    func unplugThenSleep() async throws {
        var tv = config()
        tv.requireConnectedDisplay = true
        let harness = try makeHarness(reachable: true, config: tv)
        let controller = harness.controller
        controller.displayWakeRetries = 0
        controller.wakeDisplays = { [externalLG] }
        let strip = RecordingStrip()
        let light = DeskLightController(defaults: nil, client: strip)
        light.settings = .init(target: .init(host: "10.0.0.3", deviceID: nil), wake: true, sleep: true)
        controller.lighting = LightingStore(initial: [light])
        try await controller.connect()
        harness.webOS.simulateInputChange(.hdmi1)
        try await controller.setScreenFromMenu(on: true)
        for _ in 0..<200 where light.busy { try await Task.sleep(for: .milliseconds(10)) }
        let before = harness.webOS.sendCommandCallCount
        controller.wakeDisplays = { [] }
        NotificationCenter.default.post(name: NSApplication.didChangeScreenParametersNotification, object: nil)
        harness.webOS.mockPowerStatus = TVPowerStatus(state: "Screen Off")
        harness.power.simulateScreenWakeEvent()
        await controller.startWakeRecovery(reason: "screenWake").value
        #expect(harness.webOS.sendCommandCallCount == before)
        #expect(harness.wol.wakeCalls.isEmpty)
        #expect(await strip.changes == [LightChange(power: true)])
        #expect(light.state?.on == true)

        harness.power.simulateSleepEvent()
        for _ in 0..<200 where light.busy || count(harness.webOS, isPowerOff) == 0 {
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(count(harness.webOS, isPowerOff) == 1)
        #expect(await strip.changes == [LightChange(power: true), LightChange(power: false)])
    }

    @Test("reconnecting to a TV that was already on does not switch its input")
    func noInputHijackWhenTVAlreadyOn() async throws {
        let harness = try makeHarness(reachable: true, config: config())
        harness.webOS.mockPowerStatus = TVPowerStatus(state: "Active")

        await harness.controller.ensureTVAwake(reason: "systemWake")

        #expect(harness.controller.connectionState.isConnected)
        #expect(count(harness.webOS, isSetInput) == 0)
        #expect(harness.wol.wakeCalls.isEmpty)
    }

    @Test("background reconnect lets go of a TV that turns out to be in standby")
    func supervisionReleasesStandbyTV() async throws {
        let harness = try makeHarness(reachable: true, config: config())
        try await harness.controller.connect()
        harness.webOS.mockPowerStatus = TVPowerStatus(state: "Active Standby")

        harness.webOS.simulateConnectionStateChange(to: .error(MockWebOSClientError.timeout))
        var polls = 0
        while harness.webOS.connectCallCount < 2 && polls < 400 {
            try await Task.sleep(for: .milliseconds(50))
            polls += 1
        }
        try await Task.sleep(for: .milliseconds(200))

        #expect(harness.webOS.connectCallCount == 2)
        #expect(!harness.controller.connectionState.isConnected)
        #expect(harness.wol.wakeCalls.isEmpty)
    }

    @Test("a TV answering in standby is still sent a wake")
    func standbyTVIsWoken() async throws {
        let harness = try makeHarness(reachable: true, config: config())
        harness.webOS.powerStatusResults = [
            .success(TVPowerStatus(state: "Active Standby")),
            .success(TVPowerStatus(state: "Active"))
        ]

        await harness.controller.ensureTVAwake(reason: "systemWake")

        #expect(harness.wol.wakeCalls.count == 1)
        #expect(count(harness.webOS, isSetInput) == 1)
    }

    /// Seen on an LG C2: the TV went into standby while the Mac's display slept, the session
    /// stayed connected, and the Mac's wake was skipped as a possible pixel refresh.
    @Test("a TV that went into standby during a held session is woken when someone returns")
    func standbyTVWithLiveSessionIsWokenForUser() async throws {
        let harness = try makeHarness(reachable: true, config: config())
        try await harness.controller.connect()
        harness.webOS.powerStatusResults = [
            .success(TVPowerStatus(state: "Active Standby")),
            .success(TVPowerStatus(state: "Active"))
        ]

        await harness.controller.ensureTVAwake(reason: "screenUnlock")

        #expect(harness.wol.wakeCalls.count == 1)
    }

    /// Seen on an LG C2: the TV turned itself off while the session stayed open, and the menu
    /// went on showing it as connected and on HDMI 1.
    @Test("a TV that reports standby is let go, and woken when someone returns")
    func standbyReportReleasesTheConnection() async throws {
        let harness = try makeHarness(reachable: true, config: config())
        try await harness.controller.connect()

        harness.webOS.simulatePowerStateChange(TVPowerStatus(state: "Screen Off"))
        try await Task.sleep(for: .milliseconds(50))
        #expect(harness.controller.connectionState.isConnected)

        harness.webOS.simulatePowerStateChange(TVPowerStatus(state: "Active Standby"))
        var polls = 0
        while harness.controller.connectionState.isConnected && polls < 200 {
            try await Task.sleep(for: .milliseconds(10))
            polls += 1
        }
        #expect(!harness.controller.connectionState.isConnected)
        #expect(harness.wol.wakeCalls.isEmpty)
        #expect(count(harness.webOS, isPowerOff) == 0)

        harness.webOS.powerStatusResults = [
            .success(TVPowerStatus(state: "Active Standby")),
            .success(TVPowerStatus(state: "Active"))
        ]
        await harness.controller.ensureTVAwake(reason: "screenUnlock")
        #expect(harness.wol.wakeCalls.count == 1)
        #expect(harness.controller.connectionState.isConnected)
    }

    @Test("a TV still off after a wake is sent one more, and no more than that")
    func wakeIsRepeatedOnceForATVStillOff() async throws {
        let harness = try makeHarness(reachable: true, config: config())
        harness.webOS.mockPowerStatus = TVPowerStatus(state: "Active Standby")

        await harness.controller.ensureTVAwake(reason: "screenUnlock")

        #expect(harness.wol.wakeCalls.count == 2)
    }

    @Test("a TV caught switching off is woken for someone at the Mac")
    func turningOffTVIsWokenForUser() async throws {
        let harness = try makeHarness(reachable: true, config: config())
        try await harness.controller.connect()
        harness.webOS.powerStatusResults = [
            .success(TVPowerStatus(state: "Active", processing: "Request Suspend")),
            .success(TVPowerStatus(state: "Active"))
        ]

        await harness.controller.ensureTVAwake(reason: "screenUnlock")

        #expect(harness.wol.wakeCalls.count == 1)
    }

    @Test("a screen-on the TV declines does not stop the input switch after a wake")
    func declinedScreenOnStillRunsPostWakeActions() async throws {
        let harness = try makeHarness(reachable: false, config: config())
        harness.webOS.mockPowerStatus = TVPowerStatus(state: "Mystery State")
        harness.webOS.commandErrors = [.screenOn: LGTVError.commandFailed("already on")]

        await harness.controller.ensureTVAwake(reason: "systemWake")

        #expect(count(harness.webOS, isSetInput) == 1)
    }

    @Test("Disconnect stays disconnected until the user or a trigger reconnects")
    func userDisconnectIsNotUndone() async throws {
        let harness = try makeHarness(reachable: true, config: config())
        try await harness.controller.connect()

        harness.controller.disconnect()
        try await Task.sleep(for: .seconds(3))
        #expect(harness.webOS.connectCallCount == 1)
        #expect(harness.controller.connectionState.isDisconnected)

        await harness.controller.handleAutomationTrigger(.appActivated)?.value
        #expect(harness.controller.connectionState.isConnected)
    }

    @Test("the screensaver does not stop the TV being switched off with the Mac")
    func screensaverDoesNotBlockSleep() async throws {
        let harness = try makeHarness(reachable: nil, config: config())
        try await harness.controller.connect()
        harness.webOS.simulateInputChange(.hdmi1)
        if let ignored = TVForeground.from(appId: "com.webos.app.screensaver") {
            harness.webOS.simulateForegroundChange(ignored)
        }

        harness.power.simulateSleepEvent()
        try await Task.sleep(for: .milliseconds(50))

        #expect(count(harness.webOS, isPowerOff) == 1)
    }

    @Test("mute state follows the request even when the TV's update arrives first")
    func muteStateIsNotInverted() async throws {
        let harness = try makeHarness(reachable: nil, config: config())
        #if LOCAL_ARYLIC_BUILD
        // Other suites persist Arylic routing in the shared defaults; this test is about the TV.
        harness.controller.isArylicVolumeControlEnabled = false
        #endif
        try await harness.controller.connect()
        harness.webOS.onSendCommand = { [weak webOS = harness.webOS] command in
            if case .mute = command { webOS?.simulateVolumeChange(volume: 10, isMuted: true) }
        }

        try await harness.controller.toggleMute()
        try await Task.sleep(for: .milliseconds(20))

        #expect(harness.controller.isMuted)
    }

    @Test("a TV the app powered on is switched to the Mac's input")
    func switchesInputAfterPoweringOn() async throws {
        let harness = try makeHarness(reachable: false, config: config())
        harness.webOS.mockPowerStatus = TVPowerStatus(state: "Active")

        await harness.controller.ensureTVAwake(reason: "systemWake")

        #expect(count(harness.webOS, isSetInput) == 1)
        #expect(harness.controller.foreground == .input(.hdmi1))
    }

    @Test("Mac sleep leaves the TV on when an app is in front")
    func sleepLeavesStreamingAppAlone() async throws {
        let harness = try makeHarness(reachable: nil, config: config())
        try await harness.controller.connect()
        harness.webOS.simulateInputChange(.hdmi1)
        harness.webOS.simulateForegroundChange(.app("netflix"))

        harness.power.simulateSleepEvent()
        try await Task.sleep(for: .milliseconds(50))

        #expect(harness.controller.currentInput == nil)
        #expect(count(harness.webOS, isPowerOff) == 0)
    }

    @Test("Mac sleep asks the TV what is in front before powering it off")
    func sleepUsesFreshForeground() async throws {
        let harness = try makeHarness(reachable: nil, config: config())
        try await harness.controller.connect()
        harness.webOS.simulateInputChange(.hdmi1)
        harness.webOS.foregroundOnQuery = .input(.hdmi3)

        harness.power.simulateSleepEvent()
        try await Task.sleep(for: .milliseconds(50))

        #expect(count(harness.webOS, isPowerOff) == 0)
    }

    @Test("Mac sleep powers the TV off when the Mac's input is in front")
    func sleepPowersOffOnPreferredInput() async throws {
        let harness = try makeHarness(reachable: nil, config: config())
        try await harness.controller.connect()
        harness.webOS.simulateInputChange(.hdmi1)

        harness.power.simulateSleepEvent()
        try await Task.sleep(for: .milliseconds(50))

        #expect(count(harness.webOS, isPowerOff) == 1)
    }

    @Test("a wake connects once the TV's control port opens, not before")
    func wakeWaitsForControlPort() async throws {
        // Closed before the wake, still closed at the first look afterwards, then open.
        let probe = ScriptedReachabilityProbe(answers: [false, false, true])
        let harness = try makeHarness(reachable: nil, config: config(), probe: probe, wakePortWait: .seconds(5))

        await harness.controller.ensureTVAwake(reason: "screenUnlock")

        #expect(probe.callCount == 3)
        #expect(harness.wol.wakeCalls.count == 1)
        #expect(harness.webOS.connectCallCount == 1)
        #expect(harness.controller.connectionState.isConnected)
    }

    @Test("a refused pairing or Keychain request stops automatic connects until the user connects",
          arguments: [LGTVError.pairingRejected, .keychainError(KeychainError.retrieveFailed(-128))])
    func pairingRefusalStopsRetries(error: LGTVError) async throws {
        let harness = try makeHarness(reachable: false, config: config())
        harness.webOS.connectResults = [.failure(error)]
        harness.webOS.connectionStateAfterConnectFailure = .disconnected

        await harness.controller.ensureTVAwake(reason: "systemWake")
        #expect(harness.webOS.connectCallCount == 1)
        #expect(harness.controller.pairingRequiresUser)

        await harness.controller.ensureTVAwake(reason: "screenUnlock")
        #expect(harness.webOS.connectCallCount == 1)
        #expect(harness.wol.wakeCalls.count == 1)

        try await harness.controller.connect()
        #expect(!harness.controller.pairingRequiresUser)
        #expect(harness.controller.connectionState.isConnected)
    }

    @Test("repeated automatic wakes trip the governor instead of looping")
    func governorStopsWakeLoop() async throws {
        let harness = try makeHarness(reachable: false, config: config(switchInputOnWake: false))
        harness.webOS.mockPowerStatus = TVPowerStatus(state: "Active")

        for _ in 0..<8 {
            await harness.controller.ensureTVAwake(reason: "systemWake")
            harness.controller.disconnect()
        }

        #expect(harness.wol.wakeCalls.count == 6)
        #expect(harness.controller.suspendedAutomation == [.powerOn])

        harness.controller.resetSuspendedAutomation()
        await harness.controller.ensureTVAwake(reason: "systemWake")
        #expect(harness.wol.wakeCalls.count == 7)
    }

    @Test("Mac sleep cancels a wake recovery that is still retrying")
    func sleepCancelsWakeRecovery() async throws {
        let webOS = MockWebOSClient()
        let wol = MockWOLService()
        let power = MockPowerManager()
        let controller = TVController(
            webOSClient: webOS,
            wolService: wol,
            powerManager: power,
            keychainManager: MockKeychainManager(),
            mediaKeyManager: MockMediaKeyManager(),
            launchAtLoginManager: MockLaunchAtLoginManager(),
            diagnosticLogger: MockDiagnosticLogger(),
            sleepDebounceInterval: 0,
            wakeConnectInitialDelay: .milliseconds(5),
            wakeConnectRetryDelay: .milliseconds(100),
            wakeConnectMaxAttempts: 200,
            wakeConnectTimeout: .seconds(20)
        )
        try controller.saveConfiguration(config())
        webOS.shouldThrowOnConnect = true

        power.simulateWakeEvent()
        // Counted in iterations, not wall-clock time: other suites can hold the main actor for
        // seconds at a time when the whole test target runs in parallel.
        var polls = 0
        while webOS.connectCallCount < 1 && polls < 3_000 {
            try await Task.sleep(for: .milliseconds(10))
            polls += 1
        }
        #expect(webOS.connectCallCount >= 1)

        power.simulateSleepEvent()
        await controller.wakeRecoveryTask?.value
        let attemptsAtCancellation = webOS.connectCallCount
        try await Task.sleep(for: .milliseconds(400))

        #expect(webOS.connectCallCount == attemptsAtCancellation)
        #expect(attemptsAtCancellation < 200)
    }

    @Test("opening the menu reconnects without waking")
    func menuOpenWithoutWake() async throws {
        let harness = try makeHarness(reachable: true, config: config())

        harness.webOS.powerStatusResults = [.success(TVPowerStatus(state: "Screen Off"))]
        await harness.controller.handleAutomationTrigger(.menuOpened)?.value
        await harness.controller.handleAutomationTrigger(.appActivated)?.value
        await harness.controller.handleAutomationTrigger(.menuOpened)?.value

        #expect(harness.wol.wakeCalls.isEmpty)
        #expect(count(harness.webOS, isSetInput) == 0)
        #expect(count(harness.webOS) { if case .screenOn = $0 { return true }; return false } == 0)
        #expect(harness.controller.connectionState.isConnected)
    }

    @Test("opening the menu does nothing to a TV that is off")
    func menuOpenLeavesOffTVAlone() async throws {
        let harness = try makeHarness(reachable: false, config: config())

        await harness.controller.handleAutomationTrigger(.menuOpened)?.value

        #expect(harness.wol.wakeCalls.isEmpty)
        #expect(harness.webOS.connectCallCount == 0)
    }

    @Test("activating the app never sends a wake")
    func appActivationNeverWakes() async throws {
        let harness = try makeHarness(reachable: false, config: config())

        await harness.controller.handleAutomationTrigger(.appActivated)?.value

        #expect(harness.wol.wakeCalls.isEmpty)
    }

    @Test("a lost connection is re-established once the TV is reachable")
    func reconnectsAfterDrop() async throws {
        let harness = try makeHarness(reachable: true, config: config())
        try await harness.controller.connect()
        #expect(harness.webOS.connectCallCount == 1)

        harness.webOS.simulateConnectionStateChange(to: .error(MockWebOSClientError.timeout))
        var polls = 0
        while harness.webOS.connectCallCount < 2 && polls < 400 {
            try await Task.sleep(for: .milliseconds(50))
            polls += 1
        }

        #expect(harness.webOS.connectCallCount == 2)
        #expect(harness.controller.connectionState.isConnected)
        #expect(harness.wol.wakeCalls.isEmpty)
    }

    @Test("missing Accessibility permission keeps the media key preference")
    func mediaKeyPreferenceSurvivesMissingPermission() async throws {
        let harness = try makeHarness(reachable: nil, config: config())
        // Parallel speaker tests can leave an unavailable external target in defaults.
        // This test requires a controllable target before permission is evaluated.
        #if LOCAL_ARYLIC_BUILD
        harness.controller.volumeControlTarget = .tv
        #endif
        harness.mediaKeys.mockHasAccessibilityPermission = false
        harness.controller.isMediaKeyControlEnabled = true
        defer { UserDefaults.standard.removeObject(forKey: "isMediaKeyControlEnabled") }
        try await harness.controller.connect()
        for _ in 0..<200 where !harness.controller.isMediaKeyPermissionMissing {
            try await Task.sleep(for: .milliseconds(10))
        }

        #expect(harness.controller.isMediaKeyControlEnabled)
        #expect(harness.controller.isMediaKeyPermissionMissing)
        for granted in [true, false, true] {
            harness.mediaKeys.mockHasAccessibilityPermission = granted
            harness.controller.checkVolumeKeyPermission()
            for _ in 0..<200 where harness.mediaKeys.isCapturingMediaKeys != granted {
                try await Task.sleep(for: .milliseconds(10))
            }
            #expect(harness.controller.volumeKeyPermission == granted)
            #expect(harness.controller.volumeKeyCaptureActive == granted)
            #expect(harness.mediaKeys.isCapturingMediaKeys == granted)
            #expect(harness.controller.isMediaKeyPermissionMissing == !granted)
        }
    }

    @Test("configuration updates change only the fields they touch")
    func updateConfigurationIsFieldLocal() throws {
        var initial = config()
        initial.displayLock = DisplayLockProfile(isEnabled: true, hdrEnabled: true)
        let harness = try makeHarness(reachable: nil, config: initial)

        try harness.controller.updateConfiguration { $0.name = "Renamed" }

        #expect(harness.controller.configuration?.name == "Renamed")
        #expect(harness.controller.configuration?.displayLock == initial.displayLock)
        #expect(harness.controller.configuration?.id == initial.id)
    }
}
