import Foundation
import Security

// Separate from the normal unlock-only pairing and from the Live Activity.
// Only one TV can be authorized for Watch control while the phone is locked.
struct WatchGrant: Codable {
    let tv: Television
    let features: Int
    let credential: Credential
    let authorization: UUID

    enum Credential: Codable {
        case google(RemoteIdentity)
        case samsung(SamsungGrant)
    }

    private static let service = "TVRemote.watch"
    private static let slot = "active"

    static func read() throws -> Self? {
        try LocalCredential.read(Self.self, service: service, id: slot)
    }

    static func stop() throws {
        try LocalCredential.remove(service: service, id: slot)
    }

    static func enable(_ tv: Television, features: Features) throws {
        let credential: Credential
        if tv.samsung {
            guard let grant = try LocalCredential.read(SamsungGrant.self, service: SamsungGrant.service, id: tv.id)
            else { throw RemoteError.identity }
            credential = .samsung(grant)
        } else {
            guard let identity = try RemoteIdentity.load(tv.id), identity.pinnedServer != nil
            else { throw RemoteError.identity }
            credential = .google(identity)
        }
        let grant = Self(tv: tv, features: features.rawValue, credential: credential, authorization: UUID())
        try LocalCredential.write(grant, service: service, id: slot,
                                  accessibility: kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly)
    }
}

@MainActor
extension WatchGrant {
    // A user action opens one authenticated connection. There is no background
    // discovery or persistent socket, and a failed command is never replayed.
    func perform(_ key: TVKey, valid: @MainActor () -> Bool) async throws -> ControlSession {
        switch credential {
        case .google(let identity):
            let channel = try PairedCommand(tv: tv, identity: identity)
            defer { channel.close() }
            try await channel.connect()
            guard valid() else { throw CancellationError() }
            let audio = [.louder, .quieter, .mute].contains(key)
            let feature: Features = audio ? .volume : key == .power ? .power : .keys
            try await channel.send(key.packet, requiring: feature)
            if audio { try? await Task.sleep(for: .milliseconds(140)) }
            return channel.control
        case .samsung(let grant):
            let client = SamsungRemote()
            defer { client.close() }
            return try await client.performWatchKey(key, tv: tv, grant: grant, valid: valid)
        }
    }
}
