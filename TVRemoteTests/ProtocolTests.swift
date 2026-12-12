import XCTest
@testable import TVRemote

final class ProtocolTests: XCTestCase {
    // Expected wire bytes generated independently with androidtvremote2 0.3.3.
    func testPairingAndDirections() throws {
        XCTAssertEqual(Pairing.request.hex, "080210c80152150a0961747672656d6f74651208545652656d6f7465")
        let keys: [TVKey] = [.up, .down, .left, .right, .ok, .mute, .input]
        XCTAssertEqual(keys.map { $0.packet.hex }, ["520408131003", "520408141003", "520408151003",
                                                  "520408161003", "520408171003", "520508a4011003", "520508b2011003"])
        let client = Data([1, 2, 3])
        let server = Data([4, 5, 6])
        let secret = try Pairing.proof(code: "E300ab", client: client, server: server)
        XCTAssertEqual(try Message(secret).child(40)?.fields[1]?.hex,
                       "e31109babfec67668bc36c3c55685283c2ffa774b4d13f4abca2d528702de1b5")
        for invalid in ["0000ab", "E30ab", "00+-ab"] {
            XCTAssertThrowsError(try Pairing.proof(code: invalid, client: client, server: server))
        }
    }

    func testStreamBoundaries() throws {
        let first = Data(repeating: 5, count: 260)
        let bytes = Wire.frame(first) + Wire.frame(TVKey.ok.packet)
        for split in 0...bytes.count {
            var reader = FrameReader()
            let head = try reader.append(bytes.prefix(split))
            let tail = try reader.append(bytes.dropFirst(split))
            XCTAssertEqual(head + tail, [first, TVKey.ok.packet])
        }
        var reader = FrameReader()
        XCTAssertThrowsError(try reader.append(Data(repeating: 255, count: 10)))
        XCTAssertThrowsError(try Message(Data([10, 11, 12])))
    }

    func testNegotiationAndPing() throws {
        var session = ControlSession()
        let config = try Message(Data([10, 2, 8, 15]))
        let reply = try XCTUnwrap(session.receive(config))
        XCTAssertEqual(try Message(reply).child(1)?.numbers[1], 7)
        XCTAssertFalse(session.started)
        XCTAssertEqual(try session.receive(Message(Data([18, 0])))?.hex, "12020807")
        XCTAssertEqual(try session.receive(Message(Data([66, 3, 8, 128, 1])))?.hex, "4a03088001")
        _ = try session.receive(Message(Data([194, 2, 0])))
        XCTAssertTrue(session.started)
        XCTAssertFalse(session.features.contains(.volume))
    }

    func testMuteFollowsVolumeReports() throws {
        var session = ControlSession()
        XCTAssertNil(session.isMuted)
        _ = try session.receive(Message(Data([0x92, 3, 6, 48, 25, 56, 8, 64, 1])))
        XCTAssertEqual(session.isMuted, true)
        XCTAssertEqual(session.volumeLevel, 8)
        XCTAssertEqual(session.volumeMax, 25)
        _ = try session.receive(Message(Data([66, 3, 8, 128, 1])))
        XCTAssertEqual(session.isMuted, true)
        // Same volume level, with the default false flag omitted.
        _ = try session.receive(Message(Data([0x92, 3, 4, 48, 25, 56, 8])))
        XCTAssertEqual(session.isMuted, false)
    }

    func testFocusedFieldAndAppLink() throws {
        var session = ControlSession()
        let focus = Data([0xa2, 1, 9, 10, 3, 8, 0xc1, 2, 18, 2, 8, 19])
        _ = try session.receive(Message(focus))
        XCTAssertEqual(session.text("台灣").hex, "aa011708c10210131a100801120c080210021a06e58fb0e781a3")
        XCTAssertEqual(ControlSession.launch("netflix://").hex, "d2050c0a0a6e6574666c69783a2f2f")
    }

    func testKeyboardUsesLatestBatchUntilFocusProvidesCounters() throws {
        var session = ControlSession()
        let first = try Message(Data([0xaa, 1, 4, 8, 1, 16, 2]))
        let next = try Message(Data([0xaa, 1, 4, 8, 3, 16, 4]))
        _ = try session.receive(first)
        _ = try session.receive(next)
        XCTAssertEqual(session.text("a").hex, "aa0111080310041a0b08011207080110011a0161")

        _ = try session.receive(Message(Data([0xa2, 1, 9, 10, 3, 8, 0xc1, 2, 18, 2, 8, 19])))
        _ = try session.receive(first)
        XCTAssertEqual(session.text("a").hex, "aa011208c10210131a0b08011207080110011a0161")
        _ = try session.receive(Message(Data([0xa2, 1, 0])))
        XCTAssertEqual(try Message(session.text("a")).child(21)?.numbers[1] ?? 0, 0)
    }

    func testDirectionalHoldAndMediaKeys() {
        XCTAssertEqual(TVKey.up.packet(.longStart).hex, "520408131001")
        XCTAssertEqual(TVKey.up.packet(.longEnd).hex, "520408131002")
        XCTAssertEqual(TVKey.play.packet.hex, "5204087e1003")
        XCTAssertEqual(TVKey.pause.packet.hex, "5204087f1003")
    }

    func testTimelineRequiresSeekableMediaInSameSession() throws {
        var status: [String: Any] = ["mediaSessionId": 42, "playerState": "PAUSED", "currentTime": 30.0,
                                     "supportedMediaCommands": 3, "media": ["duration": 90.0, "streamType": "BUFFERED"]]
        let snapshot = try XCTUnwrap(CastPosition(status, transport: "app", previous: nil))
        XCTAssertEqual(snapshot.current, 30)
        status.removeValue(forKey: "media")
        XCTAssertEqual(CastPosition(status, transport: "app", previous: snapshot)?.duration, 90)
        XCTAssertNil(CastPosition(status, transport: "other", previous: snapshot))
        status["mediaSessionId"] = 43
        XCTAssertNil(CastPosition(status, transport: "app", previous: snapshot))
        status["media"] = ["duration": 90.0, "streamType": "LIVE"]
        XCTAssertNil(CastPosition(status, transport: "app", previous: nil))
        status["media"] = ["duration": 90.0, "streamType": "BUFFERED"]
        status["supportedMediaCommands"] = 1
        XCTAssertNil(CastPosition(status, transport: "app", previous: nil))
    }

    func testNetflixSeekUsesReceiverUpdateAndDirection() {
        let backward = NetflixSeek(origin: 28.248, target: 18.248, revision: 73)
        XCTAssertFalse(backward.confirmed(position: 26.840, revision: 74))
        XCTAssertFalse(backward.confirmed(position: 14.904, revision: 73))
        XCTAssertTrue(backward.confirmed(position: 14.904, revision: 76))
        let skipped = NetflixSeek(origin: 42.104, target: 32.104, revision: 58)
        XCTAssertFalse(skipped.confirmed(position: 43.292, revision: 61))
        let short = NetflixSeek(origin: 30, target: 31, revision: 2)
        XCTAssertFalse(short.confirmed(position: 30, revision: 3))
        XCTAssertTrue(short.confirmed(position: 31, revision: 3))
        XCTAssertEqual(NetflixSeek.offset(-0.5), -NetflixSeek.offset(0.5))
        XCTAssertLessThan(NetflixSeek.offset(0.1), 10)
        XCTAssertEqual(NetflixSeek.offset(1.5), 300)
    }

    func testNetflixTimingAndControls() throws {
        // Google TV test player paused at 86 seconds of a 180-second recording.
        let bytes = Data([2, 15, 0, 0, 0, 2, 0, 0, 0, 4, 0, 0, 0, 0, 0, 1, 79, 240, 0, 0, 0, 0, 0, 2, 191, 32])
        let frame = try XCTUnwrap(NetflixFrame(bytes))
        XCTAssertEqual(frame.playing, false)
        XCTAssertEqual(frame.current, 86)
        XCTAssertEqual(frame.duration, 180)
        XCTAssertEqual(frame.command(.seek, value: 18000)?.hex, "01000000020000000000004650")
        XCTAssertNil(frame.command(.seek, value: 180001))
        XCTAssertNil(frame.command(.captions, value: 2))
        XCTAssertNil(NetflixFrame(bytes.dropLast()))
        var invalid = bytes
        invalid[15] = 5
        XCTAssertNil(NetflixFrame(invalid))
        var noDuration = bytes
        noDuration.replaceSubrange(18..<26, with: Data(repeating: 0, count: 8))
        let relative = try XCTUnwrap(NetflixFrame(noDuration))
        XCTAssertNil(relative.duration)
        XCTAssertEqual(relative.current, 86)
        var captionsOnly = bytes
        captionsOnly[1] = 2
        let limited = try XCTUnwrap(NetflixFrame(captionsOnly))
        XCTAssertNil(limited.current)
        XCTAssertNil(limited.command(.seek, value: 12000))
        XCTAssertNil(limited.command(.next))
        XCTAssertEqual(limited.command(.captions, value: 1)?.hex, "02000000020000000000000001")
    }

    @MainActor
    func testSwitchingAppsDiscardsLateYouTubeStatus() async throws {
        let playback = CastPlayback()
        func message(_ source: String, _ namespace: String, _ body: [String: Any]) throws -> Message {
            let payload = try JSONSerialization.data(withJSONObject: body)
            return try Message(Wire.string(2, source) + Wire.string(4, namespace) + Wire.bytes(6, payload))
        }
        let app: [String: Any] = ["displayName": "YouTube", "transportId": "video",
                                  "namespaces": [["name": CastWire.media], ["name": CastWire.youtube]]]
        let receiver = try message("receiver-0", CastWire.receiver, [
            "type": "RECEIVER_STATUS", "status": ["applications": [app]]
        ])
        let paused = try message("video", CastWire.media, [
            "type": "MEDIA_STATUS", "status": [["mediaSessionId": 5, "playerState": "PAUSED",
            "currentTime": 10.0, "media": ["streamType": "BUFFERED", "duration": 60.0], "supportedMediaCommands": 207]]
        ])
        playback.foregroundChanged("com.google.android.youtube.tv")
        playback.handle(receiver)
        playback.handle(paused)
        let youtube = try XCTUnwrap(playback.youtube)
        youtube.receive("nowPlaying", ["videoId": "A2345678901"])
        XCTAssertEqual(playback.playing, false)
        XCTAssertEqual(playback.position?.duration, 60)
        for package in ["com.netflix.ninja", "com.google.android.apps.tv.launcherx"] {
            playback.foregroundChanged(package)
            XCTAssertNil(playback.position)
            XCTAssertNil(playback.youtube)
            XCTAssertNil(youtube.video)
            playback.handle(receiver)
            playback.handle(paused)
            XCTAssertNil(playback.youtube)
            XCTAssertNil(playback.playing)
            XCTAssertNil(playback.position)
        }
    }

    @MainActor
    func testReopeningCaptionsKeepsLanguageOnlyForSameReceiver() {
        let lounge = YouTubeLounge {}
        let id = "A2345678901"
        lounge.receive("nowPlaying", ["videoId": id])
        lounge.receive("onSubtitlesTrackChanged", ["videoId": id, "languageCode": "zh-TW"])
        lounge.receive("onSubtitlesTrackChanged", ["videoId": id])
        lounge.close()
        lounge.receive("nowPlaying", ["videoId": id])
        lounge.receive("onSubtitlesTrackChanged", ["videoId": id])
        XCTAssertEqual(lounge.captions, "")
        XCTAssertEqual(lounge.lastLanguage, "zh-TW")
        XCTAssertNil(YouTubeLounge {}.lastLanguage)
    }

    @MainActor
    func testLateTrackCannotReplaceLanguageOfCurrentVideo() {
        let lounge = YouTubeLounge {}
        let first = "A2345678901", next = "B2345678901"
        lounge.receive("nowPlaying", ["videoId": first, "mdxExpandedReceiverVideoIdList": first + "," + next])
        lounge.receive("onVideoQualityChanged", ["videoId": first, "qualityLevel": "1080"])
        lounge.receive("onSubtitlesTrackChanged", ["videoId": next, "languageCode": "zh-TW"])
        lounge.receive("nowPlaying", ["videoId": next])
        lounge.receive("onSubtitlesTrackChanged", ["videoId": first, "languageCode": "en"])
        XCTAssertNil(lounge.quality)
        XCTAssertNil(lounge.queue)
        XCTAssertEqual(lounge.captions, "zh-TW")
        XCTAssertEqual(lounge.lastLanguage, "zh-TW")
    }

    func testKeychainRoundTrip() throws {
        let id = "test-" + UUID().uuidString
        defer {
            let query: [CFString: Any] = [kSecClass: kSecClassGenericPassword, kSecAttrService: "TVRemote.v2.identity",
                                          kSecAttrAccount: id]
            SecItemDelete(query as CFDictionary)
        }
        var identity = try RemoteIdentity.generate()
        let key = try RemoteIdentity.publicNumbers(identity.certificate)
        XCTAssertEqual(key.count, 259)
        XCTAssertEqual(key.suffix(3), Data([1, 0, 1]))
        identity.pinnedServer = identity.certificate
        try identity.save(id)
        let restored = try XCTUnwrap(RemoteIdentity.load(id))
        XCTAssertEqual(restored.pinnedServer, identity.certificate)
        XCTAssertNoThrow(try restored.tlsIdentity())
        XCTAssertNil(restored.companion)

        identity.companion = CompanionIdentity(pin: Data([1, 2]), token: Data(repeating: 7, count: 32))
        try identity.save(id)
        var linked = try XCTUnwrap(RemoteIdentity.load(id))
        XCTAssertEqual(linked.companion?.pin, identity.companion?.pin)
        XCTAssertEqual(linked.companion?.token, identity.companion?.token)
        linked.companion = nil
        try linked.save(id)
        let unlinked = try XCTUnwrap(RemoteIdentity.load(id))
        XCTAssertNil(unlinked.companion)
        XCTAssertEqual(unlinked.pinnedServer, restored.pinnedServer)
        XCTAssertEqual(unlinked.privateKey, restored.privateKey)
    }
}

private extension Data {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}
