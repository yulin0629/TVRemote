import Foundation

struct SharedVideo: Equatable {
    let id: String
    var link: String { "https://www.youtube.com/watch?v=" + id }

    // Reconstruct a canonical link. Do not forward text, referral or playlist parameters.
    init?(_ input: String) {
        guard input.utf8.count <= 8192 else { return nil }
        let links = input.split(whereSeparator: { $0.isWhitespace }).filter {
            $0.lowercased().hasPrefix("https://") || $0.lowercased().hasPrefix("http://")
        }
        guard links.count == 1, let id = YouTubeLounge.videoID(String(links[0])) else { return nil }
        self.id = id
    }

    @MainActor
    func deliver(to tv: Television, queue: Bool) async throws -> String {
        guard let identity = try RemoteIdentity.load(tv.id) else {
            throw CommandError(String(format: String(localized: "pair_first"), Brand.name))
        }
        let connection = try PairedCommand(tv: tv, identity: identity)
        let discovery = Discovery()
        let playback = CastPlayback()
        defer {
            playback.close()
            discovery.stop()
            connection.close()
        }
        connection.onForeground = { playback.foregroundChanged($0) }
        if queue { discovery.start() }
        try await connection.connect()
        if !queue {
            try await connection.send(ControlSession.launch(link), requiring: .links)
            return String(localized: "link_sent")
        }
        try await connection.wait(for: .seconds(6)) {
            guard let host = connection.peer.peerHost, let target = discovery.castTarget(at: host) else { return false }
            playback.connect(target)
            return true
        }
        do {
            try await connection.wait(for: .seconds(4)) { playback.youtube != nil }
        } catch is CommandError {
            throw CommandError(String(localized: "queue_first"))
        }
        guard let lounge = playback.youtube else { throw RemoteError.unsupported }
        lounge.start()
        try await connection.wait(for: .seconds(12)) {
            lounge.phase != .connecting || lounge !== playback.youtube
        }
        guard lounge === playback.youtube, lounge.phase == .ready, let current = lounge.video else {
            throw CommandError(String(localized: "open_youtube"))
        }
        if current == id { return String(localized: "same_video") }
        if lounge.queue?.contains(id) == true { return String(localized: "already_queued") }
        try Task.checkCancellation()
        lounge.change(.add(id))
        try await connection.wait(for: .seconds(8)) { !lounge.busy || lounge !== playback.youtube }
        guard lounge === playback.youtube, lounge.video == current, lounge.queue?.contains(id) == true else {
            throw CommandError(String(localized: "queue_pending"))
        }
        return String(localized: "added")
    }
}
