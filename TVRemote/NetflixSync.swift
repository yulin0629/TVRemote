import Foundation
import Network
import Observation
import Security

struct CompanionIdentity: Codable {
    let pin: Data
    let token: Data
}

// Big-endian, fixed-size records. No strings, media identifiers or arbitrary actions.
struct NetflixFrame {
    enum Action: UInt8 { case seek = 1, captions = 2, previous = 4, next = 8 }
    static let size = 26
    let playing: Bool?
    let session: UInt32
    let revision: UInt32
    let seconds: Double?
    let duration: Double?
    let updated = ContinuousClock.now
    private let flags: UInt8

    init?(_ data: Data) {
        guard data.count == Self.size else { return nil }
        let bytes = [UInt8](data)
        func number(_ range: Range<Int>) -> UInt64 {
            bytes[range].reduce(0) { $0 << 8 | UInt64($1) }
        }
        guard [0, 2, 3].contains(bytes[0]), bytes[1] <= 15 else { return nil }
        playing = bytes[0] == 0 ? nil : bytes[0] == 3
        flags = bytes[1]
        session = UInt32(number(2..<6))
        revision = UInt32(number(6..<10))
        let position = number(10..<18), length = number(18..<26)
        guard length <= 31_536_000_000 else { return nil }
        duration = length > 0 ? Double(length) / 1000 : nil
        if flags & Action.seek.rawValue != 0 {
            guard position <= 31_536_000_000, length == 0 || position <= length else { return nil }
            seconds = Double(position) / 1000
        } else { seconds = nil }
        guard playing == nil ? (flags == 0 && session == 0) : session != 0 else { return nil }
    }

    func supports(_ action: Action) -> Bool { playing != nil && flags & action.rawValue != 0 }

    var current: Double? {
        guard let seconds else { return nil }
        let elapsed = updated.duration(to: .now).components
        let delta = Double(elapsed.seconds) + Double(elapsed.attoseconds) / 1e18
        return playing == true ? min(duration ?? 31_536_000, seconds + max(0, delta)) : seconds
    }

    func command(_ action: Action, value: UInt64 = 0) -> Data? {
        guard supports(action) else { return nil }
        switch action {
        case .seek: guard value <= UInt64(((duration ?? 31_536_000) * 1000).rounded()) else { return nil }
        case .captions: guard value <= 1 else { return nil }
        case .previous, .next: guard value == 0 else { return nil }
        }
        return Data([action.rawValue]) + withUnsafeBytes(of: session.bigEndian) { Data($0) }
            + withUnsafeBytes(of: value.bigEndian) { Data($0) }
    }
}

struct NetflixSeek {
    let origin: Double
    let target: Double
    let revision: UInt32

    func confirmed(position: Double, revision: UInt32) -> Bool {
        guard self.revision != revision else { return false }
        // Netflix can land a few seconds before the target. Do not accept unchanged positions.
        let distance = target - origin
        return (position - origin) * distance > 0 &&
            abs(position - target) <= min(4, abs(distance) / 2)
    }

    static func offset(_ fraction: Double) -> Double {
        let amount = min(1, abs(fraction))
        return (fraction < 0 ? -1 : 1) * (20 * amount + 280 * amount * amount).rounded()
    }
}

/// Connect only to the same host as the authenticated remote channel.
@MainActor @Observable
final class NetflixSync {
    enum Status: Equatable {
        case unlinked, connecting, connected, unavailable, rejected, storageError
    }

    private(set) var status = Status.unlinked
    private(set) var frame: NetflixFrame?
    private(set) var legacy = false
    private var legacyPlaying: Bool?
    var playing: Bool? { legacy ? legacyPlaying : frame?.playing }
    private var pending: NetflixSeek?
    var seekTarget: Double? { pending?.target }
    private(set) var needsResume = false
    private(set) var seekFailed = false
    @ObservationIgnored private var confirmation: Task<Void, Never>?
    private(set) var linked = false
    @ObservationIgnored private var connection: NWConnection?
    @ObservationIgnored private var timer: Task<Void, Never>?
    private var host: NWEndpoint.Host?
    private var device: String?
    private var identity: CompanionIdentity?

    func attach(_ host: NWEndpoint.Host, tv: String, saved: CompanionIdentity?) {
        close()
        self.host = host
        device = tv
        identity = saved
        linked = saved != nil
        if linked { connect() }
    }

    func close() {
        stop()
        device = nil
        host = nil
        identity = nil
        linked = false
        status = .unlinked
    }

    func forget() {
        guard let device else { return }
        do {
            guard var saved = try RemoteIdentity.load(device) else { throw RemoteError.identity }
            saved.companion = nil
            try saved.save(device)
            stop()
            identity = nil
            linked = false
            status = .unlinked
        } catch { status = .storageError }
    }

    private func stop() {
        timer?.cancel()
        timer = nil
        connection?.stateUpdateHandler = nil
        connection?.cancel()
        connection = nil
        frame = nil
        legacy = false
        legacyPlaying = nil
        clearSeek()
    }

    @MainActor private final class Verification {
        var certificate: Data?
        var mismatch = false
    }

    func connect(code: String? = nil) {
        guard let host, let device else { return }
        let token: Data
        let pin: Data?
        let packet: Data
        if let code {
            guard code.utf8.count == 6, code.utf8.allSatisfy({ (48...57).contains($0) }) else { return }
            var bytes = [UInt8](repeating: 0, count: 32)
            guard SecRandomCopyBytes(kSecRandomDefault, bytes.count, &bytes) == errSecSuccess else { return }
            token = Data(bytes)
            pin = nil
            packet = Data([3]) + token + Data(code.utf8)
        } else {
            guard let identity else { return }
            token = identity.token
            pin = identity.pin
            packet = Data([4]) + token
        }
        start(host, tv: device, token: token, pin: pin, packet: packet, pairing: code != nil)
    }

    private func start(_ host: NWEndpoint.Host, tv device: String, token: Data, pin: Data?,
                       packet: Data, pairing: Bool) {
        stop()
        status = .connecting
        let tls = NWProtocolTLS.Options()
        let verification = Verification()
        sec_protocol_options_set_min_tls_protocol_version(tls.securityProtocolOptions, .TLSv12)
        // Resumed sessions may skip verify_block. Every attempt must check the TV certificate.
        sec_protocol_options_set_tls_resumption_enabled(tls.securityProtocolOptions, false)
        sec_protocol_options_set_verify_block(tls.securityProtocolOptions, { _, trust, complete in
            let trust = sec_trust_copy_ref(trust).takeRetainedValue()
            guard let leaf = (SecTrustCopyCertificateChain(trust) as? [SecCertificate])?.first else {
                complete(false)
                return
            }
            let cert = SecCertificateCopyData(leaf) as Data
            MainActor.assumeIsolated {
                verification.mismatch = pin != nil && pin != cert
                verification.certificate = cert
                complete(!verification.mismatch)
            }
        }, .main)
        let socket = NWConnection(host: host, port: 7961, using: NWParameters(tls: tls))
        connection = socket
        socket.stateUpdateHandler = { [weak self, weak socket] state in
            MainActor.assumeIsolated {
                guard let self, let socket, self.connection === socket else { return }
                switch state {
                case .ready:
                    guard let cert = verification.certificate else { self.fail(.rejected); return }
                    let newIdentity = pairing ? CompanionIdentity(pin: cert, token: token) : nil
                    self.legacy = packet[0] <= 2
                    // 1.0.x closes on an unknown mode. Retry once, pinned to this same certificate.
                    let retry: @MainActor @Sendable () -> Void = { [weak self] in
                        var old = packet
                        old[0] -= 2
                        self?.start(host, tv: device, token: token, pin: cert, packet: old, pairing: pairing)
                    }
                    socket.send(content: packet, completion: .idempotent)
                    self.read(socket, tv: device, pending: newIdentity, fallback: self.legacy ? nil : retry)
                case .failed, .cancelled:
                    self.fail(verification.mismatch ? .rejected : .unavailable)
                case .waiting where verification.mismatch:
                    self.fail(.rejected)
                default: break
                }
            }
        }
        watchdog()
        socket.start(queue: .main)
    }

    private func read(_ socket: NWConnection, tv: String, pending: CompanionIdentity?,
                      partial: Data = Data(), fallback: (@MainActor @Sendable () -> Void)? = nil) {
        let remaining = legacy ? 1 : NetflixFrame.size - partial.count
        socket.receive(minimumIncompleteLength: 1, maximumLength: remaining) { [weak self, weak socket] data, _, done, error in
            MainActor.assumeIsolated {
                guard let self, let socket, self.connection === socket, tv == self.device else { return }
                if partial.isEmpty && data?.first == 255 { self.fail(.rejected); return }
                if let fallback, data?.isEmpty != false, done || error != nil { fallback(); return }
                guard let data, !data.isEmpty, !done, error == nil else {
                    self.fail(.unavailable)
                    return
                }
                let buffer = partial + data
                if !self.legacy && buffer.count < NetflixFrame.size {
                    self.read(socket, tv: tv, pending: pending, partial: buffer)
                    return
                }
                let next = NetflixFrame(buffer)
                guard self.legacy ? [0, 2, 3].contains(buffer[0]) : next != nil else {
                    self.fail(.unavailable)
                    return
                }
                if let pending {
                    do {
                        guard var saved = try RemoteIdentity.load(tv) else { throw RemoteError.identity }
                        saved.companion = pending
                        try saved.save(tv)
                        self.identity = pending
                        self.linked = true
                    } catch { self.fail(.storageError); return }
                }
                self.status = .connected
                if let next {
                    if next.session != self.frame?.session || !next.supports(.seek) {
                        self.clearSeek()
                    } else if let pending = self.pending, let actual = next.seconds {
                        if pending.confirmed(position: actual, revision: next.revision) {
                            self.clearSeek()
                        } else if self.needsResume && next.playing == true {
                            self.needsResume = false
                            self.awaitPosition(paused: false)
                        }
                    }
                    self.frame = next
                } else {
                    self.legacyPlaying = buffer[0] == 3 ? true : (buffer[0] == 2 ? false : nil)
                }
                self.watchdog()
                self.read(socket, tv: tv, pending: nil)
            }
        }
    }

    func clearSeek(failed: Bool = false) {
        confirmation?.cancel()
        confirmation = nil
        pending = nil
        needsResume = false
        seekFailed = failed
    }

    private func send(_ packet: Data) {
        guard let connection else { return }
        connection.send(content: packet, completion: .contentProcessed { [weak self, weak connection] error in
            MainActor.assumeIsolated {
                guard let self, let connection, connection === self.connection, error != nil else { return }
                self.fail(.unavailable)
            }
        })
    }

    func seek(_ seconds: Double, from snapshot: NetflixFrame) {
        guard seconds.isFinite, let frame, frame.session == snapshot.session,
              frame.duration == snapshot.duration, frame.updated.duration(to: .now) < .seconds(6) else { return }
        let target = max(0, min(frame.duration ?? 31_536_000, seconds))
        guard let origin = frame.current, let packet = frame.command(.seek, value: UInt64((target * 1000).rounded())) else { return }
        if pending == nil && abs(target - origin) < 0.5 { return }
        clearSeek()
        pending = NetflixSeek(origin: origin, target: target, revision: frame.revision)
        send(packet)
        awaitPosition(paused: frame.playing == false)
    }

    private func awaitPosition(paused: Bool) {
        confirmation?.cancel()
        confirmation = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(paused ? 2 : 5)) } catch { return }
            guard let self else { return }
            if paused && self.playing == false {
                // Some players publish the requested position only after the user resumes.
                self.needsResume = true
            } else {
                self.clearSeek(failed: true)
            }
        }
    }

    func request(_ action: NetflixFrame.Action, value: UInt64 = 0, from snapshot: NetflixFrame) {
        guard action != .seek, let frame, frame.session == snapshot.session,
              frame.updated.duration(to: .now) < .seconds(6),
              let packet = frame.command(action, value: value) else { return }
        send(packet)
    }

    private func watchdog() {
        timer?.cancel()
        timer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(8)) } catch { return }
            self?.fail(.unavailable)
        }
    }

    private func fail(_ state: Status) {
        let retry = linked && state == .unavailable && status == .connected
        stop()
        status = state
        if retry {
            timer = Task { [weak self] in
                do { try await Task.sleep(for: .seconds(3)) } catch { return }
                self?.connect()
            }
        }
    }
}
