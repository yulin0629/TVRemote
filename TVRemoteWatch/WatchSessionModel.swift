import Foundation
@preconcurrency import WatchConnectivity
import Observation

@MainActor
@Observable
final class WatchSessionModel {
    private(set) var snapshot = WatchSnapshot(tv: nil)
    private(set) var phoneReachable = false
    private(set) var delivery: WatchDelivery?
    private var pending = 0
    private var latest: WatchCommandID?
    var busy: Bool { pending > 0 }
    private var started = false
    private let transport: WatchSessionTransport

    init(transport: WatchSessionTransport? = nil) {
        self.transport = transport ?? WCWatchSessionTransport()
    }

    func start() {
        delivery = nil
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
        // An interactive reply can lag the tap by seconds. Do not block the
        // next tap behind it, or replay anything when the link recovers.
        guard pending < 4 else {
            delivery = .rejected(.busy)
            return .rejected(.busy)
        }
        guard transport.isReachable else {
            phoneReachable = false
            delivery = .offline
            return .offline
        }
        guard let tv = snapshot.tv, tv.canSend else {
            delivery = .rejected(.tvSessionUnavailable)
            return .rejected(.tvSessionUnavailable)
        }
        let envelope = WatchCommandEnvelope(id: WatchCommandID(), selectionGeneration: tv.selectionGeneration, command: command)
        latest = envelope.id
        pending += 1
        defer { pending -= 1 }
        let result = await withCheckedContinuation { continuation in
            transport.request(envelope) { continuation.resume(returning: $0) }
        }
        guard latest == envelope.id, snapshot.tv?.selectionGeneration == tv.selectionGeneration else { return result }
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
        revision &+= 1
        let requested = revision
        WCSession.default.sendMessage(["payload": data], replyHandler: { [weak self] reply in
            let result = (reply["payload"] as? Data).flatMap { try? JSONDecoder().decode(WatchDelivery.self, from: $0) }
            let snapshot = (reply["state"] as? Data).flatMap { try? JSONDecoder().decode(WatchSnapshot.self, from: $0) }
            Task { @MainActor in
                if let self, self.revision == requested, let snapshot { self.handler?(snapshot) }
                completion(result ?? .indeterminate)
            }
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
        }, errorHandler: { [weak self] _ in
            Task { @MainActor in
                guard let self, self.revision == requested else { return }
                self.handler?(WatchSnapshot(tv: nil))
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
