import Foundation

// Keep the original Bonjour host as the identity, even when a room is renamed.
struct TVLibrary: Codable {
    private(set) var known: [Television] = []
    private var names: [String: String] = [:]

    // The share extension reads only explicitly paired destinations. It never initiates pairing.
    var shareTargets: Self {
        var targets = self
        targets.known.removeAll { $0.samsung }
        targets.names = names.filter { key, _ in targets.known.contains { $0.id == key } }
        return targets
    }

    func share() throws {
        try LocalCredential.write(shareTargets, service: "TVRemote.v2.rooms", id: "destinations")
    }

    static func shared() throws -> Self {
        try LocalCredential.read(Self.self, service: "TVRemote.v2.rooms", id: "destinations") ?? Self()
    }

    static func load(from defaults: UserDefaults = .standard) -> Self {
        if let data = defaults.data(forKey: "televisions"),
           let library = try? JSONDecoder().decode(Self.self, from: data) { return library }
        var library = Self()
        if let data = defaults.data(forKey: "lastTV"),
           let last = try? JSONDecoder().decode(Television.self, from: data) {
            library.remember(last)
        }
        return library
    }

    func save(to defaults: UserDefaults = .standard) {
        guard let data = try? JSONEncoder().encode(self) else { return }
        defaults.set(data, forKey: "televisions")
        defaults.removeObject(forKey: "lastTV")
    }

    mutating func forget(_ tv: Television) {
        known.removeAll { $0.id == tv.id }
        names[tv.id] = nil
    }

    mutating func remember(_ tv: Television) {
        known.removeAll { $0.id == tv.id }
        known.insert(tv, at: 0)
    }

    func name(_ tv: Television) -> String { names[tv.id] ?? tv.name }

    mutating func rename(_ tv: Television, to name: String) {
        guard known.contains(where: { $0.id == tv.id }) else { return }
        let room = String(name.split(whereSeparator: { $0.isWhitespace }).joined(separator: " ").prefix(32))
        names[tv.id] = room.isEmpty || room == tv.name ? nil : room
    }

    private func matched(_ nearby: [Television]) -> [Television] {
        known.compactMap { saved in
            nearby.first {
                saved.samsung ? ($0.samsung && $0.id == saved.id) :
                    (!$0.samsung && $0.host.lowercased() == saved.host.lowercased())
            }.map { saved.at($0) }
        }
    }

    // A unique service name is only a hint for a pinned TLS attempt, never proof.
    func preferred(nearby: [Television]) -> Television? {
        if let match = matched(nearby).first { return match }
        for saved in known {
            if let endpoint = replacement(for: saved, nearby: nearby) { return endpoint }
        }
        return nil
    }

    // Discovery is a second chance for a stale address. Never switch the TV
    // selected for Watch controls without explicit user action.
    func recovery(for last: Television, nearby: [Television], allowSwitch: Bool) -> Television? {
        guard known.first == last else { return nil }
        let target = matched(nearby).first { $0.id == last.id }
            ?? replacement(for: last, nearby: nearby)
            ?? (allowSwitch ? preferred(nearby: nearby) : nil)
        guard let target, target.id != last.id || target.host != last.host || target.port != last.port
        else { return nil }
        return target
    }

    func replacement(for saved: Television, nearby: [Television]) -> Television? {
        if saved.samsung { return nearby.first { $0.id == saved.id } }
        guard saved.host.hasSuffix(".local."),
              known.filter({ !$0.samsung && $0.name == saved.name }).count == 1 else { return nil }
        let candidates = nearby.filter { !$0.samsung && $0.name == saved.name && $0.host.hasSuffix(".local.") }
        guard candidates.count == 1, let fresh = candidates.first,
              !known.contains(where: { $0.id != saved.id && $0.host.lowercased() == fresh.host.lowercased() })
        else { return nil }
        return saved.at(fresh)
    }

    /// The current address of a saved TV, or the saved one if discovery has nothing better.
    func endpoint(for saved: Television, nearby: [Television]) -> Television {
        available(nearby).first { $0.id == saved.id } ?? replacement(for: saved, nearby: nearby) ?? saved
    }

    /// The share sheet starts on the last TV. Move only when that TV isn't on this network,
    /// and never away from an address typed by hand because discovery can't see those.
    func shareTarget(for last: Television, nearby: [Television]) -> Television {
        guard last.host.hasSuffix(".local."), !matched(nearby).contains(where: { $0.id == last.id }),
              replacement(for: last, nearby: nearby) == nil else { return last }
        return preferred(nearby: nearby) ?? last
    }

    func available(_ nearby: [Television]) -> [Television] {
        let saved = matched(nearby)
        let hosts = Set(saved.filter { !$0.samsung }.map { $0.host.lowercased() })
        let ids = Set(saved.map(\.id))
        return saved + nearby.filter { ($0.samsung || !hosts.contains($0.host.lowercased())) && !ids.contains($0.id) }
    }

    struct Choice: Identifiable {
        enum Status { case connected, paired, nearby, missing }
        let tv: Television
        let status: Status
        var id: String { tv.id }
    }

    func choices(nearby: [Television], connected: Television?) -> [Choice] {
        // Discovery can temporarily lose the active TV during a refresh.
        var result: [Choice] = []
        var seen = Set<String>()
        let saved = Set(known.map(\.id))
        if let connected {
            result.append(Choice(tv: connected, status: .connected))
            seen.insert(connected.id)
        }
        for tv in available(nearby) where seen.insert(tv.id).inserted {
            result.append(Choice(tv: tv, status: saved.contains(tv.id) ? .paired : .nearby))
        }
        for tv in known where seen.insert(tv.id).inserted {
            result.append(Choice(tv: tv, status: .missing))
        }
        return result
    }
}

private extension Television {
    func at(_ endpoint: Television) -> Television {
        Television(id: id, name: endpoint.name, host: endpoint.host, port: endpoint.port)
    }
}
