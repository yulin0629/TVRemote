import Foundation
@preconcurrency import WatchConnectivity

@MainActor
final class PhoneWatchBridge: NSObject, WCSessionDelegate {
    private let remote: Remote
    private var session: WCSession?
    private var publishedSelectionID: String?
    private var selectionGeneration = UUID()

    init(remote: Remote) { self.remote = remote }

    func start() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        self.session = session
        session.delegate = self
        session.activate()
    }

    func stop() { session = nil }

    func publishSnapshot() {
        guard let session, WCSession.isSupported(), session.activationState == .activated else { return }
        let selectedID = remote.selected?.id
        if selectedID != publishedSelectionID {
            publishedSelectionID = selectedID
            selectionGeneration = UUID()
        }
        let features = remote.control.features
        var capabilities: Set<WatchCapability> = [.navigation, .playback]
        if features.contains(.volume) { capabilities.insert(.volume) }
        if features.contains(.volume) { capabilities.insert(.mute) }
        if features.contains(.power) { capabilities.insert(.power) }
        if features.contains(.keys) { capabilities.insert(.input) }
        let tv = remote.selected.map {
            WatchTVSnapshot(
                name: remote.library.name($0),
                status: remote.online ? .online : .offline,
                capabilities: WatchCapabilities(values: capabilities),
                selectionGeneration: selectionGeneration
            )
        }
        let snapshot = WatchSnapshot(
            phoneStatus: session.isReachable ? .reachable : .unreachable,
            tv: tv
        )
        guard let data = try? JSONEncoder().encode(snapshot) else { return }
        try? session.updateApplicationContext(["payload": data])
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState,
                             error: Error?) {
        guard error == nil else { return }
        Task { @MainActor in self.publishSnapshot() }
    }

    nonisolated func sessionDidBecomeInactive(_ session: WCSession) {}
    nonisolated func sessionDidDeactivate(_ session: WCSession) { session.activate() }

    nonisolated func session(_ session: WCSession, didReceiveMessage message: [String: Any],
                             replyHandler: @escaping ([String: Any]) -> Void) {
        let data = message["payload"] as? Data
        Task { @MainActor in
            let delivery = self.handle(data)
            replyHandler(Self.encode(delivery))
        }
    }

    private func handle(_ data: Data?) -> WatchDelivery {
        guard let data, let envelope = try? JSONDecoder().decode(WatchCommandEnvelope.self, from: data)
        else { return .rejected(.malformed) }
        guard remote.online, remote.selected != nil else { return .rejected(.tvSessionUnavailable) }
        if let generation = envelope.selectionGeneration,
           generation != currentSelectionGeneration() { return .rejected(.staleSelection) }
        guard let key = map(envelope.command) else { return .rejected(.unsupported) }
        remote.send(key)
        publishSnapshot()
        return .indeterminate
    }

    private func currentSelectionGeneration() -> UUID {
        let selectedID = remote.selected?.id
        if selectedID != publishedSelectionID {
            publishedSelectionID = selectedID
            selectionGeneration = UUID()
        }
        return selectionGeneration
    }

    private func map(_ command: WatchCommand) -> TVKey? {
        switch command {
        case .direction(.up): return .up
        case .direction(.down): return .down
        case .direction(.left): return .left
        case .direction(.right): return .right
        case .ok: return .ok
        case .back: return .back
        case .home: return .home
        case .playPause: return .playPause
        case .volumeUp: return .louder
        case .volumeDown: return .quieter
        case .mute: return .mute
        case .power: return remote.control.features.contains(.power) ? .power : nil
        case .input: return remote.control.features.contains(.keys) ? .input : nil
        }
    }

    private static func encode(_ delivery: WatchDelivery) -> [String: Any] {
        let data = (try? JSONEncoder().encode(delivery)) ?? Data()
        return ["payload": data]
    }
}
