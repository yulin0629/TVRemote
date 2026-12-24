import Foundation
import Security

// Tizen's remote service has its own consent dialog. Never send a Google TV identity to it.
struct SamsungDevice {
    let tv: Television
    let certificate: Data
    let powerOn: Bool?
    let wakeAddress: Data?

    init(data: Data, host: String, certificate: Data) throws {
        guard !certificate.isEmpty, data.count <= 65536,
              let root = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let device = root["device"] as? [String: Any], device["OS"] as? String == "Tizen",
              let rawID = device["duid"] as? String ?? root["id"] as? String,
              let id = UUID(uuidString: rawID.hasPrefix("uuid:") ? String(rawID.dropFirst(5)) : rawID),
              let support = root["isSupport"] as? String,
              let flags = try JSONSerialization.jsonObject(with: Data(support.utf8)) as? [String: Any],
              Self.supported(flags["remote_available"]),
              Self.supported(flags["remote_fourDirections"]),
              Self.supported(device["TokenAuthSupport"] ?? flags["TokenAuthSupport"]) else {
            throw RemoteError.unsupported
        }
        let name = (device["name"] as? String ?? root["name"] as? String ?? "")
            .split(whereSeparator: { $0.isWhitespace }).joined(separator: " ")
        tv = Television(id: "samsung:" + id.uuidString, name: name.isEmpty ? "Samsung TV" : String(name.prefix(64)),
                        host: host, port: 8002)
        self.certificate = certificate
        switch (device["PowerState"] as? String)?.lowercased() {
        case "on": powerOn = true
        case "standby", "off": powerOn = false
        default: powerOn = nil
        }
        // Only the active adapter can wake this receiver. Some TVs mask
        // the address or expose just their Wi-Fi adapter while using LAN.
        let wired = (device["networkType"] as? String)?.lowercased() == "wired"
        wakeAddress = Self.mac(device[wired ? "wiredMac" : "wifiMac"] as? String)
    }

    static func mac(_ value: String?) -> Data? {
        guard let value, value.utf8.count == 17 else { return nil }
        let parts = value.split(separator: value.contains("-") ? "-" : ":", omittingEmptySubsequences: false)
        guard parts.count == 6 else { return nil }
        let bytes = parts.compactMap { $0.count == 2 && $0.allSatisfy(\.isHexDigit) ? UInt8($0, radix: 16) : nil }
        guard bytes.count == 6, bytes[0] & 1 == 0, bytes.contains(where: { $0 != 0 }) else { return nil }
        return Data(bytes)
    }

    private static func supported(_ value: Any?) -> Bool {
        (value as? Bool) == true || (value as? String)?.lowercased() == "true"
    }
}

struct SamsungGrant: Codable {
    let certificate: Data
    let token: String
    var wakeAddress: Data?
    static let service = "TVRemote.samsung"

    static func load(for device: SamsungDevice) throws -> Self? {
        let saved = try LocalCredential.read(Self.self, service: service, id: device.tv.id)
        if let saved, saved.certificate != device.certificate { throw RemoteError.changedTV }
        return saved
    }
}

// Use a fresh, redirect-free session for each endpoint. The initial HTTPS probe has
// no credentials. Pin its leaf before the WebSocket handshake can send a token.
private final class SamsungTrust: NSObject, URLSessionTaskDelegate, @unchecked Sendable {
    let expected: Data?
    private let lock = NSLock()
    private var leaf: Data?
    var certificate: Data? { lock.withLock { leaf } }

    init(expected: Data?) { self.expected = expected }

    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse, newRequest request: URLRequest,
                    completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }

    func urlSession(_ session: URLSession, task: URLSessionTask, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        urlSession(session, didReceive: challenge, completionHandler: completionHandler)
    }

    func urlSession(_ session: URLSession, didReceive challenge: URLAuthenticationChallenge,
                    completionHandler: @escaping (URLSession.AuthChallengeDisposition, URLCredential?) -> Void) {
        guard challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
              let trust = challenge.protectionSpace.serverTrust,
              let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
              let cert = chain.first else { completionHandler(.cancelAuthenticationChallenge, nil); return }
        let data = SecCertificateCopyData(cert) as Data
        guard expected == nil || expected == data else { completionHandler(.cancelAuthenticationChallenge, nil); return }
        lock.withLock { leaf = data }
        completionHandler(.useCredential, URLCredential(trust: trust))
    }

    func session() -> URLSession {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.connectionProxyDictionary = [:]
        return URLSession(configuration: config, delegate: self, delegateQueue: nil)
    }
}

enum SamsungProtocol {
    static func key(_ key: TVKey, action: TVKey.Action) -> String? {
        let name: String
        switch key {
        case .up: name = "UP"
        case .down: name = "DOWN"
        case .left: name = "LEFT"
        case .right: name = "RIGHT"
        case .ok: name = "ENTER"
        case .home: name = "HOME"
        case .back: name = "RETURN"
        case .louder: name = "VOLUP"
        case .quieter: name = "VOLDOWN"
        case .mute: name = "MUTE"
        case .input: name = "SOURCE"
        case .power where action == .tap: name = "POWER"
        case .play: name = "PLAY"
        case .pause: name = "PAUSE"
        case .fastForward: name = "FF"
        case .rewind: name = "REWIND"
        default: return nil
        }
        let cmd = action == .longStart ? "Press" : action == .longEnd ? "Release" : "Click"
        return #"{"method":"ms.remote.control","params":{"Cmd":"\#(cmd)","DataOfCmd":"KEY_\#(name)","Option":"false","TypeOfRemote":"SendRemoteKey"}}"#
    }

    struct Event: Decodable {
        let event: String
        let data: Payload?
        struct Payload: Decodable { let token: String? }
        private enum CodingKeys: CodingKey { case event, data }
        init(from decoder: Decoder) throws {
            let values = try decoder.container(keyedBy: CodingKeys.self)
            event = try values.decode(String.self, forKey: .event)
            data = try? values.decode(Payload.self, forKey: .data)
        }

        func authorizedToken(previous: String?) throws -> String? {
            switch event {
            case "ms.channel.connect":
                guard let value = data?.token ?? previous, (1...256).contains(value.utf8.count),
                      value.utf8.allSatisfy({ $0 >= 48 && $0 <= 57 }) else { throw RemoteError.invalidPacket }
                return value
            case "ms.channel.unauthorized", "ms.channel.timeOut", "ms.channel.timeout":
                throw CommandError(String(localized: "samsung_allow"))
            case "ms.error": throw CommandError(String(localized: "samsung_action"))
            default: return nil
            }
        }
    }
}

@MainActor
final class SamsungRemote {
    private var socket: URLSessionWebSocketTask?
    private var session: URLSession?
    private var reader: Task<Void, Never>?
    private(set) var device: SamsungDevice?
    private var status: SamsungStatus?
    private var audioTask: Task<Void, Never>?
    private var appTask: Task<Void, Never>?
    private var maximum: Int?
    private var screen: String?
    private enum AudioRead { case idle, active, refreshPending }
    private var audioRead = AudioRead.idle
    var audioChanged: ((Int?, Int?, Bool?) -> Void)?
    var screenChanged: ((String?) -> Void)?
    var waiting: ((Television) -> Void)?
    var standby: ((SamsungDevice, SamsungGrant) -> Void)?
    var connected: ((Television) -> Void)?
    private(set) var unreachable = false
    var failure: ((String) -> Void)?
    var sent: ((TVKey, Bool) -> Void)?

    static func identify(host: String, timeout: TimeInterval = 5) async throws -> SamsungDevice {
        guard Television.samsungAddress(host) != nil,
              let url = URL(string: "https://\(host):8002/api/v2/") else { throw RemoteError.unsupported }
        let delegate = SamsungTrust(expected: nil)
        let session = delegate.session()
        defer { session.invalidateAndCancel() }
        let (bytes, response) = try await session.bytes(for: URLRequest(url: url, timeoutInterval: timeout))
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let cert = delegate.certificate else { throw RemoteError.unsupported }
        var data = Data()
        for try await byte in bytes {
            guard data.count < 65536 else { throw RemoteError.invalidPacket }
            data.append(byte)
        }
        return try SamsungDevice(data: data, host: host, certificate: cert)
    }

    static func verifiedDevice(_ tv: Television, grant: SamsungGrant) async throws -> SamsungDevice {
        let device = try await identify(host: tv.host, timeout: 2)
        guard device.tv.id == tv.id, device.certificate == grant.certificate else { throw RemoteError.changedTV }
        return device
    }

    func start(_ tv: Television, _ intent: ConnectionIntent, commandGrant: SamsungGrant? = nil) {
        reader = Task { [weak self] in
            do {
                let device = try await Self.identify(host: tv.host)
                try Task.checkCancellation()
                if tv.id.hasPrefix("samsung:"), tv.id != device.tv.id { throw RemoteError.changedTV }
                let grant: SamsungGrant?
                if let commandGrant {
                    guard device.tv.id == tv.id, device.certificate == commandGrant.certificate else {
                        throw RemoteError.changedTV
                    }
                    grant = commandGrant
                } else {
                    grant = intent == .pairAgain ? nil : try SamsungGrant.load(for: device)
                }
                guard grant != nil || !intent.savedOnly else { throw CommandError(String(localized: "samsung_select")) }
                self?.device = device
                if let grant, device.powerOn == false {
                    self?.standby?(device, grant)
                    return
                }
                if grant == nil { self?.waiting?(device.tv) }
                let auth = grant.map { "&token=" + $0.token } ?? ""
                guard let url = URL(string: "wss://\(tv.host):8002/api/v2/channels/samsung.remote.control?name=VFZSZW1vdGU=\(auth)") else {
                    throw RemoteError.invalidPacket
                }
                let delegate = SamsungTrust(expected: device.certificate)
                let session = delegate.session()
                let socket = session.webSocketTask(with: url)
                self?.session = session
                self?.socket = socket
                socket.maximumMessageSize = 65536
                socket.resume()
                var ready = false
                while !Task.isCancelled {
                    let message = try await socket.receive()
                    try Task.checkCancellation()
                    let data: Data
                    switch message {
                    case .string(let text): data = Data(text.utf8)
                    case .data(let bytes): data = bytes
                    @unknown default: throw RemoteError.invalidPacket
                    }
                    let event = try JSONDecoder().decode(SamsungProtocol.Event.self, from: data)
                    guard let token = try event.authorizedToken(previous: grant?.token), !ready else { continue }
                    guard delegate.certificate == device.certificate else { throw RemoteError.changedTV }
                    if commandGrant != nil {
                        ready = true
                        self?.status = SamsungStatus(host: device.tv.host, session: session)
                        self?.connected?(device.tv)
                        continue
                    }
                    try LocalCredential.write(SamsungGrant(certificate: device.certificate, token: token, wakeAddress: device.wakeAddress),
                                              service: SamsungGrant.service, id: device.tv.id)
                    ready = true
                    self?.connected?(device.tv)
                    self?.status = SamsungStatus(host: device.tv.host, session: session)
                    self?.watchAudio()
                    self?.watchYouTube()
                }
            } catch {
                guard !Task.isCancelled else { return }
                if let error = error as? URLError {
                    self?.unreachable = [.cannotConnectToHost, .cannotFindHost, .timedOut,
                                         .networkConnectionLost, .notConnectedToInternet].contains(error.code)
                }
                let detail = (error as? LocalizedError)?.errorDescription
                self?.failure?(detail ?? String(localized: "samsung_error"))
            }
        }
    }

    // The Watch and the Lock Screen never pair or start the foreground polling tasks. The
    // reader remains active so a closed socket can invalidate the burst.
    private var commandFailed = false
    var commandReady: Bool { status != nil && !commandFailed }

    func connectForCommands(_ tv: Television, grant: SamsungGrant) async throws {
        failure = { [weak self] _ in self?.commandFailed = true }
        standby = { [weak self] _, _ in self?.commandFailed = true }
        start(tv, .reconnect, commandGrant: grant)
        let deadline = ContinuousClock.now + .seconds(4)
        while !commandReady {
            guard !commandFailed, ContinuousClock.now < deadline else { throw CommandError(String(localized: "samsung_connect")) }
            try await Task.sleep(for: .milliseconds(35))
        }
    }

    func press(_ key: TVKey) async throws {
        guard commandReady, let socket, let message = SamsungProtocol.key(key, action: .tap)
        else { throw RemoteError.unsupported }
        guard key != .power || device?.powerOn == true else { throw RemoteError.unsupported }
        try await socket.send(.string(message))
    }

    func watchKey(_ key: TVKey) async throws -> ControlSession {
        guard let status else { throw RemoteError.unsupported }
        try await press(key)
        var result = ControlSession.samsung(powerOn: key == .power ? nil : device?.powerOn)
        if key.isVolume {
            try? await Task.sleep(for: .milliseconds(140))
            if maximum == nil { maximum = await status.volumeMaximum() }
            let sample = await status.audio(maximum: maximum)
            result.updateSamsungAudio(level: sample.level, maximum: maximum, muted: sample.muted)
        }
        return result
    }

    func send(_ key: TVKey, _ action: TVKey.Action) {
        guard let socket, let message = SamsungProtocol.key(key, action: action) else { return }
        socket.send(.string(message)) { [weak self] error in
            Task { @MainActor in
                guard let self, self.socket != nil else { return }
                self.sent?(key, error == nil)
                if error != nil { self.failure?(String(localized: "send_retry")); return }
                if key.isVolume { self.watchAudio(afterKey: true) }
                else if key == .home || key == .input || key == .back { self.watchYouTube(afterKey: true) }
            }
        }
    }

    // One in-flight read plus one pending refresh keeps a long drag live
    // without letting an earlier response overwrite the latest volume.
    private func watchAudio(afterKey: Bool = false) {
        guard let status else { return }
        if audioRead != .idle { audioRead = .refreshPending; return }
        audioTask?.cancel()
        audioRead = .active
        audioTask = Task { [weak self] in
            var delay: Duration = afterKey ? .milliseconds(120) : .zero
            var failures = 0
            while !Task.isCancelled, self != nil {
                do { try await Task.sleep(for: delay) } catch { return }
                guard !Task.isCancelled else { return }
                self?.audioRead = .active
                if self?.maximum == nil {
                    let maximum = await status.volumeMaximum()
                    guard !Task.isCancelled else { return }
                    self?.maximum = maximum
                }
                let maximum = self?.maximum
                let sample = await status.audio(maximum: maximum)
                guard !Task.isCancelled else { return }
                self?.audioChanged?(sample.level, sample.level == nil ? nil : maximum, sample.muted)
                failures = sample.level == nil && sample.muted == nil ? failures + 1 : 0
                if self?.audioRead == .refreshPending {
                    delay = .milliseconds(120)
                } else {
                    self?.audioRead = .idle
                    if failures >= 2 { return }
                    delay = .seconds(4)
                }
            }
        }
    }

    private func watchYouTube(afterKey: Bool = false) {
        guard let status else { return }
        appTask?.cancel()
        appTask = Task { [weak self] in
            if afterKey {
                do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            }
            while !Task.isCancelled, self != nil {
                let screen = await status.youtubeScreen()
                guard !Task.isCancelled else { return }
                if self?.screen != screen {
                    self?.screen = screen
                    self?.screenChanged?(screen)
                }
                do { try await Task.sleep(for: .seconds(screen == nil ? 8 : 4)) } catch { return }
            }
        }
    }

    func close() {
        audioTask?.cancel()
        appTask?.cancel()
        audioRead = .idle
        screen = nil
        maximum = nil
        status = nil
        reader?.cancel()
        reader = nil
        socket?.cancel(with: .goingAway, reason: nil)
        socket = nil
        session?.invalidateAndCancel()
        session = nil
    }
}
