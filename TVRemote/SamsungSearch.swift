import Darwin
import Foundation

// On the same network a Samsung display can answer only one of these services.
// Keep UDP unconnected because the reply may arrive from an ephemeral port.
enum SamsungSearch {
    private static let services = [
        "urn:schemas-upnp-org:device:MediaRenderer:1",
        "urn:dial-multiscreen-org:service:dial:1"
    ]

    struct LAN {
        let local: UInt32
        let index: UInt32
        let peers: [UInt32]

        init?(local: UInt32, mask: UInt32, index: UInt32) {
            let hostMask = ~mask
            guard index > 0, (3...255).contains(hostMask), hostMask & (hostMask + 1) == 0,
                  local >> 24 == 10 || local >> 20 == 0xac1 || local >> 16 == 0xc0a8 else { return nil }
            let network = local & mask
            let broadcast = network | hostMask
            guard local > network, local < broadcast else { return nil }
            self.local = local
            self.index = index
            peers = ((network + 1)..<broadcast).filter { $0 != local }
        }

        // On small tethered networks the receiver can be reachable over HTTPS
        // even when neither UDP service returns a datagram to the app.
        var allowsDirectLookup: Bool { peers.count <= 13 } // /28 or smaller

        static func attached() -> [Self] {
            var head: UnsafeMutablePointer<ifaddrs>?
            guard getifaddrs(&head) == 0, let head else { return [] }
            defer { freeifaddrs(head) }
            var results: [Self] = []
            for entry in sequence(first: head, next: { $0.pointee.ifa_next }) {
                let item = entry.pointee
                let flags = Int32(bitPattern: item.ifa_flags)
                guard flags & (IFF_UP | IFF_BROADCAST | IFF_POINTOPOINT | IFF_LOOPBACK) == (IFF_UP | IFF_BROADCAST),
                      let addr = item.ifa_addr, addr.pointee.sa_family == AF_INET, let mask = item.ifa_netmask else { continue }
                func number(_ ptr: UnsafePointer<sockaddr>) -> UInt32 {
                    ptr.withMemoryRebound(to: sockaddr_in.self, capacity: 1) { $0.pointee.sin_addr.s_addr.bigEndian }
                }
                if let lan = Self(local: number(addr), mask: number(mask), index: if_nametoindex(item.ifa_name)) {
                    results.append(lan)
                }
            }
            return results
        }
    }

    static func isSamsungResponse(_ bytes: ArraySlice<UInt8>) -> Bool {
        guard bytes.count < 4096, let text = String(bytes: bytes, encoding: .utf8) else { return false }
        let lines = text.lowercased().components(separatedBy: "\r\n")
        guard lines.first == "http/1.1 200 ok" else { return false }
        var samsung = false, media = false
        for line in lines.dropFirst().prefix(while: { !$0.isEmpty }) {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let value = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
            switch line[..<colon] {
            case "server": samsung = value.hasPrefix("samsung-") || value.contains("samsung_upnp_sdk/")
            case "st": media = services.contains { value == $0.lowercased() }
            default: continue
            }
        }
        return samsung && media
    }

    private static func host(_ addr: in_addr) -> String {
        var ip = addr
        var text = [CChar](repeating: 0, count: Int(INET_ADDRSTRLEN))
        inet_ntop(AF_INET, &ip, &text, socklen_t(text.count))
        return String(cString: text)
    }

    private static func address(_ ip: UInt32, port: UInt16) -> sockaddr_in {
        var addr = sockaddr_in()
        addr.sin_len = UInt8(MemoryLayout<sockaddr_in>.size)
        addr.sin_family = sa_family_t(AF_INET)
        addr.sin_port = port.bigEndian
        addr.sin_addr.s_addr = ip.bigEndian
        return addr
    }

    // Only unicast to the same freshly verified, directly attached TV.
    // iOS broadcast would require a separate multicast entitlement.
    private static func wakeTarget(_ device: SamsungDevice, _ grant: SamsungGrant) -> (UInt32, Data)? {
        guard device.powerOn == false, device.certificate == grant.certificate,
              let mac = device.wakeAddress ?? grant.wakeAddress,
              let packet = wakePacket(mac), let ip = localPeer(device.tv.host) else { return nil }
        return (ip, packet)
    }

    static func powerReport(_ device: SamsungDevice, grant: SamsungGrant) -> ControlSession {
        .samsung(powerOn: device.powerOn, canWake: wakeTarget(device, grant) != nil)
    }

    static func wake(_ device: SamsungDevice, grant: SamsungGrant) throws {
        guard let (ip, packet) = wakeTarget(device, grant) else {
            throw CommandError(String(localized: "cannot_wake"))
        }
        try sendWake(ip: ip, packet: packet)
    }

    static func wakeSony(_ endpoint: SonyWake.Endpoint) throws {
        let host = endpoint.host
        guard let packet = wakePacket(endpoint.mac), Television.samsungAddress(host) != nil else {
            throw CommandError(String(localized: "wake_send"))
        }
        let ip = inet_addr(host).bigEndian
        let routes = LAN.attached().filter { $0.peers.contains(ip) }.map { ($0.local, $0.index) }
        guard routes.count == 1, let route = routes.first else { throw CommandError(String(localized: "wake_send")) }
        try sendWake(ip: ip, packet: packet, via: route)
    }

    private static func sendWake(ip: UInt32, packet: Data, via route: (local: UInt32, index: UInt32)? = nil) throws {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { throw RemoteError.unsupported }
        defer { Darwin.close(fd) }
        if let route {
            var ttl: Int32 = 1
            guard bindSocket(fd, local: route.local, index: route.index),
                  setsockopt(fd, IPPROTO_IP, IP_TTL, &ttl, socklen_t(MemoryLayout.size(ofValue: ttl))) == 0 else {
                throw CommandError(String(localized: "wake_send"))
            }
        }
        var target = address(ip, port: 9)
        let sent = withUnsafePointer(to: &target) { pointer in
            pointer.withMemoryRebound(to: sockaddr.self, capacity: 1) { destination in
                packet.withUnsafeBytes { bytes in
                    sendto(fd, bytes.baseAddress, bytes.count, MSG_DONTWAIT, destination,
                           socklen_t(MemoryLayout<sockaddr_in>.size))
                }
            }
        }
        guard sent == packet.count else { throw CommandError(String(localized: "wake_send")) }
    }

    static func wakePacket(_ mac: Data) -> Data? {
        guard mac.count == 6, let first = mac.first, first & 1 == 0, mac.contains(where: { $0 != 0 }) else { return nil }
        var bytes = Data(repeating: 0xff, count: 6)
        for _ in 0..<16 { bytes.append(mac) }
        return bytes
    }

    private static func localPeer(_ host: String) -> UInt32? {
        guard Television.samsungAddress(host) != nil else { return nil }
        let ip = inet_addr(host).bigEndian
        return LAN.attached().contains { $0.peers.contains(ip) } ? ip : nil
    }

    static func search(found: @escaping @MainActor @Sendable (Television) -> Void) async {
        // Prefer a small hotspot bridge when Wi-Fi and tethering coexist.
        for lan in LAN.attached().sorted(by: { $0.peers.count < $1.peers.count }).prefix(2) {
            guard !Task.isCancelled else { return }
            if lan.allowsDirectLookup {
                await searchSmallLAN(lan, found: found)
            } else {
                await search(lan, found: found)
            }
        }
    }

    private static func searchSmallLAN(_ lan: LAN, found: @escaping @MainActor @Sendable (Television) -> Void) async {
        await withTaskGroup(of: Void.self) { group in
            for (offset, ip) in lan.peers.enumerated() {
                if offset >= 4 { await group.next() }
                guard !Task.isCancelled else { return }
                let candidate = host(in_addr(s_addr: ip.bigEndian))
                group.addTask {
                    guard !Task.isCancelled,
                          let device = try? await SamsungRemote.identify(host: candidate, timeout: 1.5),
                          !Task.isCancelled else { return }
                    await found(device.tv)
                }
            }
        }
    }

    private static func bindSocket(_ fd: Int32, local: UInt32, index: UInt32) -> Bool {
        var index = index
        var source = address(local, port: 0)
        let length = socklen_t(MemoryLayout<sockaddr_in>.size)
        guard setsockopt(fd, IPPROTO_IP, IP_BOUND_IF, &index, socklen_t(MemoryLayout.size(ofValue: index))) == 0
        else { return false }
        return withUnsafePointer(to: &source) { ptr in
            ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) { bind(fd, $0, length) }
        } == 0
    }

    private static func search(_ lan: LAN, found: @escaping @MainActor @Sendable (Television) -> Void) async {
        let fd = socket(AF_INET, SOCK_DGRAM, IPPROTO_UDP)
        guard fd >= 0 else { return }
        defer { close(fd) }
        guard bindSocket(fd, local: lan.local, index: lan.index) else { return }
        let length = socklen_t(MemoryLayout<sockaddr_in>.size)

        var pending = Set<UInt32>()
        var answered = Set<UInt32>()
        var buffer = [UInt8](repeating: 0, count: 4096)
        func receive() -> String? {
            var source = sockaddr_in()
            var size = length
            let count = withUnsafeMutablePointer(to: &source) { ptr in
                ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                    recvfrom(fd, &buffer, 4096, MSG_DONTWAIT, $0, &size)
                }
            }
            let ip = source.sin_addr.s_addr.bigEndian
            // Ignore LOCATION and all other addresses from the untrusted reply.
            guard count > 0, pending.contains(ip), isSamsungResponse(buffer.prefix(count)) else { return nil }
            pending.remove(ip)
            answered.insert(ip)
            return host(source.sin_addr)
        }

        await withTaskGroup(of: Void.self) { group in
            // Limit HTTPS work even if many hosts claim to be receivers.
            var identified = 0
            func identify(_ host: String, in group: inout TaskGroup<Void>) {
                guard !Task.isCancelled, identified < 8 else { return }
                identified += 1
                group.addTask {
                    guard !Task.isCancelled, let device = try? await SamsungRemote.identify(host: host),
                          !Task.isCancelled else { return }
                    await found(device.tv)
                }
            }
            for service in services {
                for (offset, ip) in lan.peers.enumerated() where !answered.contains(ip) {
                    guard !Task.isCancelled else { return }
                    var target = address(ip, port: 1900)
                    let host = host(target.sin_addr)
                    let question = "M-SEARCH * HTTP/1.1\r\nHOST: \(host):1900\r\nMAN: \"ssdp:discover\"\r\nMX: 1\r\nST: \(service)\r\n\r\n"
                    let sent = withUnsafePointer(to: &target) { ptr in
                        ptr.withMemoryRebound(to: sockaddr.self, capacity: 1) {
                            sendto(fd, question, question.utf8.count, MSG_DONTWAIT, $0, length)
                        }
                    }
                    if sent > 0 { pending.insert(ip) }
                    if offset % 4 == 3 {
                        do { try await Task.sleep(for: .milliseconds(24)) } catch { return }
                        if let host = receive() { identify(host, in: &group) }
                    }
                }
            }
            for _ in 0..<45 {
                guard !pending.isEmpty, !Task.isCancelled else { return }
                if let host = receive() { identify(host, in: &group) }
                do { try await Task.sleep(for: .milliseconds(30)) } catch { return }
            }
        }
    }
}
