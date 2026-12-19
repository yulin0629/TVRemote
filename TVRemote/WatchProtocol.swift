import Foundation

struct WatchCommandID: Codable, Equatable, Hashable, Sendable {
    let rawValue: UUID
    init(_ rawValue: UUID = UUID()) { self.rawValue = rawValue }
}

enum WatchDirection: String, Codable, CaseIterable, Sendable { case up, down, left, right }

enum WatchCommand: Codable, Equatable, Sendable {
    case direction(WatchDirection)
    case ok, back, home, playPause, volumeUp, volumeDown, mute, power, input
}

enum WatchCapability: String, Codable, CaseIterable, Sendable { case navigation, playback, volume, mute, power, input }

struct WatchCapabilities: Codable, Equatable, Sendable {
    let values: Set<WatchCapability>
    var powerAvailable: Bool { values.contains(.power) }
    var inputAvailable: Bool { values.contains(.input) }
}

enum WatchPhoneStatus: String, Codable, Sendable { case reachable, unreachable }
enum WatchTVStatus: String, Codable, Sendable { case none, offline, online }

enum WatchDelivery: Codable, Equatable, Sendable {
    case delivered
    case rejected(WatchRejection)
    case offline
    case indeterminate
}

enum WatchRejection: String, Codable, Equatable, Sendable {
    case malformed, noTV, tvSessionUnavailable, unsupported, staleSelection
}

struct WatchTVSnapshot: Codable, Equatable, Sendable {
    let name: String
    let status: WatchTVStatus
    let capabilities: WatchCapabilities
    let selectionGeneration: UUID
}

struct WatchSnapshot: Codable, Equatable, Sendable {
    let phoneStatus: WatchPhoneStatus
    let tv: WatchTVSnapshot?

    init(phoneStatus: WatchPhoneStatus = .unreachable, tv: WatchTVSnapshot? = nil) {
        self.phoneStatus = phoneStatus
        self.tv = tv
    }
}

struct WatchCommandEnvelope: Codable, Equatable, Sendable {
    let id: WatchCommandID
    let selectionGeneration: UUID?
    let command: WatchCommand
}

@MainActor
protocol WatchSessionTransport: AnyObject {
    var isReachable: Bool { get }
    func activate()
    func snapshot() -> WatchSnapshot?
    func request(_ envelope: WatchCommandEnvelope, completion: @escaping (WatchDelivery) -> Void)
    func observe(_ handler: @escaping (WatchSnapshot) -> Void)
}
