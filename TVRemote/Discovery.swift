import Foundation
import Network
import Observation

struct Television: Codable, Identifiable, Equatable {
    let id: String
    let name: String
    let host: String
    let port: UInt16

    var samsung: Bool { id.hasPrefix("samsung:") || id.hasPrefix("samsung-ip:") }

    static func privateIPv4(_ host: String) -> Bool {
        guard let address = IPv4Address(host) else { return false }
        let b = address.rawValue
        return b[0] == 10 || (b[0] == 172 && (16...31).contains(b[1])) ||
               (b[0] == 192 && b[1] == 168) || (b[0] == 169 && b[1] == 254)
    }

    static func samsungAddress(_ value: String) -> Television? {
        let host = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard privateIPv4(host) else { return nil }
        return Television(id: "samsung-ip:" + host, name: "Samsung · " + host, host: host, port: 8002)
    }

    static func manual(_ value: String) -> Television? {
        let address = value.trimmingCharacters(in: .whitespacesAndNewlines)
        guard IPv4Address(address) != nil || IPv6Address(address) != nil else { return nil }
        return Television(id: address, name: address, host: address, port: 6466)
    }
}

@Observable
final class Discovery: NSObject, NetServiceBrowserDelegate, NetServiceDelegate {
    private(set) var devices: [Television] = []
    private(set) var problem: String?
    private(set) var failureCode: Int?
    private var browser: NetServiceBrowser?
    private var castBrowser: NetServiceBrowser?
    private var samsungBrowser: NetServiceBrowser?
    private var samsungServices: [String: NetService] = [:]
    var onTVChange: (() -> Void)?
    var onSamsungHost: ((String, NetService) -> Void)?

    func addSamsung(_ tv: Television, from service: NetService) {
        guard samsungServices[service.name] === service, tv.samsung else { return }
        addSamsung(tv)
    }

    func addSamsung(_ tv: Television) {
        guard tv.samsung else { return }
        guard !devices.contains(tv) else { return }
        devices.removeAll { $0.id == tv.id || ($0.samsung && $0.host == tv.host) }
        devices.append(tv)
        onTVChange?()
    }

    private var casts: [String: NetService] = [:]
    var onCastChange: (() -> Void)?

    func castTarget(at host: NWEndpoint.Host) -> CastTarget? {
        // The TV may use link-local IPv6 for Remote and only advertise its
        // other addresses for Cast. Always dial the pinned connection's peer.
        let peers = pending.values.compactMap { $0.addresses }.map { Set($0.compactMap(CastTarget.ip)) }
        return casts.values.lazy.compactMap { CastTarget(host: host, service: $0, peers: peers) }.first
    }

    private var pending: [String: NetService] = [:]

    func resolvedAddresses(for tv: Television) -> Set<Data>? {
        guard let service = pending[tv.name], service.hostName?.lowercased() == tv.host.lowercased(),
              service.port == Int(tv.port), let addresses = service.addresses else { return nil }
        return Set(addresses.compactMap(CastTarget.ip))
    }

    func start() {
        stop()
        problem = nil
        failureCode = nil
        let search = NetServiceBrowser()
        browser = search
        search.delegate = self
        search.searchForServices(ofType: "_androidtvremote2._tcp.", inDomain: "local.")
        let receivers = NetServiceBrowser()
        let samsung = NetServiceBrowser()
        samsungBrowser = samsung
        samsung.delegate = self
        samsung.searchForServices(ofType: "_airplay._tcp.", inDomain: "local.")
        castBrowser = receivers
        receivers.delegate = self
        receivers.searchForServices(ofType: "_googlecast._tcp.", inDomain: "local.")
    }

    func stop() {
        samsungBrowser?.stop()
        samsungBrowser = nil
        samsungServices.values.forEach { $0.stop() }
        samsungServices.removeAll()
        castBrowser?.stop()
        castBrowser = nil
        casts.values.forEach { $0.stop() }
        casts.removeAll()
        onCastChange?()
        browser?.stop()
        browser = nil
        pending.values.forEach { $0.stop() }
        pending.removeAll()
        devices.removeAll()
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        if browser === samsungBrowser {
            samsungServices[service.name] = service
        } else if browser === castBrowser {
            casts[service.name] = service
        } else if browser === self.browser {
            pending[service.name] = service
        } else { return }
        service.delegate = self
        service.resolve(withTimeout: 8)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        if browser === samsungBrowser {
            if let old = samsungServices.removeValue(forKey: service.name) {
                let ips = samsungAddresses(old)
                devices.removeAll { $0.samsung && ips.contains($0.host) }
                old.stop()
            }
            return
        }
        if browser === castBrowser {
            casts.removeValue(forKey: service.name)?.stop()
            onCastChange?()
            return
        }
        guard browser === self.browser else { return }
        pending.removeValue(forKey: service.name)?.stop()
        devices.removeAll { !$0.samsung && $0.name == service.name }
        onCastChange?()
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
        guard browser === self.browser || browser === castBrowser || browser === samsungBrowser else { return }
        failureCode = errorDict[NetService.errorCode]?.intValue
        guard browser === self.browser else { return }
        problem = String(localized: "discovery_failed")
    }

    private func samsungAddresses(_ sender: NetService) -> [String] {
        (sender.addresses ?? []).compactMap { data in
            guard let ip = CastTarget.ip(data), let address = IPv4Address(ip) else { return nil }
            return Television.samsungAddress(address.debugDescription)?.host
        }
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        if samsungServices[sender.name] === sender {
            // AirPlay is only a discovery hint. Probe Tizen exclusively for Samsung advertisements.
            guard let data = sender.txtRecordData(),
                  let manufacturer = NetService.dictionary(fromTXTRecord: data)["manufacturer"],
                  String(decoding: manufacturer, as: UTF8.self).lowercased().hasPrefix("samsung"),
                  let ip = samsungAddresses(sender).first else { return }
            onSamsungHost?(ip, sender)
            return
        }
        if casts[sender.name] === sender { onCastChange?(); return }
        guard pending[sender.name] === sender, let host = sender.hostName,
              let port = UInt16(exactly: sender.port), port > 0 else { return }
        let tv = Television(id: host.lowercased(), name: sender.name, host: host, port: port)
        devices.removeAll { $0.id == tv.id }
        devices.append(tv)
        devices.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        onCastChange?()
        onTVChange?()
        problem = nil
        failureCode = nil
    }

    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        guard pending[sender.name] === sender else { return }
        failureCode = errorDict[NetService.errorCode]?.intValue
        problem = String(format: String(localized: "resolve_failed"), sender.name)
    }
}

struct CastTarget: Equatable, Sendable {
    let host: NWEndpoint.Host
    let id: UUID

    static func ip(_ address: Data) -> Data? {
        guard address.count >= 2 else { return nil }
        switch Int32(address[1]) {
        case AF_INET where address.count >= MemoryLayout<sockaddr_in>.size:
            return address.subdata(in: 4..<8)
        case AF_INET6 where address.count >= MemoryLayout<sockaddr_in6>.size:
            return address.subdata(in: 8..<24)
        default: return nil
        }
    }

    init?(host: NWEndpoint.Host, service: NetService, peers: [Set<Data>]) {
        let remote: Data
        switch host {
        case .ipv4(let address): remote = address.rawValue
        case .ipv6(let address): remote = address.rawValue
        default: return nil
        }
        guard service.port == 8009, let addresses = service.addresses else { return nil }
        let cast = Set(addresses.compactMap(Self.ip))
        guard cast.contains(remote) || peers.contains(where: { $0.contains(remote) && !$0.isDisjoint(with: cast) }),
              let record = service.txtRecordData(),
              let data = NetService.dictionary(fromTXTRecord: record)["id"],
              let raw = String(data: data, encoding: .utf8), raw.utf8.count == 32, raw.allSatisfy(\.isHexDigit)
        else { return nil }
        var uuid = raw
        for offset in [20, 16, 12, 8] { uuid.insert("-", at: uuid.index(uuid.startIndex, offsetBy: offset)) }
        guard let id = UUID(uuidString: uuid) else { return nil }
        self.host = host
        self.id = id
    }
}
