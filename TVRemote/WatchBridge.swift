import Foundation
@preconcurrency import WatchConnectivity

@MainActor
final class PhoneWatchBridge: NSObject, WCSessionDelegate {
    private let remote: Remote
    private var session: WCSession?
    private var previousCommand: Task<ControlSession, Error>?
    private var pendingGrant: UUID?
    private let link = WatchLink()
    private var powerPending = false
    private var recentPower: [WatchCommandID: ContinuousClock.Instant] = [:]

    init(remote: Remote) { self.remote = remote }

    func start() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        self.session = session
        session.delegate = self
        session.activate()
    }

    func publishSnapshot() {
        guard let session, session.activationState == .activated, session.isWatchAppInstalled else { return }
        link.invalidateUnless(standby?.authorization)
        try? session.updateApplicationContext(Self.encode(snapshot()))
    }

    private var standby: WatchGrant? {
        guard remote.inBackground, let id = remote.watchID, remote.selected == nil || remote.selected?.id == id,
              let grant = try? WatchGrant.read(), grant.tv.id == id,
              remote.library.known.first?.id == id else { return nil }
        return grant
    }

    func snapshot(audio: ControlSession? = nil, unavailable: Bool = false) -> WatchSnapshot {
        let grant = standby
        let selected = remote.selected ?? grant?.tv
        guard let selected else { return WatchSnapshot(tv: nil) }
        let features = audio?.features ?? grant.map { Features(rawValue: $0.features) } ?? remote.control.features
        var capabilities: Set<WatchCapability> = [.navigation]
        if !selected.samsung { capabilities.insert(.playback) }
        if features.contains(.volume) { capabilities.formUnion([.volume, .mute]) }
        let control = audio ?? remote.control
        if features.contains(.power), control.powerOn != nil { capabilities.insert(.power) }
        if features.contains(.keys) { capabilities.insert(.input) }
        return WatchSnapshot(tv: WatchTVSnapshot(
            name: remote.library.name(selected),
            status: remote.online ? .online : .offline,
            capabilities: WatchCapabilities(values: capabilities),
            selectionGeneration: grant?.authorization ?? remote.watchSelection,
            onDemand: grant != nil, volume: control.volumeLevel, muted: control.isMuted,
            separatePlayback: selected.samsung, powerOn: control.powerOn,
            playing: remote.online && !remote.standby ? remote.playback.playing : nil,
            canWake: control.canWake, unavailable: unavailable
        ))
    }

    private func updateWatchState() {
        remote.hasWatch = session?.isPaired == true
        publishSnapshot()
    }

    // A wrist raise may launch the phone in the background. Check the
    // current grant again after network I/O, even when only reading status.
    private func refresh() async -> WatchSnapshot {
        guard let grant = standby else { return snapshot() }
        let task: Task<ControlSession, Error>
        if let previousCommand {
            // Don't assign a previous grant's reply to a new selection.
            guard pendingGrant == grant.authorization else { return snapshot(unavailable: true) }
            task = previousCommand
        }
        else {
            pendingGrant = grant.authorization
            task = Task { @MainActor in
                guard self.standby?.authorization == grant.authorization else { throw CancellationError() }
                return try await link.perform(nil, grant: grant) { self.standby?.authorization == grant.authorization }
            }
            previousCommand = task
        }
        let result = try? await task.value
        if previousCommand == task { previousCommand = nil }
        guard standby?.authorization == grant.authorization else { return snapshot() }
        return snapshot(audio: result, unavailable: result == nil)
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState,
                             error: Error?) {
        guard error == nil else { return }
        Task { @MainActor in self.updateWatchState() }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in self.updateWatchState() }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any],
                             replyHandler: @escaping ([String: Any]) -> Void) {
        let data = message["payload"] as? Data
        let wantsSnapshot = message["snapshot"] as? Bool == true
        // Called once, and WatchConnectivity accepts the reply from any thread.
        nonisolated(unsafe) let replyHandler = replyHandler
        Task { @MainActor in
            if wantsSnapshot {
                replyHandler(Self.encode(await self.refresh()))
                return
            }
            let (delivery, state) = await self.handle(data)
            var reply = Self.encode(delivery)
            reply["state"] = try? JSONEncoder().encode(state)
            replyHandler(reply)
        }
    }

    func handle(_ data: Data?) async -> (WatchDelivery, WatchSnapshot) {
        let current = snapshot()
        guard let data, data.count <= 1024,
              let request = try? JSONDecoder().decode(WatchCommandEnvelope.self, from: data)
        else { return (.rejected(.malformed), current) }
        guard request.isFresh else { return (.rejected(.expired), current) }
        guard let tv = current.tv, tv.canSend else { return (.rejected(.tvSessionUnavailable), current) }
        guard request.selectionGeneration == tv.selectionGeneration else { return (.rejected(.staleSelection), current) }
        guard let key = map(request.command, tv: tv) else { return (.rejected(.unsupported), current) }
        guard !powerPending, !remote.powerBusy else { return (.rejected(.busy), current) }
        if key.isPower {
            guard previousCommand == nil else { return (.rejected(.busy), current) }
            let now = ContinuousClock.now
            // Cover the entire freshness window including the allowed clock skew.
            recentPower = recentPower.filter { $0.value + .seconds(7) >= now }
            guard recentPower[request.id] == nil, !recentPower.values.contains(where: { $0 + .milliseconds(800) > now })
            else { return (.rejected(.busy), current) }
            recentPower[request.id] = now
            powerPending = true
        }
        defer { if key.isPower { powerPending = false } }
        if remote.online || remote.standby {
            remote.send(key, fromWatch: request)
            if [.play, .pause, .playPause].contains(key) { remote.playback.refreshAfterKey() }
            if key.isVolume {
                // Return only actual TV feedback. A write alone does not prove playback changed.
                for _ in 0..<8 {
                    try? await Task.sleep(for: .milliseconds(45))
                    if remote.control.volumeLevel != tv.volume || remote.control.isMuted != tv.muted || !remote.online { break }
                }
            }
            return (.indeterminate, snapshot())
        }
        guard let grant = standby else { return (.rejected(.tvSessionUnavailable), snapshot()) }
        // Interactive Watch messages can arrive together. Serialize only this
        // short burst, never power, and abandon the chain on any failure.
        let previous = previousCommand
        guard previous == nil || pendingGrant == grant.authorization else { return (.rejected(.busy), current) }
        let link = self.link
        let expires = ContinuousClock.now + (previous == nil ? .seconds(6) : .seconds(2))
        let task = Task { @MainActor [weak self] in
            _ = try await previous?.value
            let valid = { @MainActor in
                request.isFresh && ContinuousClock.now < expires && self?.standby?.authorization == grant.authorization
            }
            guard valid() else { throw CancellationError() }
            return try await link.perform(key, grant: grant, valid: valid)
        }
        pendingGrant = grant.authorization
        previousCommand = task
        defer { if previousCommand == task { previousCommand = nil } }
        do {
            let result = try await task.value
            guard standby?.authorization == grant.authorization else { return (.indeterminate, snapshot()) }
            return (.indeterminate, snapshot(audio: result))
        } catch {
            if !request.isFresh { return (.rejected(.expired), snapshot()) }
            return (.rejected(.tvSessionUnavailable), snapshot())
        }
    }

    private func map(_ command: WatchCommand, tv: WatchTVSnapshot) -> TVKey? {
        let capabilities = tv.capabilities.values
        if tv.standby && command != .wake { return nil }
        switch command {
        case .direction(.up): return .up
        case .direction(.down): return .down
        case .direction(.left): return .left
        case .direction(.right): return .right
        case .ok: return .ok
        case .back: return .back
        case .home: return .home
        case .playPause: return capabilities.contains(.playback) ? .playPause : nil
        case .play: return tv.separatePlayback == true || capabilities.contains(.playback) ? .play : nil
        case .pause: return tv.separatePlayback == true || capabilities.contains(.playback) ? .pause : nil
        case .volumeUp: return capabilities.contains(.volume) ? .louder : nil
        case .volumeDown: return capabilities.contains(.volume) ? .quieter : nil
        case .mute: return capabilities.contains(.volume) ? .mute : nil
        // Older grants omit Samsung power. Both background transports
        // revalidate capability and state on a fresh connection before I/O.
        case .power: return capabilities.contains(.power) || tv.onDemand == true ? .power : nil
        case .wake:
            return (tv.standby || tv.onDemand == true) && tv.canWake != false ? .wake : nil
        case .input: return capabilities.contains(.input) ? .input : nil
        }
    }

    private static func encode(_ value: some Encodable) -> [String: Any] {
        let data = (try? JSONEncoder().encode(value)) ?? Data()
        return ["payload": data]
    }
}
