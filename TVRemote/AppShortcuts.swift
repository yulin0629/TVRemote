import Foundation

/// Apps with a documented Android TV deep link. Launching by package name through the
/// Play Store is unreliable, so an app without a link has no shortcut.
/// https://www.home-assistant.io/integrations/androidtv_remote/#launching-activities
struct AppShortcut: Identifiable, Equatable {
    let name: String
    let package: String
    let link: String
    var id: String { package }

    static let youtube = Self(name: "YouTube", package: "com.google.android.youtube.tv", link: "https://www.youtube.com")
    static let netflix = Self(name: "NETFLIX", package: "com.netflix.ninja", link: "netflix://")
    static let all = [
        youtube, netflix,
        Self(name: "Prime Video", package: "com.amazon.amazonvideo.livingroom", link: "https://app.primevideo.com"),
        Self(name: "Disney+", package: "com.disney.disneyplus", link: "https://www.disneyplus.com"),
        Self(name: "Plex", package: "com.plexapp.android", link: "plex://"),
        Self(name: "Twitch", package: "tv.twitch.android.app", link: "twitch://home")
    ]
}

/// Counts how often each TV changes to a known app while connected. Only a reported app is
/// known to be installed. The counts stay on this device.
struct AppUsage: Codable {
    private static let key = "appUsage"
    private var counts: [String: [String: Int]] = [:]
    // The last known app per TV, or empty for any other. A reconnect reports the same app again.
    private var last: [String: String] = [:]

    static func load(from defaults: UserDefaults = .standard) -> Self {
        defaults.data(forKey: key).flatMap { try? JSONDecoder().decode(Self.self, from: $0) } ?? Self()
    }

    func save(to defaults: UserDefaults = .standard) {
        if let data = try? JSONEncoder().encode(self) { defaults.set(data, forKey: Self.key) }
    }

    /// Returns false when there is nothing to save.
    mutating func opened(_ package: String?, on tv: String) -> Bool {
        guard let package else { return false }
        let app = AppShortcut.all.contains { $0.package == package } ? package : ""
        guard last[tv] != app else { return false }
        last[tv] = app
        if !app.isEmpty { counts[tv, default: [:]][app, default: 0] += 1 }
        return true
    }

    mutating func forget(_ tv: String) {
        counts[tv] = nil
        last[tv] = nil
    }

    /// YouTube and Netflix are always offered. Equal counts keep the listed order.
    func shortcuts(for tv: String?) -> [AppShortcut] {
        let used = tv.flatMap { counts[$0] } ?? [:]
        return AppShortcut.all.enumerated()
            .filter { $0.offset < 2 || used[$0.element.package] != nil }
            .sorted { (-(used[$0.element.package] ?? 0), $0.offset) < (-(used[$1.element.package] ?? 0), $1.offset) }
            .map(\.element)
    }
}
