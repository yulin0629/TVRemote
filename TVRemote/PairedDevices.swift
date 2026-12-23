import Foundation
import Observation

/// The app owns the library. Extensions see only the records explicitly shared with them.
@Observable
@MainActor
final class PairedDevices {
    private(set) var library = TVLibrary.load()
    // Lock Screen access is allowed per TV, but only the TV last used in the app is armed.
    // Returning to an allowed TV arms it again without asking.
    private(set) var quickTVs = QuickAccess.allowed
    private(set) var quickID: String?

    func refreshQuick() { quickID = QuickAccess.currentTV() }

    func allowQuick(_ tv: Television) {
        quickTVs.insert(tv.id)
        QuickAccess.allowed = quickTVs
    }

    func withdrawQuick(_ tv: Television) throws {
        if quickID == tv.id { try stopQuick() }
        quickTVs.remove(tv.id)
        QuickAccess.allowed = quickTVs
    }

    func armQuick(_ tv: Television) throws {
        do { try QuickAccess.arm(tv) }
        catch { throw CommandError(String(localized: "lock_address")) }
        quickID = tv.id
    }

    func stopQuick() throws {
        try QuickAccess.stop()
        quickID = nil
    }

    func remember(_ tv: Television) throws {
        library.remember(tv)
        try save()
    }

    func rename(_ tv: Television, to name: String) throws {
        library.rename(tv, to: name)
        try save()
    }

    private func save() throws {
        library.save()
        do { try library.share() }
        catch { throw CommandError(String(localized: "share_update")) }
    }

    func forget(_ tv: Television) throws {
        var remaining = library
        remaining.forget(tv)
        if !tv.samsung {
            try LocalCredential.remove(service: SonyInputs.service, id: tv.id)
            try LocalCredential.remove(service: SonyWake.service, id: tv.id)
            try withdrawQuick(tv)
        }
        try LocalCredential.remove(service: tv.samsung ? SamsungGrant.service : RemoteIdentity.service, id: tv.id)
        if !tv.samsung { try remaining.share() }
        // Keep the row for a retry until all Keychain operations have succeeded.
        library = remaining
        library.save()
    }
}
