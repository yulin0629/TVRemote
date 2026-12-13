import XCTest
@testable import TVRemote

final class ContextTests: XCTestCase {
    func testRoomSelectionAndUpgrade() throws {
        let key = "TVRemoteTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let old = Television(id: "old", name: "Google tv", host: "first", port: 6466)
        let other = Television(id: "new", name: old.name, host: "second", port: 6466)
        let fresh = Television(id: old.id, name: "TV", host: old.host, port: 9999)
        let nearby = Television(id: "guest", name: "訪客", host: "visiting", port: 6466)
        defaults.set(try JSONEncoder().encode(old), forKey: "lastTV")
        var library = TVLibrary.load(from: defaults)
        XCTAssertEqual(library.known, [old])
        library.rename(old, to: "  客廳\n")
        library.remember(other)
        library.rename(other, to: "書房")
        library.save(to: defaults)
        library = TVLibrary.load(from: defaults)
        XCTAssertEqual(library.name(fresh), "客廳")
        XCTAssertEqual(library.name(other), "書房")
        XCTAssertEqual(library.preferred(nearby: [nearby, fresh]), fresh)
        XCTAssertEqual(library.preferred(nearby: [fresh, other]), other)
        XCTAssertNil(library.preferred(nearby: [nearby]))
        XCTAssertEqual(library.available([nearby, fresh]), [fresh, nearby])
        XCTAssertEqual(library.otherSaved([nearby, fresh]), [other])
        library.remember(fresh)
        XCTAssertEqual(library.known, [fresh, other])
        library.rename(fresh, to: " ")
        XCTAssertEqual(library.name(fresh), fresh.name)
    }

    func testRestoreTriesNewBonjourHostWithoutReplacingTrustedIdentity() throws {
        let saved = Television(id: "first.local.", name: "TV", host: "first.local.", port: 6466)
        let changed = Television(id: "second.local.", name: "TV", host: "second.local.", port: 6466)
        let other = Television(id: "other.local.", name: "TV", host: "other.local.", port: 6466)
        var library = TVLibrary()
        library.remember(saved)
        library.rename(saved, to: "客廳")
        XCTAssertNil(library.preferred(nearby: [changed, other]))
        let candidate = try XCTUnwrap(library.preferred(nearby: [changed]))
        XCTAssertEqual(candidate.id, saved.id)
        XCTAssertEqual(candidate.host, changed.host)
        XCTAssertEqual(library.known, [saved])
        XCTAssertEqual(library.available([changed]), [changed])
        // Only a successful pinned connection promotes the new endpoint.
        library.remember(candidate)
        XCTAssertEqual(library.known, [candidate])
        XCTAssertEqual(library.name(candidate), "客廳")
        XCTAssertEqual(library.available([changed]), [candidate])
        XCTAssertTrue(library.otherSaved([changed]).isEmpty)
        library.remember(other)
        XCTAssertEqual(library.preferred(nearby: [changed]), candidate)
        XCTAssertEqual(library.preferred(nearby: [changed, other]), other)
        let third = Television(id: "third.local.", name: "TV", host: "third.local.", port: 6466)
        XCTAssertNil(library.preferred(nearby: [third]))
    }

    func testKeyboardRequiresShowRequestAndCapability() throws {
        var session = ControlSession()
        let show = try Message(Wire.bytes(22, Wire.bytes(2, Wire.number(1, 7))))
        _ = try session.receive(show)
        XCTAssertEqual(session.keyboardRequest, 0)
        _ = try session.receive(Message(Wire.bytes(1, Wire.number(1, 6))))
        _ = try session.receive(Message(Wire.bytes(20, Wire.bytes(1, Wire.string(12, "com.netflix.ninja")))))
        _ = try session.receive(Message(Wire.bytes(21, Wire.number(2, 1))))
        _ = try session.receive(Message(Wire.bytes(22, Data())))
        XCTAssertEqual(session.keyboardRequest, 0)
        _ = try session.receive(show)
        XCTAssertEqual(session.keyboardRequest, 1)
        XCTAssertEqual(try Message(session.text("台灣")).child(21)?.numbers[2], 7)
        _ = try session.receive(Message(Wire.bytes(20, Wire.bytes(1, Wire.string(12, "com.google.android.youtube.tv")))))
        XCTAssertEqual(session.keyboardRequest, 0, "舊 App 的鍵盤要求不得延用到新 App")
        _ = try session.receive(show)
        XCTAssertGreaterThan(session.keyboardRequest, 1, "新 App 的要求必須能和舊要求區分")
    }

    func testSharedVideoKeepsOnlyOneCanonicalIdentifier() {
        for sample in ["https://youtu.be/aB3_efg-ijk?si=private", "影片\nhttps://m.youtube.com/watch?v=aB3_efg-ijk&list=xyz",
                       "https://www.youtube.com/shorts/aB3_efg-ijk"] {
            XCTAssertEqual(SharedVideo(sample)?.link, "https://www.youtube.com/watch?v=aB3_efg-ijk")
        }
        for sample in ["https://youtu.be.invalid/aB3_efg-ijk", "https://example.com@youtube.com/watch?v=aB3_efg-ijk",
                       "https://youtu.be/aB3_efg-ijk https://youtu.be/bB3_efg-ijk", "file:///tmp/abc",
                       "https://youtube.com/watch?v=123", "https://youtu.be/aB3_efg-ijk/extra",
                       "https://youtube.com/watch?v=aB3_efg-ijk&v=bB3_efg-ijk"] {
            XCTAssertNil(SharedVideo(sample), sample)
        }
    }
}

extension ContextTests {
    func testSwipeTurnsAndStopsWithoutExtraSelection() {
        let start = ContinuousClock.now
        var motion = PadMotion(start: .zero, size: 333, now: start)
        XCTAssertEqual(motion.move(to: CGPoint(x: 6, y: 4), now: start + .milliseconds(20)), 0)
        XCTAssertNil(motion.key)
        XCTAssertEqual(motion.move(to: CGPoint(x: 16, y: 5), now: start + .milliseconds(100)), 1)
        XCTAssertEqual(motion.key, .right)
        XCTAssertEqual(motion.coast(at: start + .milliseconds(105)), 0)
        XCTAssertEqual(motion.move(to: CGPoint(x: 15, y: 37), now: start + .milliseconds(130)), 1)
        XCTAssertEqual(motion.key, .down)
        XCTAssertEqual(motion.move(to: CGPoint(x: 15, y: 14), now: start + .milliseconds(160)), 1)
        XCTAssertEqual(motion.key, .up)
        XCTAssertEqual(motion.coast(at: start + .milliseconds(164)), 0)
    }

    func testFastVerticalAndHorizontalSwipeHaveBoundedMomentum() {
        for point in [CGPoint(x: 0, y: 144), CGPoint(x: 144, y: 0)] {
            let start = ContinuousClock.now
            var fast = PadMotion(start: .zero, size: 333, now: start)
            var slow = fast
            let burst = fast.move(to: point, now: start + .milliseconds(90))
            let gentle = slow.move(to: point, now: start + .milliseconds(800))
            XCTAssertGreaterThan(burst, gentle)
            XCTAssertEqual(fast.coast(at: start + .milliseconds(94)), 2)
            XCTAssertEqual(fast.coast(at: start + .milliseconds(200)), 0)
            XCTAssertEqual(slow.coast(at: start + .milliseconds(802)), 0)
        }
    }

    func testPacingSeparatesTransportAndVolumeReports() {
        let start = ContinuousClock.now
        var timing = RemoteTiming()
        let original = timing.volume
        timing.adjusting(.louder, level: 8, at: start)
        timing.reported(7, at: start + .milliseconds(160))
        XCTAssertEqual(original, timing.volume)
        timing.reported(9, at: start + .milliseconds(200))
        XCTAssertGreaterThan(timing.volume, original)
        let fast = timing.navigation(speed: 1700)
        XCTAssertLessThan(fast, timing.navigation(speed: 100))
        timing.roundTrip = 0.16
        XCTAssertGreaterThan(timing.navigation(speed: 1700), fast)
        XCTAssertLessThanOrEqual(timing.volume, .milliseconds(300))
    }
}
