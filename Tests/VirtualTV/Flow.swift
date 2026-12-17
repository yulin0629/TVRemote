import XCTest

final class Routing: XCTestCase {
    @MainActor func testOKAfterSwitch() async throws {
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
        func check(_ expected: [String]) async throws {
            let data = try await read("events")
            let actual = try JSONDecoder().decode([String].self, from: data)
            XCTAssertEqual(actual, expected, "DELIVERY expected=\(expected) received=\(actual)")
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

        var expected = [String]()
        let samsung = ("Samsung Test", "Samsung Click KEY_ENTER")
        let google = ("Google Test", "Google 23 3")
        for (name, key) in [samsung, google, samsung] {
            select(name)
            await ready(name)
            try await check(expected)
            element("dpad-23").tap()
            expected.append(key)
            try await Task.sleep(for: .seconds(1))
            try await check(expected)
        }
        app.terminate()
        try await check(expected)
    }
}

private func read(_ path: String) async throws -> Data {
    let url = URL(string: "http://127.0.0.1:18217/" + path)!
    let (data, _) = try await URLSession.shared.data(from: url)
    return data
}
