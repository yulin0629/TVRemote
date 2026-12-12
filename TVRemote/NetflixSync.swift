import Foundation
import Network
import Observation
import Security

struct CompanionIdentity: Codable {
    let pin: Data
    let token: Data
}

/// Receives a read-only stream from the same host as the pinned remote connection.
@MainActor @Observable
final class NetflixSync {
    enum Status: Equatable {
        case unlinked, connecting, connected, unavailable, rejected, storageError
    }

    private(set) var status = Status.unlinked
    private(set) var playing: Bool?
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
        playing = nil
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
            packet = Data([1]) + token + Data(code.utf8)
        } else {
            guard let identity else { return }
            token = identity.token
            pin = identity.pin
            packet = Data([2]) + token
        }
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
                    let newIdentity = pin == nil ? CompanionIdentity(pin: cert, token: token) : nil
                    socket.send(content: packet, completion: .idempotent)
                    self.read(socket, tv: device, pending: newIdentity)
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

    private func read(_ socket: NWConnection, tv: String, pending: CompanionIdentity?) {
        socket.receive(minimumIncompleteLength: 1, maximumLength: 1) { [weak self, weak socket] data, _, done, error in
            MainActor.assumeIsolated {
                guard let self, let socket, self.connection === socket, tv == self.device else { return }
                if data?.first == 255 { self.fail(.rejected); return }
                guard let byte = data?.first, [0, 2, 3].contains(byte), !done, error == nil else {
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
                self.playing = byte == 3 ? true : (byte == 2 ? false : nil)
                self.watchdog()
                self.read(socket, tv: tv, pending: nil)
            }
        }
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
