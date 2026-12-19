import Foundation
import Observation

/// The app owns the library. Extensions see only the records explicitly shared with them.
@Observable
@MainActor
final class PairedDevices {
    private(set) var library = TVLibrary.load()
    private(set) var quickID: String?
    @ObservationIgnored private var restore: Task<Void, Never>?

    var restoring: Bool { restore != nil }

    func cancelRestore() {
        restore?.cancel()
        restore = nil
    }

    func restoreAfterDiscovery(_ discovery: Discovery, watchID: String?, connect: @escaping (Television) -> Void) {
        cancelRestore()
        guard let last = library.known.first else { return }
        let wait = last.host.hasSuffix(".local.") || library.known.count > 1
        restore = Task { [weak self] in
            // Give Bonjour a chance to resolve saved TVs after a network change.
            if wait {
                for _ in 0..<12 {
                    if discovery.devices.contains(where: { $0.host.lowercased() == last.host.lowercased() }) { break }
                    do { try await Task.sleep(for: .milliseconds(100)) } catch { return }
                }
            }
            guard let self, !Task.isCancelled else { return }
            self.restore = nil
            // A different TV may advertise first. Only an explicit switch should
            // redirect the Watch and revoke the current background grant.
            if last.id == watchID {
                connect(self.library.replacement(for: last, nearby: discovery.devices) ?? last)
            } else {
                connect(self.library.preferred(nearby: discovery.devices) ?? last)
            }
        }
    }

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
            catch { endpointError = CommandError("鎖定畫面遙控位址未更新，請重新啟用。") }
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
        catch { throw CommandError("無法更新分享選單。請解鎖後重新連線。") }
    }

    func forget(_ tv: Television) throws {
        // Never reconnect from a snapshot that still contains the forgotten TV.
        cancelRestore()
        var remaining = library
        remaining.forget(tv)
        if !tv.samsung {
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
