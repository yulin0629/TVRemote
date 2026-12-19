import Foundation

// Optional, read-only Tizen services on the already authorized receiver. Use fixed
// paths on its private address, never a URL from SSDP, DIAL or a redirect.
struct SamsungStatus {
    let host: String
    let session: URLSession

    private func read(_ endpoint: String, action: String? = nil) async -> SamsungXML? {
        guard !Task.isCancelled, Television.samsungAddress(host)?.host == host,
              let url = URL(string: "http://\(host):" + endpoint) else { return nil }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 2)
        if let action {
            let namespace = "urn:schemas-upnp-org:service:RenderingControl:1"
            request.httpMethod = "POST"
            request.setValue("text/xml; charset=\"utf-8\"", forHTTPHeaderField: "Content-Type")
            request.setValue("\"\(namespace)#\(action)\"", forHTTPHeaderField: "SOAPAction")
            request.httpBody = Data("""
            <?xml version="1.0" encoding="utf-8"?>
            <s:Envelope xmlns:s="http://schemas.xmlsoap.org/soap/envelope/" s:encodingStyle="http://schemas.xmlsoap.org/soap/encoding/">
            <s:Body><u:\(action) xmlns:u="\(namespace)"><InstanceID>0</InstanceID><Channel>Master</Channel></u:\(action)></s:Body></s:Envelope>
            """.utf8)
        }
        do {
            let (bytes, response) = try await session.bytes(for: request)
            guard (response as? HTTPURLResponse)?.statusCode == 200, response.url == url,
                  response.expectedContentLength <= 65536 else { return nil }
            var data = Data()
            for try await byte in bytes {
                guard data.count < 65536, !Task.isCancelled else { return nil }
                data.append(byte)
            }
            return SamsungXML(data)
        } catch { return nil }
    }

    func volumeMaximum() async -> Int? {
        await read("9197/RenderingControl_1.xml")?.volumeMaximum
    }

    func audio(maximum: Int?) async -> (level: Int?, muted: Bool?) {
        let endpoint = "9197/upnp/control/RenderingControl1"
        async let mute = read(endpoint, action: "GetMute")
        guard let maximum else { return await (nil, mute?.muted) }
        let volume = await read(endpoint, action: "GetVolume")
        return await (volume?.level(maximum: maximum), mute?.muted)
    }

    func youtubeScreen() async -> String? {
        await read("8080/ws/app/YouTube")?.screen
    }
}

// A range belongs to one stateVariable. Do not use another control's maximum
// or an inactive application's screenId.
final class SamsungXML: NSObject, XMLParserDelegate {
    private var path = [String]()
    private var text = ""
    private var values = [String: String]()
    private(set) var volumeMaximum: Int?

    init?(_ data: Data) {
        guard data.count <= 65536, !data.contains(0), let xml = String(data: data, encoding: .utf8),
              !xml.contains("<!"), !xml.isEmpty else { return nil }
        super.init()
        let parser = XMLParser(data: data)
        parser.shouldProcessNamespaces = true
        parser.shouldResolveExternalEntities = false
        parser.delegate = self
        guard parser.parse(), parser.parserError == nil, path.isEmpty else { return nil }
    }

    func parser(_ parser: XMLParser, didStartElement name: String, namespaceURI: String?,
                qualifiedName: String?, attributes: [String: String]) {
        guard path.count < 12 else { parser.abortParsing(); return }
        path.append(name)
        text = ""
        if path == ["scpd", "serviceStateTable", "stateVariable"] { values.removeAll(keepingCapacity: true) }
    }

    func parser(_ parser: XMLParser, foundCharacters string: String) { text += string }

    func parser(_ parser: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let key = path.joined(separator: "/")
        switch key {
        case "service/name", "service/state", "service/additionalData/screenId",
             "Envelope/Body/GetVolumeResponse/CurrentVolume", "Envelope/Body/GetMuteResponse/CurrentMute",
             "scpd/serviceStateTable/stateVariable/name",
             "scpd/serviceStateTable/stateVariable/allowedValueRange/minimum",
             "scpd/serviceStateTable/stateVariable/allowedValueRange/maximum",
             "scpd/serviceStateTable/stateVariable/allowedValueRange/step":
            guard values[key] == nil else { parser.abortParsing(); return }
            values[key] = text.trimmingCharacters(in: .whitespacesAndNewlines)
        default: break
        }
        if key == "scpd/serviceStateTable/stateVariable", values[key + "/name"] == "Volume" {
            let range = key + "/allowedValueRange/"
            guard volumeMaximum == nil else { parser.abortParsing(); return }
            if values[range + "minimum"] == "0", (values[range + "step"] ?? "1") == "1",
               let maximum = values[range + "maximum"].flatMap(Int.init), (1...65535).contains(maximum) {
                volumeMaximum = maximum
            }
        }
        text = ""
        _ = path.popLast()
    }

    func level(maximum: Int?) -> Int? {
        guard let maximum, maximum > 0,
              let number = values["Envelope/Body/GetVolumeResponse/CurrentVolume"].flatMap(Int.init),
              (0...maximum).contains(number) else { return nil }
        return number
    }

    var muted: Bool? {
        switch values["Envelope/Body/GetMuteResponse/CurrentMute"]?.lowercased() {
        case "1", "true": return true
        case "0", "false": return false
        default: return nil
        }
    }

    var screen: String? {
        guard values["service/name"] == "YouTube", values["service/state"] == "running",
              let id = values["service/additionalData/screenId"], (1...256).contains(id.utf8.count),
              id.utf8.allSatisfy({ (48...57).contains($0) || (65...90).contains($0) ||
                  (97...122).contains($0) || $0 == 45 || $0 == 95 }) else { return nil }
        return id
    }
}
