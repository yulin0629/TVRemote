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

enum ConnectionIntent {
    case select, pairAgain, reconnect, wake
    var savedOnly: Bool { self == .reconnect || self == .wake }
}

@Observable
@MainActor
final class Remote {
    enum State: Equatable {
        case offline, connecting, pairing, code, verifying, online
    }

    @ObservationIgnored private(set) var diagnostics = Diagnostics()
    @ObservationIgnored private(set) var usage = UsageLog.load()
    let discovery = Discovery()
    let network = NetworkKind()
    private let devices = PairedDevices()
    var library: TVLibrary { devices.library }
    private var appUsage = AppUsage.load()
    // Sorted once per connection, so a button never moves under a finger.
    private(set) var shortcuts = AppUsage().shortcuts(for: nil)
    private(set) var watchID = (try? WatchGrant.read())?.tv.id
    private(set) var inBackground = true
    private(set) var watchSelection = UUID()
    var hasWatch = false

    func toggleWatch() {
        do {
            if watchID != nil {
                try endWatchAccess()
            } else if online, let tv = selected {
                try WatchGrant.enable(tv, features: control.features)
                watchID = tv.id
                watchSelection = UUID()
            }
        } catch { self.error = String(localized: "watch_grant") }
    }

    private func endWatchAccess() throws {
        try WatchGrant.stop()
        watchID = nil
        watchSelection = UUID()
    }

    func disconnectManually() {
        do { try endWatchAccess() }
        catch { self.error = String(localized: "watch_stop"); return }
        do { try devices.stopQuick() }
        catch { self.error = error.localizedDescription; return }
        disconnect()
    }

    var quickEnabled: Bool { selected.map { devices.quickTVs.contains($0.id) } ?? false }

    func toggleQuick() {
        guard let tv = selected else { return }
        do {
            if quickEnabled {
                try devices.withdrawQuick(tv)
            } else if online {
                devices.allowQuick(tv)
                do {
                    try devices.armQuick(tv)
                    try showQuickCard(tv)
                } catch {
                    try devices.withdrawQuick(tv)
                    throw error
                }
            }
        } catch { self.error = error.localizedDescription }
    }

    // A sleeping TV needs no card. The Control Center buttons stay armed.
    private func updateQuickCard() {
        guard online, let tv = selected, quickEnabled, devices.quickID == tv.id else { return }
        if standby { QuickAccess.hideCard() }
        // The user didn't ask for a card just now. The Control Center buttons work without it.
        else { try? showQuickCard(tv) }
    }

    private func showQuickCard(_ tv: Television) throws {
        try QuickAccess.showCard(name: library.name(tv), volume: control.features.contains(.volume))
    }

    func rename(_ tv: Television, to name: String) {
        do { try devices.rename(tv, to: name) }
        catch { self.error = error.localizedDescription }
        if selected?.id == tv.id { updateQuickCard() }
    }

    func forget(_ tv: Television) {
        guard library.known.contains(where: { $0.id == tv.id }) else { return }
        if watchID == tv.id {
            do { try endWatchAccess() }
            catch { self.error = String(localized: "watch_clear"); return }
        }
        if selected?.id == tv.id {
            disconnect()
            selected = nil
        }
        endRecovery()
        do {
            try devices.forget(tv)
            appUsage.forget(tv.id)
            appUsage.save()
            error = nil
        } catch {
            self.error = String(localized: "unlock_clear")
        }
    }

    let playback = CastPlayback()
    let voice = VoiceSearch()

    func toggleVoice() {
        stopDrift()
        guard online, !standby, control.features.contains(.voice), let channel else { return }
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

    func recordUsage(_ on: Bool) {
        usage.enable(on)
        usage.save()
    }

    init() {
        diagnostics.onRecord = { [weak self] event in
            guard let self else { return }
            // Save each time, so a crash keeps the session that led to it.
            if self.usage.count(event, power: self.sonyPower != nil) { self.usage.save() }
        }
        playback.onDiagnostic = { [weak self] event in self?.diagnostics.record(event) }
        discovery.onSamsungHost = { [weak self] host, service in
            Task { @MainActor in
                guard let device = try? await SamsungRemote.identify(host: host) else { return }
                self?.discovery.addSamsung(device.tv, from: service)
            }
        }
        discovery.onCastChange = { [weak self] in self?.refreshTVServices() }
    }

    private func refreshTVServices() {
        // Bonjour and the authenticated control handshake can finish in either order.
        if online, let tv = selected, isSony,
           control.features.contains(.power), let peer = channel?.peerHost,
           let endpoint = discovery.sonyEndpoint(for: tv, peer: peer) {
            SonyWake.remember(tv, endpoint: endpoint)
        }
        let target = online && !standby ? channel?.peerHost.flatMap { discovery.castTarget(at: $0) } : nil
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
    private(set) var sonyInputs: SonyInputs?
    private var samsung: SamsungRemote?
    private var samsungYouTube: YouTubeLounge?
    var youtube: YouTubeLounge? { isSamsung ? samsungYouTube : playback.youtube }
    var isSamsung: Bool { selected?.samsung == true }
    @ObservationIgnored private var pairingTask: Task<Void, Never>?
    private var timeout: DispatchWorkItem?
    private var identity: RemoteIdentity?
    private var handshake = PairingHandshake()
    private(set) var pairingID: UUID?
    private var reconnectWhenActive = false
    private var automatic = false
    @ObservationIgnored private var recovery: Task<Void, Never>?
    @ObservationIgnored private var search: Task<Void, Never>?
    private(set) var searching = false

    private var powerTask: Task<Void, Never>?
    // Only an explicit request on a fresh connection may send a key.
    private enum SonyPowerStep: Equatable {
        case request(on: Bool, watch: WatchCommandEnvelope?)
        case wakeSent, readback

        var wantsOn: Bool {
            if case .request(let on, _) = self { return on }
            return true
        }
    }
    private var sonyPower: SonyPowerStep?
    var isSony: Bool {
        guard let selected, !selected.samsung else { return false }
        return control.sony ?? (selected.braviaName || sonyPower != nil)
    }
    var showingStandby: Bool { standby || sonyPower?.wantsOn == true }
    var powerBusy: Bool { powerTask != nil || sonyPower != nil }
    var standby: Bool { control.powerOn == false && control.features.contains(.power) }
    var online: Bool { state == .online }
    var busy: Bool { state != .offline && !online && !automatic }
    var status: String {
        if powerBusy { return String(localized: "checking_power") }
        if standby { return String(localized: "standby") }
        switch state {
        case .offline: return String(localized: "offline")
        case .connecting: return String(localized: "connecting")
        case .pairing: return isSamsung ? String(localized: "samsung_approval") : String(localized: "getting_code")
        case .code: return String(localized: "awaiting_code")
        case .verifying: return String(localized: "verifying")
        case .online: return String(localized: "connected")
        }
    }

    // Diagnostics accepts these exact states, regardless of the UI language.
    var reportStatus: String {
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
        guard inBackground else { return }
        inBackground = false
        watchID = (try? WatchGrant.read())?.tv.id
        devices.refreshQuick()
        discovery.start()
        // Bonjour runs throughout the foreground. Start the extra Samsung
        // lookup on first use, or if a saved receiver is slow to answer.
        if library.known.isEmpty { searchNearby() }
        guard state == .offline, reconnectWhenActive || selected == nil,
              let last = library.known.first else { return }
        guard watchID == nil || watchID == last.id else { return }
        // Lock Screen access follows the TV in use, so it doesn't hold the app on an absent one.
        let allowSwitch = watchID == nil
        connect(last, .reconnect)
        guard state == .connecting else { return }
        automatic = true
        recovery = Task { [weak self] in
            do { try await Task.sleep(for: .milliseconds(350)) } catch { return }
            self?.searchNearby()
            // The old discovery window only applies to fallback, never the first connection.
            do { try await Task.sleep(for: .milliseconds(850)) } catch { return }
            guard let self, self.automatic, !self.inBackground else { return }
            self.discovery.onTVChange = { [weak self] in self?.recover(last, allowSwitch: allowSwitch) }
            self.recover(last, allowSwitch: allowSwitch)
            do { try await Task.sleep(for: .seconds(6)) } catch { return }
            // A slow automatic connection should not lock the device picker.
            self.discovery.onTVChange = nil
            self.recovery = nil
            if self.state == .offline { self.automatic = false }
        }
    }

    func searchNearby(refresh: Bool = false) {
        guard !inBackground else { return }
        if refresh {
            search?.cancel()
            discovery.start()
        } else if search != nil { return }
        searching = true
        search = Task { [weak self] in
            async let minimum: Void = Task.sleep(for: .seconds(2))
            await SamsungSearch.search { @MainActor [weak self] tv in
                guard !Task.isCancelled else { return }
                self?.discovery.addSamsung(tv)
            }
            try? await minimum
            guard !Task.isCancelled else { return }
            self?.searching = false
            self?.search = nil
        }
    }

    private func recover(_ last: Television, allowSwitch: Bool) {
        guard automatic, state == .connecting || state == .offline,
              let tv = library.recovery(for: last, nearby: discovery.devices,
                                        allowSwitch: allowSwitch && watchID == nil) else { return }
        connect(tv, .reconnect)
    }

    private func endRecovery() {
        automatic = false
        discovery.onTVChange = nil
        recovery?.cancel()
        recovery = nil
    }

    func suspend() {
        inBackground = true
        search?.cancel()
        search = nil
        searching = false
        discovery.stop()
        let retry = reconnectWhenActive || online || state == .connecting
        disconnect()
        reconnectWhenActive = retry
    }

    func disconnect(_ reason: String? = nil, unreachable: Bool = false) {
        // Remember a failed saved connection, but respect manual disconnects and pairing cancellations.
        reconnectWhenActive = reason != nil && (online || state == .connecting)
            && library.known.contains { $0.id == selected?.id }
        let hideQuick = reason != nil && state == .connecting && devices.quickID != nil && devices.quickID == selected?.id
        if reason != nil { diagnostics.record(.connectionError) }
        stopDrift()
        timing = RemoteTiming()
        if !unreachable || recovery == nil { endRecovery() }
        sonyPower = nil
        powerTask?.cancel()
        powerTask = nil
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
        closeInputs()
        identity = nil
        pairingID = nil
        control = ControlSession()
        state = .offline
        error = reason
        // Suspending closes the sockets normally. Only retire the card after a failed reconnect.
        if hideQuick { QuickAccess.hideCard() }
    }

    func reconnect(_ tv: Television) {
        guard let saved = library.known.first(where: { $0.id == tv.id }) else {
            connect(tv)
            return
        }
        connect(library.endpoint(for: saved, nearby: discovery.devices), .reconnect)
    }

    // Both the header and the picker resolve the current pairing again at tap time.
    func wakeTarget(_ tv: Television) -> Television? {
        if online, selected?.id == tv.id { return standby && isSony ? selected : nil }
        guard !tv.samsung, let saved = library.known.first(where: { $0.id == tv.id }),
              saved.braviaName || SonyWake.load(saved.id) != nil else { return nil }
        return saved
    }

    var showSavedPower: Bool {
        guard state == .offline || (state == .connecting && automatic), !standby, let selected else { return false }
        return wakeTarget(selected) != nil
    }

    func wake(_ tv: Television) {
        guard !inBackground, !powerBusy, !busy, let target = wakeTarget(tv) else { return }
        if online, selected?.id == target.id { send(.wake) }
        else { connect(target, .wake) }
    }

    func connect(_ tv: Television, _ intent: ConnectionIntent = .select) {
        disconnect()
        if let watchID, watchID != tv.id || intent == .pairAgain {
            do { try endWatchAccess() }
            catch { self.error = String(localized: "watch_stop"); return }
        }
        // Another TV takes over Lock Screen access only after it connects.
        if intent == .pairAgain {
            do { try devices.withdrawQuick(tv) }
            catch { self.error = error.localizedDescription; return }
        }
        watchSelection = UUID()
        selected = tv
        shortcuts = appUsage.shortcuts(for: tv.id)
        state = .connecting
        if tv.samsung {
            let client = SamsungRemote()
            samsung = client
            client.waiting = { [weak self] target in
                self?.selected = target
                self?.state = .pairing
                self?.deadline(60)
            }
            client.standby = { [weak self] device, grant in
                self?.showStandby(device, grant: grant)
            }
            client.connected = { [weak self] target in
                guard let self else { return }
                self.selected = target
                self.control = .samsung(powerOn: self.samsung?.device?.powerOn)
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
            client.failure = { [weak self] reason in
                // A Samsung closes its socket on sleep. Let the pending
                // read-back decide between standby and a connection failure.
                guard let self, !self.powerBusy else { return }
                self.disconnect(reason, unreachable: self.samsung?.unreachable == true)
            }
            client.sent = { [weak self] key, success in
                self?.diagnostics.record(success ? .sent(key) : .sendFailed)
            }
            deadline()
            client.start(tv, intent)
            return
        }
        do {
            if intent != .pairAgain, let saved = try RemoteIdentity.load(tv.id), saved.pinnedServer != nil {
                if intent == .wake { try connectForSonyPower(tv, saved, step: .request(on: true, watch: nil)) }
                else { try open(tv, saved, pairing: false) }
                return
            }
            guard !intent.savedOnly else {
                disconnect(intent == .wake ? String(localized: "identity_check") : nil)
                return
            }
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

    // Wake only the adapter bound to this pairing. An IP address is a route,
    // never proof of identity. Keep the original television for pinning and storage.
    private func connectForSonyPower(_ tv: Television, _ credentials: RemoteIdentity, step: SonyPowerStep) throws {
        guard let pin = credentials.pinnedServer else { throw RemoteError.changedTV }
        sonyPower = step
        let target = step.wantsOn ? SonyWake.load(tv.id) : nil
        let adapter = target.flatMap { $0.matches(pin) ? $0.endpoint : nil }
        if let adapter { try? SamsungSearch.wakeSony(adapter) }
        // One deadline spans the retries. A timeout cannot tell us the TV's Remote Start setting.
        let needsAdapter = adapter == nil && step.wantsOn && step != .readback
        deadline(failure: needsAdapter ? String(localized: "power_retry") : String(localized: "power_unknown"))
        try open(tv, credentials, pairing: false)

        // If the network is still asleep after 3 seconds, repeat just the
        // unicast once. A numeric route also works before Bonjour is back.
        powerTask = Task { [weak self] in
            for (attempt, delay) in [1, 2, 3, 4].enumerated() {
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                guard let self, !Task.isCancelled, self.sonyPower == step, self.state == .connecting,
                      self.selected == tv, !self.inBackground else { return }
                if case .request(_, let watch) = step, !self.accepts(watch) {
                    self.disconnect(String(localized: "power_unknown"))
                    return
                }
                guard let channel = self.channel, !channel.authenticated else { continue }
                var fallback: String?
                if attempt == 1, let adapter, (try? SamsungSearch.wakeSony(adapter)) != nil {
                    fallback = adapter.host
                }
                guard channel.waitingForNetwork || fallback != nil else { continue }
                channel.close()
                self.control = ControlSession()
                do { try self.open(tv, credentials, pairing: false, host: fallback) }
                catch { self.disconnect(error.localizedDescription); return }
            }
        }
    }

    private func open(_ tv: Television, _ credentials: RemoteIdentity, pairing: Bool, host: String? = nil) throws {
        let peer = host.map { Television(id: tv.id, name: tv.name, host: $0, port: tv.port) } ?? tv
        let connection = try Channel(tv: peer, pairing: pairing, identity: credentials)
        channel = connection
        connection.onFailure = { [weak self, weak connection] reason in
            guard let self, let connection, self.channel === connection else { return }
            if connection.unreachable || connection.interrupted {
                if self.sonyPower == .wakeSent {
                    self.reconnectForSonyPower(tv, step: .readback)
                    return
                }
                if self.sonyPower != nil && self.state == .connecting { return }
            }
            self.disconnect(reason, unreachable: connection.unreachable)
        }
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
                    if self.sonyPower != nil {
                        self.disconnect(String(localized: "command_declined"))
                        return
                    }
                    self.error = String(localized: "command_declined")
                    return
                }
                let previous = self.control.appPackage
                let wasAsleep = self.standby
                if let reply = try self.control.receive(message) { self.channel?.send(reply) }
                if self.sonyPower != nil, message.fields[40] != nil, self.control.powerOn == nil {
                    self.disconnect(String(localized: "power_unknown"))
                    return
                }
                if wasAsleep != self.standby {
                    if self.standby { self.closeInputs() }
                    if self.online { self.sonyPower = nil }
                    self.powerTask?.cancel()
                    self.powerTask = nil
                    self.error = nil
                    self.stopDrift()
                    self.endHold()
                    self.refreshTVServices()
                    self.updateQuickCard()
                }
                if self.online, !self.standby, self.control.features.contains(.voice) {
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
                    if self.appUsage.opened(self.control.appPackage, on: tv.id) { self.appUsage.save() }
                }
                if self.control.started && !self.online {
                    self.connected(tv)
                }
            }
        }
        if sonyPower == nil { deadline() }
        connection.start()
    }

    private func connected(_ tv: Television) {
        timeout?.cancel()
        endRecovery()
        state = .online
        if !tv.samsung { refreshTVServices() }
        if let step = sonyPower {
            powerTask?.cancel()
            powerTask = nil
            sonyPower = nil
            if control.powerOn != step.wantsOn {
                waitForSonyPower(tv, step: step)
            }
        }
        do {
            try devices.remember(tv)
            if watchID == tv.id { try WatchGrant.enable(tv, features: control.features) }
            if quickEnabled {
                try devices.armQuick(tv)
                updateQuickCard()
            } else if devices.quickID != nil {
                try devices.stopQuick()
            }
        }
        catch { self.error = error.localizedDescription }
    }

    private func deadline(_ seconds: Double = 15, failure: String? = nil) {
        timeout?.cancel()
        let timer = DispatchWorkItem { [weak self] in
            guard let self else { return }
            self.diagnostics.record(.timeout)
            if let failure {
                self.disconnect(failure)
            } else if self.state == .connecting, let tv = self.selected, self.wakeTarget(tv) != nil {
                self.disconnect(String(format: String(localized: "sony_connect_timeout"), String(localized: "turn_on")))
            } else {
                self.disconnect(String(localized: "connection_timeout"))
            }
        }
        timeout = timer
        DispatchQueue.main.asyncAfter(deadline: .now() + seconds, execute: timer)
    }

    private func pair(_ message: Message, tv: Television) throws {
        switch try handshake.receive(message) {
        case .send(let packet):
            channel?.send(packet)
        case .askForCode:
            pairingID = UUID()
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

    func submit(_ code: String, scannedFor session: UUID? = nil) {
        guard state == .code, let pairingID, session == nil || session == pairingID,
              let identity, let peer = identity.pinnedServer else { return }
        do {
            let packet = try Pairing.proof(code: code, client: RemoteIdentity.publicNumbers(identity.certificate),
                                           server: RemoteIdentity.publicNumbers(peer))
            error = nil
            try handshake.submittedProof()
            self.pairingID = nil
            state = .verifying
            deadline()
            channel?.send(packet)
        } catch RemoteError.invalidCode where session != nil {
            // An unrelated number in the camera view isn't a manual pairing failure.
            return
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
        guard online, !standby, !powerBusy else { return }
        voice.stop()
        error = nil
        input.beginHold(key)
    }

    func endHold() { input.endHold() }

    func send(_ key: TVKey, fromWatch request: WatchCommandEnvelope? = nil) {
        stopDrift()
        guard !powerBusy, online || (standby && key == .wake) else { return }
        guard !standby || key == .wake else { return }
        error = nil
        endHold()
        voice.stop()
        if key.isPower { changePower(key, fromWatch: request) }
        else { input.tap(key) }
    }

    func closeInputs() {
        sonyInputs?.close()
        sonyInputs = nil
    }

    func loadHDMIInputs() async {
        guard online, !standby, !powerBusy, control.sony == true, let tv = selected,
              let channel, channel.authenticated, let peer = channel.peerHost,
              let credentials = try? RemoteIdentity.load(tv.id), let pin = credentials.pinnedServer else { return }
        let host: String
        if case .ipv4(let address) = peer {
            host = address.rawValue.map(String.init).joined(separator: ".")
        } else {
            // A Bonjour record can offer a second address. Verify the pinned
            // server on that address before allowing Sony traffic, including PINs.
            guard let endpoint = discovery.sonyEndpoint(for: tv, peer: peer) else { return }
            host = endpoint.host
            let ipv4 = Television(id: tv.id, name: tv.name, host: host, port: tv.port)
            guard let probe = try? PairedCommand(tv: ipv4, identity: credentials) else { return }
            defer { probe.close() }
            do { try await probe.connect() } catch { return }
            guard probe.control.sony == true else { return }
        }
        guard !Task.isCancelled, self.channel === channel, online, !standby, !powerBusy,
              let inputs = SonyInputs(host: host, id: tv.id, binding: credentials.certificate + pin) else { return }
        closeInputs()
        sonyInputs = inputs
        await inputs.load()
    }

    private func showStandby(_ device: SamsungDevice, grant: SamsungGrant) {
        disconnect()
        selected = device.tv
        control = SamsungSearch.powerReport(device, grant: grant)
        if devices.quickID == device.tv.id { QuickAccess.hideCard() }
        reconnectWhenActive = true
    }

    // Recheck after network waits, just before a deferred power action.
    private func accepts(_ request: WatchCommandEnvelope?) -> Bool {
        guard let request else { return true }
        return request.isFresh && request.selectionGeneration == watchSelection
    }

    private func waitForSonyPower(_ tv: Television, step: SonyPowerStep) {
        sonyPower = step
        powerTask = Task { [weak self] in
            if case .request(let on, let watch) = step {
                // Let a follow-up RemoteStart supersede an obsolete report
                // before issuing a non-idempotent key.
                if self?.control.needsWakeToggle == true {
                    do { try await Task.sleep(for: ControlSession.wakeSettleDelay) } catch { return }
                }
                guard let self, !Task.isCancelled, self.online, !self.inBackground,
                      self.sonyPower == step, self.selected == tv else { return }
                guard self.accepts(watch),
                      let key = self.control.powerKeyAfterConnect(turnOn: on) else {
                    self.sonyPower = nil
                    self.powerTask = nil
                    return
                }
                self.transmit(key, .tap)
            }
            do { try await Task.sleep(for: .seconds(step == .wakeSent ? 2.5 : 5)) } catch { return }
            guard let self, !Task.isCancelled, self.sonyPower == step,
                  !self.inBackground, self.selected == tv else { return }
            if step == .wakeSent { self.reconnectForSonyPower(tv, step: .readback) }
            else {
                self.sonyPower = nil
                self.powerTask = nil
                self.error = !step.wantsOn || self.control.needsWakeToggle
                    ? String(localized: "missing_power") : String(localized: "sony_wake_help")
            }
        }
    }

    // A standby socket can go silent without a FIN. Reopen the pinned channel
    // to obtain a fresh RemoteStart. Neither a successful write nor UDP confirms power.
    private func reconnectForSonyPower(_ tv: Television, step: SonyPowerStep) {
        guard selected == tv, !inBackground else { return }
        powerTask?.cancel()
        powerTask = nil
        channel?.close()
        state = .connecting
        control = ControlSession()
        do {
            guard let saved = try RemoteIdentity.load(tv.id) else { throw RemoteError.changedTV }
            try connectForSonyPower(tv, saved, step: step)
        } catch { disconnect(error.localizedDescription) }
    }

    private func changePower(_ key: TVKey, fromWatch request: WatchCommandEnvelope?) {
        guard let tv = selected, control.features.contains(.power), let powerOn = control.powerOn,
              powerOn != (key == .wake) else { return }
        closeInputs()
        if control.needsWakeToggle {
            reconnectForSonyPower(tv, step: .request(on: key == .wake, watch: request))
            return
        }
        if isSony && key == .wake {
            waitForSonyPower(tv, step: .wakeSent)
            transmit(.wake, .tap)
            return
        }
        if !tv.samsung { transmit(key, .tap) }
        powerTask = Task { [weak self] in
            guard let self, !Task.isCancelled else { return }
            defer { if !Task.isCancelled { self.powerTask = nil } }
            if tv.samsung { await self.changeSamsungPower(key, tv: tv, fromWatch: request) }
            else {
                // Never retry a toggle. RemoteStart is the only power feedback.
                try? await Task.sleep(for: .milliseconds(850))
                if !Task.isCancelled, self.standby == (key == .wake) {
                    self.error = String(localized: "missing_power")
                }
            }
        }
    }

    private func changeSamsungPower(_ key: TVKey, tv: Television, fromWatch request: WatchCommandEnvelope?) async {
        do {
            guard let grant = try LocalCredential.read(SamsungGrant.self, service: SamsungGrant.service, id: tv.id)
            else { throw RemoteError.identity }
            let device = try await SamsungRemote.verifiedDevice(tv, grant: grant)
            try Task.checkCancellation()
            guard accepts(request) else { return }
            if key == .wake {
                guard device.powerOn == false else { reconnect(tv); return }
                try SamsungSearch.wake(device, grant: grant)
            } else {
                if device.powerOn == false { showStandby(device, grant: grant); return }
                guard device.powerOn == true else { throw RemoteError.unsupported }
                input.tap(.power)
            }
            // A write is not a state change. Retry only the status read.
            for delay in [500, 1000, 2000] {
                try await Task.sleep(for: .milliseconds(delay))
                guard let report = try? await SamsungRemote.verifiedDevice(tv, grant: grant),
                      !Task.isCancelled else { continue }
                if key == .wake && report.powerOn == true { reconnect(tv); return }
                if key == .power && report.powerOn == false { showStandby(report, grant: grant); return }
            }
            try Task.checkCancellation()
            if key == .wake {
                error = String(localized: "wake_failed")
            } else {
                disconnect(String(localized: "power_unknown"))
            }
        } catch {
            if !Task.isCancelled { disconnect(String(localized: "new_identity")) }
        }
    }

    func launch(_ link: String) {
        stopDrift()
        guard online, !standby, control.features.contains(.links) else { return }
        error = nil
        endHold()
        voice.stop()
        diagnostics.record(.shortcut)
        channel?.send(ControlSession.launch(link))
    }

    func type(_ value: String) {
        guard online, !standby, control.features.contains(.ime), !value.isEmpty else { return }
        error = nil
        diagnostics.record(.keyboard)
        channel?.send(control.text(value))
    }
}
