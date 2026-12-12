import Foundation
import Network
import Observation

struct Television: Codable, Identifiable, Equatable {
    let id: String
    let name: String
    let host: String
    let port: UInt16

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
    private var browser: NetServiceBrowser?
    private var castBrowser: NetServiceBrowser?
    private var casts: [String: NetService] = [:]
    var onCastChange: (() -> Void)?

    func castTarget(at host: NWEndpoint.Host) -> CastTarget? {
        // The TV may use link-local IPv6 for Remote and only advertise its
        // other addresses for Cast. Always dial the pinned connection's peer.
        let peers = pending.values.compactMap { $0.addresses }.map { Set($0.compactMap(CastTarget.ip)) }
        return casts.values.lazy.compactMap { CastTarget(host: host, service: $0, peers: peers) }.first
    }

    private var pending: [String: NetService] = [:]

    func start() {
        stop()
        problem = nil
        let search = NetServiceBrowser()
        browser = search
        search.delegate = self
        search.searchForServices(ofType: "_androidtvremote2._tcp.", inDomain: "local.")
        let receivers = NetServiceBrowser()
        castBrowser = receivers
        receivers.delegate = self
        receivers.searchForServices(ofType: "_googlecast._tcp.", inDomain: "local.")
    }

    func stop() {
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
        if browser === castBrowser {
            casts[service.name] = service
        } else if browser === self.browser {
            pending[service.name] = service
        } else { return }
        service.delegate = self
        service.resolve(withTimeout: 8)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        if browser === castBrowser {
            casts.removeValue(forKey: service.name)?.stop()
            onCastChange?()
            return
        }
        guard browser === self.browser else { return }
        pending.removeValue(forKey: service.name)?.stop()
        devices.removeAll { $0.name == service.name }
        onCastChange?()
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
        guard browser === self.browser else { return }
        problem = "搜尋失敗，請在「設定」允許區域網路存取後重試。"
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        if casts[sender.name] === sender { onCastChange?(); return }
        guard pending[sender.name] === sender, let host = sender.hostName,
              let port = UInt16(exactly: sender.port), port > 0 else { return }
        let tv = Television(id: host.lowercased(), name: sender.name, host: host, port: port)
        devices.removeAll { $0.id == tv.id }
        devices.append(tv)
        devices.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        onCastChange?()
        problem = nil
    }

    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        guard pending[sender.name] === sender else { return }
        problem = "無法解析「\(sender.name)」的位址，請重試或輸入 IP。"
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
