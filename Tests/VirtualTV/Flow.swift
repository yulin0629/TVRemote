import XCTest

final class Routing: XCTestCase {
    @MainActor func testLifecycle() async throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        func item(_ id: String) -> XCUIElement {
            let element = app.descendants(matching: .any)[id].firstMatch
            XCTAssertTrue(element.waitForExistence(timeout: 8), id)
            return element
        }
        func check(_ challenges: Int, _ controls: Int, keys: [String] = []) async throws {
            let sessions = try await read("sessions")
            let events = try await read("events")
            XCTAssertEqual(try JSONDecoder().decode([String: Int].self, from: sessions),
                           ["challenges": challenges, "controls": controls])
            XCTAssertEqual(try JSONDecoder().decode([String].self, from: events), keys)
        }
        func foreground() {
            XCUIDevice.shared.press(.home)
            XCTAssertTrue(app.wait(for: .runningBackground, timeout: 8))
            app.activate()
        }
        func ready() async {
            let enabled = NSPredicate(format: "enabled == true")
            await fulfillment(of: [XCTNSPredicateExpectation(predicate: enabled, object: item("dpad-23"))],
                              timeout: 10)
            XCTAssertTrue(item("devices").label.contains("Google Test"))
        }

        app.launch()
        XCTAssertFalse(item("dpad-23").isEnabled)
        item("devices").tap()
        item("tv-Google Test").tap()
        let input = item("code")
        let code = String(decoding: try await read("challenge"), as: UTF8.self)
        XCTAssertEqual(code.count, 6)
        input.tap()
        input.typeText((code.first == "0" ? "1" : "0") + String(code.dropFirst()))
        item("確認配對").tap()
        XCTAssertTrue(item("配對碼不符，請核對電視上的 6 碼。").exists)
        try await check(1, 0)
        item("取消連線").tap()
        item("關閉").tap()
        foreground()
        XCTAssertFalse(item("dpad-23").isEnabled)
        try await check(1, 0)

        item("devices").tap()
        item("tv-Google Test").tap()
        let retry = item("code")
        let fresh = String(decoding: try await read("challenge"), as: UTF8.self)
        XCTAssertEqual(fresh.count, 6)
        retry.tap()
        retry.typeText(fresh)
        item("確認配對").tap()
        await ready()
        try await check(2, 1)
        foreground()
        await ready()
        try await check(2, 2)
        app.terminate()
        app.launch()
        await ready()
        try await check(2, 3)
        item("dpad-23").tap()
        item("devices").tap()
        item("管理Google Test").tap()
        item("中斷連線").tap()
        item("關閉").tap()
        foreground()
        try await Task.sleep(for: .milliseconds(1500))
        XCTAssertFalse(item("dpad-23").isEnabled)
        try await check(2, 3, keys: ["Google 23 3"])
    }

    @MainActor func testPadAfterSwitch() async throws {
        continueAfterFailure = false
        let app = XCUIApplication()
        func element(_ id: String) -> XCUIElement {
            let item = app.descendants(matching: .any)[id].firstMatch
            XCTAssertTrue(item.exists || item.waitForExistence(timeout: 10), id)
            return item
        }
        func select(_ name: String) {
            element("devices").tap()
            element("tv-" + name).tap()
        }
        func ready(_ name: String) async {
            let ok = element("dpad-23")
            if !ok.isEnabled {
                let enabled = NSPredicate(format: "enabled == true")
                await fulfillment(of: [XCTNSPredicateExpectation(predicate: enabled, object: ok)], timeout: 10)
            }
            XCTAssertTrue(element("devices").label.contains(name))
        }
        var expected = [String]()
        func events() async throws -> [String] {
            let data = try await read("events")
            return try JSONDecoder().decode([String].self, from: data)
        }
        func check() async throws {
            let actual = try await events()
            XCTAssertEqual(actual, expected, "DELIVERY expected=\(expected) received=\(actual)")
        }

        // The repeat count depends on device speed. Require a nonempty prefix
        // of taps in the right direction and an exact ending for edge holds.
        func movement(_ label: String, tap: String, minimum: Int = 1, ending: [String] = []) async throws {
            let all = try await events()
            let delta = Array(all.dropFirst(expected.count))
            let taps = delta.prefix { $0 == tap }
            XCTAssertTrue(all.starts(with: expected) && taps.count >= minimum &&
                          Array(delta.dropFirst(taps.count)) == ending,
                          "\(label) expected \(tap) x\(minimum)+ then \(ending), received \(delta)")
            expected = all
        }
        func drag(_ dx: CGFloat, _ dy: CGFloat, hold: TimeInterval = 0) {
            let ok = element("dpad-23")
            let center = ok.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let radius = element("dpad-22").frame.midX - ok.frame.midX
            let end = center.withOffset(CGVector(dx: dx * radius, dy: dy * radius))
            center.press(forDuration: 0.05, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: hold)
        }

        app.launch()
        select("Google Test")
        let input = element("code")
        let code = String(decoding: try await read("challenge"), as: UTF8.self)
        XCTAssertEqual(code.count, 6)
        input.tap()
        input.typeText(code)
        element("確認配對").tap()
        XCTAssertTrue(input.waitForNonExistence(timeout: 8))
        await ready("Google Test")

        let samsung = ("Samsung Test", "Samsung Click KEY_ENTER")
        let google = ("Google Test", "Google 23 3")
        for (index, target) in [samsung, google, samsung].enumerated() {
            let (name, key) = target
            select(name)
            await ready(name)
            if index > 0 {
                // Observe queued input before tapping OK, which itself cancels drift.
                try await Task.sleep(for: .milliseconds(550))
                try await movement("SWITCH", tap: index == 1 ? "Samsung Click KEY_RIGHT" : "Google 22 3")
            }
            try await check()
            element("dpad-23").tap()
            expected.append(key)
            try await Task.sleep(for: .seconds(1))
            try await check()
            guard index < 2 else { break }

            let started = ContinuousClock.now
            let directions = [(19, "UP"), (20, "DOWN"), (21, "LEFT"), (22, "RIGHT")]
            func tap(_ id: Int, _ direction: String) -> String {
                index == 0 ? "Samsung Click KEY_\(direction)" : "Google \(id) 3"
            }
            for (id, direction) in directions {
                element("dpad-\(id)").tap()
                expected.append(tap(id, direction))
                try await check()
            }
            element("dpad-21").press(forDuration: 0.95)
            try await movement("REPEAT", tap: tap(21, "LEFT"), minimum: 2)

            drag(0, -0.9)
            try await Task.sleep(for: .milliseconds(550))
            try await movement("SWIPE", tap: tap(19, "UP"))

            drag(0, 1.25, hold: 0.85)
            let ending = index == 0 ? ["Samsung Press KEY_DOWN", "Samsung Release KEY_DOWN"]
                                    : ["Google 20 1", "Google 20 2"]
            try await movement("EDGE", tap: tap(20, "DOWN"), ending: ending)
            drag(1, 0)
            print("PAD \(name) \(started.duration(to: .now))")
        }
        app.terminate()
        try await check()
    }
}

private func read(_ path: String) async throws -> Data {
    let url = URL(string: "http://127.0.0.1:18217/" + path)!
    let (data, _) = try await URLSession.shared.data(from: url)
    return data
}
