import Foundation
import Observation

@MainActor
private final class RemoteInputCoordinator {
    private let isOnline: () -> Bool
    private let navigationDelay: (CGFloat) -> Duration
    private let transmit: (TVKey, TVKey.Action) -> Void
    private var drift: Task<Void, Never>?
    private var heldKey: TVKey?
    private var releaseTimer: Task<Void, Never>?

    init(isOnline: @escaping () -> Bool,
         navigationDelay: @escaping (CGFloat) -> Duration,
         transmit: @escaping (TVKey, TVKey.Action) -> Void) {
        self.isOnline = isOnline
        self.navigationDelay = navigationDelay
        self.transmit = transmit
    }

    func stopDrift() {
        drift?.cancel()
        drift = nil
    }

    func coast(_ key: TVKey, steps: Int, after last: ContinuousClock.Instant) {
        stopDrift()
        guard isOnline(), [.left, .right, .up, .down].contains(key), steps > 0 else { return }
        drift = Task { [weak self] in
            var when = max(last, .now - .milliseconds(50))
            for index in 0..<min(steps, 2) {
                let interval = self?.navigationDelay(index == 0 ? 650 : 250) ?? .milliseconds(150)
                when += interval
                do { try await Task.sleep(until: when, clock: .continuous) } catch { return }
                guard let self, !Task.isCancelled, self.isOnline() else { return }
                self.transmit(key, .tap)
            }
        }
    }

    func beginHold(_ key: TVKey) {
        guard isOnline(), [.left, .right, .up, .down].contains(key), heldKey != key else { return }
        endHold()
        heldKey = key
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

    func tap(_ key: TVKey) {
        transmit(key, .tap)
    }
}

@Observable
@MainActor
final class Remote {
    enum State: Equatable {
        case offline, connecting, pairing, code, verifying, online
    }

    @ObservationIgnored private(set) var diagnostics = Diagnostics()
    let discovery = Discovery()
    private let devices = PairedDevices()
    var library: TVLibrary { devices.library }
    private(set) var watchID = (try? WatchGrant.read())?.tv.id
    private(set) var inBackground = true
    private(set) var watchSelection = UUID()

    func toggleWatch() {
        do {
            if watchID != nil {
                try endWatchAccess()
            } else if online, let tv = selected {
                try WatchGrant.enable(tv, features: control.features)
                watchID = tv.id
                watchSelection = UUID()
            }
        } catch { self.error = "無法變更手錶遙控權限，請解鎖 iPhone 後重試。" }
    }

    private func endWatchAccess() throws {
        try WatchGrant.stop()
        watchID = nil
        watchSelection = UUID()
    }

    func disconnectManually() {
        do { try endWatchAccess() }
        catch { self.error = "未能關閉手錶遙控，請解鎖後重試。"; return }
        disconnect()
    }

    var quickEnabled: Bool { devices.quickID != nil && selected?.id == devices.quickID }

    func toggleQuick() {
        do {
            if devices.quickID != nil {
                try devices.stopQuick()
            } else if online, let tv = selected, !tv.samsung {
                try devices.enableQuick(tv, volume: control.features.contains(.volume))
            }
        } catch { self.error = error.localizedDescription }
    }

    func rename(_ tv: Television, to name: String) {
        do { try devices.rename(tv, to: name) }
        catch { self.error = error.localizedDescription }
    }

    func forget(_ tv: Television) {
        guard library.known.contains(where: { $0.id == tv.id }) else { return }
        if watchID == tv.id {
            do { try endWatchAccess() }
            catch { self.error = "未能清除手錶授權，請解鎖後重試。"; return }
        }
        if selected?.id == tv.id {
            disconnect()
            selected = nil
        }
        do {
            try devices.forget(tv)
            error = nil
        } catch {
            self.error = "未能清除所有配對資料。請解鎖後再試一次。"
        }
    }

    let playback = CastPlayback()
    let voice = VoiceSearch()

    func toggleVoice() {
        stopDrift()
        guard online, control.features.contains(.voice), let channel else { return }
        endHold()
        error = nil
        voice.toggle { [weak channel] in channel?.send($0) }
    }
    private var castTarget: CastTarget?
    @ObservationIgnored private(set) var timing = RemoteTiming()
    @ObservationIgnored private var inputCoordinator: RemoteInputCoordinator?

    private var input: RemoteInputCoordinator {
        if let inputCoordinator { return inputCoordinator }
        let coordinator = RemoteInputCoordinator(
            isOnline: { [weak self] in self?.online == true },
            navigationDelay: { [weak self] speed in
                self?.timing.navigation(speed: speed) ?? .milliseconds(150)
            },
            transmit: { [weak self] key, action in self?.transmit(key, action) }
        )
        inputCoordinator = coordinator
        return coordinator
    }

    func stopDrift() { input.stopDrift() }
    func coast(_ key: TVKey, steps: Int, after last: ContinuousClock.Instant) {
        input.coast(key, steps: steps, after: last)
    }

    init() {
        playback.onDiagnostic = { [weak self] event in self?.diagnostics.record(event) }
        discovery.onSamsungHost = { [weak self] host, service in
            Task { @MainActor in
                guard let device = try? await SamsungRemote.identify(host: host) else { return }
                self?.discovery.addSamsung(device.tv, from: service)
            }
        }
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
    private var samsung: SamsungRemote?
    private var samsungYouTube: YouTubeLounge?
    var youtube: YouTubeLounge? { isSamsung ? samsungYouTube : playback.youtube }
    var isSamsung: Bool { selected?.samsung == true }
    @ObservationIgnored private var pairingTask: Task<Void, Never>?
    private var timeout: DispatchWorkItem?
    private var identity: RemoteIdentity?
    private var handshake = PairingHandshake()
    private var reconnectWhenActive = false

    var online: Bool { state == .online }
    var busy: Bool { state != .offline && !online }
    var status: String {
        switch state {
        case .offline: return "未連線"
        case .connecting: return "連線中"
        case .pairing: return isSamsung ? "請在三星電視上允許 TVRemote" : "正在取得配對碼"
        case .code: return "等待配對碼"
        case .verifying: return "驗證中"
        case .online: return "已連線"
        }
    }

    func resume() {
        inBackground = false
        watchID = (try? WatchGrant.read())?.tv.id
        devices.refreshQuick()
        discovery.start()
        guard state == .offline, reconnectWhenActive || selected == nil else { return }
        reconnectWhenActive = false
        devices.restoreAfterDiscovery(discovery, watchID: watchID) { [weak self] tv in
            guard let self, self.state == .offline else { return }
            self.connect(tv, savedOnly: true)
        }
    }

    func suspend() {
        inBackground = true
        discovery.stop()
        let retry = reconnectWhenActive || online || state == .connecting || devices.restoring
        disconnect()
        reconnectWhenActive = retry
    }

    func disconnect(_ reason: String? = nil) {
        // Remember a failed saved connection, but respect manual disconnects and pairing cancellations.
        reconnectWhenActive = reason != nil && (online || state == .connecting)
            && library.known.contains { $0.id == selected?.id }
        let endQuick = reason != nil && state == .connecting && quickEnabled
        if reason != nil { diagnostics.record(.connectionError) }
        stopDrift()
        timing = RemoteTiming()
        devices.cancelRestore()
        pairingTask?.cancel()
        pairingTask = nil
        timeout?.cancel()
        endHold()
        voice.stop()
        castTarget = nil
        playback.close()
        playback.foregroundChanged(nil)
        samsung?.close()
        samsung = nil
        samsungYouTube?.close()
        samsungYouTube = nil
        channel?.close()
        channel = nil
        identity = nil
        control = ControlSession()
        state = .offline
        error = reason
        // Suspending closes the sockets normally. Only retire the card after a failed reconnect.
        if endQuick { toggleQuick() }
    }

    func reconnect(_ tv: Television) {
        guard let saved = library.known.first(where: { $0.id == tv.id }) else {
            connect(tv)
            return
        }
        connect(library.replacement(for: saved, nearby: discovery.devices) ?? saved, savedOnly: true)
    }

    func connect(_ tv: Television, pairAgain: Bool = false, savedOnly: Bool = false) {
        disconnect()
        if let watchID, watchID != tv.id || pairAgain {
            do { try endWatchAccess() }
            catch { self.error = "未能關閉手錶遙控，請解鎖後重試。"; return }
        }
        if let quickID = devices.quickID, quickID != tv.id || pairAgain {
            do { try devices.stopQuick() }
            catch { self.error = error.localizedDescription; return }
        }
        watchSelection = UUID()
        selected = tv
        state = .connecting
        if tv.samsung {
            let client = SamsungRemote()
            samsung = client
            client.waiting = { [weak self] target in
                self?.selected = target
                self?.state = .pairing
                self?.deadline(60)
            }
            client.connected = { [weak self] target in
                guard let self else { return }
                self.selected = target
                self.control = .samsung
                self.connected(target)
            }
            client.audioChanged = { [weak self] level, maximum, muted in
                guard let self, self.control.volumeLevel != level || self.control.isMuted != muted ||
                    self.control.volumeMax != maximum else { return }
                self.control.updateSamsungAudio(level: level, maximum: maximum, muted: muted)
                self.timing.reported(level)
                self.diagnostics.record(.volume(level, maximum, muted))
            }
            client.screenChanged = { [weak self] screen in
                guard let self else { return }
                self.samsungYouTube?.close()
                self.samsungYouTube = screen.map(YouTubeLounge.init(screen:))
            }
            client.failure = { [weak self] in self?.disconnect($0) }
            client.sent = { [weak self] key, success in
                self?.diagnostics.record(success ? .sent(key) : .sendFailed)
            }
            deadline()
            client.start(tv, renew: pairAgain, savedOnly: savedOnly)
            return
        }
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
                self?.handshake = PairingHandshake()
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
                    self.timing.reported(self.control.volumeLevel)
                    self.diagnostics.record(.volume(self.control.volumeLevel, self.control.volumeMax, self.control.isMuted))
                }
                if previous != self.control.appPackage {
                    self.stopDrift()
                    self.endHold()
                    self.playback.foregroundChanged(self.control.appPackage)
                }
                if self.control.started && !self.online {
                    self.connected(tv)
                }
            }
        }
        deadline()
        connection.start()
    }

    private func connected(_ tv: Television) {
        timeout?.cancel()
        state = .online
        if !tv.samsung { updateCast() }
        do {
            try devices.remember(tv)
            if watchID == tv.id { try WatchGrant.enable(tv, features: control.features) }
        }
        catch { self.error = error.localizedDescription }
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
        switch try handshake.receive(message) {
        case .send(let packet):
            channel?.send(packet)
        case .askForCode:
            state = .code
            deadline(120)
        case .accepted:
            guard state == .verifying, let identity else { throw RemoteError.invalidPacket }
            try identity.save(tv.id)
            disconnect()
            state = .connecting
            try open(tv, identity, pairing: false)
        }
    }

    func submit(_ code: String) {
        guard state == .code, let identity, let peer = identity.pinnedServer else { return }
        do {
            let packet = try Pairing.proof(code: code, client: RemoteIdentity.publicNumbers(identity.certificate),
                                           server: RemoteIdentity.publicNumbers(peer))
            error = nil
            try handshake.submittedProof()
            state = .verifying
            deadline()
            channel?.send(packet)
        } catch {
            diagnostics.record(.invalidCode)
            self.error = error.localizedDescription
        }
    }

    private func transmit(_ key: TVKey, _ action: TVKey.Action) {
        if key == .louder || key == .quieter { timing.adjusting(key, level: control.volumeLevel) }
        channel?.measureDelay { [weak self] in self?.timing.roundTrip = $0 }
        diagnostics.record(.requested(key, action))
        if let samsung { samsung.send(key, action); return }
        channel?.send(key.packet(action)) { [weak self] success in
            self?.diagnostics.record(success ? .sent(key) : .sendFailed)
        }
    }

    func beginHold(_ key: TVKey) {
        guard online else { return }
        voice.stop()
        error = nil
        input.beginHold(key)
    }

    func endHold() { input.endHold() }

    func send(_ key: TVKey) {
        stopDrift()
        guard online else { return }
        error = nil
        endHold()
        voice.stop()
        input.tap(key)
    }

    func launch(_ link: String) {
        stopDrift()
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
