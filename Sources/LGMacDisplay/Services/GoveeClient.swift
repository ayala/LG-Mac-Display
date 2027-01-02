import Darwin
import Foundation

enum GoveeLAN {
    struct Message: Codable, Sendable {
        struct Payload: Codable, Sendable {
            var cmd: String
            var data: Fields
        }
        var msg: Payload
        init(_ cmd: String, _ fields: Fields = Fields()) { msg = Payload(cmd: cmd, data: fields) }
    }

    struct RGB: Codable, Sendable { let r, g, b: Int }
    struct Fields: Codable, Sendable {
        var account_topic: String?
        var device: String?
        var sku: String?
        var ip: String?
        var onOff: Int?
        var brightness: Int?
        var color: RGB?
        var colorTemInKelvin: Int?
        var value: Int?
    }

    static func target(_ packet: Message, sender: String) -> DeskTarget? {
        let data = packet.msg.data
        guard packet.msg.cmd == "scan", data.ip == sender, DeskTarget.local(sender),
              let id = data.device, !id.isEmpty, id.count <= 80,
              let model = data.sku, !model.isEmpty, model.count <= 32 else { return nil }
        return DeskTarget(host: sender, deviceID: id.uppercased(), provider: .govee, label: "Govee \(model)")
    }

    static func status(_ packet: Message) throws -> LightState {
        let data = packet.msg.data
        guard packet.msg.cmd == "devStatus", let power = data.onOff, (0...1).contains(power),
              let brightness = data.brightness, let color = data.color,
              [color.r, color.g, color.b].allSatisfy({ (0...255).contains($0) }) else { throw LightError.wrongDevice }
        return try LightState(on: power == 1, brightness: brightness,
                              rgb: color.r << 16 | color.g << 8 | color.b)
    }

    static func commands(_ change: LightChange) throws -> [Message] {
        _ = try change.commands(milliseconds: 0)
        var result: [Message] = []
        if let on = change.power { result.append(Message("turn", Fields(value: on ? 1 : 0))) }
        if let rgb = change.rgb {
            let color = RGB(r: rgb >> 16, g: rgb >> 8 & 255, b: rgb & 255)
            result.append(Message("colorwc", Fields(color: color, colorTemInKelvin: 0)))
        }
        if let level = change.brightness { result.append(Message("brightness", Fields(value: level))) }
        return result
    }
}

/// All Govee replies go to UDP 4002. A single nonblocking socket demultiplexes
/// them by sender so a missing light cannot hold up another light's requests.
actor GoveeClient: DeskLightClientProtocol {
    private var fd: Int32 = -1
    private var users = 0
    private var found: [String: DeskTarget] = [:]
    private var replies: [String: GoveeLAN.Message] = [:]

    private func acquire() throws {
        if users == 0 {
            var local = lightAddress("0.0.0.0", 4002)
            let socketFD = socket(AF_INET, SOCK_DGRAM, 0)
            guard socketFD >= 0 else { throw LightError.unavailable }
            guard fcntl(socketFD, F_SETFL, O_NONBLOCK) == 0,
                  withLightAddress(&local, { bind(socketFD, $0, $1) }) == 0 else {
                close(socketFD)
                throw LightError.port
            }
            fd = socketFD
        }
        users += 1
    }

    private func release() {
        users -= 1
        if users == 0 {
            close(fd)
            fd = -1
            replies.removeAll()
            found.removeAll()
        }
    }

    private func send(_ message: GoveeLAN.Message, to host: String, port: UInt16 = 4003) throws {
        try Task.checkCancellation()
        let bytes = Array(try JSONEncoder().encode(message))
        var destination = lightAddress(host, port)
        guard withLightAddress(&destination, {
            sendto(fd, bytes, bytes.count, 0, $0, $1)
        }) == bytes.count else { throw LightError.unavailable }
    }

    private func receive() {
        var bytes = [UInt8](repeating: 0, count: 4096)
        for _ in 0..<64 {
            var sender = sockaddr_in()
            var size = socklen_t(MemoryLayout<sockaddr_in>.size)
            let n = withUnsafeMutablePointer(to: &sender) { pointer in
                pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    recvfrom(fd, &bytes, 4096, 0, $0, &size)
                }
            }
            guard n > 0 else { return }
            let host = DeskTarget.ipv4(sender.sin_addr)
            guard DeskTarget.local(host),
                  let packet = try? JSONDecoder().decode(GoveeLAN.Message.self, from: Data(bytes.prefix(n))) else { continue }
            if let target = GoveeLAN.target(packet, sender: host), let id = target.deviceID {
                found[id] = target
            } else if packet.msg.cmd == "devStatus" {
                replies[host] = packet
            }
        }
    }

    private func scan() throws {
        try send(.init("scan", .init(account_topic: "reserve")), to: "239.255.255.250", port: 4001)
    }

    func discover() async throws -> [DeskTarget] {
        try acquire()
        defer { release() }
        try scan()
        let deadline = ContinuousClock.now + .seconds(2)
        while ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(40))
            receive()
        }
        return found.values.sorted { $0.host < $1.host }
    }

    private func read(_ host: String) async throws -> LightState {
        receive()
        replies[host] = nil
        try send(.init("devStatus"), to: host)
        let deadline = ContinuousClock.now + .seconds(1)
        while ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(35))
            receive()
            if let packet = replies.removeValue(forKey: host) { return try GoveeLAN.status(packet) }
        }
        throw LightError.unavailable
    }

    func perform(_ target: DeskTarget, change: LightChange?, milliseconds: Int) async throws -> LightState {
        guard let id = target.deviceID, target.brand == .govee else { throw LightError.invalid }
        try acquire()
        defer { release() }
        found[id] = nil
        try scan()
        let deadline = ContinuousClock.now + .milliseconds(1500)
        while found[id] == nil && ContinuousClock.now < deadline {
            try await Task.sleep(for: .milliseconds(35))
            receive()
        }
        guard let host = found[id]?.host else { throw LightError.unavailable }
        let current = try await read(host)
        guard let change, change.shouldSend(to: current) else { return current }
        for command in try GoveeLAN.commands(change) {
            try await AutomaticPowerOn.validate()
            try send(command, to: host)
            try await Task.sleep(for: .milliseconds(100))
        }
        for _ in 0..<3 {
            try await Task.sleep(for: .milliseconds(160))
            let actual = try await read(host)
            if change.confirmed(by: actual) { return actual }
        }
        throw LightError.unconfirmed
    }
}
