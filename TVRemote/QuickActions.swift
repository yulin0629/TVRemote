import ActivityKit
import AppIntents

struct RemoteActivity: ActivityAttributes {
    struct ContentState: Codable, Hashable {
        var failure: Bool = false
    }

    let room: String
    let token: String
    let expiry: Date
    let volume: Bool
}

enum QuickKey: String, AppEnum {
    // Raw values are stored by controls the user has already placed.
    case playback, quieter, louder, pause, play

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "key_type"
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .playback: "play_pause", .quieter: "quieter", .louder: "louder",
        .pause: "pause", .play: "play"
    ]
}

struct RemoteIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "control_tv"
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }
    static var isDiscoverable: Bool { false }
    @Parameter(title: "button") var key: QuickKey
    @Parameter(title: "remote_session") var token: String?

    init() {}
    init(_ key: QuickKey, token: String? = nil) {
        self.key = key
        self.token = token
    }

    @MainActor
    func perform() async throws -> some IntentResult {
        try await execute()
        return .result()
    }

    @MainActor private func execute() async throws {
        // LiveActivityIntent executes in the containing app. The widget never receives a key.
        #if WIDGET
        throw IntentError.unavailable
        #else
        try await QuickAccess.perform(key, token: token)
        #endif
    }

    private enum IntentError: Error { case unavailable }
}
