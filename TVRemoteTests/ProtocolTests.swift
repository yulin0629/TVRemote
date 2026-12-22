import AVFAudio
import XCTest
@testable import TVRemote

final class ProtocolTests: XCTestCase {
    func testDiagnosticWindowAndCapacity() {
        // The report receiver has a single power category, independent of the button labels.
        XCTAssertEqual(Diagnostics.Event.requested(.wake, .tap).label, "點按 · 電源")
        XCTAssertEqual(Diagnostics.Event.sent(.wake).label, Diagnostics.Event.sent(.power).label)
        for key in [TVKey.hdmi1, .hdmi2, .hdmi3, .hdmi4] {
            XCTAssertEqual(Diagnostics.Event.sent(key).label, "手機已送出 · 輸入來源")
        }
        var log = Diagnostics()
        let t = ContinuousClock.now
        log.record(.pairing, at: t)
        log.record(.sent(.louder), at: t + .seconds(1))
        log.record(.volume(13, 25, false), at: t + .milliseconds(1400))
        XCTAssertEqual(log.history(at: t + .seconds(61)), [
            "59.6 秒前  電視回報 · 音量 13/25，未靜音", "60.0 秒前  手機已送出 · 音量＋"
        ])
        XCTAssertTrue(log.history(at: t + .seconds(62)).isEmpty)
        for _ in 0..<121 { log.record(.sent(.quieter), at: t + .seconds(63)) }
        let recent = log.history(at: t + .seconds(63))
        XCTAssertEqual(recent.count, 120)
        XCTAssertTrue(recent.allSatisfy { $0.contains("音量－") })
    }

    func testPairingRefusesEarlyOrReplayedApproval() throws {
        var session = PairingHandshake()
        func reply(_ tag: Int) throws -> Message { try Message(Pairing.envelope(tag, Data())) }
        XCTAssertThrowsError(try session.submittedProof())
        XCTAssertThrowsError(try session.receive(reply(41)))
        XCTAssertEqual(try session.receive(reply(11)), .send(Pairing.options))
        XCTAssertThrowsError(try session.receive(reply(11)))
        XCTAssertEqual(try session.receive(reply(20)), .send(Pairing.configuration))
        XCTAssertEqual(try session.receive(reply(31)), .askForCode)
        XCTAssertThrowsError(try session.receive(reply(41)))
        try session.submittedProof()
        XCTAssertEqual(try session.receive(reply(41)), .accepted)
        XCTAssertThrowsError(try session.receive(reply(41)))
        XCTAssertThrowsError(try session.submittedProof())
    }

    func testPrintedCodeRejectsMixedTextAndAmbiguity() {
        XCTAssertEqual(PrintedPairingCode.single(in: ["Enter code\nE30 0ab", "e300AB"]), "E300AB")
        XCTAssertNil(PrintedPairingCode.single(in: ["E30 0ab", "123456"]))
        XCTAssertNil(PrintedPairingCode.single(in: ["123", "456"]))
        for (source, expected) in [("OA7B2C", "0A7B2C"), ("ø12345", "012345"), ("A1FOCE", "A1F0CE"),
                                   ("E2OC4A", "E20C4A"), ("B4o 8Ø7", "B40807")] {
            XCTAssertEqual(PrintedPairingCode.single(in: [source]), expected)
        }
        XCTAssertNil(PrintedPairingCode.single(in: ["OA7B2C", "012345"]))
        for wrong in ["COFFEE", "OOoOOO", "1A2I4B", "E300Ａb", "E30-0ab", "PIN E300AB", "1E300AB", "E300A", "12:3456"] {
            XCTAssertNil(PrintedPairingCode.single(in: [wrong]))
        }
    }

    // Expected wire bytes generated independently with androidtvremote2 0.3.3.
    func testPairingAndDirections() throws {
        XCTAssertEqual(Pairing.request.hex, "080210c80152150a0961747672656d6f74651208545652656d6f7465")
        let keys: [TVKey] = [.up, .down, .left, .right, .ok, .mute, .input,
                             .hdmi1, .hdmi2, .hdmi3, .hdmi4]
        XCTAssertEqual(keys.map { $0.packet.hex }, ["520408131003", "520408141003", "520408151003",
                                                  "520408161003", "520408171003", "520508a4011003", "520508b2011003",
                                                  "520508f3011003", "520508f4011003", "520508f5011003", "520508f6011003"])
        let client = Data([1, 2, 3])
        let server = Data([4, 5, 6])
        let secret = try Pairing.proof(code: "E300ab", client: client, server: server)
        XCTAssertEqual(try Message(secret).child(40)?.fields[1]?.hex,
                       "e31109babfec67668bc36c3c55685283c2ffa774b4d13f4abca2d528702de1b5")
        for invalid in ["0000ab", "E30ab", "00+-ab"] {
            XCTAssertThrowsError(try Pairing.proof(code: invalid, client: client, server: server))
        }
    }

    // Reusing the TV's numeric session ID must not revive an old microphone callback.
    @MainActor
    func testVoiceRetryIgnoresCancelledCapture() throws {
        let mic = TestVoiceInput()
        let voice = VoiceSearch(microphone: mic)
        defer { voice.stop() }
        let begin = try Message(Wire.bytes(30, Wire.number(1, 7)))
        var packets = [Data]()
        voice.request { packets.append($0) }
        try voice.receive(begin)
        let previous = try XCTUnwrap(mic.deliver)
        voice.stop()
        packets.removeAll()
        voice.request { packets.append($0) }
        try voice.receive(begin)
        let current = try XCTUnwrap(mic.deliver)
        let before = packets.count
        previous(Data(repeating: 1, count: 20480))
        previous(nil)
        XCTAssertEqual(packets.count, before, "STALE_AUDIO")
        XCTAssertEqual(voice.state, .listening(7))
        let samples = Data(repeating: 2, count: 20480)
        current(samples)
        XCTAssertEqual(packets.count, before + 1)
        XCTAssertEqual(try Message(XCTUnwrap(packets.last)).child(31)?.fields[2], samples)
        current(nil)
        XCTAssertEqual(voice.state, .idle)
    }

    // Reorder or replay control frames. A start observed before negotiation cannot
    // be reused as the start for a later configuration.
    func testControlOrdering() throws {
        let events: [Data] = [Data([10, 2, 8, 2]), Data([194, 2, 0]), Data([66, 2, 8, 7])]
        for sequence in 0..<243 {
            var session = ControlSession()
            var trace = [Int]()
            var rest = sequence
            for _ in 0..<5 {
                let event = rest % 3
                rest /= 3
                trace.append(event)
                _ = try session.receive(Message(events[event]))
                let started = trace.drop(while: { $0 != 0 }).contains(1)
                XCTAssertEqual(session.started, started, "CONTROL_ORDER \(trace)")
            }
        }
        var unsupported = ControlSession()
        XCTAssertThrowsError(try unsupported.receive(Message(Data([10, 2, 8, 1])))) {
            guard case RemoteError.unsupported = $0 else { return XCTFail("Unexpected negotiation error") }
        }
        _ = try unsupported.receive(Message(events[1]))
        XCTAssertFalse(unsupported.started)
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
        var oversized = FrameReader()
        XCTAssertThrowsError(try oversized.append(Wire.varint(1_048_577)), "FRAME_LIMIT")
        XCTAssertThrowsError(try reader.append(Data(repeating: 255, count: 10)))
        XCTAssertThrowsError(try Message(Data([10, 11, 12])))
    }

    func testNegotiationAndPing() throws {
        var session = ControlSession()
        let config = try Message(Data([10, 2, 8, 15]))
        let reply = try XCTUnwrap(session.receive(config))
        XCTAssertEqual(try Message(reply).child(1)?.numbers[1], 15)
        XCTAssertFalse(session.started)
        XCTAssertEqual(try session.receive(Message(Data([18, 0])))?.hex, "1202080f")
        XCTAssertEqual(try session.receive(Message(Data([66, 3, 8, 128, 1])))?.hex, "4a03088001")
        _ = try session.receive(Message(Data([194, 2, 0])))
        XCTAssertTrue(session.started)
        XCTAssertFalse(session.features.contains(.volume))
    }

    @MainActor
    func testVoiceRequiresCurrentLocalRequest() throws {
        let voice = VoiceSearch()
        let begin = try Message(Wire.bytes(30, Wire.number(1, 140)))
        try voice.receive(begin)
        XCTAssertEqual(voice.state, .idle)
        var packets = [Data]()
        voice.request { packets.append($0) }
        voice.request { packets.append($0) }
        XCTAssertEqual(voice.state, .waiting)
        voice.stop()
        try voice.receive(begin)
        XCTAssertEqual(voice.state, .idle)
        XCTAssertEqual(packets.map(\.hex), ["520408541003"])
    }

    @MainActor
    func testVoiceFinishesAfterTVSignal() throws {
        let input = TestVoiceInput()
        let voice = VoiceSearch(microphone: input)
        var packets: [Data] = []
        voice.request { packets.append($0) }
        try voice.receive(Message(Wire.bytes(30, Wire.number(1, 17))))
        XCTAssertEqual(voice.state, .listening(17))
        input.deliver?(Data(repeating: 5, count: 8192))
        XCTAssertEqual(packets.count, 2)
        input.deliver?(Data(repeating: 6, count: 13000))
        let first = try XCTUnwrap(Message(packets[2]).child(31))
        XCTAssertEqual(first.fields[2]?.count, 20480)
        XCTAssertEqual(first.numbers[1], 17)
        voice.finish()
        XCTAssertTrue(input.stopped)
        let last = try XCTUnwrap(Message(try XCTUnwrap(packets.last)).child(31)?.fields[2])
        XCTAssertEqual(last, Data(repeating: 6, count: 712) + Data(count: 19768))
        input.deliver?(Data(count: 20480))
        XCTAssertEqual(packets.count, 4)
        try voice.receive(Message(Wire.bytes(31, Wire.number(1, 15))))
        XCTAssertEqual(voice.state, .finishing(17))
        try voice.receive(Message(Wire.bytes(31, Wire.number(1, 17))))
        XCTAssertEqual(voice.state, .processing(17))
        XCTAssertEqual(packets.count, 4)
        voice.stop()
        XCTAssertEqual(try Message(packets[4]).child(32)?.numbers[1], 17)
        XCTAssertEqual(voice.state, .idle)
    }

    func testVoiceResamplesToEightKHzMonoInt16() throws {
        for rate in [44100, 48000] {
            let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: Double(rate), channels: 2))
            let pcm = try XCTUnwrap(VoicePCM(format))
            let length = rate / 10
            let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: AVAudioFrameCount(length)))
            buffer.frameLength = buffer.frameCapacity
            let channels = try XCTUnwrap(buffer.floatChannelData)
            for n in 0..<length {
                let sample = 0.5 * sin(2 * Double.pi * 440 * Double(n) / Double(rate))
                for c in 0..<2 { channels[c][n] = Float(sample) }
            }
            var output = Data()
            for _ in 0..<10 { output += try XCTUnwrap(pcm.convert(buffer)) }
            // Allow for the filter's priming delay. One second should contain 8,000 samples.
            XCTAssertEqual(output.count / 2, 8000, accuracy: 64)
            let samples = output.withUnsafeBytes { Array($0.bindMemory(to: Int16.self)) }
            XCTAssertEqual(Int(try XCTUnwrap(samples.max())), 16384, accuracy: 500)
            let crossings = zip(samples, samples.dropFirst()).filter { $0 < 0 && $1 >= 0 }.count
            XCTAssertEqual(crossings, 440, accuracy: 5)
        }
    }

    func testFixedChromecastDoesNotClaimUnmuted() throws {
        var session = ControlSession()
        let fixed = try Message(Wire.bytes(50, Data([8, 14, 16, 9, 32, 1])))
        _ = try session.receive(fixed)
        XCTAssertNil(session.isMuted)
        XCTAssertNil(session.volumeMax)
        _ = try session.receive(Message(Wire.bytes(50, Data([8, 32, 16, 9, 32, 2, 48, 25, 56, 24]))))
        XCTAssertEqual(session.isMuted, false)
        XCTAssertEqual(session.volumeLevel, 24)
        _ = try session.receive(fixed)
        XCTAssertNil(session.isMuted)
        XCTAssertNil(session.volumeLevel)
    }

    func testVolumeDragStartsRelativeAndReversesAtLimits() {
        for maximum in [1, 10, 25, 100] {
            for start in 0...maximum {
                for sign: CGFloat in [-1, 1] {
                    let width: CGFloat = 333
                    var drag = VolumeDrag(x: 131, width: width, level: start, maximum: maximum)
                    XCTAssertEqual(drag.move(to: 131), 0)
                    XCTAssertEqual(drag.move(to: 131 + sign * 4), 0)
                    let distance = max(10, width / CGFloat(maximum))
                    let move = drag.move(to: 131 + sign * distance)
                    XCTAssertEqual(start + move, min(maximum, max(0, start + Int(sign))))
                    XCTAssertEqual(drag.move(to: 131 + sign * distance), 0)
                    XCTAssertEqual(drag.move(to: 131), -Int(sign))
                }
            }
        }
    }

    func testVolumeDragWithoutRangeDoesNotAssumeALevel() {
        var drag = VolumeDrag(x: 250, width: 333, level: nil, maximum: nil)
        XCTAssertEqual(drag.move(to: 250), 0)
        XCTAssertEqual(drag.move(to: 230), -1)
        XCTAssertEqual(drag.move(to: 250), 1)
        XCTAssertLessThanOrEqual(drag.move(to: 330), 3)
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
        // One conversation shared with Android. Each reply inserts "a" at the current focus.
        let url = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "Keyboard", withExtension: "tsv"))
        let lines = try String(contentsOf: url, encoding: .utf8).split(separator: "\n")
        XCTAssertFalse(lines.isEmpty)
        for (index, line) in lines.enumerated() {
            let pair = line.split(separator: "\t")
            let bytes = try pair[0].split(separator: " ").map { try XCTUnwrap(UInt8($0, radix: 16)) }
            _ = try session.receive(Message(Data(bytes)))
            XCTAssertEqual(session.text("a").hex, String(try XCTUnwrap(pair.last)), "Keyboard row \(index + 1)")
        }
    }

    func testDirectionalHoldAndMediaKeys() {
        XCTAssertEqual(TVKey.up.packet(.longStart).hex, "520408131001")
        XCTAssertEqual(TVKey.up.packet(.longEnd).hex, "520408131002")
        XCTAssertEqual(TVKey.play.packet.hex, "5204087e1003")
        XCTAssertEqual(TVKey.pause.packet.hex, "5204087f1003")
    }

    func testFineScrubUsesAContinuousMinuteAndCancelsAtOrigin() throws {
        let status: [String: Any] = ["mediaSessionId": 1, "playerState": "PAUSED", "currentTime": 300.0,
                                     "supportedMediaCommands": 3, "media": ["duration": 1200.0, "streamType": "BUFFERED"]]
        let source = try XCTUnwrap(CastPosition(status, transport: "app", previous: nil))
        var drag = SeekDrag(position: source, start: source.current, width: 300, y: 20)
        drag.update(x: 150, y: 20)
        XCTAssertEqual(drag.value, 600)
        drag.update(x: 150, y: -30)
        XCTAssertTrue(drag.fine)
        XCTAssertEqual(drag.value, 600)
        drag.update(x: 155, y: -30)
        XCTAssertEqual(drag.value, 601, accuracy: 0.001)
        // Moving down slightly on lift must not jump from 601 to 620 seconds.
        drag.update(x: 155, y: -21)
        XCTAssertTrue(drag.fine)
        XCTAssertEqual(drag.value, 601, accuracy: 0.001)
        drag.update(x: 75.5, y: 20)
        XCTAssertTrue(drag.cancelled)
        XCTAssertEqual(drag.value, 300)
        drag.update(x: 395, y: 20)
        XCTAssertFalse(drag.cancelled)
        XCTAssertEqual(drag.value, 1200)
        drag.update(x: -30, y: 20)
        XCTAssertEqual(drag.value, 0)
    }

    func testTimelineRequiresSeekableMediaInSameSession() throws {
        var status: [String: Any] = ["mediaSessionId": 42, "playerState": "PAUSED", "currentTime": 30.0,
                                     "supportedMediaCommands": 3, "media": ["duration": 90.0, "streamType": "BUFFERED"]]
        let snapshot = try XCTUnwrap(CastPosition(status, transport: "app", previous: nil))
        XCTAssertEqual(snapshot.current, 30)
        status.removeValue(forKey: "media")
        let update = try XCTUnwrap(CastPosition(status, transport: "app", previous: snapshot))
        XCTAssertEqual(update.duration, 90)
        XCTAssertEqual(update.trackID, snapshot.trackID)
        status["currentItemId"] = 2
        XCTAssertNil(CastPosition(status, transport: "app", previous: update))
        status.removeValue(forKey: "currentItemId")
        XCTAssertNil(CastPosition(status, transport: "other", previous: snapshot))
        status["mediaSessionId"] = 43
        XCTAssertNil(CastPosition(status, transport: "app", previous: snapshot))
        status["media"] = ["duration": 90.0, "streamType": "LIVE"]
        XCTAssertNil(CastPosition(status, transport: "app", previous: nil))
        status["media"] = ["duration": 90.0, "streamType": "BUFFERED"]
        status["supportedMediaCommands"] = 1
        XCTAssertNil(CastPosition(status, transport: "app", previous: nil))
    }

    func testRulerMovesFromFingerAndCancelsAtOriginAndBounds() throws {
        let status: [String: Any] = ["mediaSessionId": 5, "playerState": "PAUSED", "currentTime": 15.0,
                                     "supportedMediaCommands": 3, "media": ["duration": 90.0, "streamType": "BUFFERED"]]
        let position = try XCTUnwrap(CastPosition(status, transport: "app", previous: nil))
        var drag = SeekDrag(position: position, start: position.current, width: 300, y: 10, rulerX: 70)
        for (x, expected) in [(70, 15), (74, 15), (78, 16), (700, 90), (70, 15), (-70, 0), (62, 14)] {
            drag.update(x: CGFloat(x), y: 14)
            XCTAssertEqual(drag.value, Double(expected))
            XCTAssertEqual(drag.cancelled, expected == 15)
        }
    }

    private func message(_ source: String, _ namespace: String, _ body: [String: Any]) throws -> Message {
        let payload = try JSONSerialization.data(withJSONObject: body)
        return try Message(Wire.string(2, source) + Wire.string(4, namespace) + Wire.bytes(6, payload))
    }

    @MainActor
    func testSeekWaitsForMatchingPositionAndDiscardsOldSession() throws {
        let playback = CastPlayback()
        defer { playback.close() }
        let app: [String: Any] = ["transportId": "video", "namespaces": [["name": CastWire.media]]]
        playback.handle(try message("receiver-0", CastWire.receiver, [
            "type": "RECEIVER_STATUS", "status": ["applications": [app]]
        ]))
        func report(_ time: Int, session: Int = 5, state: String = "PAUSED", item: Int = 1) throws {
            let status: [String: Any] = ["mediaSessionId": session, "playerState": state, "currentTime": time,
                "currentItemId": item, "media": ["streamType": "BUFFERED", "duration": 90], "supportedMediaCommands": 3]
            playback.handle(try message("video", CastWire.media, ["type": "MEDIA_STATUS", "status": [status]]))
        }
        try report(30)
        for target in [31, 30, 70, 10] {
            let before = try XCTUnwrap(playback.position)
            playback.seek(Double(target), from: before, returningTo: before.current)
            try report(Int(before.seconds))
            XCTAssertNil(playback.undoTime)
            try report(Int(before.seconds), state: "BUFFERING")
            XCTAssertEqual(playback.seekTarget, Double(target))
            try report(target)
            XCTAssertNil(playback.seekTarget)
            XCTAssertEqual(playback.undoTime, before.seconds)
            XCTAssertEqual(playback.position?.current, Double(target))
            XCTAssertEqual(playback.playing, false)
        }
        let previousItem = try XCTUnwrap(playback.position)
        try report(10, item: 2)
        XCTAssertNil(playback.undoTime)
        playback.seek(40, from: previousItem)
        XCTAssertNil(playback.seekTarget)
        let old = try XCTUnwrap(playback.position)
        playback.seek(40, from: old)
        XCTAssertEqual(playback.seekTarget, 40)
        try report(0, session: 6)
        XCTAssertNil(playback.seekTarget)
        XCTAssertNil(playback.undoTime)
        playback.seek(50, from: old)
        XCTAssertNil(playback.seekTarget)
    }

    @MainActor
    func testRejectedSeekDoesNotOfferUndoOnDelayedStatus() throws {
        let playback = CastPlayback()
        defer { playback.close() }
        let app: [String: Any] = ["transportId": "video", "namespaces": [["name": CastWire.media]]]
        playback.handle(try message("receiver-0", CastWire.receiver, [
            "type": "RECEIVER_STATUS", "status": ["applications": [app]]
        ]))
        func report(_ content: String, _ time: Int) throws {
            let status: [String: Any] = ["mediaSessionId": 5, "playerState": "PAUSED", "currentTime": time,
                "media": ["streamType": "BUFFERED", "duration": 90, "contentId": content], "supportedMediaCommands": 3]
            playback.handle(try message("video", CastWire.media, ["type": "MEDIA_STATUS", "status": [status]]))
        }
        try report("first", 10)
        let first = try XCTUnwrap(playback.position)
        playback.seek(30, from: first, returningTo: 10)
        // The receiver's first media request was GET_STATUS, followed by SEEK.
        try playback.handle(message("video", CastWire.media, ["type": "INVALID_REQUEST", "requestId": 1]))
        XCTAssertEqual(playback.seekTarget, 30)
        try playback.handle(message("video", CastWire.media, ["type": "INVALID_REQUEST", "requestId": 2]))
        try report("first", 30)
        XCTAssertTrue(playback.seekFailed)
        XCTAssertNil(playback.undoTime)
        playback.seek(50, from: first, returningTo: 30)
        try report("second", 50)
        XCTAssertNil(playback.undoTime)
        XCTAssertNil(playback.seekTarget)
        playback.seek(70, from: first)
        XCTAssertNil(playback.seekTarget)
    }

    @MainActor
    func testSwitchingAppsDiscardsLateYouTubeStatus() async throws {
        let playback = CastPlayback()
        let app: [String: Any] = ["displayName": "YouTube", "transportId": "video",
                                  "namespaces": [["name": CastWire.media], ["name": CastWire.youtube]]]
        let receiver = try message("receiver-0", CastWire.receiver, [
            "type": "RECEIVER_STATUS", "status": ["applications": [app]]
        ])
        let paused = try message("video", CastWire.media, [
            "type": "MEDIA_STATUS", "status": [["mediaSessionId": 5, "playerState": "PAUSED",
            "currentTime": 10.0, "media": ["streamType": "BUFFERED", "duration": 60.0, "metadata": ["title": " 測試影片 "]], "supportedMediaCommands": 207]]
        ])
        playback.foregroundChanged("com.google.android.youtube.tv")
        playback.handle(receiver)
        playback.handle(paused)
        let youtube = try XCTUnwrap(playback.youtube)
        youtube.receive("nowPlaying", ["videoId": "A2345678901"])
        XCTAssertEqual(playback.playing, false)
        XCTAssertEqual(playback.position?.duration, 60)
        XCTAssertEqual(playback.title, "測試影片")
        for id in [5, 6] {
            playback.handle(try message("video", CastWire.media, [
                "type": "MEDIA_STATUS", "status": [["mediaSessionId": id, "playerState": "PLAYING"]]
            ]))
            XCTAssertEqual(playback.title, id == 5 ? "測試影片" : nil)
        }
        playback.handle(paused)
        for package in ["com.netflix.ninja", "com.google.android.apps.tv.launcherx"] {
            playback.foregroundChanged(package)
            XCTAssertNil(playback.position)
            XCTAssertNil(playback.youtube)
            XCTAssertNil(youtube.video)
            playback.handle(receiver)
            playback.handle(paused)
            XCTAssertNil(playback.youtube)
            XCTAssertNil(playback.playing)
            XCTAssertNil(playback.title)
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
    func testYouTubeSpeedBelongsToCurrentVideo() {
        let lounge = YouTubeLounge {}
        let first = "testvideo01", next = "testvideo02"
        lounge.receive("nowPlaying", ["videoId": first])
        lounge.receive("onPlaybackSpeedChanged", ["playbackSpeed": "1.5"])
        lounge.receive("nowPlaying", ["videoId": first])
        XCTAssertEqual(lounge.speed, 1.5)
        lounge.receive("nowPlaying", ["videoId": next])
        XCTAssertNil(lounge.speed)
        lounge.receive("onPlaybackSpeedChanged", ["videoId": first, "playbackSpeed": "2"])
        XCTAssertNil(lounge.speed)
        lounge.receive("onPlaybackSpeedChanged", ["playbackSpeed": 1.5, "playbackSpeedInfo": ["isContentSupportVSP": true]])
        XCTAssertEqual(lounge.speed, 1.5)
        let unsupported: [Any] = [#"{"isContentSupportVSP":false}"#, ["isContentSupportVSP": false], "invalid", "[]"]
        for info in unsupported {
            lounge.receive("onPlaybackSpeedChanged", ["videoId": next, "playbackSpeed": "1.25"])
            XCTAssertEqual(lounge.speed, 1.25)
            lounge.receive("onPlaybackSpeedChanged", ["playbackSpeedInfo": info, "playbackSpeed": "1.5"])
            XCTAssertNil(lounge.speed)
        }
    }

    @MainActor
    func testYouTubeSpeedBeforeSnapshotIsAppliedToMatchingVideo() {
        let lounge = YouTubeLounge {}
        let first = "testvideo01", next = "testvideo02"
        lounge.receive("onPlaybackSpeedChanged", ["videoId": first, "playbackSpeed": "1.5"])
        lounge.receive("nowPlaying", ["videoId": first])
        XCTAssertEqual(lounge.speed, 1.5)
        lounge.receive("onPlaybackSpeedChanged", ["videoId": next, "playbackSpeed": "1.25"])
        XCTAssertEqual(lounge.speed, 1.5)
        lounge.receive("nowPlaying", ["videoId": first])
        XCTAssertEqual(lounge.speed, 1.5)
        lounge.receive("nowPlaying", ["videoId": next])
        XCTAssertEqual(lounge.speed, 1.25)
        lounge.receive("onPlaybackSpeedChanged", ["videoId": first, "playbackSpeed": "2"])
        XCTAssertEqual(lounge.speed, 1.25)
    }

    @MainActor
    func testYouTubeBooleanPlaybackSpeedIsRejected() {
        let lounge = YouTubeLounge {}
        lounge.receive("nowPlaying", ["videoId": "testvideo01"])
        lounge.receive("onPlaybackSpeedChanged", ["playbackSpeed": true])
        XCTAssertNil(lounge.speed)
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

    func testExistingRemoteIdentityStillWorksAfterUpgrade() throws {
        let identity = try RemoteIdentity.generate()
        let legacy: [String: Any] = [
            "certificate": identity.certificate, "privateKey": identity.privateKey,
            "pinnedServer": identity.certificate,
            "companion": ["pin": Data([1]), "token": Data(repeating: 2, count: 32)]
        ]
        let data = try PropertyListSerialization.data(fromPropertyList: legacy, format: .binary, options: 0)
        let restored = try PropertyListDecoder().decode(RemoteIdentity.self, from: data)
        XCTAssertEqual(restored.pinnedServer, identity.certificate)
        XCTAssertEqual(restored.privateKey, identity.privateKey)
        XCTAssertNoThrow(try restored.tlsIdentity())
        let encoded = try PropertyListEncoder().encode(restored)
        let fields = try PropertyListSerialization.propertyList(from: encoded, format: nil) as? [String: Any]
        XCTAssertNil(try XCTUnwrap(fields)["companion"])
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
    }
}

private extension Data {
    var hex: String { map { String(format: "%02x", $0) }.joined() }
}


@MainActor
private final class TestVoiceInput: VoiceInput {
    var stopped = false
    var deliver: (@MainActor @Sendable (Data?) -> Void)?
    func start(_ deliver: @escaping @MainActor @Sendable (Data?) -> Void) throws {
        self.deliver = deliver
    }
    func stop() { stopped = true }
}
