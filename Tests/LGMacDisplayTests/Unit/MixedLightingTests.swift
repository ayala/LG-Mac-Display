import Foundation
import Testing
@testable import LGMacDisplay

private actor FakeHue: HueTransportProtocol {
    static let id = "11111111-2222-3333-4444-555555555555"
    static let bridge = "001788fffe123456"
    static let token = "mock-bridge-app-token"
    var posts = 0
    var writes: [Data] = []
    var accept = false
    var rejectWrite = false
    func pressButton() { accept = true }
    func reject() { rejectWrite = true }

    func request(host: String, bridge: String?, path: String, method: String, key: String?, body: Data?) async throws -> Data {
        if path == "/api/config" {
            #expect(key == nil)
            return Data(#"{"bridgeid":"001788FFFE123456"}"#.utf8)
        }
        #expect(bridge == Self.bridge)
        if path == "/api" {
            #expect(key == nil && method == "POST")
            posts += 1
            guard accept else { return Data(#"[{"error":{"type":101}}]"#.utf8) }
            return Data(#"[{"success":{"username":"mock-bridge-app-token"}}]"#.utf8)
        }
        guard key == Self.token else { throw LightError.link }
        if method == "PUT", let body {
            writes.append(body)
            if rejectWrite { return Data(#"{"data":[],"errors":[{}]}"#.utf8) }
            return Data(#"{"data":[{"rid":"11111111-2222-3333-4444-555555555555"}],"errors":[]}"#.utf8)
        }
        let level = writes.isEmpty ? 50 : 72
        return Data("""
        {"errors":[],"data":[
          {"id":"\(Self.id)","metadata":{"name":"Monitor","archetype":"hue_lightstrip"},"on":{"on":true},
           "dimming":{"brightness":\(level)},"color":{"xy":{"x":0.70,"y":0.30}}},
          {"id":"11111111-2222-3333-4444-555555555556","metadata":{"name":"Lamp"},"on":{"on":false}}
        ]}
        """.utf8)
    }
}

@Suite("Mixed local lighting")
struct MixedLightingTests {
    @Test @MainActor func migrateSaveRemoveAndDeduplicate() throws {
        let suite = UUID().uuidString
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let legacy = DeskLightSettings(target: DeskTarget(host: "192.168.1.8", deviceID: "0x8"),
                                       name: "Desk", wake: true, sleep: true, wakeColor: .wallpaper,
                                       liveWallpaper: true, overrideBrightness: true, brightness: 43, transitionMS: 2000)
        defaults.set(try JSONEncoder().encode(legacy), forKey: "yeelightDeskStrip")
        let store = LightingStore(defaults: defaults)
        #expect(store.selected?.settings == legacy)
        let monitor = DeskTarget(host: "192.168.1.9", deviceID: "LED", provider: .govee)
        try store.add(monitor)
        store.selected?.settings.name = "Monitor"
        store.selected?.settings.brightness = 88
        #expect(throws: LightError.duplicate) { try store.add(monitor) }
        #expect(throws: LightError.duplicate) { try store.add(.init(host: "192.168.1.8", deviceID: nil)) }
        let restored = LightingStore(defaults: defaults)
        #expect(restored.lights.count == 2)
        #expect(restored.lights.first?.settings == legacy)
        let second = try #require(restored.lights.last)
        #expect(second.settings.name == "Monitor" && second.settings.brightness == 88 && !second.settings.wake)
        restored.remove(second)
        #expect(restored.selected?.settings == legacy)
        restored.remove(try #require(restored.selected))
        #expect(LightingStore(defaults: defaults).lights.isEmpty)
    }

    @Test func goveePacketsAndConfirmation() throws {
        let packet = Data(#"{"msg":{"cmd":"scan","data":{"ip":"192.168.1.9","device":"aa:bb","sku":"H619D"}}}"#.utf8)
        let message = try JSONDecoder().decode(GoveeLAN.Message.self, from: packet)
        #expect(GoveeLAN.target(message, sender: "192.168.1.9")?.deviceID == "AA:BB")
        #expect(GoveeLAN.target(message, sender: "192.168.1.10") == nil)
        let request = LightChange(power: true, rgb: 0x123456, brightness: 77)
        let commands = try GoveeLAN.commands(request)
        #expect(commands.map { $0.msg.cmd } == ["turn", "colorwc", "brightness"])
        #expect(commands[1].msg.data.color?.g == 52)
        #expect(commands[1].msg.data.colorTemInKelvin == 0)
        #expect(commands[2].msg.data.value == 77)
        let reply = Data(#"{"msg":{"cmd":"devStatus","data":{"onOff":1,"brightness":77,"color":{"r":18,"g":52,"b":86}}}}"#.utf8)
        let state = try GoveeLAN.status(JSONDecoder().decode(GoveeLAN.Message.self, from: reply))
        #expect(request.confirmed(by: state))
        #expect(!LightChange(brightness: 35).confirmed(by: state))
        #expect(throws: LightError.self) { try GoveeLAN.status(message) }
        #expect(throws: LightError.self) { try GoveeLAN.commands(.init(rgb: 0)) }
    }

    @Test @MainActor func bridgeRegistrationAndIndependentLights() async throws {
        let transport = FakeHue()
        let keys = MockKeychainManager()
        let client = HueClient(transport: transport, keychain: keys)
        let host = "192.168.1.3"
        await #expect(throws: LightError.link) { try await client.lights(host: host, pair: false) }
        await #expect(throws: LightError.link) { try await client.lights(host: host, pair: true) }
        await transport.pressButton()
        let targets = try await client.lights(host: host, pair: true)
        #expect(targets.count == 2)
        #expect(DeskLightSettings(target: targets[1]).isStrip)
        #expect(!DeskLightSettings(target: targets[0]).isStrip)
        #expect(!targets[0].supportsColor && !targets[0].supportsBrightness)
        #expect(targets[1].supportsColor && targets[1].supportsBrightness)
        #expect(try !String(decoding: JSONEncoder().encode(targets), as: UTF8.self).contains(FakeHue.token))
        let store = LightingStore()
        for target in targets { try store.add(target) }
        store.remove(store.lights[0])
        #expect(try await client.lights(host: host, pair: false) == targets)
        #expect(await transport.posts == 2)
        let update = LightChange(rgb: 0xff0000, brightness: 72)
        let state = try await client.perform(targets[1], change: update, milliseconds: 30)
        #expect(state.brightness == 72)
        let writes = await transport.writes
        #expect(writes.count == 1)
        let body = try #require(JSONSerialization.jsonObject(with: writes[0]) as? [String: Any])
        #expect(body["on"] == nil && body["color"] != nil)
        #expect((body["dynamics"] as? [String: Int])?["duration"] == 30)
        _ = try await client.perform(targets[0], change: update, milliseconds: 0)
        #expect(await transport.writes.count == 1)
        await transport.reject()
        await #expect(throws: LightError.rejected) { try await client.perform(targets[1], change: .init(power: false), milliseconds: 0) }
    }

    @Test func bridgeSafetyAndCapabilities() throws {
        #expect(HueTrust.roots.count == 2)
        #expect(!HueClient.validID("not-a-bridge"))
        #expect(!DeskTarget.local("127.0.0.1") && !DeskTarget.local("8.8.8.8"))
        let white = DeskTarget(host: "10.0.0.3", deviceID: "light", provider: .hue, colorCapable: false, dimmable: false)
        let settings = DeskLightSettings(target: white, wakeColor: .wallpaper, liveWallpaper: true, overrideBrightness: true)
        #expect(!settings.followsWallpaper)
        #expect(settings.wakeChange(wallpaper: 10) == LightChange(power: true))
        #expect(HuePoint(rgb: 0xff0000).matches(HuePoint(x: 0.70, y: 0.30)))
    }
}
