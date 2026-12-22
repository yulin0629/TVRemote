import Foundation
import Observation

/// The app owns the library. Extensions see only the records explicitly shared with them.
@Observable
@MainActor
final class PairedDevices {
    private(set) var library = TVLibrary.load()
    private(set) var quickID: String?

    func refreshQuick() { quickID = QuickAccess.currentTV() }

    func enableQuick(_ tv: Television, volume: Bool) throws {
        try QuickAccess.enable(tv, name: library.name(tv), volume: volume)
        quickID = tv.id
    }

    func stopQuick() throws {
        try QuickAccess.stop()
        quickID = nil
    }

    func remember(_ tv: Television) throws {
        var endpointError: CommandError?
        if quickID == tv.id && !library.known.contains(tv) {
            do { try QuickAccess.refreshEndpoint(tv) }
            catch { endpointError = CommandError(String(localized: "lock_address")) }
        }
        // Either Keychain write can fail independently. Always persist the verified local endpoint.
        library.remember(tv)
        try save()
        if let endpointError { throw endpointError }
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
            try QuickAccess.stopIfPaired(with: tv)
            if quickID == tv.id { quickID = nil }
        }
        try LocalCredential.remove(service: tv.samsung ? SamsungGrant.service : RemoteIdentity.service, id: tv.id)
        if !tv.samsung { try remaining.share() }
        // Keep the row for a retry until all Keychain operations have succeeded.
        library = remaining
        library.save()
    }
}
