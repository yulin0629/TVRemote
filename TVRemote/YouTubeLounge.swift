import Foundation
import Observation

// YouTube's BrowserChannel frames contain a decimal length line and a JSON batch.
private struct LoungeFrames {
    private var buffer = Data()
    private var expected: Int?

    mutating func push(_ byte: UInt8) throws -> [[Any]] {
        if expected == nil && byte == 10 {
            guard !buffer.isEmpty else { return [] }
            guard let count = Int(String(decoding: buffer, as: UTF8.self)), (1...524288).contains(count)
            else { throw URLError(.cannotParseResponse) }
            expected = count
            buffer.removeAll(keepingCapacity: true)
            return []
        }
        if expected == nil, !(48...57).contains(byte) || buffer.count >= 6 {
            throw URLError(.cannotParseResponse)
        }
        buffer.append(byte)
        guard buffer.count == expected else { return [] }
        guard let batch = try JSONSerialization.jsonObject(with: buffer) as? [[Any]]
        else { throw URLError(.cannotParseResponse) }
        expected = nil
        buffer.removeAll(keepingCapacity: true)
        return batch
    }
}

// Session parameters must never follow redirects or persist in a shared cache.
private final class LoungeDelegate: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask,
                    willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

private enum LoungeError: Error { case unavailable, kids }

@MainActor
private final class LoungeChannel {
    private let session: URLSession
    private var parameters: [String: String] = [:]
    private var rid = 1
    private var lastEvent = -1
    private var bound = false
    private var kidsScreen = false

    init() {
        let config = URLSessionConfiguration.ephemeral
        config.urlCache = nil
        config.httpCookieStorage = nil
        config.urlCredentialStorage = nil
        config.timeoutIntervalForRequest = 12
        session = URLSession(configuration: config, delegate: LoungeDelegate(), delegateQueue: nil)
    }

    private func request(_ path: String = "bc/bind", query: [String: String] = [:],
                         form: [String: String]? = nil) -> URLRequest {
        func encode(_ values: [String: String]) -> String {
            var components = URLComponents()
            components.queryItems = values.map(URLQueryItem.init)
            return (components.percentEncodedQuery ?? "").replacingOccurrences(of: "+", with: "%2B")
        }
        var url = URLComponents(string: "https://www.youtube.com/api/lounge/" + path)!
        if !query.isEmpty { url.percentEncodedQuery = encode(query) }
        var request = URLRequest(url: url.url!)
        if let form {
            request.httpMethod = "POST"
            request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
            request.httpBody = Data(encode(form).utf8)
        } else {
            request.timeoutInterval = 70
        }
        return request
    }

    private func fetch(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await session.data(for: request)
        try Task.checkCancellation()
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 524288
        else { throw URLError(.badServerResponse) }
        return data
    }

    func connect(screen: String, event: (String, [String: Any]) -> Void) async throws {
        let auth = try await fetch(request("pairing/get_lounge_token_batch", form: ["screen_ids": screen]))
        let json = try JSONSerialization.jsonObject(with: auth) as? [String: Any]
        guard let screens = json?["screens"] as? [[String: Any]], screens.count == 1,
              screens[0]["screenId"] as? String == screen,
              let token = screens[0]["loungeToken"] as? String, !token.isEmpty
        else { throw URLError(.userAuthenticationRequired) }
        parameters = ["loungeIdToken": token, "device": "REMOTE_CONTROL", "name": "TVRemote"]
        var registration = parameters
        registration.merge(["app": "web", "id": UUID().uuidString, "capabilities": "que,dsdtr,atp,vsp",
                            "ui": "false", "theme": "cl", "mdx-version": "3"]) { _, new in new }
        let data = try await fetch(request(query: ["RID": "1", "VER": "8", "CVER": "1",
                                                  "auth_failure_option": "send_error"], form: registration))
        var frames = LoungeFrames()
        for byte in data {
            try consume(frames.push(byte), event: event)
        }
        guard parameters["SID"] != nil, parameters["gsessionid"] != nil else {
            throw URLError(.cannotParseResponse)
        }
        parameters["app"] = "youtube-desktop"
        parameters["VER"] = "8"
        parameters["v"] = "2"
        bound = true
    }

    private func consume(_ events: [[Any]], event: (String, [String: Any]) -> Void) throws {
        for row in events {
            guard row.count == 2, let index = row[0] as? Int, index > lastEvent,
                  let body = row[1] as? [Any], let type = body.first as? String else { continue }
            lastEvent = index
            if type == "c" || type == "S" {
                guard !bound, body.count > 1, let id = body[1] as? String, !id.isEmpty
                else { throw URLError(.cannotParseResponse) }
                parameters[type == "c" ? "SID" : "gsessionid"] = id
            } else if type == "loungeScreenDisconnected" || type == "stop" {
                if type == "loungeScreenDisconnected", body.count > 1,
                   let fields = body[1] as? [String: Any], fields["reason"] as? String == "crayolaUnsupported" {
                    throw kidsScreen ? LoungeError.kids : LoungeError.unavailable
                }
                throw URLError(.networkConnectionLost)
            } else if body.count > 1, let fields = body[1] as? [String: Any] {
                if type == "loungeStatus" {
                    kidsScreen = YouTubeLounge.isKidsScreen(fields["devices"] as? String)
                }
                event(type, fields)
            }
        }
    }

    private var query: [String: String] {
        var fields = parameters
        fields["AID"] = String(lastEvent)
        return fields
    }

    func listen(event: (String, [String: Any]) -> Void) async throws {
        while !Task.isCancelled {
            var stream = query
            stream["RID"] = "rpc"
            stream["CI"] = "0"
            stream["TYPE"] = "xmlhttp"
            let (bytes, response) = try await session.bytes(for: request(query: stream))
            guard (response as? HTTPURLResponse)?.statusCode == 200 else { throw URLError(.badServerResponse) }
            var frames = LoungeFrames()
            for try await byte in bytes {
                try Task.checkCancellation()
                try consume(frames.push(byte), event: event)
            }
            try await Task.sleep(for: .milliseconds(250))
        }
    }

    func send(_ name: String, _ args: [String: String] = [:]) async throws {
        try Task.checkCancellation()
        guard bound else { throw URLError(.notConnectedToInternet) }
        var form = ["count": "1", "ofs": String(rid), "req0__sc": name]
        for (key, value) in args { form["req0_" + key] = value }
        rid += 1
        var params = query
        params["RID"] = String(rid)
        _ = try await fetch(request(query: params, form: form))
    }

    func close() {
        guard bound else { session.invalidateAndCancel(); return }
        bound = false
        var params = query
        params["RID"] = String(rid + 1)
        params["CVER"] = "1"
        var bye = request(query: params, form: ["TYPE": "terminate", "ui": "",
            "clientDisconnectReason": "MDX_SESSION_DISCONNECT_REASON_DISCONNECTED_BY_USER"])
        bye.timeoutInterval = 4
        session.dataTask(with: bye) { _, _, _ in }.resume()
        session.finishTasksAndInvalidate()
    }
}

@MainActor @Observable
final class YouTubeLounge: Identifiable {
    enum Phase { case connecting, ready, kids, failed }

    // Only the receiver identifies the TV experience. Other remotes and the
    // disconnect reason on its own are not evidence that Kids is running.
    nonisolated static func isKidsScreen(_ devices: String?) -> Bool {
        guard let devices, devices.utf8.count <= 65536,
              let list = try? JSONSerialization.jsonObject(with: Data(devices.utf8)) as? [[String: Any]]
        else { return false }
        let screens = list.filter { $0["type"] as? String == "LOUNGE_SCREEN" }
        guard screens.count == 1, let info = screens[0]["deviceInfo"] as? String,
              let app = try? JSONSerialization.jsonObject(with: Data(info.utf8)) as? [String: Any]
        else { return false }
        return app["clientName"] as? String == "TVHTML5_FOR_KIDS"
    }

    private(set) var phase = Phase.connecting
    private(set) var video: String?
    private(set) var speed: Double?
    private(set) var autoplay: Bool?
    private(set) var captions: String?
    private(set) var lastLanguage: String?
    private(set) var quality: Int?
    private(set) var queue: [String]?
    private(set) var busy = false
    private(set) var notice: String?
    private var pendingCaptions: (id: String, language: String)?
    private var pendingQuality: (id: String, height: Int)?
    private var pendingSpeed: (id: String, rate: Double?)?
    private let requestScreen: (YouTubeLounge) -> Void
    private var channel: LoungeChannel?
    @ObservationIgnored private var stream: Task<Void, Never>?
    @ObservationIgnored private var command: Task<Void, Never>?
    @ObservationIgnored private var deadline: Task<Void, Never>?

    init(requestScreen: @escaping () -> Void) {
        self.requestScreen = { _ in requestScreen() }
    }

    init(screen: String) {
        requestScreen = { $0.receiveScreen(screen) }
    }

    func startIfNeeded() {
        guard deadline == nil, channel == nil, phase == .connecting else { return }
        start()
    }

    func start() {
        close()
        deadline = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            self?.fail()
        }
        requestScreen(self)
    }

    func receiveScreen(_ id: String) {
        guard phase == .connecting, deadline != nil, channel == nil, (1...512).contains(id.utf8.count) else { return }
        let link = LoungeChannel()
        channel = link
        stream = Task { [weak self] in
            let update: (String, [String: Any]) -> Void = { [weak self] type, fields in
                guard let self, self.channel === link else { return }
                self.receive(type, fields)
            }
            do {
                try await link.connect(screen: id, event: update)
                try await link.send("getNowPlaying")
                try Task.checkCancellation()
                try await link.listen(event: update)
            } catch LoungeError.kids {
                guard let self, self.channel === link else { return }
                self.close()
                self.phase = .kids
            } catch LoungeError.unavailable {
                if self?.channel === link {
                    self?.fail()
                    self?.notice = String(localized: "youtube_unavailable")
                }
            } catch {
                if self?.channel === link { self?.fail() }
            }
        }
    }

    private func fail() {
        close()
        phase = .failed
    }

    func close() {
        deadline?.cancel()
        deadline = nil
        stream?.cancel()
        stream = nil
        command?.cancel()
        command = nil
        channel?.close()
        channel = nil
        phase = .connecting
        busy = false
        notice = nil
        video = nil
        queue = nil
        speed = nil
        autoplay = nil
        captions = nil
        quality = nil
        pendingCaptions = nil
        pendingQuality = nil
        pendingSpeed = nil
    }

    nonisolated static func validID(_ value: String) -> Bool {
        value.utf8.count == 11 && value.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }
    }

    nonisolated static func videoID(_ link: String) -> String? {
        guard let url = URLComponents(string: link.trimmingCharacters(in: .whitespacesAndNewlines)),
              let host = url.host?.lowercased(), ["http", "https"].contains(url.scheme?.lowercased()),
              url.user == nil, url.password == nil else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        let id: String?
        switch host {
        case "youtu.be": id = parts.count == 1 ? parts.first : nil
        case "youtube.com", "www.youtube.com", "m.youtube.com", "music.youtube.com":
            if url.path == "/watch" {
                let identifiers = url.queryItems?.filter { $0.name == "v" }
                guard identifiers?.count == 1 else { return nil }
                id = identifiers?.first?.value
            } else if parts.count == 2, ["shorts", "live", "embed"].contains(parts[0]) { id = parts[1] }
            else { return nil }
        default: return nil
        }
        guard let id, validID(id) else { return nil }
        return id
    }

    private static func playbackSpeed(_ data: [String: Any]) -> Double? {
        let raw = data["playbackSpeed"]
        guard !(raw is Bool) else { return nil }
        let rate = (raw as? Double) ?? (raw as? NSNumber)?.doubleValue ?? (raw as? String).flatMap(Double.init)
        guard let rate,
              (0.25...4).contains(rate) else { return nil }
        guard let info = data["playbackSpeedInfo"], !(info is NSNull) else { return rate }
        // Receivers can send a nested object or its JSON representation.
        let object: [String: Any]
        if let json = info as? [String: Any] {
            object = json
        } else if let string = info as? String {
            if string.isEmpty { return rate }
            guard string.utf8.count <= 8192,
                  let json = try? JSONSerialization.jsonObject(with: Data(string.utf8)) as? [String: Any]
            else { return nil }
            object = json
        } else { return nil }
        let supported = object["isContentSupportVSP"]
        if supported as? Bool == false || (supported as? String)?.lowercased() == "false" { return nil }
        return rate
    }

    func receive(_ type: String, _ data: [String: Any]) {
        let fields = data.compactMapValues { $0 as? String }
        let id = fields["videoId"].flatMap { Self.validID($0) ? $0 : nil }
        switch type {
        case "nowPlaying":
            deadline?.cancel()
            deadline = nil
            let queuedSpeed = pendingSpeed?.id == id ? pendingSpeed : nil
            if queuedSpeed != nil || id == nil { pendingSpeed = nil }
            if id != video {
                video = id
                speed = queuedSpeed?.id == id ? queuedSpeed?.rate ?? nil : nil
                captions = nil
                quality = nil
                queue = nil
                notice = nil
                if let id, pendingCaptions?.id == id, let language = pendingCaptions?.language {
                    setCaptions(language)
                }
                if let id, pendingQuality?.id == id { quality = pendingQuality?.height }
                pendingCaptions = nil
                pendingQuality = nil
            } else if let id, queuedSpeed?.id == id {
                speed = queuedSpeed?.rate ?? nil
            }
            if let raw = fields["mdxExpandedReceiverVideoIdList"], let id {
                let ids = raw.split(separator: ",").map(String.init)
                if ids.contains(id), ids.allSatisfy(Self.validID) { queue = ids }
            }
            phase = .ready
        case "onPlaybackSpeedChanged":
            let rate = Self.playbackSpeed(data)
            if data["videoId"] != nil, id == nil { return }
            if let id {
                if id == video {
                    speed = rate
                } else {
                    pendingSpeed = (id, rate)
                }
            } else if video != nil {
                speed = rate
            }
        case "onAutoplayModeChanged":
            switch fields["autoplayMode"] {
            case "ENABLED": autoplay = true
            case "DISABLED": autoplay = false
            default: autoplay = nil
            }
        case "onSubtitlesTrackChanged":
            guard let id else { return }
            let language = fields["languageCode"] ?? ""
            guard language.utf8.count <= 32 else { return }
            if id == video { setCaptions(language) }
            else { pendingCaptions = (id, language) }
        case "onVideoQualityChanged":
            guard let id, let height = fields["qualityLevel"].flatMap(Int.init), (0...8640).contains(height) else { return }
            if id == video { quality = height }
            else { pendingQuality = (id, height) }
        default: break
        }
    }

    private func setCaptions(_ language: String) {
        captions = language
        // Retain the last track until CastPlayback discards this receiver.
        if !language.isEmpty { lastLanguage = language }
    }

    enum Action {
        case rate(Double), subtitles(String), auto(Bool), add(String), remove(String)
    }

    func change(_ action: Action) {
        guard let link = channel, phase == .ready, !busy, let video else { return }
        let name: String
        let fields: [String: String]
        let matches: (YouTubeLounge) -> Bool
        switch action {
        case .rate(let rate):
            guard speed != nil, speed != rate, (0.25...2).contains(rate) else { return }
            name = "setPlaybackSpeed"
            fields = ["playbackSpeed": String(rate)]
            matches = { $0.speed == rate }
        case .subtitles(let language):
            guard captions != nil, captions != language, language.isEmpty || language == lastLanguage else { return }
            name = "setSubtitlesTrack"
            fields = ["videoId": video, "languageCode": language]
            matches = { $0.captions == language }
        case .auto(let enabled):
            guard autoplay == !enabled else { return }
            name = "setAutoplayMode"
            fields = ["autoplayMode": enabled ? "ENABLED" : "DISABLED"]
            matches = { $0.autoplay == enabled }
        case .add(let id):
            guard Self.validID(id), id != video, queue?.contains(id) != true else { return }
            name = "addVideo"
            fields = ["videoId": id]
            matches = { $0.queue?.contains(id) == true }
        case .remove(let id):
            guard id != video, queue?.filter({ $0 == id }).count == 1 else { return }
            name = "removeVideo"
            fields = ["videoId": id]
            matches = { $0.queue?.contains(id) == false }
        }
        busy = true
        notice = nil
        command = Task { [weak self] in
            guard let self, self.channel === link, !Task.isCancelled else { return }
            defer { if self.channel === link { self.busy = false } }
            guard self.video == video else { return }
            do {
                try await link.send(name, fields)
                for i in 0..<20 {
                    try await Task.sleep(for: .milliseconds(200))
                    guard self.video == video else { return }
                    if matches(self) { return }
                    if i == 1 || i == 8 { try await link.send("getNowPlaying") }
                }
                self.notice = name == "setSubtitlesTrack" ? String(localized: "subtitle_failed") : String(localized: "change_unconfirmed")
            } catch {
                if self.channel === link { self.fail() }
            }
        }
    }
}
