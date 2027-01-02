import Darwin
import Foundation

final class DeskLightClient: DeskLightClientProtocol {
    let govee = GoveeClient()
    let hue = HueClient()

    func discover() async throws -> [DeskTarget] {
        try await offMain { try Self.search() }
    }

    func perform(_ target: DeskTarget, change: LightChange?, milliseconds: Int) async throws -> LightState {
        switch target.brand {
        case .hue: return try await hue.perform(target, change: change, milliseconds: milliseconds)
        case .govee: return try await govee.perform(target, change: change, milliseconds: milliseconds)
        case .yeelight: break
        }
        return try await offMain {
            guard DeskTarget.validHost(target.host) else { throw LightError.invalid }
            // Firmware 50 returns an empty get_prop id. Resolve the selected ID again
            // before writing, even if DHCP has reassigned its last address.
            let session: StripSession
            let state: LightState
            do {
                (session, state) = try Self.connect(target)
            } catch LightError.unavailable where change?.power == true {
                // A waking interface can lose the first multicast packet. Only retry
                // the read-only handshake, never replay a partially applied scene.
                try await Task.sleep(for: .milliseconds(250))
                (session, state) = try Self.connect(target)
            }
            guard let change, change.shouldSend(to: state) else { return state }
            let commands = try change.commands(milliseconds: milliseconds)
            for (method, params) in commands {
                try await AutomaticPowerOn.validate()
                guard try session.request(method, params) == ["ok"] else { throw LightError.rejected }
            }
            // get_prop may still report the previous color during a fade.
            try await Task.sleep(for: .milliseconds(milliseconds + 50))
            return try session.status()
        }
    }

    private static func connect(_ target: DeskTarget) throws -> (StripSession, LightState) {
        var host = target.host
        if let id = target.deviceID {
            guard let match = try search(id: id).first else { throw LightError.unavailable }
            host = match.host
        }
        let session = try StripSession(host: host)
        return (session, try session.status())
    }

    private func offMain<T: Sendable>(_ body: @escaping @Sendable () async throws -> T) async throws -> T {
        // Inherit the automatic power check across the off-main handshake.
        let task = Task(priority: .utility, operation: body)
        return try await withTaskCancellationHandler { try await task.value } onCancel: { task.cancel() }
    }

    private static func search(id: String? = nil) throws -> [DeskTarget] {
        var list: UnsafeMutablePointer<ifaddrs>?
        guard getifaddrs(&list) == 0 else { throw LightError.unavailable }
        defer { freeifaddrs(list) }
        var sockets = [pollfd]()
        defer { for entry in sockets { close(entry.fd) } }
        let message = Array("M-SEARCH * HTTP/1.1\r\nHOST: 239.255.255.250:1982\r\nMAN: \"ssdp:discover\"\r\nST: wifi_bulb\r\n\r\n".utf8)
        var group = lightAddress("239.255.255.250", 1982)
        var next = list
        while let current = next?.pointee {
            next = current.ifa_next
            let required = UInt32(IFF_UP | IFF_RUNNING | IFF_MULTICAST)
            guard current.ifa_flags & required == required, current.ifa_flags & UInt32(IFF_LOOPBACK) == 0,
                  let addr = current.ifa_addr, addr.pointee.sa_family == AF_INET else { continue }
            var local = UnsafeRawPointer(addr).load(as: sockaddr_in.self)
            local.sin_port = 0
            let fd = socket(AF_INET, SOCK_DGRAM, 0)
            guard fd >= 0 else { continue }
            guard fcntl(fd, F_SETFL, O_NONBLOCK) == 0,
                  withLightAddress(&local, { bind(fd, $0, $1) }) == 0,
                  setsockopt(fd, IPPROTO_IP, IP_MULTICAST_IF, &local.sin_addr, 4) == 0,
                  withLightAddress(&group, { sendto(fd, message, message.count, 0, $0, $1) }) == message.count
            else { close(fd); continue }
            sockets.append(pollfd(fd: fd, events: Int16(POLLIN), revents: 0))
        }
        guard !sockets.isEmpty else { throw LightError.unavailable }
        let deadline = ContinuousClock.now + .seconds(2)
        var found = [String: DeskTarget]()
        var bytes = [UInt8](repeating: 0, count: 4096)
        while ContinuousClock.now < deadline {
            try Task.checkCancellation()
            let count = nfds_t(sockets.count)
            guard poll(&sockets, count, 75) > 0 else { continue }
            for entry in sockets where entry.revents & Int16(POLLIN) != 0 {
                var sender = sockaddr_in()
                var size = socklen_t(MemoryLayout<sockaddr_in>.size)
                let n = withUnsafeMutablePointer(to: &sender) { pointer in
                    pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                        recvfrom(entry.fd, &bytes, 4096, 0, $0, &size)
                    }
                }
                guard n > 0, let device = DeskTarget.advertised(String(decoding: bytes.prefix(n), as: UTF8.self),
                    from: DeskTarget.ipv4(sender.sin_addr)), let key = device.deviceID else { continue }
                if key == id { return [device] }
                found[key] = device
            }
        }
        return id == nil ? found.values.sorted { $0.host < $1.host } : []
    }
}

func lightAddress(_ host: String, _ port: UInt16) -> sockaddr_in {
    var addr = sockaddr_in()
    addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
    addr.sin_family = sa_family_t(AF_INET)
    addr.sin_port = port.bigEndian
    addr.sin_addr.s_addr = inet_addr(host)
    return addr
}

func withLightAddress<T>(_ addr: inout sockaddr_in, _ body: (UnsafePointer<sockaddr>, socklen_t) -> T) -> T {
    withUnsafePointer(to: &addr) { ptr in
        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { body($0, socklen_t(MemoryLayout<sockaddr_in>.size)) }
    }
}

private final class StripSession {
    private let fd: Int32
    private var buffer = Data()
    private var sequence = 0
    private let deadline = ContinuousClock.now + .seconds(9)

    init(host: String) throws {
        fd = socket(AF_INET, SOCK_STREAM, 0)
        var yes: Int32 = 1
        var remote = lightAddress(host, 55443)
        guard fd >= 0, fcntl(fd, F_SETFL, O_NONBLOCK) == 0,
              setsockopt(fd, SOL_SOCKET, SO_NOSIGPIPE, &yes, 4) == 0,
              withLightAddress(&remote, { connect(fd, $0, $1) }) == 0 || errno == EINPROGRESS else {
            throw LightError.unavailable
        }
        try waitFor(POLLOUT, until: .now + .seconds(2))
        var errorCode: Int32 = 0
        var size = socklen_t(MemoryLayout.size(ofValue: errorCode))
        guard getsockopt(fd, SOL_SOCKET, SO_ERROR, &errorCode, &size) == 0, errorCode == 0 else {
            throw LightError.unavailable
        }
    }

    deinit { if fd >= 0 { close(fd) } }

    private func waitFor(_ event: Int32, until limit: ContinuousClock.Instant) throws {
        var entry = pollfd(fd: fd, events: Int16(event), revents: 0)
        while ContinuousClock.now < min(limit, deadline) {
            try Task.checkCancellation()
            let result = poll(&entry, 1, 75)
            if result > 0, entry.revents & entry.events != 0 { return }
            if result != 0 { break }
        }
        throw LightError.unavailable
    }

    func status() throws -> LightState {
        try LightState(request("get_prop", ["power", "bright", "rgb", "model"]))
    }

    func request(_ method: String, _ params: [Any]) throws -> [String] {
        let limit = ContinuousClock.now + .seconds(2)
        sequence += 1
        var data = try JSONSerialization.data(withJSONObject: ["id": sequence, "method": method, "params": params])
        data.append(contentsOf: [13, 10])
        while !data.isEmpty {
            try waitFor(POLLOUT, until: limit)
            try Task.checkCancellation()
            let sent = data.withUnsafeBytes { send(fd, $0.baseAddress, $0.count, 0) }
            guard sent > 0 else { throw LightError.unavailable }
            data.removeFirst(sent)
        }
        var chunk = [UInt8](repeating: 0, count: 2048)
        while buffer.count <= 16384 {
            if let end = buffer.firstIndex(of: 10) {
                let line = buffer[..<end]
                buffer.removeSubrange(...end)
                guard let reply = try JSONSerialization.jsonObject(with: line) as? [String: Any] else { throw LightError.invalid }
                // Property notifications can arrive between command replies.
                guard reply["id"] as? Int == sequence else { continue }
                guard let result = reply["result"] as? [String] else { throw LightError.rejected }
                return result
            }
            try waitFor(POLLIN, until: limit)
            let received = recv(fd, &chunk, 2048, 0)
            guard received > 0 else { throw LightError.unavailable }
            buffer.append(contentsOf: chunk.prefix(received))
        }
        throw LightError.invalid
    }
}
