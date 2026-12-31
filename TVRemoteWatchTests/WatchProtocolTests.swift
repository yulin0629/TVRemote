import XCTest
@testable import TVRemoteWatch

final class WatchProtocolTests: XCTestCase {
    func testCommandRoundTripDoesNotContainTVCredentialFields() throws {
        let envelope = WatchCommandEnvelope(id: WatchCommandID(), selectionGeneration: UUID(), command: .direction(.up))
        let data = try JSONEncoder().encode(envelope)
        let text = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(text.contains("host"))
        XCTAssertFalse(text.contains("privateKey"))
        XCTAssertEqual(try JSONDecoder().decode(WatchCommandEnvelope.self, from: data), envelope)
    }

    @MainActor
    func testPowerNeverWaitsBehindAnotherTap() async {
        let tv = WatchTVSnapshot(name: "客廳", status: .online,
            capabilities: WatchCapabilities(values: [.navigation, .power]), selectionGeneration: UUID())
        let transport = MockWatchTransport(reachable: true, snapshot: WatchSnapshot(tv: tv))
        let model = WatchSessionModel(transport: transport)
        model.start()
        transport.holdFirst = true
        let first = Task { await model.send(.ok) }
        let deadline = ContinuousClock.now + .seconds(2)
        while transport.requests.isEmpty && .now < deadline { await Task.yield() }
        let finish = transport.held
        transport.holdFirst = false
        let second = await model.send(.power)
        finish?(.indeterminate)
        _ = await first.value
        XCTAssertEqual(second, .rejected(.busy))
        XCTAssertEqual(transport.requests.map(\.command), [.ok])
    }

    @MainActor
    func testStandbyOnlyOffersWakeAndUnreachableNeverWakes() async {
        var tv = WatchTVSnapshot(name: "客廳", status: .offline, capabilities: WatchCapabilities(values: [.power]),
                                 selectionGeneration: UUID(), onDemand: true, powerOn: false, canWake: false)
        let transport = MockWatchTransport(reachable: true, snapshot: WatchSnapshot(tv: tv))
        let model = WatchSessionModel(transport: transport)
        model.start()
        for key in [WatchCommand.ok, .power, .wake, .volumeUp] { _ = await model.send(key) }
        XCTAssertTrue(transport.requests.isEmpty)
        tv.canWake = true
        tv.unavailable = true
        transport.storedSnapshot = WatchSnapshot(tv: tv)
        model.start()
        _ = await model.send(.wake)
        XCTAssertTrue(transport.requests.isEmpty)
        tv.unavailable = false
        transport.storedSnapshot = WatchSnapshot(tv: tv)
        model.start()
        _ = await model.send(.wake)
        _ = await model.send(.wake)
        XCTAssertEqual(transport.requests.map(\.command), [.wake])
        model.pause()
    }

    @MainActor
    func testPowerAndVolumeCannotOverlapEvenIfWristLowers() async {
        let tv = WatchTVSnapshot(name: "客廳", status: .online, capabilities: WatchCapabilities(values: [.volume, .power]),
                                 selectionGeneration: UUID(), powerOn: true)
        let transport = MockWatchTransport(reachable: true, snapshot: WatchSnapshot(tv: tv))
        let model = WatchSessionModel(transport: transport)
        model.start()
        transport.holdFirst = true
        let first = Task { await model.send(.power) }
        let deadline = ContinuousClock.now + .seconds(2)
        while transport.requests.isEmpty && .now < deadline { await Task.yield() }
        let finish = transport.held
        model.pause()
        model.start()
        let second = await model.send(.volumeUp)
        finish?(.indeterminate)
        _ = await first.value
        XCTAssertEqual(second, .rejected(.busy))
        XCTAssertEqual(transport.requests.map(\.command), [.power])
        model.pause()
    }

    func testDeliveryStatesRoundTrip() throws {
        for result in [WatchDelivery.delivered, .offline, .indeterminate, .rejected(.staleSelection)] {
            XCTAssertEqual(try JSONDecoder().decode(WatchDelivery.self, from: JSONEncoder().encode(result)), result)
        }
    }

    @MainActor
    func testWatchSessionReportsOfflineWithoutSendingACommand() async {
        let transport = MockWatchTransport(reachable: false)
        let model = WatchSessionModel(transport: transport)
        model.start()
        let result = await model.send(.ok)
        XCTAssertEqual(result, .offline)
        XCTAssertEqual(model.delivery, .offline)
        XCTAssertTrue(transport.requests.isEmpty)
    }

    @MainActor
    func testReachablePhoneWithoutASelectedTVDoesNotReceiveCommands() async {
        let transport = MockWatchTransport(reachable: true)
        let model = WatchSessionModel(transport: transport)
        model.start()
        let result = await model.send(.ok)
        XCTAssertEqual(result, .rejected(.tvSessionUnavailable))
        XCTAssertTrue(transport.requests.isEmpty)
    }

    @MainActor
    func testOnlyExplicitStandbyAllowsVolumeAfterPhoneSuspends() async {
        var tv = WatchTVSnapshot(name: "電視", status: .offline,
            capabilities: WatchCapabilities(values: [.volume]), selectionGeneration: UUID())
        let transport = MockWatchTransport(reachable: true, snapshot: WatchSnapshot(tv: tv))
        let model = WatchSessionModel(transport: transport)
        model.start()
        _ = await model.send(.volumeDown)
        XCTAssertTrue(transport.requests.isEmpty)
        tv.onDemand = true
        transport.storedSnapshot = WatchSnapshot(tv: tv)
        model.start()
        _ = await model.send(.volumeDown)
        XCTAssertEqual(transport.requests.map(\.command), [.volumeDown])
        tv.onDemand = nil
        transport.storedSnapshot = WatchSnapshot(tv: tv)
        model.start()
        _ = await model.send(.volumeUp)
        XCTAssertEqual(transport.requests.count, 1)
    }

    @MainActor
    func testVolumeDoesNotWaitForAPreviousReply() async {
        let tv = WatchTVSnapshot(name: "電視", status: .online, capabilities: WatchCapabilities(values: [.navigation, .volume]),
                                 selectionGeneration: UUID())
        let transport = MockWatchTransport(reachable: true, snapshot: WatchSnapshot(tv: tv))
        let model = WatchSessionModel(transport: transport)
        model.start()
        transport.holdFirst = true
        let first = Task { await model.send(.ok) }
        let timeout = ContinuousClock.now + .seconds(2)
        while transport.requests.isEmpty && .now < timeout { await Task.yield() }
        guard transport.held != nil else { return XCTFail("Missing initial request") }
        _ = await model.send(.volumeDown)
        XCTAssertEqual(transport.requests.map(\.command), [.ok, .volumeDown])
        transport.held?(.rejected(.staleSelection))
        _ = await first.value
        XCTAssertEqual(model.delivery, .delivered)
        XCTAssertFalse(model.busy)
    }

    @MainActor
    func testRetryRefreshesTVWithoutReplayingAStaleCommand() async {
        let generation = UUID()
        let transport = MockWatchTransport(reachable: true, reply: .rejected(.staleSelection))
        let model = WatchSessionModel(transport: transport)
        model.start()
        transport.storedSnapshot = WatchSnapshot(tv: WatchTVSnapshot(
            name: "電視", status: .online, capabilities: WatchCapabilities(values: [.navigation]),
            selectionGeneration: generation
        ))
        model.start()
        XCTAssertEqual(model.snapshot.tv?.selectionGeneration, generation)
        transport.storedSnapshot = WatchSnapshot(tv: nil)
        let result = await model.send(.ok)
        XCTAssertEqual(result, .rejected(.staleSelection))
        XCTAssertNil(model.snapshot.tv)
        XCTAssertEqual(transport.requests.count, 1)
    }

    @MainActor
    func testWatchSessionSendsOnlyTheSelectedGeneration() async {
        let generation = UUID()
        let transport = MockWatchTransport(
            reachable: true,
            snapshot: WatchSnapshot(tv: WatchTVSnapshot(
                name: "測試電視",
                status: .online,
                capabilities: WatchCapabilities(values: [.navigation, .playback]),
                selectionGeneration: generation
            )),
            reply: .indeterminate
        )
        let model = WatchSessionModel(transport: transport)
        model.start()
        XCTAssertTrue(model.phoneReachable)
        _ = await model.send(.direction(.right))
        XCTAssertEqual(transport.requests.count, 1)
        XCTAssertEqual(transport.requests.first?.selectionGeneration, generation)
        XCTAssertEqual(transport.requests.first?.command, .direction(.right))
    }
}

@MainActor
private final class MockWatchTransport: WatchSessionTransport {
    let isReachable: Bool
    var storedSnapshot: WatchSnapshot?
    let reply: WatchDelivery
    private(set) var requests = [WatchCommandEnvelope]()
    var holdFirst = false
    var held: (@MainActor @Sendable (WatchDelivery) -> Void)?
    private var observer: ((WatchSnapshot) -> Void)?

    init(reachable: Bool, snapshot: WatchSnapshot? = nil, reply: WatchDelivery = .delivered) {
        isReachable = reachable
        storedSnapshot = snapshot
        self.reply = reply
    }

    func activate() {}
    func refresh() { observer?(storedSnapshot ?? WatchSnapshot(tv: nil)) }
    func snapshot() -> WatchSnapshot? { storedSnapshot }
    func observe(_ handler: @escaping (WatchSnapshot) -> Void) { observer = handler }
    func request(_ envelope: WatchCommandEnvelope, completion: @escaping @MainActor @Sendable (WatchDelivery) -> Void) {
        requests.append(envelope)
        if holdFirst && requests.count == 1 { held = completion } else { completion(reply) }
    }
}
