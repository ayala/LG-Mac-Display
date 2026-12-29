import Foundation

enum LightBrand: String, Codable, CaseIterable, Sendable {
    case yeelight = "Yeelight", govee = "Govee", hue = "Philips Hue"
}

struct DeskTarget: Codable, Equatable, Sendable {
    var host: String
    let deviceID: String?
    // Older installations stored just the Yeelight host and optional device ID.
    var provider: LightBrand?
    var bridgeID: String?
    var label: String?
    var colorCapable: Bool?
    var dimmable: Bool?
    var archetype: String?
    var brand: LightBrand { provider ?? .yeelight }
    var supportsColor: Bool { colorCapable ?? true }
    var supportsBrightness: Bool { dimmable ?? true }

    func matches(_ other: DeskTarget) -> Bool {
        guard brand == other.brand, bridgeID == other.bridgeID else { return false }
        if let deviceID, let second = other.deviceID { return deviceID == second }
        return host == other.host
    }

    static func local(_ host: String) -> Bool {
        guard validHost(host) else { return false }
        let b = host.split(separator: ".").compactMap { Int($0) }
        return b[0] == 10 || (b[0] == 192 && b[1] == 168) || (b[0] == 172 && (16...31).contains(b[1]))
    }

    static func ipv4(_ addr: in_addr) -> String {
        let ip = addr.s_addr.bigEndian
        return [24, 16, 8, 0].map { String((ip >> $0) & 255) }.joined(separator: ".")
    }

    static func supports(_ model: String) -> Bool {
        ["stripe", "strip1", "yeelink.light.strip1"].contains(model.lowercased())
    }

    static func validHost(_ host: String) -> Bool {
        var ip = in_addr()
        guard inet_pton(AF_INET, host, &ip) == 1, host == ipv4(ip) else { return false }
        let first = ip.s_addr.bigEndian >> 24
        return first > 0 && first < 224 && first != 127
    }

    static func advertised(_ packet: String, from host: String) -> Self? {
        var headers = [String: String]()
        for line in packet.split(whereSeparator: \.isNewline) {
            let pair = line.split(separator: ":", maxSplits: 1)
            if pair.count == 2 {
                headers[pair[0].lowercased()] = pair[1].trimmingCharacters(in: .whitespaces)
            }
        }
        guard validHost(host), headers["location"] == "yeelight://\(host):55443",
              supports(headers["model"] ?? ""), let id = headers["id"]?.lowercased(),
              id.hasPrefix("0x"), let value = UInt64(id.dropFirst(2), radix: 16), value != 0 else { return nil }
        return Self(host: host, deviceID: id)
    }
}

struct DeskLightSettings: Codable, Equatable, Sendable {
    var target: DeskTarget?
    var name = ""
    var displayName: String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? (target?.label ?? "Light strip") : trimmed
    }
    var isStrip: Bool {
        guard let target else { return false }
        // All Yeelight models accepted by DeskTarget.supports are strips.
        if target.brand == .yeelight { return true }
        if let kind = target.archetype?.lowercased(), !kind.isEmpty, kind != "unknown" {
            return kind.contains("strip")
        }
        // Govee discovery reports a SKU, and older Hue entries have no archetype.
        return [name, target.label ?? ""].contains { label in
            label.lowercased().split(whereSeparator: { !$0.isLetter })
                .contains { ["strip", "lightstrip", "ribbon", "ledstrip"].contains($0) }
        }
    }
    var wake = false
    var sleep = false
    enum WakeColor: String, Codable, Sendable { case unchanged, fixed, wallpaper }
    var wakeColor: WakeColor = .unchanged
    // Optional keys let installations before live matching retain their settings.
    var wallpaperDisplayUUID: String?
    var wallpaperDisplayName: String?
    var liveWallpaper: Bool?
    var followsWallpaper: Bool {
        target?.supportsColor == true && wakeColor == .wallpaper && liveWallpaper == true
    }
    var overrideBrightness = false
    var rgb = 0xFFAC70
    var brightness = 65
    var transitionMS = 300

    func wakeChange(wallpaper: Int? = nil) -> LightChange {
        let color = wakeColor == .wallpaper ? wallpaper ?? rgb : rgb
        return LightChange(power: true, rgb: target?.supportsColor == false || wakeColor == .unchanged || color == 0 ? nil : color,
                    brightness: overrideBrightness && target?.supportsBrightness != false ? brightness : nil)
    }
}

struct LightState: Equatable, Sendable {
    let on: Bool
    let brightness: Int
    let rgb: Int

    init(on: Bool, brightness: Int, rgb: Int) throws {
        guard (1...100).contains(brightness), (0...0xffffff).contains(rgb) else { throw LightError.invalid }
        self.on = on
        self.brightness = brightness
        self.rgb = rgb
    }

    init(_ result: [String]) throws {
        guard result.count == 4, DeskTarget.supports(result[3]) else { throw LightError.wrongDevice }
        guard ["on", "off"].contains(result[0]), let level = Int(result[1]), (1...100).contains(level),
              let color = Int(result[2]), (0...0xffffff).contains(color) else { throw LightError.invalid }
        on = result[0] == "on"
        brightness = level
        rgb = color
    }
}

struct LightChange: Equatable, Sendable {
    var power: Bool?
    var rgb: Int?
    var brightness: Int?

    var onlyIfOn = false

    func shouldSend(to state: LightState) -> Bool {
        // Live tracking must only ever issue a color adjustment to an already lit strip.
        if onlyIfOn {
            return state.on && power == nil && brightness == nil && rgb != nil && rgb != state.rgb
        }
        // Check fresh power at the socket, even if the Settings pane still shows On.
        if power != nil { return true }
        return state.on && ((rgb != nil && rgb != state.rgb) || (brightness != nil && brightness != state.brightness))
    }

    func confirmed(by state: LightState, compareRGB: Bool = true) -> Bool {
        if let power, state.on != power { return false }
        if power == nil, !state.on { return false }
        if let brightness, abs(brightness - state.brightness) > 1 { return false }
        if compareRGB, let rgb, state.rgb != rgb { return false }
        return true
    }

    func commands(milliseconds: Int) throws -> [(String, [Any])] {
        guard (0...5000).contains(milliseconds) else { throw LightError.invalid }
        let effect: [Any] = [milliseconds == 0 ? "sudden" : "smooth", max(30, milliseconds)]
        var commands = [(String, [Any])]()
        if let power { commands.append(("set_power", [power ? "on" : "off"] + effect)) }
        if let rgb {
            guard (1...0xffffff).contains(rgb) else { throw LightError.black }
            commands.append(("set_rgb", [rgb] + effect))
        }
        if let brightness {
            guard (1...100).contains(brightness) else { throw LightError.invalid }
            commands.append(("set_bright", [brightness] + effect))
        }
        return commands
    }
}

enum LightError: LocalizedError {
    case unavailable, wrongDevice, invalid, rejected, black, link, bridge, port, duplicate, unconfirmed, credential
    var errorDescription: String? {
        switch self {
        case .unavailable: "Light unavailable. Check its power, local network and connection settings."
        case .link: "Press the Hue Bridge link button, then choose Pair Bridge within 30 seconds."
        case .bridge: "Couldn’t verify the Hue Bridge. Check the address and update the bridge firmware."
        case .port: "Govee needs UDP port 4002. Close other LAN controllers and try again."
        case .duplicate: "That light is already saved. Select it from Saved light."
        case .unconfirmed: "The light didn’t confirm the change. Refresh its status and try again."
        case .credential: "Couldn’t access the Hue Bridge key in Keychain."
        case .wrongDevice: "The address did not identify a supported light."
        case .invalid: "Invalid light settings or response."
        case .rejected: "The light declined a command. Refresh its status and try again."
        case .black: "Choose a color other than black. Use Off to turn off the strip."
        }
    }
}
