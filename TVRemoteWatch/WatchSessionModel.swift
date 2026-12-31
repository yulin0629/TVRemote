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
    private var active = false
    private(set) var changingPower = false
    @ObservationIgnored private var pendingRefresh: Task<Void, Never>?
    private let transport: WatchSessionTransport

    init(transport: WatchSessionTransport? = nil) {
        self.transport = transport ?? WCWatchSessionTransport()
    }

    func start() {
        active = true
        delivery = nil
        defer { recheck() }
        if started {
            transport.refresh()
            return
        }
        started = true
        transport.observe { [weak self] snapshot in self?.update(snapshot) }
        transport.activate()
        update(transport.snapshot() ?? WatchSnapshot(tv: nil))
    }

    func pause() {
        active = false
        pendingRefresh?.cancel()
        pendingRefresh = nil
        // Lowering the wrist cancels the read-back timer, not the phone request.
        if !busy { changingPower = false }
    }

    // While the wrist is up, retry status only. Never hold a key for later.
    private func recheck(afterPower expected: Bool? = nil) {
        guard active else { return }
        pendingRefresh?.cancel()
        let selection = snapshot.tv?.selectionGeneration
        pendingRefresh = Task { [weak self] in
            for delay in [900, 1500, 3000] {
                do { try await Task.sleep(for: .milliseconds(delay)) } catch { return }
                guard let self, self.active, !Task.isCancelled else { return }
                if let expected {
                    self.changingPower = false
                    guard self.snapshot.tv?.selectionGeneration == selection,
                          self.snapshot.tv?.powerOn != expected else { return }
                } else if self.phoneReachable && self.snapshot.tv?.canSend == true { return }
                if !self.busy { self.transport.refresh() }
            }
        }
    }

    private func update(_ latest: WatchSnapshot) {
        if snapshot != latest || phoneReachable != transport.isReachable || delivery == .rejected(.busy) {
            delivery = nil
        }
        if !busy && snapshot.tv?.selectionGeneration != latest.tv?.selectionGeneration { changingPower = false }
        snapshot = latest
        phoneReachable = transport.isReachable
    }

    func send(_ command: WatchCommand) async -> WatchDelivery {
        // An interactive reply can lag the tap by seconds. Do not block the
        // next tap behind it, or replay anything when the link recovers.
        let power = command == .power || command == .wake
        guard !changingPower, !(busy && power) else { return .rejected(.busy) }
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
        guard tv.standby == (command == .wake), !power || tv.capabilities.powerAvailable,
              command != .wake || tv.canWake != false else { return .rejected(.unsupported) }
        if power { changingPower = true }
        let envelope = WatchCommandEnvelope(id: WatchCommandID(), selectionGeneration: tv.selectionGeneration, command: command)
        latest = envelope.id
        pending += 1
        defer { pending -= 1 }
        let result = await withCheckedContinuation { continuation in
            transport.request(envelope) { continuation.resume(returning: $0) }
        }
        guard active, latest == envelope.id, snapshot.tv?.selectionGeneration == tv.selectionGeneration else {
            if power { changingPower = false }
            return result
        }
        delivery = result
        if power {
            recheck(afterPower: command == .wake)
        }
        if result == .offline || result == .rejected(.staleSelection) || result == .rejected(.tvSessionUnavailable) ||
            result == .rejected(.busy) {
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

    func request(_ envelope: WatchCommandEnvelope, completion: @escaping @MainActor @Sendable (WatchDelivery) -> Void) {
        guard let data = try? JSONEncoder().encode(envelope) else { completion(.rejected(.malformed)); return }
        revision &+= 1
        let requested = revision
        Self.send(["payload": data], reply: { [weak self] reply in
            let result = (reply["payload"] as? Data).flatMap { try? JSONDecoder().decode(WatchDelivery.self, from: $0) }
            let snapshot = (reply["state"] as? Data).flatMap { try? JSONDecoder().decode(WatchSnapshot.self, from: $0) }
            Task { @MainActor in
                if let self, self.revision == requested, let snapshot { self.handler?(snapshot) }
                completion(result ?? .indeterminate)
            }
        }, failure: { error in
            let result = (error as? WCError)?.code == .messageReplyTimedOut ? WatchDelivery.indeterminate : .offline
            Task { @MainActor in completion(result) }
        })
    }

    // WatchConnectivity may answer off the main thread but doesn't declare its handlers Sendable.
    // Without these types a closure written on the main actor compiles, then traps when that happens.
    private static func send(_ message: [String: Any], reply: @escaping @Sendable ([String: Any]) -> Void,
                             failure: @escaping @Sendable (Error) -> Void) {
        WCSession.default.sendMessage(message, replyHandler: reply, errorHandler: failure)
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
        Self.send(["snapshot": true], reply: { [weak self] reply in
            guard let data = reply["payload"] as? Data,
                  let latest = try? JSONDecoder().decode(WatchSnapshot.self, from: data) else { return }
            Task { @MainActor in
                guard let self, self.revision == requested, self.isReachable else { return }
                self.handler?(latest)
            }
        }, failure: { [weak self] _ in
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
        // Context is a fallback. It may describe an earlier power state.
        Task { @MainActor in
            if self.isReachable { self.refresh() } else { self.receiveContext() }
        }
    }
}
