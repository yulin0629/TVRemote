import SwiftUI

@main
struct TVRemoteWatchApp: App {
    @State private var session = WatchSessionModel()

    var body: some Scene {
        WindowGroup {
            WatchRemoteView(session: session)
                .onAppear { session.start() }
        }
    }
}
