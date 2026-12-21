import CryptoKit
import Foundation
import Network

// A BRAVIA may stop advertising Remote v2 in standby. A magic packet can
// restore networking on some models but cannot confirm that the screen is on.
struct SonyWake: Codable, Equatable {
    static let service = "TVRemote.sony.wake"
    let endpoint: Endpoint
    let pinDigest: Data

    struct Endpoint: Codable, Equatable {
        let host: String
        let mac: Data

        init?(peer: NWEndpoint.Host, addresses: Set<Data>) {
            let remote: Data
            switch peer {
            case .ipv4(let address): remote = address.rawValue
            case .ipv6(let address): remote = address.rawValue
            default: return nil
            }
            let hosts = addresses.filter { $0.count == 4 }
            let adapters = Set(addresses.compactMap(Self.adapter))
            guard addresses.contains(remote), hosts.count == 1,
                  let bytes = hosts.first, let ip = IPv4Address(bytes),
                  Television.samsungAddress(ip.debugDescription) != nil,
                  adapters.count == 1, let adapter = adapters.first else { return nil }
            host = ip.debugDescription
            mac = adapter
        }

        // Only a link-local Modified EUI-64 derived from a universal unicast
        // IEEE address. Never infer an adapter from an IPv4 address or TV name.
        private static func adapter(_ bytes: Data) -> Data? {
            let b = Array(bytes)
            guard b.count == 16, b[0] == 0xfe, b[1] == 0x80, b[2..<8].allSatisfy({ $0 == 0 }),
                  b[8] & 3 == 2, b[11] == 0xff, b[12] == 0xfe else { return nil }
            let mac = Data([b[8] ^ 2, b[9], b[10], b[13], b[14], b[15]])
            return mac.contains(where: { $0 != 0 }) ? mac : nil
        }
    }

    init(endpoint: Endpoint, pin: Data) {
        self.endpoint = endpoint
        self.pinDigest = Data(SHA256.hash(data: pin))
    }

    func matches(_ pin: Data) -> Bool { pinDigest == Data(SHA256.hash(data: pin)) }

    static func load(_ id: String) -> Self? {
        try? LocalCredential.read(Self.self, service: service, id: id)
    }

    static func remember(_ tv: Television, endpoint: Endpoint) {
        guard let pin = try? RemoteIdentity.load(tv.id)?.pinnedServer else { return }
        let target = Self(endpoint: endpoint, pin: pin)
        guard load(tv.id) != target else { return }
        try? LocalCredential.write(target, service: service, id: tv.id)
    }
}

extension Television {
    // An older pairing may have a model name but no saved wake address yet.
    var braviaName: Bool {
        let label = name.uppercased()
        return !samsung && (label.hasPrefix("KD-") || label.hasPrefix("XR-") || label.contains("BRAVIA"))
    }
}

extension Discovery {
    func sonyEndpoint(for tv: Television, peer: NWEndpoint.Host) -> SonyWake.Endpoint? {
        guard let addresses = resolvedAddresses(for: tv) else { return nil }
        return SonyWake.Endpoint(peer: peer, addresses: addresses)
    }
}
