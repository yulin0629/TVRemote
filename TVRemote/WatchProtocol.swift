import Foundation

struct WatchCommandID: Codable, Equatable, Hashable, Sendable {
    let rawValue: UUID
    init(_ rawValue: UUID = UUID()) { self.rawValue = rawValue }
}

enum WatchDirection: String, Codable, CaseIterable, Sendable { case up, down, left, right }

enum WatchCommand: Codable, Equatable, Sendable {
    case wake
    case direction(WatchDirection)
    case ok, back, home, playPause, play, pause, volumeUp, volumeDown, mute, power, input
}

enum WatchCapability: String, Codable, CaseIterable, Sendable { case navigation, playback, volume, mute, power, input }

struct WatchCapabilities: Codable, Equatable, Sendable {
    let values: Set<WatchCapability>
    var powerAvailable: Bool { values.contains(.power) }
    var inputAvailable: Bool { values.contains(.input) }
}

enum WatchTVStatus: String, Codable, Sendable { case none, offline, online }

enum WatchDelivery: Codable, Equatable, Sendable {
    case delivered
    case rejected(WatchRejection)
    case offline
    case indeterminate
}

enum WatchRejection: String, Codable, Equatable, Sendable {
    case malformed, noTV, tvSessionUnavailable, unsupported, staleSelection, busy, expired
}

struct WatchTVSnapshot: Codable, Equatable, Sendable {
    let name: String
    let status: WatchTVStatus
    let capabilities: WatchCapabilities
    let selectionGeneration: UUID
    // Older phone builds omit the optional fields. Offline never implies a live socket.
    var onDemand: Bool?
    var volume: Int?
    var muted: Bool?
    var separatePlayback: Bool?
    var powerOn: Bool?
    var playing: Bool?
    var canWake: Bool?
    var unavailable: Bool?

    var standby: Bool { powerOn == false && capabilities.powerAvailable }

    var canSend: Bool { unavailable != true && (status == .online || onDemand == true || standby) }
}

struct WatchSnapshot: Codable, Equatable, Sendable {
    let tv: WatchTVSnapshot?
}

struct WatchCommandEnvelope: Codable, Equatable, Sendable {
    let id: WatchCommandID
    let selectionGeneration: UUID
    let command: WatchCommand
    var sentAt: Date? = .now

    // WatchConnectivity can deliver a message long after the user tapped.
    // Allow slight clock skew, but never execute an undated or stale command.
    var isFresh: Bool {
        guard let sentAt else { return false }
        return (-2...5).contains(Date.now.timeIntervalSince(sentAt))
    }
}

@MainActor
protocol WatchSessionTransport: AnyObject {
    var isReachable: Bool { get }
    func activate()
    func refresh()
    func snapshot() -> WatchSnapshot?
    func request(_ envelope: WatchCommandEnvelope, completion: @escaping @MainActor @Sendable (WatchDelivery) -> Void)
    func observe(_ handler: @escaping (WatchSnapshot) -> Void)
}
