import ActivityKit
import Security
import Foundation

/// Controls outside the app: the Lock Screen card and the Control Center buttons.
/// The grant lasts until the user withdraws it. The card is only a view of it, so the
/// system ending a card after 8 hours never leaves a dead button in Control Center.
@MainActor
enum QuickAccess {
    private struct Grant: Codable {
        let tv: Television
        let identity: RemoteIdentity
        let token: String
        // Build 42 and earlier asked for 8 hours. Never extend that consent.
        let expiry: Date?

        var valid: Bool { expiry.map { $0 > Date() } ?? true }
    }

    private static let service = "TVRemote.quick"
    private static let slot = "active"
    private static let cardLife: TimeInterval = 8 * 3600
    private static var activities: [Activity<RemoteActivity>] { Activity<RemoteActivity>.activities }
    // Reinstalling the app clears the preferences but not the Keychain. A grant counts only
    // while this installation still has the consent for its TV.
    private static let consentKey = "quickTVs"
    static var allowed: Set<String> {
        get { Set(UserDefaults.standard.stringArray(forKey: consentKey) ?? []) }
        set { UserDefaults.standard.set(newValue.sorted(), forKey: consentKey) }
    }

    private static func grant() throws -> Grant? {
        guard let record = try LocalCredential.read(Grant.self, service: service, id: slot),
              allowed.contains(record.tv.id) else { return nil }
        return record
    }

    private static var cardsAllowed: Bool { ActivityAuthorizationInfo().areActivitiesEnabled }

    static func currentTV() -> String? {
        guard let record = try? grant(), record.expiry == nil else {
            try? stop()
            return nil
        }
        return record.tv.id
    }

    /// Call only after the main session has verified the pinned TV.
    static func arm(_ tv: Television) throws {
        guard let identity = try RemoteIdentity.load(tv.id), let pin = identity.pinnedServer else {
            throw RemoteError.identity
        }
        let old = try? grant()
        let same = old.map { $0.expiry == nil && $0.tv.id == tv.id && $0.identity.pinnedServer == pin
            && $0.identity.certificate == identity.certificate } ?? false
        if same && old?.tv == tv { return }
        if !same { try stop() }
        let record = Grant(tv: tv, identity: identity, token: same ? old!.token : UUID().uuidString, expiry: nil)
        try LocalCredential.write(record, service: service, id: slot,
                                  accessibility: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly)
    }

    /// iOS only accepts a new card in the foreground. Replace an old one to restart its 8 hours.
    static func showCard(name: String, volume: Bool) throws {
        guard cardsAllowed else {
            throw CommandError(String(format: String(localized: "enable_live"), Brand.name))
        }
        guard let record = try grant(), record.valid else { return }
        let current = activities.first {
            $0.activityState == .active && !ending.contains($0.id) && $0.attributes.token == record.token && $0.attributes.room == name
                && $0.attributes.volume == volume && $0.attributes.expiry > Date().addingTimeInterval(cardLife - 3600)
        }
        if current == nil {
            let expiry = Date().addingTimeInterval(cardLife)
            let attributes = RemoteActivity(room: name, token: record.token, expiry: expiry, volume: volume)
            let added = try Activity.request(attributes: attributes,
                content: ActivityContent(state: .init(), staleDate: expiry), pushType: nil)
            hideCard(except: added.id)
        } else {
            hideCard(except: current?.id)
        }
    }

    // Ending is asynchronous. Until then a card still looks active, but must not be reused.
    private static var ending: Set<String> = []

    static func hideCard(except id: String? = nil) {
        for activity in activities where activity.id != id {
            ending.insert(activity.id)
            Task { await activity.end(nil, dismissalPolicy: .immediate) }
        }
    }

    static func stop() throws {
        try LocalCredential.remove(service: service, id: slot)
        // Presses for the next grant must not wait behind the ones withdrawn here.
        burst.close()
        burst = Burst()
        hideCard()
    }

    // Quick taps share one connection and run in order. A failure drops the taps behind it,
    // so a volume key can't arrive long after it was pressed.
    @MainActor
    private final class Burst {
        let queue = PressQueue()
        var link: PairedCommand?

        func close() {
            link?.close()
            link = nil
        }
    }
    private static var burst = Burst()

    static func perform(_ key: QuickKey, token: String?) async throws {
        guard let record = try grant(), record.valid, token == nil || token == record.token else {
            _ = currentTV()
            throw CommandError(String(format: String(localized: "enable_lock"), Brand.name))
        }
        let burst = Self.burst
        do {
            try await burst.queue.run {
                try await send(key.command, record, burst)
            } idle: {
                burst.close()
            }
            await report(failure: false, token: record.token)
        } catch {
            await report(failure: true, token: record.token)
            throw error
        }
    }

    private static func send(_ key: TVKey, _ record: Grant, _ burst: Burst) async throws {
        func check() throws {
            guard let now = try grant(), now.token == record.token, now.valid else { throw CancellationError() }
        }
        try check()
        if burst.link?.isReady != true {
            burst.close()
            let connection = try PairedCommand(tv: record.tv, identity: record.identity)
            burst.link = connection
            try await connection.connect()
            try check()
        }
        guard let link = burst.link else { throw CancellationError() }
        try await link.press(key)
    }

    private static func report(failure: Bool, token: String) async {
        for activity in activities where activity.attributes.token == token && activity.content.state.failure != failure {
            await activity.update(ActivityContent(state: .init(failure: failure), staleDate: activity.attributes.expiry))
        }
    }
}

/// Runs button presses one at a time, in the order they were made.
@MainActor
final class PressQueue {
    static let limit = 6
    private var waiting = 0
    private var last: Task<Void, Error>?

    func run(_ action: @escaping @MainActor () async throws -> Void,
             idle: @escaping @MainActor () -> Void) async throws {
        guard waiting < Self.limit else { throw CommandError(String(localized: "tv_busy")) }
        waiting += 1
        let previous = last
        let task = Task { @MainActor in
            defer {
                waiting -= 1
                if waiting == 0 { last = nil; idle() }
            }
            try await previous?.value
            try await action()
        }
        last = task
        try await task.value
    }
}

private extension QuickKey {
    var command: TVKey {
        switch self {
        case .playback: .playPause
        case .pause: .pause
        case .play: .play
        case .quieter: .quieter
        case .louder: .louder
        }
    }
}
