import Foundation
import Observation

@Observable
@MainActor
final class Remote {
    enum State: Equatable {
        case offline, connecting, pairing, code, verifying, online
    }

    @ObservationIgnored private(set) var diagnostics = Diagnostics()
    let discovery = Discovery()
    let playback = CastPlayback()
    let voice = VoiceSearch()

    func toggleVoice() {
        guard online, control.features.contains(.voice), let channel else { return }
        endHold()
        error = nil
        voice.toggle { [weak channel] in channel?.send($0) }
    }
    private var castTarget: CastTarget?
    private var heldKey: TVKey?
    @ObservationIgnored private var releaseTimer: Task<Void, Never>?

    init() {
        playback.onDiagnostic = { [weak self] event in self?.diagnostics.record(event) }
        discovery.onCastChange = { [weak self] in self?.updateCast() }
    }

    private func updateCast() {
        let target = online ? channel?.peerHost.flatMap { discovery.castTarget(at: $0) } : nil
        guard castTarget != target else { return }
        castTarget = target
        if let target { playback.connect(target) } else { playback.close() }
    }

    private(set) var state = State.offline {
        didSet {
            guard state != oldValue else { return }
            switch state {
            case .offline: diagnostics.record(.disconnected)
            case .connecting: diagnostics.record(.connecting)
            case .pairing: diagnostics.record(.pairing)
            case .code: diagnostics.record(.waitingForCode)
            case .verifying: diagnostics.record(.verifying)
            case .online: diagnostics.record(.connected)
            }
        }
    }
    private(set) var selected: Television?
    private(set) var error: String?
    private(set) var control = ControlSession()
    private var channel: Channel?
    @ObservationIgnored private var pairingTask: Task<Void, Never>?
    private var timeout: DispatchWorkItem?
    private var identity: RemoteIdentity?
    private var expectedReply = 0
    private var reconnectWhenActive = false

    var online: Bool { state == .online }
    var busy: Bool { state != .offline && !online }
    var status: String {
        switch state {
        case .offline: return "未連線"
        case .connecting: return "連線中"
        case .pairing: return "正在取得配對碼"
        case .code: return "等待配對碼"
        case .verifying: return "驗證中"
        case .online: return "已連線"
        }
    }

    func resume() {
        discovery.start()
        guard state == .offline else { return }
        if reconnectWhenActive, let selected {
            connect(selected)
        } else if selected == nil, let data = UserDefaults.standard.data(forKey: "lastTV"),
                  let last = try? JSONDecoder().decode(Television.self, from: data) {
            connect(last, savedOnly: true)
        }
        reconnectWhenActive = false
    }

    func suspend() {
        discovery.stop()
        reconnectWhenActive = online || state == .connecting
        disconnect()
    }

    func disconnect(_ reason: String? = nil) {
        if reason != nil { diagnostics.record(.connectionError) }
        pairingTask?.cancel()
        pairingTask = nil
        timeout?.cancel()
        endHold()
        voice.stop()
        castTarget = nil
        playback.close()
        playback.foregroundChanged(nil)
        channel?.close()
        channel = nil
        identity = nil
        control = ControlSession()
        state = .offline
        error = reason
    }

    func connect(_ tv: Television, pairAgain: Bool = false, savedOnly: Bool = false) {
        disconnect()
        selected = tv
        state = .connecting
        do {
            if !pairAgain, let saved = try RemoteIdentity.load(tv.id), saved.pinnedServer != nil {
                try open(tv, saved, pairing: false)
                return
            }
            guard !savedOnly else { disconnect(); return }
            state = .pairing
            // RSA generation may take several hundred milliseconds.
            pairingTask = Task { @MainActor [weak self] in
                guard !Task.isCancelled else { return }
                let result = await Task.detached { Result { try RemoteIdentity.generate() } }.value
                // A retry for the same TV can start while the old RSA key is being generated.
                guard let self, !Task.isCancelled else { return }
                self.pairingTask = nil
                do { try self.open(tv, result.get(), pairing: true) }
                catch { self.disconnect(error.localizedDescription) }
            }
        } catch { disconnect(error.localizedDescription) }
    }

    private func open(_ tv: Television, _ credentials: RemoteIdentity, pairing: Bool) throws {
        let connection = try Channel(tv: tv, pairing: pairing, identity: credentials)
        channel = connection
        connection.onFailure = { [weak self] in self?.disconnect($0) }
        if pairing {
            identity = credentials
            connection.onReady = { [weak self] peer in
                self?.identity?.pinnedServer = peer
                self?.expectedReply = 11
                self?.channel?.send(Pairing.request)
            }
            connection.onMessage = { [weak self] in try self?.pair($0, tv: tv) }
        } else {
            connection.onMessage = { [weak self] message in
                guard let self else { return }
                if message.fields[3] != nil {
                    self.voice.stop()
                    self.diagnostics.record(.rejected)
                    self.error = "電視未接受此操作。"
                    return
                }
                let previous = self.control.appPackage
                if let reply = try self.control.receive(message) { self.channel?.send(reply) }
                if self.online, self.control.features.contains(.voice) {
                    try self.voice.receive(message)
                } else if self.voice.state != .idle {
                    self.voice.stop()
                }
                if message.fields[50] != nil {
                    self.diagnostics.record(.volume(self.control.volumeLevel, self.control.volumeMax, self.control.isMuted))
                }
                if previous != self.control.appPackage {
                    self.endHold()
                    self.playback.foregroundChanged(self.control.appPackage)
                }
                if self.control.started && !self.online {
                    self.timeout?.cancel()
                    self.state = .online
                    self.updateCast()
                    UserDefaults.standard.set(try JSONEncoder().encode(tv), forKey: "lastTV")
                }
            }
        }
        deadline()
        connection.start()
    }

    private func deadline(_ seconds: Double = 15) {
        timeout?.cancel()
        let timer = DispatchWorkItem { [weak self] in
            self?.diagnostics.record(.timeout)
            self?.disconnect("等待電視回應逾時，請確認裝置在同一個 Wi-Fi 後重試。")
        }
        timeout = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: timer)
    }

    private func pair(_ message: Message, tv: Television) throws {
        guard message.numbers[2] == 200 else { throw RemoteError.pairingRejected }
        guard message.numbers[1] == 2, message.fields[expectedReply] != nil else {
            throw RemoteError.invalidPacket
        }
        switch expectedReply {
        case 11:
            expectedReply = 20
            channel?.send(Pairing.options)
        case 20:
            expectedReply = 31
            channel?.send(Pairing.configuration)
        case 31:
            expectedReply = 0
            state = .code
            deadline(120)
        case 41:
            guard state == .verifying, let identity else { throw RemoteError.invalidPacket }
            try identity.save(tv.id)
            disconnect()
            state = .connecting
            try open(tv, identity, pairing: false)
        default: throw RemoteError.invalidPacket
        }
    }

    func submit(_ code: String) {
        guard state == .code, let identity, let peer = identity.pinnedServer else { return }
        do {
            let packet = try Pairing.proof(code: code, client: RemoteIdentity.publicNumbers(identity.certificate),
                                           server: RemoteIdentity.publicNumbers(peer))
            error = nil
            expectedReply = 41
            state = .verifying
            deadline()
            channel?.send(packet)
        } catch {
            diagnostics.record(.invalidCode)
            self.error = error.localizedDescription
        }
    }

    private func transmit(_ key: TVKey, _ action: TVKey.Action) {
        diagnostics.record(.requested(key, action))
        channel?.send(key.packet(action)) { [weak self] success in
            self?.diagnostics.record(success ? .sent(key) : .sendFailed)
        }
    }

    func beginHold(_ key: TVKey) {
        guard online, [.left, .right, .up, .down].contains(key), heldKey != key else { return }
        endHold()
        voice.stop()
        heldKey = key
        error = nil
        transmit(key, .longStart)
        releaseTimer = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(6)) } catch { return }
            self?.endHold()
        }
    }

    func endHold() {
        guard let heldKey else { return }
        releaseTimer?.cancel()
        releaseTimer = nil
        self.heldKey = nil
        transmit(heldKey, .longEnd)
    }

    func send(_ key: TVKey) {
        guard online else { return }
        error = nil
        endHold()
        voice.stop()
        transmit(key, .tap)
    }

    func launch(_ link: String) {
        guard online, control.features.contains(.links) else { return }
        error = nil
        endHold()
        voice.stop()
        diagnostics.record(.shortcut)
        channel?.send(ControlSession.launch(link))
    }

    func type(_ value: String) {
        guard online, control.features.contains(.ime), !value.isEmpty else { return }
        error = nil
        diagnostics.record(.keyboard)
        channel?.send(control.text(value))
    }
}
