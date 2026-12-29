import Combine
import Foundation
import Testing
@testable import LGMacDisplay

actor RecordingStrip: DeskLightClientProtocol {
    private(set) var changes = [LightChange]()
    private(set) var transitions = [Int]()
    private var failures: Int
    init(failures: Int = 0) { self.failures = failures }
    func discover() async throws -> [DeskTarget] { [] }
    func perform(_ target: DeskTarget, change: LightChange?, milliseconds: Int) async throws -> LightState {
        if let change {
            changes.append(change)
            transitions.append(milliseconds)
        }
        if failures > 0 {
            failures -= 1
            throw LightError.unavailable
        }
        return try LightState([change?.power == false ? "off" : "on", "60", "255", "stripe"])
    }
}

private actor ManualStrip: DeskLightClientProtocol {
    private(set) var changes: [LightChange] = []
    var held = true
    func release() { held = false }
    func discover() async throws -> [DeskTarget] { [] }
    func perform(_ target: DeskTarget, change: LightChange?, milliseconds: Int) async throws -> LightState {
        if let change {
            changes.append(change)
            for _ in 0..<300 where held { try await Task.sleep(for: .milliseconds(10)) }
            if change.rgb == 999 { throw LightError.rejected }
        }
        return try LightState(["on", String(change?.brightness ?? 60), String(change?.rgb ?? 255), "stripe"])
    }
}

@Suite("Yeelight strip")
struct DeskLightTests {
    @Test func stripIdentification() {
        var settings = DeskLightSettings(target: DeskTarget(host: "192.168.1.8", deviceID: nil))
        #expect(settings.isStrip)
        settings.target?.provider = .govee
        #expect(!settings.isStrip)
        settings.name = "Monitor strip"
        #expect(settings.isStrip)
        settings.target?.provider = .hue
        settings.target?.archetype = "classic_bulb"
        #expect(!settings.isStrip)
    }

    @Test(arguments: ["stripe", "strip1", "yeelink.light.strip1"])
    func supportedModels(_ model: String) throws {
        let packet = "HTTP/1.1 200 OK\r\nLocation: yeelight://192.168.1.4:55443\r\nID: 0x1234\r\nmodel: \(model)\r\n"
        #expect(DeskTarget.advertised(packet, from: "192.168.1.4")?.deviceID == "0x1234")
        #expect(DeskTarget.advertised(packet, from: "192.168.1.5") == nil)
        #expect(DeskTarget.advertised(packet.replacingOccurrences(of: model, with: "bulb"), from: "192.168.1.4") == nil)
        let state = try LightState(["off", "15", "255", model])
        #expect(!state.on && state.brightness == 15 && state.rgb == 255)
    }

    @Test func rejectInvalidInput() {
        for bad in ["", "hostname", "127.0.0.1", "255.255.255.255", "10.0.0.1:80", "224.1.2.3"] {
            #expect(!DeskTarget.validHost(bad))
        }
        #expect(throws: LightError.wrongDevice) { try LightState(["on", "45", "255", "color"]) }
        #expect(throws: LightError.invalid) { try LightState(["on", "111", "255", "stripe"]) }
        #expect(throws: LightError.black) { try LightChange(rgb: 0).commands(milliseconds: 0) }
    }

    @Test func wallpaperSelectionAndFallback() async {
        let pixels: [UInt8] = [10, 50, 100, 255, 200, 70, 10, 255, 12, 52, 102, 255, 0, 0, 0, 0]
        let dominant = WallpaperColor.dominant(pixels)
        #expect(dominant == 0x0b3365)
        #expect(WallpaperColor.dominant([0, 0, 0, 255]) == nil)
        let missing = URL(fileURLWithPath: NSTemporaryDirectory()).appendingPathComponent(UUID().uuidString)
        #expect(await WallpaperColor.read(missing) == nil)
        var settings = DeskLightSettings(wakeColor: .wallpaper, overrideBrightness: true, rgb: 0xff00ff)
        #expect(settings.wakeChange(wallpaper: dominant) == LightChange(power: true, rgb: dominant, brightness: 65))
        #expect(settings.wakeChange() == LightChange(power: true, rgb: 0xff00ff, brightness: 65))
        settings.wakeColor = .fixed
        #expect(settings.wakeChange(wallpaper: dominant).rgb == 0xff00ff)
        settings.wakeColor = .unchanged
        #expect(settings.wakeChange(wallpaper: dominant).rgb == nil)
    }

    @Test func wallpaperFile() async {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let rgb = await WallpaperColor.read(root.appendingPathComponent("images/menu.png"))
        #expect(rgb != nil)
    }

    @Test @MainActor func refreshKeepsNoticeUntilConfirmed() async throws {
        let strip = RecordingStrip(failures: 1)
        let light = DeskLightController(defaults: nil, client: strip)
        light.settings = DeskLightSettings(target: .init(host: "192.168.1.8", deviceID: nil))
        light.refresh()
        for _ in 0..<300 where light.busy { try await Task.sleep(for: .milliseconds(10)) }
        let notice = try #require(light.problem)
        light.refresh()
        #expect(light.problem == notice)
        for _ in 0..<300 where light.busy { try await Task.sleep(for: .milliseconds(10)) }
        #expect(light.problem == nil)
        #expect(light.state?.brightness == 60)
        #expect(await strip.changes.isEmpty)
    }

    @Test @MainActor func retryMissingNetwork() async throws {
        let strip = RecordingStrip(failures: 1)
        let light = DeskLightController(defaults: nil, client: strip)
        light.settings = DeskLightSettings(target: .init(host: "192.168.1.8", deviceID: nil), wake: true)
        light.followMonitor(on: true) { _ in }
        for _ in 0..<300 where light.busy { try await Task.sleep(for: .milliseconds(10)) }
        #expect(light.state?.on == true)
        #expect(await strip.changes.count == 2)
    }

    @Test @MainActor func coalescesManualChangesWithoutTouchingWake() async throws {
        let strip = ManualStrip()
        let light = DeskLightController(defaults: nil, client: strip)
        light.select(.init(host: "192.168.1.8", deviceID: nil))
        for _ in 0..<300 where light.busy { try await Task.sleep(for: .milliseconds(10)) }
        light.settings.overrideBrightness = true
        light.settings.brightness = 71
        light.settings.overrideBrightness = false
        light.settings.rgb = 300
        light.adjustManual(rgb: 255, brightness: 60)
        #expect(!light.busy)
        #expect(await strip.changes.isEmpty)
        for level in 1...52 { light.adjustManual(brightness: level) }
        light.adjustManual(rgb: 500)
        for _ in 0..<300 {
            if await !strip.changes.isEmpty { break }
            try await Task.sleep(for: .milliseconds(10))
        }
        #expect(light.state?.brightness == 60)
        for color in 501...580 { light.adjustManual(rgb: color) }
        light.adjustManual(brightness: 53)
        light.refresh()
        #expect(light.pendingManual == LightChange(rgb: 580, brightness: 53))
        await strip.release()
        for _ in 0..<300 where light.busy { try await Task.sleep(for: .milliseconds(10)) }
        #expect(await strip.changes == [LightChange(rgb: 500, brightness: 52), LightChange(rgb: 580, brightness: 53)])
        #expect(light.state?.brightness == 53 && light.state?.rgb == 580)
        #expect(light.settings.brightness == 71 && light.settings.rgb == 300)
        #expect(light.settings.wakeChange().brightness == nil)
        light.settings.overrideBrightness = true
        #expect(light.settings.wakeChange().brightness == 71)
        light.adjustManual(rgb: 999)
        for _ in 0..<300 where light.busy { try await Task.sleep(for: .milliseconds(10)) }
        #expect(light.problem == LightError.rejected.localizedDescription)
        #expect(light.pendingManual == nil && !light.canAdjustManually)
    }

    @Test func manualChangesRequireFreshPower() throws {
        let off = try LightState(["off", "42", "100", "stripe"])
        let on = try LightState(["on", "42", "100", "stripe"])
        for request in [LightChange(rgb: 300), LightChange(brightness: 43), LightChange(rgb: 300, brightness: 43)] {
            #expect(!request.shouldSend(to: off))
            #expect(request.shouldSend(to: on))
        }
        #expect(!LightChange(rgb: 100, brightness: 42).shouldSend(to: on))
        #expect(LightChange(power: true, brightness: 53).shouldSend(to: off))
    }

    @Test func commandPlan() throws {
        var settings = DeskLightSettings()
        #expect(!settings.wake && !settings.sleep)
        #expect(settings.wakeChange() == LightChange(power: true))
        settings.overrideBrightness = true
        #expect(settings.wakeChange() == LightChange(power: true, brightness: 65))
        settings.wakeColor = .fixed
        let commands = try settings.wakeChange().commands(milliseconds: 300)
        #expect(commands.map { $0.0 } == ["set_power", "set_rgb", "set_bright"])
        #expect(commands[1].1[0] as? Int == settings.rgb)
        #expect(commands[2].1[1] as? String == "smooth")
        let off = try LightChange(power: false).commands(milliseconds: 0)
        #expect(off.count == 1 && off[0].1[0] as? String == "off" && off[0].1[1] as? String == "sudden")
    }

    @Test @MainActor func localNameAndPreferences() async throws {
        let key = UUID().uuidString
        let store = try #require(UserDefaults(suiteName: key))
        defer { store.removePersistentDomain(forName: key) }
        let fake = RecordingStrip()
        let light = DeskLightController(defaults: store, client: fake)
        #expect(light.settings.displayName == "Light strip")
        light.select(.init(host: "192.168.1.4", deviceID: "0xab"))
        light.settings.name = "  \n "
        #expect(light.settings.displayName == "Light strip")
        light.settings.name = " Window "
        light.settings.wake = true
        light.settings.rgb = 0x123456
        light.settings.wakeColor = .fixed
        light.settings.transitionMS = 1000
        let restored = DeskLightController(defaults: store, client: fake)
        #expect(restored.settings == light.settings)
        #expect(restored.settings.displayName == "Window")
        restored.followMonitor(on: false) { _ in }
        #expect(!restored.busy)
        restored.select(.init(host: "192.168.1.5", deviceID: nil))
        #expect(!restored.settings.wake && restored.settings.displayName == "Light strip")
        #expect(await fake.changes.isEmpty)
    }
}

@Suite("Live wallpaper")
struct WallpaperFollowTests {
    private let lg = WallpaperDisplay(id: "lg", name: "TV", primary: true, externalLG: true)
    private let retina = WallpaperDisplay(id: "built-in", name: "Laptop", primary: false, externalLG: false)

    @Test func independentSource() {
        let displays = [retina, lg]
        #expect(WallpaperDisplay.resolve(displays, selected: nil, automatic: nil) == lg)
        #expect(WallpaperDisplay.resolve(displays, selected: nil, automatic: retina.id) == retina)
        #expect(WallpaperDisplay.resolve(displays, selected: retina.id, automatic: lg.id) == retina)
        #expect(WallpaperDisplay.resolve([lg], selected: retina.id, automatic: lg.id) == nil)
        #expect(lg.label.contains("Primary") && retina.label.contains("Secondary"))
        let moved = WallpaperDisplay(id: retina.id, name: "Renamed", primary: true, externalLG: false)
        #expect(WallpaperDisplay.resolve([moved, lg], selected: retina.id, automatic: nil) == moved)
    }

    @Test func legacySettingsAndSelection() throws {
        let target = DeskTarget(host: "192.168.1.4", deviceID: "0x1234")
        let old = DeskLightSettings(target: target, name: "Reading lamp", wake: true, sleep: true, wakeColor: .wallpaper)
        let data = try JSONEncoder().encode(old)
        var settings = try JSONDecoder().decode(DeskLightSettings.self, from: data)
        #expect(settings == old && !settings.followsWallpaper)
        settings.wallpaperDisplayUUID = retina.id
        settings.wallpaperDisplayName = retina.name
        settings.liveWallpaper = true
        let restored = try JSONDecoder().decode(DeskLightSettings.self, from: JSONEncoder().encode(settings))
        #expect(restored == settings && restored.followsWallpaper)
        settings.wakeColor = .fixed
        #expect(!settings.followsWallpaper)
    }

    @Test func freshStatusProtectsPowerAndBrightness() throws {
        let color = LightChange(rgb: 200, onlyIfOn: true)
        let on = try LightState(["on", "42", "100", "stripe"])
        let off = try LightState(["off", "42", "100", "stripe"])
        let matched = try LightState(["on", "42", "200", "stripe"])
        #expect(!color.shouldSend(to: off))
        #expect(!color.shouldSend(to: matched))
        #expect(color.shouldSend(to: on))
        #expect(try color.commands(milliseconds: 300).map { $0.0 } == ["set_rgb"])
        #expect(!LightChange(power: true, rgb: 200, onlyIfOn: true).shouldSend(to: on))
        #expect(!LightChange(rgb: 200, brightness: 80, onlyIfOn: true).shouldSend(to: on))
    }

    @Test @MainActor func storeHintsSurviveAtomicReplacements() async throws {
        let directory = FileManager.default.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: directory) }
        let index = directory.appending(path: "Index.plist")
        try Data([0]).write(to: index)
        var hints = 0
        let watch = WallpaperStore.changes(in: directory)
            .debounce(for: .milliseconds(50), scheduler: DispatchQueue.main)
            .sink { hints += 1 }
        defer { watch.cancel() }
        for value: UInt8 in [1, 2] {
            let previous = hints
            try Data([value]).write(to: index, options: .atomic)
            for _ in 0..<200 where hints == previous { try await Task.sleep(for: .milliseconds(10)) }
            #expect(hints > previous)
        }
    }

    @Test @MainActor func updateOnlyOnChange() async throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
        let first = try #require(await WallpaperFile.inspect(root.appendingPathComponent("images/menu.png")))
        let second = try #require(await WallpaperFile.inspect(root.appendingPathComponent("images/menu-dark.png")))
        let client = RecordingStrip()
        let light = DeskLightController(defaults: nil, client: client)
        light.settings = DeskLightSettings(target: .init(host: "192.168.1.8", deviceID: nil),
                                           wakeColor: .wallpaper, liveWallpaper: true, overrideBrightness: true)
        light.settings.transitionMS = 1000
        await light.updateWallpaper(first)
        for _ in 0..<200 where light.busy { try await Task.sleep(for: .milliseconds(10)) }
        await light.updateWallpaper(first)
        await light.updateWallpaper(.init(url: first.url, modified: Date.distantPast, size: first.size))
        #expect(!light.busy)
        #expect(await client.changes.count == 1)
        light.setAwake(false)
        await light.updateWallpaper(second)
        #expect(!light.busy)
        light.setAwake(true)
        await light.updateWallpaper(second)
        for _ in 0..<200 where light.busy { try await Task.sleep(for: .milliseconds(10)) }
        let changes = await client.changes
        #expect(changes.count == 2)
        #expect(await client.transitions == [1000, 1000])
        #expect(changes.allSatisfy { $0.onlyIfOn && $0.rgb != nil && $0.power == nil && $0.brightness == nil })
        light.settings.liveWallpaper = false
        await light.updateWallpaper(first)
        #expect(!light.busy)
    }
}
