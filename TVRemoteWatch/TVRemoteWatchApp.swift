import SwiftUI

@main
struct TVRemoteWatchApp: App {
    @State private var session = WatchSessionModel()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            WatchRemoteView(session: session)
                .onChange(of: phase, initial: true) { _, phase in
                    if phase == .active { session.start() }
                    else { session.pause() }
                }
        }
    }
}
