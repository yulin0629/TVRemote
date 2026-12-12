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
    private var pending: [String: NetService] = [:]

    func start() {
        stop()
        problem = nil
        let search = NetServiceBrowser()
        browser = search
        search.delegate = self
        search.searchForServices(ofType: "_androidtvremote2._tcp.", inDomain: "local.")
    }

    func stop() {
        browser?.stop()
        browser = nil
        pending.values.forEach { $0.stop() }
        pending.removeAll()
        devices.removeAll()
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didFind service: NetService, moreComing: Bool) {
        guard browser === self.browser else { return }
        pending[service.name] = service
        service.delegate = self
        service.resolve(withTimeout: 8)
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didRemove service: NetService, moreComing: Bool) {
        guard browser === self.browser else { return }
        pending.removeValue(forKey: service.name)?.stop()
        devices.removeAll { $0.name == service.name }
    }

    func netServiceBrowser(_ browser: NetServiceBrowser, didNotSearch errorDict: [String: NSNumber]) {
        guard browser === self.browser else { return }
        problem = "搜尋失敗，請在「設定」允許區域網路存取後重試。"
    }

    func netServiceDidResolveAddress(_ sender: NetService) {
        guard pending[sender.name] === sender, let host = sender.hostName,
              let port = UInt16(exactly: sender.port), port > 0 else { return }
        let tv = Television(id: host.lowercased(), name: sender.name, host: host, port: port)
        devices.removeAll { $0.id == tv.id }
        devices.append(tv)
        devices.sort { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        problem = nil
    }

    func netService(_ sender: NetService, didNotResolve errorDict: [String: NSNumber]) {
        guard pending[sender.name] === sender else { return }
        problem = "無法解析「\(sender.name)」的位址，請重試或輸入 IP。"
    }
}
