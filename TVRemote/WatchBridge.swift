import Foundation
@preconcurrency import WatchConnectivity

@MainActor
final class PhoneWatchBridge: NSObject, WCSessionDelegate {
    private let remote: Remote
    private var session: WCSession?
    private var previousCommand: Task<ControlSession, Error>?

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
        try? session.updateApplicationContext(Self.encode(snapshot()))
    }

    private var standby: WatchGrant? {
        guard remote.inBackground, let id = remote.watchID, remote.selected == nil || remote.selected?.id == id,
              let grant = try? WatchGrant.read(), grant.tv.id == id,
              remote.library.known.first?.id == id else { return nil }
        return grant
    }

    func snapshot(audio: ControlSession? = nil) -> WatchSnapshot {
        let grant = standby
        let selected = remote.selected ?? grant?.tv
        guard let selected else { return WatchSnapshot(tv: nil) }
        let features = grant.map { Features(rawValue: $0.features) } ?? remote.control.features
        var capabilities: Set<WatchCapability> = [.navigation]
        if !selected.samsung { capabilities.insert(.playback) }
        if features.contains(.volume) { capabilities.formUnion([.volume, .mute]) }
        if features.contains(.power) { capabilities.insert(.power) }
        if features.contains(.keys) { capabilities.insert(.input) }
        let control = audio ?? remote.control
        return WatchSnapshot(tv: WatchTVSnapshot(
            name: remote.library.name(selected),
            status: remote.online ? .online : .offline,
            capabilities: WatchCapabilities(values: capabilities),
            selectionGeneration: remote.watchSelection,
            onDemand: grant != nil, volume: control.volumeLevel, muted: control.isMuted,
            separatePlayback: selected.samsung
        ))
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState,
                             error: Error?) {
        guard error == nil else { return }
        Task { @MainActor in self.publishSnapshot() }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }
    nonisolated func sessionWatchStateDidChange(_ session: WCSession) {
        Task { @MainActor in self.publishSnapshot() }
    }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any],
                             replyHandler: @escaping ([String: Any]) -> Void) {
        let data = message["payload"] as? Data
        let wantsSnapshot = message["snapshot"] as? Bool == true
        Task { @MainActor in
            if wantsSnapshot {
                replyHandler(Self.encode(self.snapshot()))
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
        if remote.online {
            remote.send(key)
            if [.louder, .quieter, .mute].contains(key) {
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
        guard previous == nil || key != .power else { return (.rejected(.busy), current) }
        let expires = ContinuousClock.now + (previous == nil ? .seconds(6) : .seconds(2))
        let task = Task { @MainActor [weak self] in
            _ = try await previous?.value
            let valid = { @MainActor in
                request.isFresh && ContinuousClock.now < expires && self?.standby?.authorization == grant.authorization
            }
            guard valid() else { throw CancellationError() }
            return try await grant.perform(key, valid: valid)
        }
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
        switch command {
        case .direction(.up): return .up
        case .direction(.down): return .down
        case .direction(.left): return .left
        case .direction(.right): return .right
        case .ok: return .ok
        case .back: return .back
        case .home: return .home
        case .playPause: return capabilities.contains(.playback) ? .playPause : nil
        case .play: return tv.separatePlayback == true ? .play : nil
        case .pause: return tv.separatePlayback == true ? .pause : nil
        case .volumeUp: return capabilities.contains(.volume) ? .louder : nil
        case .volumeDown: return capabilities.contains(.volume) ? .quieter : nil
        case .mute: return capabilities.contains(.volume) ? .mute : nil
        case .power: return capabilities.contains(.power) ? .power : nil
        case .input: return capabilities.contains(.input) ? .input : nil
        }
    }

    private static func encode(_ value: some Encodable) -> [String: Any] {
        let data = (try? JSONEncoder().encode(value)) ?? Data()
        return ["payload": data]
    }
}
