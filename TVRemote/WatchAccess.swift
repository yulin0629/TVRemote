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

// One short interaction can span several Watch messages. Never reuse a
// channel after the grant changes or iOS suspends us past its deadline.
@MainActor
final class WatchLink {
    private var google: PairedCommand?
    private var samsung: SamsungRemote?
    private var owner: UUID?
    private var expiry: Task<Void, Never>?
    private var deadline = ContinuousClock.now

    func close() {
        expiry?.cancel()
        expiry = nil
        owner = nil
        google?.close()
        google = nil
        samsung?.close()
        samsung = nil
    }

    func invalidateUnless(_ authorization: UUID?) {
        if owner != authorization || .now >= deadline { close() }
    }

    private func expireAfterBurst() {
        expiry?.cancel()
        deadline = .now + .seconds(3)
        expiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            self?.close()
        }
    }

    // A nil key only reads the receiver. Never retry a failed write.
    func perform(_ key: TVKey?, grant: WatchGrant, valid: @MainActor () -> Bool) async throws -> ControlSession {
        invalidateUnless(grant.authorization)
        if key?.isPower == true { close() }
        owner = grant.authorization
        expiry?.cancel()
        deadline = .now + .seconds(6)
        do {
            let result: ControlSession
            switch grant.credential {
            case .google(let identity):
                if google?.isReady != true {
                    google?.close()
                    let channel = try PairedCommand(tv: grant.tv, identity: identity)
                    google = channel
                    try await channel.connect()
                }
                if key?.isPower == true, google?.control.needsWakeToggle == true {
                    try await Task.sleep(for: ControlSession.wakeSettleDelay)
                }
                guard valid(), let google else { throw CancellationError() }
                if let key {
                    try await google.sendWatchKey(key)
                    if [.louder, .quieter, .mute, .power, .wake].contains(key) {
                        try? await Task.sleep(for: .milliseconds(140))
                    }
                }
                result = google.control
            case .samsung(let token):
                if key == nil || key == .wake {
                    let device = try await SamsungRemote.verifiedDevice(grant.tv, grant: token)
                    guard valid() else { throw CancellationError() }
                    if key == .wake, device.powerOn == false {
                        try SamsungSearch.wake(device, grant: token)
                    }
                    result = SamsungSearch.powerReport(device, grant: token)
                } else if let key {
                    // A power toggle always gets a new identity + standby check.
                    if samsung?.watchReady != true {
                        samsung?.close()
                        let client = SamsungRemote()
                        samsung = client
                        try await client.connectWatch(grant.tv, grant: token)
                    }
                    guard valid(), let samsung else { throw CancellationError() }
                    result = try await samsung.watchKey(key)
                } else {
                    throw RemoteError.unsupported
                }
            }
            if key?.isPower == true || result.powerOn == false { close() }
            else { expireAfterBurst() }
            return result
        } catch {
            close()
            throw error
        }
    }
}
