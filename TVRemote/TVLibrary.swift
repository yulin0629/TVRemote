import Foundation

// Keep the original Bonjour host as the identity, even when a room is renamed.
struct TVLibrary: Codable {
    private(set) var known: [Television] = []
    private var names: [String: String] = [:]

    // The share extension reads only explicitly paired destinations. It never initiates pairing.
    func share() throws {
        try LocalCredential.write(self, service: "TVRemote.v2.rooms", id: "destinations")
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

    func preferred(nearby: [Television]) -> Television? {
        for tv in known {
            if let active = nearby.first(where: { $0.id == tv.id }) { return active }
        }
        return nil
    }

    func available(_ nearby: [Television]) -> [Television] {
        let saved = known.compactMap { tv in nearby.first { $0.id == tv.id } }
        let ids = Set(saved.map(\.id))
        return saved + nearby.filter { !ids.contains($0.id) }
    }

    func otherSaved(_ nearby: [Television]) -> [Television] {
        let ids = Set(nearby.map(\.id))
        return known.filter { !ids.contains($0.id) }
    }
}
