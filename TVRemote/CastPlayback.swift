import Foundation
import Network
import Observation
import Security

// Cast uses a four-byte network-order length, unlike Android TV's varint frames.
enum CastWire {
    static let connection = "urn:x-cast:com.google.cast.tp.connection"
    static let heartbeat = "urn:x-cast:com.google.cast.tp.heartbeat"
    static let receiver = "urn:x-cast:com.google.cast.receiver"
    static let media = "urn:x-cast:com.google.cast.media"
    static let youtube = "urn:x-cast:com.google.youtube.mdx"
    static let limit = 65536

    static func frame(_ namespace: String, to destination: String, body: [String: Any]) throws -> Data {
        let json = try JSONSerialization.data(withJSONObject: body)
        var data = Wire.number(1, 0) + Wire.string(2, "sender-0") + Wire.string(3, destination)
        data += Wire.string(4, namespace) + Wire.number(5, 0) + Wire.bytes(6, json)
        guard data.count <= limit else { throw RemoteError.invalidPacket }
        return withUnsafeBytes(of: UInt32(data.count).bigEndian) { Data($0) } + data
    }
}

struct CastPosition: Equatable {
    // A receiver can reuse a session for the next queue item. Keep a local
    // identity across incremental updates, never across a detached stream.
    let trackID: UUID
    private let contentID: String?
    private let itemID: Int?
    let transport: String
    let session: Int
    let duration: Double
    let seconds: Double
    let playing: Bool
    let rate: Double
    let updated = ContinuousClock.now

    init?(_ status: [String: Any], transport: String, previous: CastPosition?) {
        guard let id = status["mediaSessionId"] as? Int, id > 0,
              let state = status["playerState"] as? String, ["PLAYING", "PAUSED"].contains(state),
              let seconds = status["currentTime"] as? Double, seconds.isFinite, seconds >= 0,
              let flags = status["supportedMediaCommands"] as? Int, flags & 2 != 0,
              status["breakStatus"] == nil else { return nil }
        let prior = previous.flatMap { $0.transport == transport && $0.session == id ? $0 : nil }
        let item = status["currentItemId"] as? Int ?? prior?.itemID
        let length: Double?
        let content: String?
        if let media = status["media"] as? [String: Any] {
            guard media["streamType"] as? String == "BUFFERED" else { return nil }
            length = media["duration"] as? Double
            let mediaID = media["contentId"] as? String
            let title = (media["metadata"] as? [String: Any])?["title"] as? String
            content = mediaID ?? title.map { "title:" + String($0.prefix(180)) }
                ?? (item == prior?.itemID ? prior?.contentID : nil)
        } else {
            // Incremental status updates can omit unchanged media metadata.
            guard let prior, item == prior.itemID else { return nil }
            length = prior.duration
            content = prior.contentID
        }
        guard let length, length.isFinite, length > 0, length <= 31_536_000, seconds <= length else { return nil }
        if let prior, length == prior.duration, item == prior.itemID, content == prior.contentID {
            trackID = prior.trackID
        } else {
            trackID = UUID()
        }
        itemID = item
        contentID = content
        self.transport = transport
        self.session = id
        self.duration = length
        self.seconds = seconds
        self.playing = state == "PLAYING"
        let speed = status["playbackRate"] as? Double ?? 1
        guard speed.isFinite, speed >= 0 else { return nil }
        self.rate = speed
    }

    var current: Double {
        let elapsed = updated.duration(to: .now).components
        let delta = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
        return playing ? min(duration, max(0, seconds + delta * rate)) : seconds
    }
}

// Only observe an existing media session. Never launch a receiver or send a URL.
@MainActor @Observable
final class CastPlayback {
    @ObservationIgnored var onDiagnostic: ((Diagnostics.Event) -> Void)?
    private(set) var youtube: YouTubeLounge?
    private(set) var position: CastPosition?
    private(set) var playing: Bool?
    private(set) var appName: String?
    private(set) var title: String?
    private var titleSession: Int?
    @ObservationIgnored private var keyRefresh: Task<Void, Never>?
    private(set) var seekFailed = false
    private var socket: NWConnection?
    private var foreground: String?
    private var transport: String?
    private var request = 0
    private struct Seek {
        let request: Int
        let target: Double
        let tolerance: Double
        let origin: Double?
    }
    private enum SeekOutcome { case cancelled, confirmed, failed }
    private var pendingSeek: Seek?
    var seekTarget: Double? { pendingSeek?.target }
    private(set) var undoTime: Double?
    @ObservationIgnored private var confirmation: Task<Void, Never>?
    private var lastStatus = ContinuousClock.now
    private var lastReceiver = ContinuousClock.now
    @ObservationIgnored private var poll: Task<Void, Never>?
    @ObservationIgnored private var retry: Task<Void, Never>?

    func connect(_ target: CastTarget) {
        close()
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        sec_protocol_options_set_tls_resumption_enabled(options, false)
        // The receiver rotates its self-signed certificate. Match the advertised
        // UUID on the same numeric endpoint as the authenticated remote channel.
        sec_protocol_options_set_verify_block(options, { _, trust, complete in
            let peer = sec_trust_copy_ref(trust).takeRetainedValue()
            guard let cert = (SecTrustCopyCertificateChain(peer) as? [SecCertificate])?.first,
                  let subject = SecCertificateCopySubjectSummary(cert) as String?,
                  UUID(uuidString: subject) == target.id else { complete(false); return }
            complete(true)
        }, .main)
        let connection = NWConnection(host: target.host, port: 8009, using: NWParameters(tls: tls))
        socket = connection
        connection.stateUpdateHandler = { [weak self, weak connection] state in
            MainActor.assumeIsolated {
                guard let self, let connection, self.socket === connection else { return }
                switch state {
                case .ready:
                    self.lastReceiver = .now
                    self.attach("receiver-0")
                    self.receive(from: target)
                    self.refresh()
                    self.poll = Task { [weak self] in
                        while !Task.isCancelled {
                            do { try await Task.sleep(for: .seconds(3)) } catch { return }
                            guard let self, self.socket === connection else { return }
                            if self.lastReceiver.duration(to: .now) > .seconds(12) {
                                self.connect(target)
                                return
                            }
                            if self.lastStatus.duration(to: .now) > .seconds(9) {
                                self.playing = nil
                                self.position = nil
                                self.finishSeek()
                            }
                            self.refresh()
                        }
                    }
                case .failed, .cancelled: self.retryLater(target)
                default: break
                }
            }
        }
        connection.start(queue: .main)
    }

    private func retryLater(_ target: CastTarget) {
        close()
        retry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            self?.connect(target)
        }
    }

    func close() {
        retry?.cancel()
        retry = nil
        poll?.cancel()
        poll = nil
        socket?.cancel()
        socket = nil
        clearMedia()
    }

    // Remote can report an app switch before Cast detaches the old receiver.
    func foregroundChanged(_ package: String?) {
        guard package != foreground else { return }
        foreground = package
        clearMedia()
        if socket?.state == .ready { refresh() }
    }

    private func accepts(_ name: String?) -> Bool {
        switch foreground {
        case "com.google.android.apps.tv.launcherx": return false
        case "com.google.android.youtube.tv": return name == "YouTube"
        case "com.netflix.ninja": return name == "Netflix"
        case "com.google.android.apps.mediashell", nil: return true
        default: return name != "YouTube" && name != "Netflix"
        }
    }

    func refreshAfterKey() {
        guard let transport else { return }
        keyRefresh?.cancel()
        keyRefresh = Task { [weak self] in
            for delay in [150, 450, 900] {
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                guard let self, self.transport == transport else { return }
                self.fetchMedia(transport)
            }
        }
    }

    func seek(_ seconds: Double, from snapshot: CastPosition, returningTo origin: Double? = nil) {
        guard let position, position.trackID == snapshot.trackID,
              seconds.isFinite, lastStatus.duration(to: .now) < .seconds(9) else { return }
        let target = max(0, min(position.duration, seconds))
        // A stale position must not confirm a one-second nudge. For a second
        // drag before the reply, only offer to return to a known position.
        let start = pendingSeek?.origin ?? origin ?? position.current
        let tolerance = min(2, abs(target - start) / 2)
        let resume = origin == nil ? nil : (pendingSeek?.origin ?? origin)
        request += 1
        finishSeek()
        onDiagnostic?(.seek)
        pendingSeek = Seek(request: request, target: target, tolerance: tolerance, origin: resume)
        send(CastWire.media, to: position.transport, [
            "type": "SEEK", "requestId": request, "mediaSessionId": position.session,
            "currentTime": target,
            "resumeState": position.playing ? "PLAYBACK_START" : "PLAYBACK_PAUSE"
        ])
        confirmation = Task { [weak self, request] in
            for delay in [250, 550, 1000, 1500] {
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                guard let self, self.pendingSeek?.request == request else { return }
                self.fetchMedia(position.transport)
            }
            if self?.pendingSeek?.request == request { self?.finishSeek(.failed) }
        }
    }

    private func finishSeek(_ outcome: SeekOutcome = .cancelled) {
        confirmation?.cancel()
        confirmation = nil
        undoTime = outcome == .confirmed ? pendingSeek?.origin : nil
        pendingSeek = nil
        if outcome == .failed { onDiagnostic?(.seekFailed) }
        seekFailed = outcome == .failed
    }

    private func attach(_ destination: String) {
        send(CastWire.connection, to: destination, ["type": "CONNECT", "origin": [:]])
    }

    private func refresh() {
        send(CastWire.heartbeat, to: "receiver-0", ["type": "PING"])
        request += 1
        send(CastWire.receiver, to: "receiver-0", ["type": "GET_STATUS", "requestId": request])
        if let transport { fetchMedia(transport) }
    }

    private func fetchMedia(_ destination: String) {
        request += 1
        send(CastWire.media, to: destination, ["type": "GET_STATUS", "requestId": request])
    }

    private func send(_ namespace: String, to destination: String, _ body: [String: Any]) {
        guard let packet = try? CastWire.frame(namespace, to: destination, body: body) else { return }
        socket?.send(content: packet, completion: .idempotent)
    }

    private func receive(_ size: Int? = nil, from target: CastTarget) {
        guard let connection = socket else { return }
        let count = size ?? 4
        connection.receive(minimumIncompleteLength: count, maximumLength: count) { [weak self, weak connection] data, _, _, error in
            MainActor.assumeIsolated {
                guard let self, let connection, self.socket === connection else { return }
                guard error == nil, let data, data.count == count else { self.retryLater(target); return }
                if size == nil {
                    let length = data.reduce(0) { ($0 << 8) | Int($1) }
                    guard (1...CastWire.limit).contains(length) else { self.close(); return }
                    self.receive(length, from: target)
                } else {
                    if let message = try? Message(data) { self.handle(message) }
                    self.receive(from: target)
                }
            }
        }
    }

    func handle(_ message: Message) {
        func string(_ field: Int) -> String? {
            message.fields[field].flatMap { String(data: $0, encoding: .utf8) }
        }
        guard let source = string(2), let namespace = string(4),
              let bytes = message.fields[6],
              let body = try? JSONSerialization.jsonObject(with: bytes) as? [String: Any],
              let type = body["type"] as? String else { return }
        switch (namespace, type) {
        case (CastWire.heartbeat, "PING"):
            send(CastWire.heartbeat, to: source, ["type": "PONG"])
        case (CastWire.receiver, "RECEIVER_STATUS") where source == "receiver-0":
            lastReceiver = .now
            let status = body["status"] as? [String: Any]
            let apps = status?["applications"] as? [[String: Any]]
            let mediaApp = apps?.first { app in
                let names = app["namespaces"] as? [[String: Any]]
                return accepts(app["displayName"] as? String) &&
                    names?.contains { $0["name"] as? String == CastWire.media } == true
            }
            let next = mediaApp?["transportId"] as? String
            if transport != next {
                clearMedia()
                if let next, !next.isEmpty {
                    transport = next
                    if let name = mediaApp?["displayName"] as? String, ["YouTube", "Netflix"].contains(name) {
                        appName = name
                    }
                    attach(next)
                    fetchMedia(next)
                    if appName == "YouTube", let names = mediaApp?["namespaces"] as? [[String: Any]],
                       names.contains(where: { $0["name"] as? String == CastWire.youtube }) {
                        youtube = YouTubeLounge { [weak self] in
                            self?.send(CastWire.youtube, to: next, ["type": "getMdxSessionStatus"])
                        }
                    }
                }
            }
        case (CastWire.youtube, "mdxSessionStatus") where source == transport:
            if let data = body["data"] as? [String: Any], let screen = data["screenId"] as? String {
                youtube?.receiveScreen(screen)
            }
        case (CastWire.connection, "CLOSE") where source == transport:
            clearMedia()
        case (CastWire.media, "MEDIA_STATUS") where source == transport:
            let entries = body["status"] as? [[String: Any]]
            lastStatus = .now
            if let entry = entries?.first, entry["playerState"] as? String == "BUFFERING",
               let position, entry["mediaSessionId"] as? Int == position.session, pendingSeek != nil {
                return
            }
            switch entries?.first?["playerState"] as? String {
            case "PLAYING": playing = true
            case "PAUSED": playing = false
            default: playing = nil
            }
            // Cast can omit media on a time update. Never inherit a title across sessions.
            let session = entries?.first?["mediaSessionId"] as? Int
            if playing == nil || session == nil || titleSession != session {
                title = nil
                titleSession = nil
            }
            if playing != nil, let session, let media = entries?.first?["media"] as? [String: Any] {
                let metadata = media["metadata"] as? [String: Any]
                let name = (metadata?["title"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                title = name.isEmpty ? nil : String(name.prefix(180))
                titleSession = session
            }
            let next = entries?.first.flatMap { CastPosition($0, transport: source, previous: position) }
            if position?.trackID != next?.trackID {
                finishSeek()
            } else if let next, let seek = pendingSeek, abs(next.seconds - seek.target) <= seek.tolerance {
                finishSeek(.confirmed)
            }
            position = next
        case (CastWire.media, _) where source == transport:
            if let id = body["requestId"] as? Int, id == pendingSeek?.request, type.hasPrefix("INVALID") || type == "ERROR" {
                finishSeek(.failed)
                fetchMedia(source)
            }
        default: break
        }
    }

    private func clearMedia() {
        youtube?.close()
        youtube = nil
        keyRefresh?.cancel()
        keyRefresh = nil
        playing = nil
        appName = nil
        title = nil
        titleSession = nil
        transport = nil
        position = nil
        finishSeek()
    }
}
