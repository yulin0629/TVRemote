import ActivityKit
import Security
import Foundation

@MainActor
enum QuickAccess {
    private struct Grant: Codable {
        let tv: Television
        let identity: RemoteIdentity
        let token: String
        let expiry: Date
    }

    private static let service = "TVRemote.quick"
    private static let slot = "active"
    private static var observation: Task<Void, Never>?
    private static var busy = false
    private static var activities: [Activity<RemoteActivity>] { Activity<RemoteActivity>.activities }
    private static func grant() throws -> Grant? {
        try LocalCredential.read(Grant.self, service: service, id: slot)
    }

    static func currentTV() -> String? {
        guard let record = try? grant() else { return nil }
        guard record.expiry > Date(), let activity = active(record.token) else {
            try? stop()
            return nil
        }
        observe(activity)
        return record.tv.id
    }

    private static func active(_ token: String) -> Activity<RemoteActivity>? {
        activities.first { $0.attributes.token == token && $0.activityState == .active }
    }

    static func enable(_ tv: Television, name: String, volume: Bool) throws {
        guard ActivityAuthorizationInfo().areActivitiesEnabled else {
            throw CommandError(String(format: String(localized: "enable_live"), Brand.name))
        }
        guard let identity = try RemoteIdentity.load(tv.id), identity.pinnedServer != nil else {
            throw RemoteError.identity
        }
        try stop()
        let token = UUID().uuidString
        let expiry = Date().addingTimeInterval(8 * 3600)
        let attributes = RemoteActivity(room: name, token: token, expiry: expiry, volume: volume)
        let activity = try Activity.request(attributes: attributes,
            content: ActivityContent(state: .init(), staleDate: expiry), pushType: nil)
        do {
            let record = Grant(tv: tv, identity: identity, token: token, expiry: expiry)
            try LocalCredential.write(record, service: service, id: slot,
                                      accessibility: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly)
            observe(activity)
        } catch {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
            throw error
        }
    }

    // Update only after the main session has verified the pin. Never extend the grant.
    static func refreshEndpoint(_ tv: Television) throws {
        guard let record = try grant(), record.tv.id == tv.id, record.expiry > Date(),
              active(record.token) != nil else { return }
        let updated = Grant(tv: tv, identity: record.identity, token: record.token, expiry: record.expiry)
        try LocalCredential.write(updated, service: service, id: slot,
                                  accessibility: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly)
    }

    private static func observe(_ activity: Activity<RemoteActivity>) {
        observation?.cancel()
        observation = Task {
            for await state in activity.activityStateUpdates {
                guard !Task.isCancelled else { return }
                if state == .ended || state == .dismissed || state == .stale {
                    if (try? grant())?.token == activity.attributes.token { try? stop() }
                    return
                }
            }
        }
    }

    static func stopIfPaired(with tv: Television) throws {
        if try grant()?.tv.id == tv.id { try stop() }
    }

    static func stop() throws {
        try LocalCredential.remove(service: service, id: slot)
        observation?.cancel()
        observation = nil
        for activity in activities {
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }

    static func perform(_ key: QuickKey, token: String?) async throws {
        guard let grant = try grant(), grant.expiry > Date(), token == nil || token == grant.token,
              let activity = active(grant.token) else {
            _ = currentTV()
            throw CommandError(String(format: String(localized: "enable_lock"), Brand.name))
        }
        guard !busy else { throw CommandError(String(localized: "tv_busy")) }
        busy = true
        defer { busy = false }
        let command: TVKey = switch key {
        case .playback: .playPause
        case .quieter: .quieter
        case .louder: .louder
        }
        do {
            let connection = try PairedCommand(tv: grant.tv, identity: grant.identity)
            defer { connection.close() }
            try await connection.connect()
            guard active(grant.token) != nil, try self.grant()?.token == grant.token,
                  grant.expiry > Date() else { throw CancellationError() }
            try await connection.send(command.packet, requiring: key == .playback ? .keys : .volume)
            if activity.content.state.failure {
                await activity.update(ActivityContent(state: .init(), staleDate: grant.expiry))
            }
        } catch {
            await activity.update(ActivityContent(state: .init(failure: true), staleDate: grant.expiry))
            throw error
        }
    }
}
