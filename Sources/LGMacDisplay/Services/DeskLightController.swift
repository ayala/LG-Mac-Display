import AppKit
import Combine
import Foundation
import Observation

@MainActor @Observable
final class DeskLightController: Identifiable {
    let id = UUID()
    @ObservationIgnored var settingsChanged: (() -> Void)?

    private static let key = "yeelightDeskStrip"
    private let defaults: UserDefaults?
    private let client: any DeskLightClientProtocol
    private var automaticPower: Bool?
    private var operation: Task<Void, Never>?
    private(set) var state: LightState?
    private(set) var problem: String?
    private(set) var busy = false
    private(set) var pendingManual: LightChange?
    @ObservationIgnored private var displayEvents: AnyCancellable?
    @ObservationIgnored private var wallpaperTask: Task<Void, Never>?
    @ObservationIgnored private var liveOperation = false
    @ObservationIgnored private var lastFile: WallpaperFile?
    @ObservationIgnored private var lastColor: Int?
    @ObservationIgnored private var retryFileAfter: ContinuousClock.Instant?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var awake = true
    @ObservationIgnored var automaticDisplay: (@MainActor () -> String?)? {
        didSet { restartWallpaperWatch() }
    }

    func setAwake(_ value: Bool) {
        guard awake != value else { return }
        awake = value
        restartWallpaperWatch()
    }

    private func restartWallpaperWatch() {
        generation += 1
        wallpaperTask?.cancel()
        wallpaperTask = nil
        displayEvents = nil
        if liveOperation { cancelOperation() }
        lastFile = nil
        retryFileAfter = nil
        lastColor = nil
        guard automaticDisplay != nil, settings.followsWallpaper, awake else { return }
        let workspace = NSWorkspace.shared.notificationCenter
        let leavingSettings = workspace.publisher(for: NSWorkspace.didDeactivateApplicationNotification)
            .filter { notification in
                let app = notification.userInfo?[NSWorkspace.applicationUserInfoKey] as? NSRunningApplication
                return app?.bundleIdentifier == "com.apple.systempreferences"
            }
        displayEvents = workspace.publisher(for: NSWorkspace.activeSpaceDidChangeNotification)
            .merge(with: NotificationCenter.default.publisher(for: NSApplication.didChangeScreenParametersNotification),
                   leavingSettings)
            .map { _ in () }
            .merge(with: WallpaperStore.changes())
            .debounce(for: .milliseconds(700), scheduler: DispatchQueue.main)
            .sink { [weak self] _ in
                Task { @MainActor in self?.scheduleWallpaperCheck() }
            }
        scheduleWallpaperCheck()
    }

    func scheduleWallpaperCheck() {
        guard displayEvents != nil else { return }
        wallpaperTask?.cancel()
        // NSWorkspace has no general desktop-image change notification. Reset
        // the fallback timer after each event so a burst costs just one check.
        wallpaperTask = Task { @MainActor [weak self] in
            while !Task.isCancelled {
                guard self != nil else { return }
                await self?.checkWallpaper()
                let interval: Duration = self?.busy == true ? .seconds(2) : .seconds(30)
                do { try await Task.sleep(for: interval, tolerance: .seconds(1)) }
                catch { return }
            }
        }
    }

    private func checkWallpaper() async {
        guard !busy, CGDisplayIsAsleep(CGMainDisplayID()) == 0,
              let url = WallpaperColor.location(selected: settings.wallpaperDisplayUUID,
                                                automatic: automaticDisplay?()) else { return }
        let token = generation
        guard let file = await WallpaperFile.inspect(url), token == generation, !Task.isCancelled else { return }
        await updateWallpaper(file)
    }

    func updateWallpaper(_ file: WallpaperFile) async {
        guard settings.followsWallpaper, awake, !busy else { return }
        if file == lastFile {
            guard let retryFileAfter, ContinuousClock.now >= retryFileAfter else { return }
        }
        let token = generation
        let sample = await WallpaperColor.read(file.url)
        guard !Task.isCancelled, token == generation, !busy, awake else { return }
        lastFile = file
        // Unsupported files and temporarily unavailable volumes should not keep
        // the decoder busy. A different image always bypasses this delay.
        guard let color = sample else {
            retryFileAfter = .now + .seconds(60)
            return
        }
        retryFileAfter = nil
        guard color != lastColor else { return }
        lastColor = color
        run(LightChange(rgb: color, onlyIfOn: true))
    }

    var settings: DeskLightSettings {
        didSet {
            if let on = automaticPower, !(on ? settings.wake : settings.sleep) {
                cancelOperation()
            }
            if settings.followsWallpaper != oldValue.followsWallpaper ||
                settings.wallpaperDisplayUUID != oldValue.wallpaperDisplayUUID || settings.target != oldValue.target {
                restartWallpaperWatch()
            }
            if let defaults, let data = try? JSONEncoder().encode(settings) { defaults.set(data, forKey: Self.key) }
            settingsChanged?()
        }
    }

    init(defaults: UserDefaults? = .standard, client: any DeskLightClientProtocol = DeskLightClient()) {
        self.defaults = defaults
        self.client = client
        settings = defaults?.data(forKey: Self.key).flatMap {
            try? JSONDecoder().decode(DeskLightSettings.self, from: $0)
        } ?? DeskLightSettings()
    }

    func detach() {
        settingsChanged = nil
        automaticDisplay = nil
        cancelOperation()
    }

    private func cancelOperation() {
        operation?.cancel()
        pendingManual = nil
        liveOperation = false
        automaticPower = nil
        busy = false
    }

    func select(_ target: DeskTarget?) {
        if let target, let id = target.deviceID, id == settings.target?.deviceID {
            settings.target = target
            refresh()
            return
        }
        guard settings.target != target else { refresh(); return }
        cancelOperation()
        state = nil
        problem = nil
        settings = DeskLightSettings(target: target)
        refresh()
    }

    func refresh() {
        #if !UX_TESTING_APP
        if !busy { run(nil) }
        #endif
    }

    func followMonitor(on: Bool, profile: DisplayLockProfile = .init(), report: @escaping @MainActor (String) -> Void) {
        if let pending = automaticPower, pending != on { cancelOperation() }
        guard settings.target != nil, on ? settings.wake : settings.sleep else { return }
        run(on ? settings.wakeChange() : LightChange(power: false),
            wallpaper: on && settings.wakeColor == .wallpaper ? profile : nil, report: report)
    }

    var canAdjustManually: Bool { state?.on == true && (!busy || pendingManual != nil) }

    func adjustManual(rgb: Int? = nil, brightness: Int? = nil) {
        guard canAdjustManually, let state else { return }
        var next = pendingManual ?? LightChange()
        if let rgb {
            guard (1...0xffffff).contains(rgb) else {
                problem = LightError.black.localizedDescription
                return
            }
            if rgb != (next.rgb ?? state.rgb) { next.rgb = rgb }
        }
        if let brightness, (1...100).contains(brightness), brightness != (next.brightness ?? state.brightness) {
            next.brightness = brightness
        }
        guard next != pendingManual, next != LightChange() else { return }
        problem = nil
        if pendingManual == nil { run(next) }
        else { pendingManual = next }
    }

    // Keep one request in flight and one replaceable intent for both controls.
    // Older replies can confirm device state without moving either control back.
    private func applyManual(to target: DeskTarget, milliseconds: Int) async throws {
        while pendingManual != nil {
            try await Task.sleep(for: .milliseconds(180))
            guard let change = pendingManual, settings.target == target else { return }
            do {
                let updated = try await client.perform(target, change: change, milliseconds: milliseconds)
                try Task.checkCancellation()
                guard settings.target == target else { return }
                state = updated
                if !updated.on || pendingManual == change { return }
            } catch {
                try Task.checkCancellation()
                if pendingManual == change { throw error }
            }
        }
    }

    func run(_ change: LightChange?, wallpaper: DisplayLockProfile? = nil, report: (@MainActor (String) -> Void)? = nil) {
        guard let target = settings.target else { return }
        generation += 1
        pendingManual = change?.power == nil && change?.onlyIfOn == false ? change : nil
        liveOperation = change?.onlyIfOn == true
        let snapshot = settings
        let previous = operation
        previous?.cancel()
        automaticPower = report == nil ? nil : change?.power
        busy = true
        // Keep an existing notice in place until a status read actually succeeds.
        if change != nil { problem = nil }
        operation = Task {
            await previous?.value
            guard !Task.isCancelled else { return }
            defer {
                if !Task.isCancelled {
                    pendingManual = nil
                    busy = false
                    liveOperation = false
                    automaticPower = nil
                    operation = nil
                }
            }
            do {
                if pendingManual != nil {
                    try await applyManual(to: target, milliseconds: snapshot.transitionMS)
                    return
                }
                var command = change
                if let wallpaper {
                    let color = await WallpaperColor.sample(profile: wallpaper, selected: snapshot.wallpaperDisplayUUID)
                    try Task.checkCancellation()
                    report?(color == nil ? "Using fixed fallback color" : "Using wallpaper color")
                    command = snapshot.wakeChange(wallpaper: color)
                    if settings.wallpaperDisplayUUID == snapshot.wallpaperDisplayUUID { lastColor = color }
                }
                // Power, RGB and brightness are absolute. Retry a transient LAN loss
                // only for automation, stopping immediately on manual input or sleep.
                let delays: [Duration] = report == nil ? [] :
                    (command?.power == true ? [.seconds(1), .seconds(3)] : [.milliseconds(250)])
                for attempt in 0...delays.count {
                    try Task.checkCancellation()
                    do {
                        try AutomaticPowerOn.validate()
                        let updated = try await client.perform(target, change: command, milliseconds: snapshot.transitionMS)
                        try Task.checkCancellation()
                        if let power = command?.power, updated.on != power { throw LightError.unavailable }
                        state = updated
                        problem = nil
                        report?("Light confirmed power=\(updated.on) brightness=\(updated.brightness) attempt=\(attempt + 1)")
                        return
                    } catch LightError.unavailable where attempt < delays.count {
                        try Task.checkCancellation()
                        report?("Waiting for light after attempt \(attempt + 1)")
                        try await Task.sleep(for: delays[attempt])
                    }
                }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                if liveOperation {
                    lastColor = nil
                    retryFileAfter = .now + .seconds(60)
                }
                state = nil
                problem = error.localizedDescription
                report?(error.localizedDescription)
            }
        }
    }

    #if UX_TESTING_APP
    func fixture(_ enabled: Bool, statusKnown: Bool, refreshing: Bool = false) {
        settings = DeskLightSettings()
        state = nil
        if enabled {
            settings.target = DeskTarget(host: "192.168.1.30", deviceID: "0x1234")
            settings.name = "Studio"
            settings.wake = true
            settings.wakeColor = .wallpaper
            settings.liveWallpaper = true
            busy = refreshing
            if statusKnown { state = try? LightState(["on", "70", "16755824", "stripe"]) }
        }
    }
    #endif
}
