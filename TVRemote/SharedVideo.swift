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
            throw CommandError("請先開啟「\(Brand.name)」完成電視配對。")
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
            return "已送出播放連結"
        }
        try await connection.wait(for: .seconds(6)) {
            guard let host = connection.peer.peerHost, let target = discovery.castTarget(at: host) else { return false }
            playback.connect(target)
            return true
        }
        do {
            try await connection.wait(for: .seconds(4)) { playback.youtube != nil }
        } catch is CommandError {
            throw CommandError("請先在這台電視播放 YouTube 影片，再加入待播清單。")
        }
        guard let lounge = playback.youtube else { throw RemoteError.unsupported }
        lounge.start()
        try await connection.wait(for: .seconds(12)) {
            lounge.phase != .connecting || lounge !== playback.youtube
        }
        guard lounge === playback.youtube, lounge.phase == .ready, let current = lounge.video else {
            throw CommandError("尚未取得播放中的影片，請在電視開啟 YouTube 後重試。")
        }
        if current == id { return "這部影片正在播放" }
        if lounge.queue?.contains(id) == true { return "這部影片已在待播清單內" }
        try Task.checkCancellation()
        lounge.change(.add(id))
        try await connection.wait(for: .seconds(8)) { !lounge.busy || lounge !== playback.youtube }
        guard lounge === playback.youtube, lounge.video == current, lounge.queue?.contains(id) == true else {
            throw CommandError("電視未確認加入，請先查看待播清單。")
        }
        return "已加入待播清單"
    }
}
