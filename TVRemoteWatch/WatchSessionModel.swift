import Foundation
@preconcurrency import WatchConnectivity
import Observation
import SwiftUI

@MainActor
@Observable
final class WatchSessionModel {
    private(set) var snapshot = WatchSnapshot(tv: nil)
    private(set) var delivery: WatchDelivery?
    private(set) var busy = false
    private var started = false
    private let transport: WatchSessionTransport

    init(transport: WatchSessionTransport? = nil) {
        self.transport = transport ?? WCWatchSessionTransport()
    }

    func start() {
        guard !started else { return }
        started = true
        transport.observe { [weak self] snapshot in
            Task { @MainActor in self?.snapshot = snapshot }
        }
        if let snapshot = transport.snapshot() { self.snapshot = snapshot }
        transport.activate()
    }

    func send(_ command: WatchCommand) async -> WatchDelivery {
        guard !busy else { return .indeterminate }
        busy = true
        defer { busy = false }
        let generation = snapshot.tv?.selectionGeneration
        let envelope = WatchCommandEnvelope(id: WatchCommandID(), selectionGeneration: generation, command: command)
        guard transport.isReachable else {
            delivery = .offline
            return .offline
        }
        let result: WatchDelivery = await withCheckedContinuation { continuation in
            transport.request(envelope) { [weak self] result in
                Task { @MainActor in
                    self?.delivery = result
                    continuation.resume(returning: result)
                }
            }
        }
        return result
    }
}

@MainActor
private final class WCWatchSessionTransport: NSObject, WatchSessionTransport, WCSessionDelegate {
    private var handler: ((WatchSnapshot) -> Void)?
    var isReachable: Bool { WCSession.isSupported() && WCSession.default.isReachable }

    func activate() {
        guard WCSession.isSupported() else { return }
        let session = WCSession.default
        session.delegate = self
        session.activate()
    }

    func snapshot() -> WatchSnapshot? {
        guard let data = WCSession.default.applicationContext["payload"] as? Data else { return nil }
        return try? JSONDecoder().decode(WatchSnapshot.self, from: data)
    }

    func request(_ envelope: WatchCommandEnvelope, completion: @escaping (WatchDelivery) -> Void) {
        guard let data = try? JSONEncoder().encode(envelope) else { completion(.rejected(.malformed)); return }
        WCSession.default.sendMessage(["payload": data], replyHandler: { reply in
            let result = (reply["payload"] as? Data).flatMap { try? JSONDecoder().decode(WatchDelivery.self, from: $0) }
            completion(result ?? .indeterminate)
        }, errorHandler: { _ in completion(.offline) })
    }

    func observe(_ handler: @escaping (WatchSnapshot) -> Void) { self.handler = handler }
    func session(_ session: WCSession, activationDidCompleteWith state: WCSessionActivationState, error: Error?) {}
    func session(_ session: WCSession, didReceiveApplicationContext applicationContext: [String: Any]) {
        guard let data = applicationContext["payload"] as? Data,
              let snapshot = try? JSONDecoder().decode(WatchSnapshot.self, from: data) else { return }
        handler?(snapshot)
    }
}
