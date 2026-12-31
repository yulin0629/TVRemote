import Network
import XCTest
@testable import TVRemote

final class ContextTests: XCTestCase {
    func testPickerTracksTheConnectionIndependentlyOfDiscovery() {
        let current = Television(id: "samsung:abc", name: "TV", host: "old", port: 8002)
        let fresh = Television(id: current.id, name: "TV", host: "new", port: 8002)
        let saved = Television(id: "one", name: "TV", host: "one", port: 6466)
        let guest = Television(id: "two", name: "TV", host: "two", port: 6466)
        var library = TVLibrary()
        library.remember(current)
        library.remember(saved)
        let online = library.choices(nearby: [guest, fresh, saved], connected: current)
        XCTAssertEqual(online.map(\.tv), [current, saved, guest])
        XCTAssertEqual(online.map(\.status), [.connected, .paired, .nearby])
        let refreshing = library.choices(nearby: [], connected: current)
        XCTAssertEqual(refreshing.map(\.status), [.connected, .missing])
        let offline = library.choices(nearby: [fresh], connected: nil)
        XCTAssertEqual(offline.map(\.tv), [fresh, saved])
        XCTAssertEqual(offline.map(\.status), [.paired, .missing])
        library.forget(current)
        XCTAssertEqual(library.choices(nearby: [fresh], connected: nil).map(\.status), [.nearby, .missing])
    }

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
        XCTAssertEqual(library.choices(nearby: [nearby, fresh], connected: nil).map(\.tv), [fresh, nearby, other])
        library.remember(fresh)
        XCTAssertEqual(library.known, [fresh, other])
        library.rename(fresh, to: " ")
        XCTAssertEqual(library.name(fresh), fresh.name)
    }

    func testForgetOnlyOneSavedIdentityAcrossMigrationAndRediscovery() throws {
        let key = "TVRemoteTests-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: key))
        defer { defaults.removePersistentDomain(forName: key) }
        let old = Television(id: "first", name: "TV", host: "first", port: 6466)
        let other = Television(id: "second", name: old.name, host: "second", port: 6466)
        let samsung = Television(id: "samsung:abc", name: old.name, host: old.host, port: 8002)
        defaults.set(try JSONEncoder().encode(old), forKey: "lastTV")
        var library = TVLibrary.load(from: defaults)
        library.rename(old, to: "客廳")
        library.remember(other)
        library.rename(other, to: "書房")
        library.remember(samsung)
        library.forget(old)
        library.save(to: defaults)
        XCTAssertNil(defaults.data(forKey: "lastTV"))
        library = TVLibrary.load(from: defaults)
        XCTAssertEqual(library.known, [samsung, other])
        XCTAssertEqual(library.name(old), old.name)
        XCTAssertEqual(library.name(other), "書房")
        XCTAssertEqual(library.shareTargets.known, [other])
        XCTAssertNil(library.preferred(nearby: [old]))
        XCTAssertEqual(library.available([old]), [old])
        library.forget(samsung)
        library.forget(other)
        library.save(to: defaults)
        XCTAssertTrue(TVLibrary.load(from: defaults).known.isEmpty)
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
        XCTAssertEqual(library.choices(nearby: [changed], connected: nil).map(\.status), [.paired])
        library.remember(other)
        XCTAssertEqual(library.preferred(nearby: [changed]), candidate)
        XCTAssertEqual(library.preferred(nearby: [changed, other]), other)
        let third = Television(id: "third.local.", name: "TV", host: "third.local.", port: 6466)
        XCTAssertNil(library.preferred(nearby: [third]))
    }

    func testRecoveryRespectsCurrentSelectionAndPinnedRoom() {
        let first = Television(id: "old.local.", name: "Den", host: "old.local.", port: 6466)
        let last = Television(id: "samsung:one", name: "TV", host: "192.168.1.1", port: 8002)
        let moved = Television(id: last.id, name: last.name, host: "192.168.1.8", port: last.port)
        var library = TVLibrary()
        library.remember(first)
        library.remember(last)
        XCTAssertNil(library.recovery(for: last, nearby: [first], allowSwitch: false))
        XCTAssertEqual(library.recovery(for: last, nearby: [first], allowSwitch: true), first)
        XCTAssertNil(library.recovery(for: last, nearby: [first, last], allowSwitch: true))
        XCTAssertEqual(library.recovery(for: last, nearby: [first, moved], allowSwitch: false), moved)
        library.forget(last)
        XCTAssertNil(library.recovery(for: last, nearby: [first, moved], allowSwitch: true))

        let changed = Television(id: first.id, name: "Renamed", host: first.host, port: 6467)
        XCTAssertEqual(library.recovery(for: first, nearby: [changed], allowSwitch: false), changed)
    }

    func testShareStartsOnAReachableTVWithoutLeavingAPresentOne() {
        func tv(_ name: String, _ host: String) -> Television {
            Television(id: host, name: name, host: host, port: 6466)
        }
        let home = tv("Home", "home.local."), office = tv("Office", "office.local."), typed = tv("Typed", "10.0.0.9")
        var library = TVLibrary()
        library.remember(office)
        library.remember(home)
        XCTAssertEqual(library.shareTarget(for: home, nearby: [office]), office)
        XCTAssertEqual(library.shareTarget(for: home, nearby: [office, home]), home)
        XCTAssertEqual(library.shareTarget(for: home, nearby: [tv("Guest", "guest.local.")]), home)
        XCTAssertEqual(library.shareTarget(for: home, nearby: []), home)
        // Same TV after its Bonjour host changed. It is present, so keep it and use the new address.
        let moved = tv("Home", "home-2.local.")
        XCTAssertEqual(library.shareTarget(for: home, nearby: [office, moved]), home)
        XCTAssertEqual(library.endpoint(for: home, nearby: [office, moved]).host, moved.host)
        library.remember(typed)
        XCTAssertEqual(library.shareTarget(for: typed, nearby: [office]), typed)
    }

    func testShortcutsFollowReportedUsePerTV() {
        var usage = AppUsage()
        let prime = "com.amazon.amazonvideo.livingroom"
        XCTAssertEqual(usage.shortcuts(for: "a").map(\.name), ["YouTube", "NETFLIX"])
        XCTAssertFalse(usage.opened(nil, on: "a"))
        XCTAssertTrue(usage.opened(AppShortcut.netflix.package, on: "a"))
        // Each reconnect reports the same app again. That isn't another use.
        for _ in 0..<5 { XCTAssertFalse(usage.opened(AppShortcut.netflix.package, on: "a")) }
        for _ in 0..<2 {
            XCTAssertTrue(usage.opened(prime, on: "a"))
            XCTAssertTrue(usage.opened("com.google.android.apps.tv.launcherx", on: "a"))
        }
        XCTAssertEqual(usage.shortcuts(for: "a").map(\.name), ["Prime Video", "NETFLIX", "YouTube"])
        XCTAssertEqual(usage.shortcuts(for: "b").map(\.name), ["YouTube", "NETFLIX"])
        usage.forget("a")
        XCTAssertEqual(usage.shortcuts(for: "a").map(\.name), ["YouTube", "NETFLIX"])
    }

    func testUsageLogKeepsSevenDaysOnlyWhileEnabled() throws {
        let suite = "usage-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let clock = ContinuousClock.now, today = Date.now
        var usage = UsageLog()
        usage.count(.requested(.ok, .tap))
        XCTAssertEqual(usage.summary(), "尚無紀錄")

        // Turned on during a connection attempt, the log still knows its start.
        usage.count(.connecting, at: clock)
        usage.enable(true)
        usage.count(.connected, at: clock + .seconds(2))
        usage.count(.requested(.up, .longStart))
        usage.count(.requested(.up, .longEnd))
        usage.count(.connectionError)
        usage.count(.disconnected)
        usage.count(.connecting, at: clock)
        usage.count(.connectionError)
        usage.count(.disconnected)
        // The time a person takes to pair is not connection time.
        usage.count(.connecting, at: clock)
        usage.count(.pairing)
        usage.count(.connected, at: clock + .seconds(90))
        usage.count(.disconnected)
        // Giving up, or a retry that replaces an attempt, ends without an error.
        usage.count(.connecting, at: clock)
        usage.count(.disconnected)
        // The TV's startup is not connection time either.
        usage.count(.connecting, at: clock)
        usage.count(.connected, power: true, at: clock + .seconds(14))
        let text = usage.summary()
        for line in ["未連上就取消或重試 1 次", "Sony 開關機時重新連上 1 次",
                     "成功 2 次，平均 2.0 秒，最久 2.0 秒", "失敗 1 次（含自動重試）", "使用中斷線 1 次（含電視關機）", "上：1"] {
            XCTAssertTrue(text.contains(line), text)
        }

        usage.save(to: defaults)
        XCTAssertEqual(UsageLog.load(from: defaults).summary(), text)
        let calendar = Calendar.current
        XCTAssertEqual(usage.summary(on: try XCTUnwrap(calendar.date(byAdding: .day, value: 6, to: today))), text)
        XCTAssertEqual(usage.summary(on: try XCTUnwrap(calendar.date(byAdding: .day, value: 7, to: today))), "尚無紀錄")
        usage.enable(false)
        usage.save(to: defaults)
        XCTAssertFalse(UsageLog.load(from: defaults).enabled)
        usage.enable(true)
        XCTAssertEqual(usage.summary(), "尚無紀錄")
    }

    // Reinstalling the app clears the preferences but may leave the Keychain grant behind.
    @MainActor
    func testQuickGrantWithoutConsentSendsNothingAndIsRemoved() async throws {
        let tv = Television(id: "test-" + UUID().uuidString, name: "TV", host: "127.0.0.1", port: 9)
        let consent = QuickAccess.allowed
        defer {
            QuickAccess.allowed = consent
            try? QuickAccess.stop()
            try? LocalCredential.remove(service: RemoteIdentity.service, id: tv.id)
        }
        var identity = try RemoteIdentity.generate()
        identity.pinnedServer = identity.certificate
        try identity.save(tv.id)
        QuickAccess.allowed = [tv.id]
        try QuickAccess.arm(tv)
        XCTAssertEqual(QuickAccess.currentTV(), tv.id)

        QuickAccess.allowed = []
        do {
            try await QuickAccess.perform(.pause, token: nil)
            XCTFail("A press needs consent")
        } catch {
            XCTAssertEqual(error.localizedDescription,
                           String(format: String(localized: "enable_lock"), Brand.name), "Refuse before connecting")
        }
        QuickAccess.allowed = [tv.id]
        XCTAssertNil(QuickAccess.currentTV(), "The leftover grant must be gone, not just hidden")
    }

    @MainActor
    func testQuickGrantCoversSamsungCardOnly() async throws {
        let tv = Television(id: "samsung:" + UUID().uuidString, name: "TV", host: "127.0.0.1", port: 8002)
        let consent = QuickAccess.allowed
        defer {
            QuickAccess.allowed = consent
            try? QuickAccess.stop()
            try? LocalCredential.remove(service: SamsungGrant.service, id: tv.id)
        }
        QuickAccess.allowed = [tv.id]
        XCTAssertThrowsError(try QuickAccess.arm(tv), "Needs a TV that already said Allow")
        try LocalCredential.write(SamsungGrant(certificate: Data([1]), token: "12345678"),
                                  service: SamsungGrant.service, id: tv.id)
        try QuickAccess.arm(tv)
        XCTAssertEqual(QuickAccess.currentTV(), tv.id)
        // Control Center buttons carry no card token. They aren't offered for Samsung.
        do {
            try await QuickAccess.perform(.pause, token: nil)
            XCTFail("A Control Center press must not reach a Samsung TV")
        } catch {
            XCTAssertEqual(error.localizedDescription, RemoteError.unsupported.localizedDescription)
        }
        let library = PairedDevices()
        library.allowQuick(tv)
        library.refreshQuick()
        try library.forget(tv)
        XCTAssertNil(QuickAccess.currentTV(), "Forgetting the TV must end its Lock Screen access")
        XCTAssertFalse(QuickAccess.allowed.contains(tv.id))
    }

    // Build 43 stored the Google identity directly. An update must not break its Control Center buttons.
    @MainActor
    func testQuickGrantFromBuild43StillWorks() throws {
        struct Build43: Encodable {
            let tv: Television
            let identity: RemoteIdentity
            let token = "card"
        }
        struct Stored: Decodable { let token: String }
        let tv = Television(id: "test-" + UUID().uuidString, name: "TV", host: "127.0.0.1", port: 9)
        let consent = QuickAccess.allowed
        defer {
            QuickAccess.allowed = consent
            try? QuickAccess.stop()
            try? LocalCredential.remove(service: RemoteIdentity.service, id: tv.id)
        }
        var identity = try RemoteIdentity.generate()
        identity.pinnedServer = identity.certificate
        try identity.save(tv.id)
        try LocalCredential.write(Build43(tv: tv, identity: identity), service: "TVRemote.quick", id: "active")
        QuickAccess.allowed = [tv.id]
        XCTAssertEqual(QuickAccess.currentTV(), tv.id)
        // The card token survives only if the stored identity was read and matches.
        try QuickAccess.arm(tv)
        XCTAssertEqual(try LocalCredential.read(Stored.self, service: "TVRemote.quick", id: "active")?.token, "card")
    }

    @MainActor
    func testQuickPressesKeepOrderAndDropTheRestAfterAFailure() async throws {
        let queue = PressQueue()
        var sent: [Int] = [], idle = 0
        func press(_ n: Int, fails: Bool = false) -> Task<Void, Error> {
            Task { @MainActor in
                try await queue.run {
                    try await Task.sleep(for: .milliseconds(20))
                    if fails { throw RemoteError.unsupported }
                    sent.append(n)
                } idle: { idle += 1 }
            }
        }
        let good = (1...PressQueue.limit).map { press($0) }
        for task in good { try await task.value }
        XCTAssertEqual(sent, Array(1...PressQueue.limit))
        XCTAssertEqual(idle, 1)

        let failed = [press(7, fails: true), press(8), press(9)]
        for task in failed {
            if case .success = await task.result { XCTFail("A press behind a failure must not be sent late") }
        }
        XCTAssertEqual(sent.count, PressQueue.limit)
        // The next press starts clean.
        try await press(10).value
        XCTAssertEqual(sent.last, 10)
        XCTAssertEqual(idle, 3)

        let burst = (0...PressQueue.limit).map { press(20 + $0) }
        for task in burst.dropLast() { try await task.value }
        if case .success = await burst.last!.result { XCTFail("The queue must stay bounded") }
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

extension ContextTests {
    func testOnlyAnExplicitPowerReportChangesStandby() throws {
        var session = ControlSession()
        let sleep = try Message(Wire.bytes(40, Data()))
        _ = try session.receive(Message(Wire.bytes(1, Wire.number(1, 2))))
        _ = try session.receive(sleep)
        XCTAssertTrue(session.started)
        XCTAssertNil(session.powerOn)
        _ = try session.receive(Message(Wire.bytes(1, Wire.number(1, 34))))
        for (data, expected) in [(Wire.number(1, 1), true), (Data(), false),
                                 (Wire.number(1, 0), false), (Wire.number(1, 1), true)] {
            _ = try session.receive(Message(Wire.bytes(40, data)))
            XCTAssertEqual(session.powerOn, expected)
            XCTAssertTrue(session.started)
        }
        for unknown in [Wire.number(1, 4), Wire.bytes(1, Data()), Wire.number(2, 1)] {
            _ = try session.receive(Message(Wire.bytes(40, unknown)))
            XCTAssertNil(session.powerOn)
        }
        XCTAssertEqual(try Message(TVKey.wake.packet).child(10)?.numbers[1], 224)
    }

    func testOnlyAnIdentifiedSleepingBraviaUsesThePowerKeyToWake() throws {
        let model = "BRAVIA 4K 2015"
        for (vendor, product, key) in [("Sony", model, TVKey.power), ("Sony Corporation", model, .power),
                                        ("Sony", "", .wake), ("Sony", "BRAVIA", .wake),
                                        ("", model, .wake), ("Other", model, .wake)] {
            var session = ControlSession()
            let device = Wire.string(1, product) + Wire.string(2, vendor)
            let config = Wire.number(1, 34) + Wire.bytes(2, device)
            _ = try session.receive(Message(Wire.bytes(1, config)))
            XCTAssertNil(session.powerKeyAfterConnect(turnOn: true))
            _ = try session.receive(Message(Wire.bytes(40, Data())))
            XCTAssertEqual(session.powerKeyAfterConnect(turnOn: true), key)
            XCTAssertNil(session.powerKeyAfterConnect(turnOn: false))
            for value in [1, 7] {
                _ = try session.receive(Message(Wire.bytes(40, Wire.number(1, value))))
                XCTAssertNil(session.powerKeyAfterConnect(turnOn: true))
                XCTAssertEqual(session.powerKeyAfterConnect(turnOn: false), value == 1 ? .power : nil)
            }
        }
    }

    func testSonyWakeNeedsOneInterfaceOnThePinnedPeer() throws {
        let ip = Data([192, 168, 1, 42])
        let v6 = Data([0xfe, 0x80, 0, 0, 0, 0, 0, 0, 2, 0x11, 0x22, 0xff, 0xfe, 0x33, 0x44, 0x55])
        let peer = NWEndpoint.Host("192.168.1.42")
        let target = try XCTUnwrap(SonyWake.Endpoint(peer: peer, addresses: [ip, v6]))
        XCTAssertEqual(target.mac, Data([0, 0x11, 0x22, 0x33, 0x44, 0x55]))
        XCTAssertEqual(target.host, "192.168.1.42")
        let link = NWEndpoint.Host("fe80::211:22ff:fe33:4455")
        XCTAssertEqual(SonyWake.Endpoint(peer: link, addresses: [v6, ip]), target)
        let record = SonyWake(endpoint: target, pin: Data([1]))
        XCTAssertTrue(record.matches(Data([1])))
        XCTAssertFalse(record.matches(Data([2])))
        let other = Data([192, 168, 1, 99])
        for addresses: Set<Data> in [[ip], [v6], [other, v6], [ip, v6, other], [ip, v6, v6.dropLast() + Data([3])]] {
            XCTAssertNil(SonyWake.Endpoint(peer: peer, addresses: addresses))
        }
        // Exhaust all possible first octets. Only unicast universal EUI-64 values are eligible.
        for byte in UInt8.min...UInt8.max {
            var variant = v6
            variant[8] = byte
            let result = SonyWake.Endpoint(peer: peer, addresses: [ip, variant])
            if byte % 4 == 2 { XCTAssertEqual(result?.mac.first, byte - 2) }
            else { XCTAssertNil(result) }
        }
        for offset in Array(0...7) + [11, 12] {
            var invalid = v6
            invalid[offset] ^= 1
            XCTAssertNil(SonyWake.Endpoint(peer: peer, addresses: [ip, invalid]))
        }
        var otherSession = ControlSession()
        for name in ["Sony", "Other"] {
            let config = Wire.number(1, 34) + Wire.bytes(2, Wire.string(2, name))
            _ = try otherSession.receive(Message(Wire.bytes(1, config)))
            XCTAssertEqual(otherSession.sony, name == "Sony")
        }
    }

    func testSamsungPowerAndWakeTarget() throws {
        let mac = "02:10:20:30:40:50"
        func report(_ status: String, wired: Bool = false) throws -> SamsungDevice {
            let data = try JSONSerialization.data(withJSONObject: [
                "device": ["OS": "Tizen", "duid": UUID().uuidString, "TokenAuthSupport": "true",
                           "networkType": wired ? "wired" : "wireless", "wifiMac": mac, "PowerState": status],
                "isSupport": #"{"remote_available":true,"remote_fourDirections":true}"#
            ])
            return try SamsungDevice(data: data, host: "192.168.1.8", certificate: Data([1]))
        }
        XCTAssertNil(try report("unknown").powerOn)
        XCTAssertFalse(ControlSession.samsung(powerOn: nil).features.contains(.power))
        XCTAssertEqual(try report("ON").powerOn, true)
        let asleep = try report("standby")
        XCTAssertEqual(asleep.powerOn, false)
        XCTAssertNil(try report("off", wired: true).wakeAddress)
        let bytes = try XCTUnwrap(asleep.wakeAddress)
        let packet = try XCTUnwrap(SamsungSearch.wakePacket(bytes))
        XCTAssertEqual(packet, Data(repeating: 0xff, count: 6) + Data(Array(repeating: Array(bytes), count: 16).joined()))
        let other = SamsungGrant(certificate: Data([2]), token: "unused")
        XCTAssertFalse(SamsungSearch.powerReport(asleep, grant: other).canWake == true)
        for malformed in ["00:00:00:00:00:00", "ff:ff:ff:ff:ff:ff", "01:23:45:67:89:0a", "xx:xx:xx:xx:xx:xx",
                          "02:10:20:30:40:50:60", "02:10-20:30-40:50", "02:10:20:30:40:5"] {
            XCTAssertNil(SamsungDevice.mac(malformed), malformed)
        }
        let old = try JSONDecoder().decode(SamsungGrant.self, from: Data(#"{"certificate":"AQ==","token":"test"}"#.utf8))
        XCTAssertNil(old.wakeAddress)
    }

    func testSamsungIdentitySurvivesAddressChangeAndKeepsShareGoogleOnly() throws {
        let id = UUID().uuidString
        func device(_ host: String, allowsArrows: Bool) throws -> Television {
            let flags = ["remote_fourDirections": allowsArrows ? "true" : "false", "remote_available": "true"]
            let data = try JSONSerialization.data(withJSONObject: [
                "device": ["duid": "uuid:" + id, "OS": "Tizen", "name": "TV", "TokenAuthSupport": "true"],
                "isSupport": String(decoding: try JSONEncoder().encode(flags), as: UTF8.self)
            ])
            return try SamsungDevice(data: data, host: host, certificate: Data([1])).tv
        }
        let first = try device("192.168.1.8", allowsArrows: true)
        let moved = try device("10.0.0.9", allowsArrows: true)
        let google = try XCTUnwrap(Television.manual(first.host))
        XCTAssertThrowsError(try device(first.host, allowsArrows: false))
        XCTAssertNotNil(Television.samsungAddress("172.20.10.8"))
        for invalid in ["localhost", "192.168.1.1:8002", "192.168.0.1/path", "192.168.2.1@fake", "172.32.1.1", "8.8.8.8"] {
            XCTAssertNil(Television.samsungAddress(invalid))
        }
        var library = TVLibrary()
        library.remember(first)
        library.rename(first, to: "客廳")
        XCTAssertNil(library.preferred(nearby: [google]))
        XCTAssertEqual(library.preferred(nearby: [moved]), moved)
        library.remember(google)
        library.remember(moved)
        XCTAssertEqual(library.name(moved), "客廳")
        XCTAssertEqual(library.shareTargets.known, [google])
        XCTAssertEqual(library.shareTargets.name(first), first.name)
    }

    func testSamsungConsentRequiresExplicitAuthorizationAndSafeToken() throws {
        func event(_ s: String) throws -> SamsungProtocol.Event {
            try JSONDecoder().decode(SamsungProtocol.Event.self, from: Data(s.utf8))
        }
        let notice = try event(#"{"event":"ms.channel.clientConnect","data":"client"}"#)
        XCTAssertNil(try notice.authorizedToken(previous: nil))
        let denied = try event(#"{"event":"ms.channel.unauthorized"}"#)
        XCTAssertThrowsError(try denied.authorizedToken(previous: "555"))
        let empty = try event(#"{"event":"ms.channel.connect","data":{}}"#)
        XCTAssertThrowsError(try empty.authorizedToken(previous: nil))
        XCTAssertEqual(try empty.authorizedToken(previous: "555"), "555")
        let grant = try event(#"{"event":"ms.channel.connect","data":{"token":"01234"}}"#)
        XCTAssertEqual(try grant.authorizedToken(previous: nil), "01234")
        let invalid = try event(#"{"event":"ms.channel.connect","data":{"token":"1&name=x"}}"#)
        XCTAssertThrowsError(try invalid.authorizedToken(previous: nil))
    }

    func testSamsungStatusRejectsUnusableAudioReports() throws {
        let other = "<stateVariable><name>Brightness</name><allowedValueRange><minimum>0</minimum><maximum>100</maximum></allowedValueRange></stateVariable>"
        let volume = "<stateVariable><name>Volume</name><allowedValueRange><minimum>0</minimum><maximum>25</maximum></allowedValueRange></stateVariable>"
        let scpd = "<scpd><serviceStateTable>\(volume)\(other)</serviceStateTable></scpd>"
        XCTAssertEqual(SamsungXML(Data(scpd.utf8))?.volumeMaximum, 25)
        XCTAssertNil(SamsungXML(Data(scpd.replacingOccurrences(of: volume, with: "").utf8))?.volumeMaximum)
        let invalid = "<Envelope><Body><GetVolumeResponse><CurrentVolume>26</CurrentVolume></GetVolumeResponse><GetMuteResponse><CurrentMute>2</CurrentMute></GetMuteResponse></Body></Envelope>"
        let parsed = try XCTUnwrap(SamsungXML(Data(invalid.utf8)))
        XCTAssertNil(parsed.level(maximum: 25))
        XCTAssertNil(parsed.level(maximum: nil))
        XCTAssertNil(parsed.muted)
    }

    func testSamsungYouTubeRequiresCurrentScreenAndBoundedXML() {
        let xml = "<service><name>YouTube</name><state>running</state><additionalData><screenId>fixture-A_0</screenId></additionalData></service>"
        func screen(_ text: String) -> String? { SamsungXML(Data(text.utf8))?.screen }
        XCTAssertEqual(screen(xml), "fixture-A_0")
        for (field, replacement) in [("YouTube", "Other"), ("running", "stopped"), ("running", "hidden"),
                                     ("fixture-A_0", ""), ("fixture-A_0", "a,b"), ("fixture-A_0", String(repeating: "S", count: 257))] {
            XCTAssertNil(screen(xml.replacingOccurrences(of: field, with: replacement)))
        }
        XCTAssertNil(screen(String(xml.dropLast())))
        XCTAssertNil(screen("<!DOCTYPE service>" + xml))
        XCTAssertNil(screen(xml + String(repeating: " ", count: 65536)))
        XCTAssertNil(screen(xml.replacingOccurrences(of: "</service>", with: "<state>running</state></service>")))
    }

    func testYouTubeKidsRequiresOneMatchingScreen() throws {
        func list(_ clients: [(String, String)]) throws -> String {
            let rows = clients.map { ["type": $0.0, "deviceInfo": $0.1] }
            return String(decoding: try JSONSerialization.data(withJSONObject: rows), as: UTF8.self)
        }
        let kids = #"{"clientName":"TVHTML5_FOR_KIDS"}"#
        let regular = #"{"clientName":"TVHTML5"}"#
        let screen = "LOUNGE_SCREEN"
        XCTAssertTrue(YouTubeLounge.isKidsScreen(try list([(screen, kids), ("REMOTE_CONTROL", regular)])))
        XCTAssertFalse(YouTubeLounge.isKidsScreen(try list([(screen, regular), ("REMOTE_CONTROL", kids)])))
        XCTAssertFalse(YouTubeLounge.isKidsScreen(try list([(screen, kids), (screen, regular)])))
        XCTAssertFalse(YouTubeLounge.isKidsScreen(try list([(screen, "{")])))
        XCTAssertFalse(YouTubeLounge.isKidsScreen(nil))
    }

    func testSamsungDirectionalPressAndRelease() throws {
        for (action, cmd) in [(TVKey.Action.longStart, "Press"), (.longEnd, "Release"), (.tap, "Click")] {
            let wire = try XCTUnwrap(SamsungProtocol.key(.right, action: action))
            let object = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(wire.utf8)) as? [String: Any])
            let params = try XCTUnwrap(object["params"] as? [String: String])
            XCTAssertEqual(object["method"] as? String, "ms.remote.control")
            XCTAssertEqual(params["Cmd"], cmd)
            XCTAssertEqual(params["DataOfCmd"], "KEY_RIGHT")
        }
        XCTAssertNil(SamsungProtocol.key(.playPause, action: .tap))
        XCTAssertTrue(ControlSession.samsung(powerOn: true).features.contains(.power))
        XCTAssertTrue(SamsungProtocol.key(.power, action: .tap)?.contains("KEY_POWER") == true)
        XCTAssertNil(SamsungProtocol.key(.power, action: .longStart))
        XCTAssertNil(SamsungProtocol.key(.power, action: .longEnd))
    }
}

extension ContextTests {
    func testSamsungSearchStaysOnSmallDirectPrivateNetworks() throws {
        let hotspot = try XCTUnwrap(SamsungSearch.LAN(local: 0xac140a01, mask: 0xfffffff0, index: 9))
        XCTAssertEqual(hotspot.peers, Array(0xac140a02...0xac140a0e))
        let wifi = try XCTUnwrap(SamsungSearch.LAN(local: 0xc0a80151, mask: 0xffffff00, index: 7))
        XCTAssertTrue(hotspot.allowsDirectLookup)
        XCTAssertFalse(wifi.allowsDirectLookup)
        let larger = try XCTUnwrap(SamsungSearch.LAN(local: 0xc0a80101, mask: 0xffffffe0, index: 9))
        XCTAssertFalse(larger.allowsDirectLookup)
        XCTAssertEqual(wifi.peers.count, 253)
        XCTAssertFalse(wifi.peers.contains(wifi.local))
        XCTAssertNil(SamsungSearch.LAN(local: 0x0a000008, mask: 0xffff0000, index: 7))
        XCTAssertNil(SamsungSearch.LAN(local: 0x0a000008, mask: 0xffffffaa, index: 7))
        XCTAssertNil(SamsungSearch.LAN(local: 0xac200101, mask: 0xffffff00, index: 7))
        XCTAssertNil(SamsungSearch.LAN(local: 0x7f000001, mask: 0xffffff00, index: 1))
        XCTAssertNil(SamsungSearch.LAN(local: 0x0a000008, mask: 0xffffff00, index: 0))
    }

    func testSamsungSearchMatchesOnlySamsungMediaRendererOrDIAL() {
        let sample = "HTTP/1.1 200 OK\r\nSERVER: Samsung-Linux/4.1, UPnP/1.0, Samsung_UPnP_SDK/1.0\r\nSt: urn:schemas-upnp-org:device:MediaRenderer:1\r\n\r\n"
        func matches(_ s: String) -> Bool { SamsungSearch.isSamsungResponse(Array(s.utf8)[...]) }
        XCTAssertTrue(matches(sample))
        let dial = sample.replacingOccurrences(of: "urn:schemas-upnp-org:device:MediaRenderer:1",
                                               with: "urn:dial-multiscreen-org:service:dial:1")
        XCTAssertTrue(matches(dial))
        XCTAssertFalse(matches(dial.replacingOccurrences(of: "Samsung", with: "Other")))
        XCTAssertFalse(matches(dial.replacingOccurrences(of: "dial:1", with: "dial:10")))
        XCTAssertFalse(matches(sample.replacingOccurrences(of: "200 OK", with: "404 Not Found")))
        XCTAssertFalse(matches(sample.replacingOccurrences(of: "MediaRenderer", with: "MediaServer")))
        XCTAssertFalse(matches(sample.replacingOccurrences(of: "SERVER:", with: "LOCATION:")))
        XCTAssertFalse(matches(sample.replacingOccurrences(of: "SERVER:", with: "\r\nSERVER:")))
        XCTAssertFalse(matches(sample + String(repeating: "a", count: 4096)))
    }

    func testSamsungDiscoveryMergesHintsByIDAndRejectsNonSamsung() throws {
        let discovery = Discovery()
        let first = Television(id: "samsung:one", name: "TV", host: "192.168.1.10", port: 8002)
        let second = Television(id: "samsung:two", name: "TV", host: "192.168.1.11", port: 8002)
        let moved = Television(id: first.id, name: "TV", host: "192.168.1.12", port: 8002)
        discovery.addSamsung(first)
        discovery.addSamsung(first)
        discovery.addSamsung(second)
        discovery.addSamsung(moved)
        discovery.addSamsung(try XCTUnwrap(Television.manual(first.host)))
        XCTAssertEqual(discovery.devices, [second, moved])
        discovery.stop()
        XCTAssertTrue(discovery.devices.isEmpty)
    }
}

extension ContextTests {
    @MainActor
    func testLateWatchCommandExpiresBeforeLookingUpTheTV() async throws {
        let bridge = PhoneWatchBridge(remote: Remote())
        let request = WatchCommandEnvelope(id: WatchCommandID(), selectionGeneration: UUID(), command: .mute)
        let data = try JSONEncoder().encode(request)
        var fields = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? [String: Any])
        for offset in [-69, 60, nil] as [Int?] {
            fields["sentAt"] = offset.map { Date.now.timeIntervalSinceReferenceDate + Double($0) }
            let late = try JSONSerialization.data(withJSONObject: fields)
            let (result, _) = await bridge.handle(late)
            XCTAssertEqual(result, .rejected(.expired))
        }
        // A current command is checked against the actual selection.
        let (result, _) = await bridge.handle(data)
        XCTAssertTrue(result == .rejected(.tvSessionUnavailable) || result == .rejected(.staleSelection))
    }
}
