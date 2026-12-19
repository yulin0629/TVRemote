import Foundation
@preconcurrency import WatchConnectivity
import Observation

@MainActor
@Observable
final class WatchSessionModel {
    private(set) var snapshot = WatchSnapshot(tv: nil)
    private(set) var phoneReachable = false
    private(set) var delivery: WatchDelivery?
    private(set) var busy = false
    private var started = false
    private let transport: WatchSessionTransport

    init(transport: WatchSessionTransport? = nil) {
        self.transport = transport ?? WCWatchSessionTransport()
    }

    func start() {
        if started {
            transport.refresh()
            return
        }
        started = true
        transport.observe { [weak self] snapshot in self?.update(snapshot) }
        transport.activate()
        update(transport.snapshot() ?? WatchSnapshot(tv: nil))
    }

    private func update(_ latest: WatchSnapshot) {
        if snapshot != latest || phoneReachable != transport.isReachable { delivery = nil }
        snapshot = latest
        phoneReachable = transport.isReachable
    }

    func send(_ command: WatchCommand) async -> WatchDelivery {
        guard !busy else { return .indeterminate }
        guard transport.isReachable else {
            phoneReachable = false
            delivery = .offline
            return .offline
        }
        guard let tv = snapshot.tv, tv.status == .online else {
            delivery = .rejected(.tvSessionUnavailable)
            return .rejected(.tvSessionUnavailable)
        }
        busy = true
        defer { busy = false }
        let envelope = WatchCommandEnvelope(id: WatchCommandID(), selectionGeneration: tv.selectionGeneration, command: command)
        let result = await withCheckedContinuation { continuation in
            transport.request(envelope) { continuation.resume(returning: $0) }
        }
        guard snapshot.tv == tv else { return result }
        delivery = result
        if result == .offline || result == .rejected(.staleSelection) || result == .rejected(.tvSessionUnavailable) {
            transport.refresh()
        }
        return result
    }
}

@MainActor
private final class WCWatchSessionTransport: NSObject, WatchSessionTransport, WCSessionDelegate {
    private var handler: ((WatchSnapshot) -> Void)?
    private var revision = 0
    var isReachable: Bool {
        WCSession.isSupported() && WCSession.default.activationState == .activated && WCSession.default.isReachable
    }

    func activate() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
    }

    func snapshot() -> WatchSnapshot? {
        guard WCSession.isSupported(), WCSession.default.activationState == .activated,
              let data = WCSession.default.receivedApplicationContext["payload"] as? Data else { return nil }
        return try? JSONDecoder().decode(WatchSnapshot.self, from: data)
    }

    func request(_ envelope: WatchCommandEnvelope, completion: @escaping (WatchDelivery) -> Void) {
        guard let data = try? JSONEncoder().encode(envelope) else { completion(.rejected(.malformed)); return }
        WCSession.default.sendMessage(["payload": data], replyHandler: { reply in
            let result = (reply["payload"] as? Data).flatMap { try? JSONDecoder().decode(WatchDelivery.self, from: $0) }
            completion(result ?? .indeterminate)
        }, errorHandler: { error in
            completion((error as? WCError)?.code == .messageReplyTimedOut ? .indeterminate : .offline)
        })
    }

    func observe(_ handler: @escaping (WatchSnapshot) -> Void) { self.handler = handler }

    private func receiveContext() {
        revision &+= 1
        handler?(snapshot() ?? WatchSnapshot(tv: nil))
    }

    func refresh() {
        // Application context can arrive later than the first interactive session.
        guard isReachable else { receiveContext(); return }
        revision &+= 1
        let requested = revision
        WCSession.default.sendMessage(["snapshot": true], replyHandler: { [weak self] reply in
            guard let data = reply["payload"] as? Data,
                  let latest = try? JSONDecoder().decode(WatchSnapshot.self, from: data) else { return }
            Task { @MainActor in
                guard let self, self.revision == requested, self.isReachable else { return }
                self.handler?(latest)
            }
        })
    }

    nonisolated func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {
        Task { @MainActor in
            self.receiveContext()
            if state == .activated { self.refresh() }
        }
    }

    nonisolated func sessionReachabilityDidChange(_ session: WCSession) {
        Task { @MainActor in self.refresh() }
    }

    nonisolated func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        Task { @MainActor in self.receiveContext() }
    }
}
