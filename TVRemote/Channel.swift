import Foundation
import Network
import Security

// All callbacks run on the main queue. Cancelling detaches stale callbacks before reconnect.
@MainActor
final class Channel {
    private let connection: NWConnection
    private var reader = FrameReader()
    private final class Verification {
        var certificate: Data?
        var onMismatch: (@MainActor () -> Void)?
    }
    private let verification = Verification()
    private var closed = false
    var peerHost: NWEndpoint.Host? {
        guard case let .hostPort(host, _) = connection.currentPath?.remoteEndpoint else { return nil }
        return host
    }
    private var lastSample: ContinuousClock.Instant?
    private var measuring = false

    func measureDelay(_ completion: @escaping @MainActor (TimeInterval) -> Void) {
        guard !measuring, !closed, lastSample.map({ $0.duration(to: .now) >= .seconds(1) }) ?? true else { return }
        measuring = true
        lastSample = .now
        let report = connection.startDataTransferReport()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { [weak self] in
            report.collect(queue: .main) { [weak self] report in
                MainActor.assumeIsolated {
                    guard let self, !self.closed else { return }
                    self.measuring = false
                    let rtt = report.aggregatePathReport.transportSmoothedRTT
                    if rtt.isFinite, rtt > 0 { completion(rtt) }
                }
            }
        }
    }

    var onReady: ((Data) -> Void)?
    var onMessage: ((Message) throws -> Void)?
    private(set) var unreachable = false
    // A dropped established socket can be retried for the same TV's power
    // readback. Unlike a DNS failure, it must not trigger a different TV.
    private(set) var interrupted = false
    var authenticated: Bool { verification.certificate != nil && !closed }

    var waitingForNetwork: Bool {
        if case .waiting = connection.state { return true }
        return unreachable || interrupted
    }
    var onFailure: ((String) -> Void)?

    init(tv: Television, pairing: Bool, identity: RemoteIdentity) throws {
        let tls = NWProtocolTLS.Options()
        let options = tls.securityProtocolOptions
        sec_protocol_options_set_local_identity(options, try identity.tlsIdentity())
        sec_protocol_options_set_min_tls_protocol_version(options, .TLSv12)
        // A resumed handshake may omit the certificate callback required by onReady.
        sec_protocol_options_set_tls_resumption_enabled(options, false)
        let expected = identity.pinnedServer
        guard pairing || expected != nil else { throw RemoteError.changedTV }
        let tcp = NWProtocolTCP.Options()
        tcp.enableKeepalive = true
        tcp.keepaliveIdle = 15
        tcp.keepaliveInterval = 5
        tcp.keepaliveCount = 3
        let port = pairing ? 6467 : tv.port
        guard let endpointPort = NWEndpoint.Port(rawValue: port) else { throw RemoteError.invalidPacket }
        sec_protocol_options_set_verify_block(options, { [verification] _, trust, complete in
            let trust = sec_trust_copy_ref(trust).takeRetainedValue()
            guard let chain = SecTrustCopyCertificateChain(trust) as? [SecCertificate],
                  let leaf = chain.first else { complete(false); return }
            let cert = SecCertificateCopyData(leaf) as Data
            guard (try? RemoteIdentity.publicNumbers(cert)) != nil else { complete(false); return }
            // The first connection is authenticated by the on-screen code. All later
            // control connections must present the same certificate.
            guard pairing || cert == expected else {
                // A failed trust check may leave NWConnection waiting on another address.
                DispatchQueue.main.async { verification.onMismatch?() }
                complete(false)
                return
            }
            verification.certificate = cert
            complete(true)
        }, .main)
        connection = NWConnection(host: NWEndpoint.Host(tv.host), port: endpointPort,
                                  using: NWParameters(tls: tls, tcp: tcp))
    }

    func start() {
        verification.onMismatch = { [weak self] in self?.fail(RemoteError.changedTV.localizedDescription) }
        connection.stateUpdateHandler = { [weak self] state in
            MainActor.assumeIsolated {
                guard let self, !self.closed else { return }
                switch state {
                case .ready:
                    guard let peer = self.verification.certificate else { self.fail(String(localized: "verify_failed")); return }
                    self.onReady?(peer)
                    self.receive()
                case .waiting(let error), .failed(let error):
                    // A BRAVIA rejecting a saved client certificate can leave the
                    // connection waiting. Another network path cannot renew access.
                    if case .tls(let code) = error,
                       [errSSLPeerBadCert, errSSLPeerCertUnknown, errSSLPeerCertExpired,
                        errSSLPeerCertRevoked, errSSLPeerUnknownCA].contains(code) {
                        self.fail(String(localized: "pair_rejected") + "\n" +
                                  String(localized: "choose_tv") + " → ⋯ → " + String(localized: "pair_again"))
                        return
                    }
                    guard case .failed = state else { return }
                    switch error {
                    case .dns, .posix: self.unreachable = true
                    default: break
                    }
                    self.fail(String(localized: "connection_failed") + "\n" + error.localizedDescription)
                default: break
                }
            }
        }
        connection.start(queue: .main)
    }

    func send(_ payload: Data, processed: (@MainActor @Sendable (Bool) -> Void)? = nil) {
        guard !closed else { return }
        connection.send(content: Wire.frame(payload), completion: .contentProcessed { [weak self] error in
            MainActor.assumeIsolated {
                guard let self, !self.closed else { return }
                processed?(error == nil)
                if error != nil {
                    self.interrupted = true
                    self.fail(String(localized: "send_retry"))
                }
            }
        })
    }

    private func receive() {
        guard !closed else { return }
        connection.receive(minimumIncompleteLength: 1, maximumLength: 65536) { [weak self] data, _, done, error in
            MainActor.assumeIsolated {
                guard let self, !self.closed else { return }
                do {
                    if let data {
                        for frame in try self.reader.append(data) where !self.closed {
                            try self.onMessage?(Message(frame))
                        }
                    }
                    if done || error != nil {
                        self.interrupted = true
                        self.fail(String(localized: "disconnected"))
                    } else { self.receive() }
                } catch {
                    self.fail(error.localizedDescription)
                }
            }
        }
    }

    private func fail(_ reason: String) {
        guard !closed else { return }
        close()
        onFailure?(reason)
    }

    func close() {
        closed = true
        connection.stateUpdateHandler = nil
        connection.cancel()
    }
}
