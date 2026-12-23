import Foundation

/// A bounded connection outside the main remote. Watch and Lock Screen presses may share one short burst.
/// No pairing, background keepalive, retries, or fallback to a different TV.
@MainActor
final class PairedCommand {
    private let channel: Channel
    private var failure: String?
    private(set) var control = ControlSession()
    private var delivered = false
    private var sent = false
    var isReady: Bool { control.started && failure == nil }
    var onForeground: ((String?) -> Void)?
    var peer: Channel { channel }

    init(tv: Television, identity: RemoteIdentity) throws {
        channel = try Channel(tv: tv, pairing: false, identity: identity)
        channel.onFailure = { [weak self] in self?.failure = $0 }
        channel.onMessage = { [weak self] message in
            guard let self else { return }
            guard message.fields[3] == nil else {
                self.failure = String(localized: "command_declined")
                return
            }
            let previous = self.control.appPackage
            if let reply = try self.control.receive(message) { self.channel.send(reply) }
            if self.control.appPackage != previous { self.onForeground?(self.control.appPackage) }
        }
    }

    func connect() async throws {
        channel.start()
        try await wait(for: .seconds(6)) { control.started }
    }

    func send(_ packet: Data, requiring feature: Features) async throws {
        guard !sent else { throw RemoteError.unsupported }
        sent = true
        try await write(packet, requiring: feature)
    }

    func press(_ key: TVKey) async throws {
        if key.isPower {
            guard let action = control.powerKeyAfterConnect(turnOn: key == .wake) else { throw RemoteError.unsupported }
            try await write(action.packet, requiring: .power)
        } else {
            guard control.powerOn != false else { throw RemoteError.unsupported }
            try await write(key.packet, requiring: key.isVolume ? .volume : .keys)
        }
    }

    private func write(_ packet: Data, requiring feature: Features) async throws {
        guard isReady, control.features.contains(feature) else { throw RemoteError.unsupported }
        try Task.checkCancellation()
        delivered = false
        channel.send(packet) { [weak self] ok in
            if ok { self?.delivered = true }
            else { self?.failure = String(localized: "check_connection") }
        }
        try await wait(for: .seconds(2)) { delivered }
    }

    func wait(for duration: Duration, until ready: () -> Bool) async throws {
        let deadline = ContinuousClock.now + duration
        while true {
            try Task.checkCancellation()
            if let failure { throw CommandError(failure) }
            if ready() { return }
            if ContinuousClock.now >= deadline { throw CommandError(String(localized: "no_response")) }
            try await Task.sleep(for: .milliseconds(50))
        }
    }

    // End a pending wait now. A closed channel reports nothing more.
    func close() {
        failure = failure ?? String(localized: "no_response")
        channel.close()
    }
}

struct CommandError: LocalizedError {
    let errorDescription: String?
    init(_ message: String) { errorDescription = message }
}
