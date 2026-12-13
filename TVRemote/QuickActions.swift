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
    case playback, quieter, louder

    static var typeDisplayRepresentation: TypeDisplayRepresentation = "電視按鍵"
    static var caseDisplayRepresentations: [Self: DisplayRepresentation] = [
        .playback: "播放或暫停", .quieter: "降低音量", .louder: "提高音量"
    ]
}

struct RemoteIntent: LiveActivityIntent {
    static var title: LocalizedStringResource = "操作電視"
    static var authenticationPolicy: IntentAuthenticationPolicy { .alwaysAllowed }
    static var isDiscoverable: Bool { false }
    @Parameter(title: "按鍵") var key: QuickKey
    @Parameter(title: "遙控工作階段") var token: String?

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
