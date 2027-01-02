import Foundation

final class HueClient: Sendable {
    private let transport: any HueTransportProtocol
    private let keychain: any KeychainManagerProtocol
    private let path = "/clip/v2/resource/light"

    init(transport: any HueTransportProtocol = HueTransport(), keychain: any KeychainManagerProtocol = KeychainManager()) {
        self.transport = transport
        self.keychain = keychain
    }

    static func validID(_ id: String) -> Bool { id.utf8.count == 16 && id.allSatisfy(\.isHexDigit) }

    private func key(_ id: String) throws -> String {
        guard Self.validID(id) else { throw LightError.bridge }
        let data: Data?
        do { data = try keychain.loadSecret(account: "hue.bridge." + id) }
        catch { throw LightError.credential }
        guard let data, let value = String(data: data, encoding: .utf8), Self.validKey(value) else { throw LightError.link }
        return value
    }

    private static func validKey(_ value: String) -> Bool {
        (10...128).contains(value.utf8.count) && value.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
    }

    private struct Identity: Decodable { let bridgeid: String }
    private struct Registration: Decodable {
        struct Success: Decodable { let username: String }
        let success: Success?
    }

    private struct Light: Decodable {
        struct Metadata: Decodable {
            let name: String
            let archetype: String?
        }
        struct Power: Decodable { let on: Bool }
        struct Dimming: Decodable { let brightness: Double }
        struct Color: Decodable { let xy: HuePoint; let gamut: HuePoint.Gamut? }
        let id: String
        let metadata: Metadata
        let on: Power
        let dimming: Dimming?
        let color: Color?

        func state() throws -> LightState {
            guard (0...100).contains(dimming?.brightness ?? 100) else { throw LightError.invalid }
            return try LightState(on: on.on, brightness: max(1, Int((dimming?.brightness ?? 100).rounded())),
                                  rgb: color?.xy.rgb ?? 0)
        }
    }

    private struct Response<Item: Decodable>: Decodable {
        struct Failure: Decodable {}
        let errors: [Failure]
        let data: [Item]
    }
    private struct Receipt: Decodable { let rid: String }

    private func read(_ host: String, _ bridge: String, _ key: String, id: String? = nil) async throws -> [Light] {
        let data = try await transport.request(host: host, bridge: bridge, path: path + (id.map { "/" + $0 } ?? ""),
                                               method: "GET", key: key, body: nil)
        guard let reply = try? JSONDecoder().decode(Response<Light>.self, from: data),
              reply.errors.isEmpty else { throw LightError.rejected }
        return reply.data.filter { UUID(uuidString: $0.id) != nil && (id == nil || $0.id == id) }
    }

    /// Only an explicit Pair action requests a new key. Listing uses the existing bridge account.
    func lights(host: String, pair: Bool) async throws -> [DeskTarget] {
        guard DeskTarget.local(host) else { throw LightError.invalid }
        let info = try await transport.request(host: host, bridge: nil, path: "/api/config", method: "GET", key: nil, body: nil)
        guard let bridge = try? JSONDecoder().decode(Identity.self, from: info).bridgeid.lowercased(),
              Self.validID(bridge) else { throw LightError.bridge }
        if pair {
            let body = Data(#"{"devicetype":"lgtvmonitor#mac"}"#.utf8)
            let data = try await transport.request(host: host, bridge: bridge, path: "/api", method: "POST", key: nil, body: body)
            guard let result = try? JSONDecoder().decode([Registration].self, from: data),
                  let username = result.first?.success?.username, Self.validKey(username) else { throw LightError.link }
            do { try keychain.saveSecret(Data(username.utf8), account: "hue.bridge." + bridge) }
            catch { throw LightError.credential }
        }
        return try await read(host, bridge, key(bridge)).map {
            DeskTarget(host: host, deviceID: $0.id, provider: .hue, bridgeID: bridge, label: $0.metadata.name,
                       colorCapable: $0.color != nil, dimmable: $0.dimming != nil, archetype: $0.metadata.archetype)
        }.sorted { ($0.label ?? "") < ($1.label ?? "") }
    }

    func perform(_ target: DeskTarget, change: LightChange?, milliseconds: Int) async throws -> LightState {
        guard let bridge = target.bridgeID, let id = target.deviceID, UUID(uuidString: id) != nil,
              DeskTarget.local(target.host), (0...5000).contains(milliseconds) else { throw LightError.invalid }
        let token = try key(bridge)
        guard let light = try await read(target.host, bridge, token, id: id).first else { throw LightError.wrongDevice }
        let current = try light.state()
        guard let change, change.shouldSend(to: current) else { return current }
        _ = try change.commands(milliseconds: milliseconds)
        var fields: [String: Any] = [:]
        if let on = change.power { fields["on"] = ["on": on] }
        if let level = change.brightness {
            guard light.dimming != nil else { throw LightError.wrongDevice }
            fields["dimming"] = ["brightness": level]
        }
        var requestedXY: HuePoint?
        if let rgb = change.rgb {
            guard let color = light.color else { throw LightError.wrongDevice }
            let xy = HuePoint(rgb: rgb).clipped(to: color.gamut)
            fields["color"] = ["xy": ["x": xy.x, "y": xy.y]]
            requestedXY = xy
        }
        if light.dimming != nil { fields["dynamics"] = ["duration": milliseconds] }
        let body = try JSONSerialization.data(withJSONObject: fields)
        try Task.checkCancellation()
        try await AutomaticPowerOn.validate()
        let data = try await transport.request(host: target.host, bridge: bridge, path: path + "/" + id,
                                               method: "PUT", key: token, body: body)
        guard let receipt = try? JSONDecoder().decode(Response<Receipt>.self, from: data), receipt.errors.isEmpty,
              receipt.data.contains(where: { $0.rid == id }) else { throw LightError.rejected }
        try await Task.sleep(for: .milliseconds(milliseconds + 100))
        for _ in 0..<3 {
            guard let result = try await read(target.host, bridge, token, id: id).first else { throw LightError.wrongDevice }
            let state = try result.state()
            let colorConfirmed = requestedXY.map { result.color?.xy.matches($0) == true } ?? true
            if change.confirmed(by: state, compareRGB: false), colorConfirmed { return state }
            try await Task.sleep(for: .milliseconds(200))
        }
        throw LightError.unconfirmed
    }
}
