import XCTest

final class Routing: XCTestCase {
    @MainActor private lazy var app: XCUIApplication = {
        let app = XCUIApplication()
        app.launchArguments = ["-AppleLanguages", "(zh-Hant)", "-AppleLocale", "zh_TW"]
        return app
    }()

    @MainActor private func item(_ id: String, line: UInt = #line) -> XCUIElement {
        let element = app.descendants(matching: .any)[id].firstMatch
        XCTAssertTrue(element.exists || element.waitForExistence(timeout: 8), id, line: line)
        return element
    }

    @MainActor private func chooseLayout(_ name: String) {
        item("more").tap()
        let choice = item("layout-" + name)
        choice.tap()
        XCTAssertTrue(choice.waitForNonExistence(timeout: 5))
    }

    @MainActor private func ready(_ name: String = "Google Test") async {
        let ok = item("dpad-23")
        if !ok.isEnabled {
            let enabled = NSPredicate(format: "enabled == true")
            await fulfillment(of: [XCTNSPredicateExpectation(predicate: enabled, object: ok)], timeout: 10)
        }
        XCTAssertTrue(item("devices").label.contains(name))
    }

    @MainActor private func events() async throws -> [String] {
        let data = try await read("events")
        return try JSONDecoder().decode([String].self, from: data)
    }

    @MainActor private func volume(_ value: String) async {
        let slider = item("volume-slider")
        if slider.value as? String == value { return }
        let match = NSPredicate(format: "value == %@", value)
        await fulfillment(of: [XCTNSPredicateExpectation(predicate: match, object: slider)], timeout: 5)
    }

    @MainActor private func checkScrubbing(_ keys: inout [String]) async throws {
        let track = item("cast-timeline"), toggle = item("media-toggle")
        XCTAssertEqual(item("cast-title").label, "Cast Test")
        XCTAssertTrue(track.isHittable)
        XCTAssertGreaterThanOrEqual(track.frame.height.rounded(), 44)
        XCTAssertEqual(track.value as? String, "4:42")
        XCTAssertEqual(toggle.label, "播放")

        func drag(_ from: CGFloat, _ to: CGFloat, playing: Bool) async throws {
            let start = track.coordinate(withNormalizedOffset: CGVector(dx: from, dy: 0.5))
            let end = track.coordinate(withNormalizedOffset: CGVector(dx: to, dy: 0.5))
            start.press(forDuration: 0.1, thenDragTo: end)
            XCTAssertEqual(toggle.label, playing ? "暫停" : "播放")
            let received = try await events()
            XCTAssertEqual(received.dropLast(), keys[...])
            let seek = try XCTUnwrap(received.last).split(separator: " ")
            XCTAssertEqual(seek.count, 3)
            XCTAssertEqual(seek[0], "SEEK")
            // A drop on the 880 s timeline must seek to the same fraction.
            // The endpoints allow for the touch location's rounding on different screens.
            let fraction = try XCTUnwrap(Double(seek[1])) / 880
            XCTAssertEqual(fraction, Double(to), accuracy: to == 0.5 ? 0.005 : 0.025)
            XCTAssertEqual(seek[2], playing ? "PLAYBACK_START" : "PLAYBACK_PAUSE")
            keys = received
        }

        try await drag(0.32, 0.72, playing: false)
        try await drag(0.72, 0.17, playing: false)
        toggle.tap()
        keys.append("Google 126 3")
        let pausedButton = NSPredicate(format: "label == %@", "暫停")
        await fulfillment(of: [XCTNSPredicateExpectation(predicate: pausedButton, object: toggle)], timeout: 5)
        let opens = try await read("lounge-opens")
        XCTAssertEqual(String(decoding: opens, as: UTF8.self), "0")
        item("youtube-settings").tap()
        item("直接顯示").tap()
        XCTAssertTrue(item("inline-speed").isHittable)
        XCTAssertEqual(item("inline-captions").value as? String, "zh-TW")
        XCTAssertTrue(item("youtube-settings").label.contains("1"))
        try await drag(0.17, 0.5, playing: true)
        toggle.tap()
        keys.append("Google 127 3")
        XCTAssertTrue(track.waitForNonExistence(timeout: 5))
        XCTAssertFalse(app.descendants(matching: .any)["cast-ruler"].exists)
        XCTAssertFalse(app.buttons["cast-undo"].exists)
        XCTAssertTrue(item("dpad-23").isHittable)
        XCTAssertEqual(toggle.label, "播放")
        await volume("音量 12，最高 25")
    }

    @MainActor private func check(_ challenges: Int, _ controls: Int, keys: [String] = []) async throws {
        let sessions = try await read("sessions")
        let actual = try await events()
        XCTAssertEqual(try JSONDecoder().decode([String: Int].self, from: sessions),
                       ["challenges": challenges, "controls": controls])
        XCTAssertEqual(actual, keys)
    }

    @MainActor private func foreground() {
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 8))
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 8))
        let devices = app.buttons["devices"]
        XCTAssertTrue(devices.waitForExistence(timeout: 5) && devices.isHittable)
    }

    @MainActor private func pin(_ name: String) async throws {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:18217/pin/" + name)!)
        request.httpMethod = "POST"
        let (data, _) = try await URLSession.shared.data(for: request)
        XCTAssertEqual(String(decoding: data, as: UTF8.self), name)
    }

    @MainActor private func select(_ name: String) {
        item("devices").tap()
        item("tv-" + name).tap()
    }

    @MainActor private func pairGoogle(_ name: String = "Google Test") async throws {
        select(name)
        let input = item("code")
        let code = String(decoding: try await read("challenge"), as: UTF8.self)
        XCTAssertEqual(code.count, 6)
        input.tap()
        input.typeText(code)
        item("確認配對").tap()
        XCTAssertTrue(input.waitForNonExistence(timeout: 8))
        await ready(name)
    }

    @MainActor private func checkGoogleVolume(_ keys: inout [String], challenges: Int, controls: Int) async throws {
        let original = "音量 12，最高 25"
        let higher = "音量 13，最高 25"
        await volume(original)
        item("volume-slider").tap()
        try await check(challenges, controls, keys: keys)
        for (label, code, feedback) in [("提高音量", 24, higher), ("降低音量", 25, original),
                                       ("靜音", 164, "靜音"), ("取消靜音", 164, original)] {
            item(label).tap()
            keys.append("Google \(code) 3")
            await volume(feedback)
            try await check(challenges, controls, keys: keys)
        }
        // One notch in each direction, away from the current thumb.
        for (delta, code, feedback) in [(1.0, 24, higher), (-1.0, 25, original)] {
            let slider = item("volume-slider")
            let start = slider.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: 0.5))
            let end = start.withOffset(CGVector(dx: delta * max(10, slider.frame.width / 25), dy: 0))
            start.press(forDuration: 0.05, thenDragTo: end)
            keys.append("Google \(code) 3")
            await volume(feedback)
            try await check(challenges, controls, keys: keys)
        }
    }

    @MainActor private func checkPlayback(_ keys: inout [String], classic: [CGPoint], challenges: Int, controls: Int) async throws {
        item("transport-forward").tap()
        item("transport-back").tap()
        keys += ["SEEK 292 PLAYBACK_PAUSE", "SEEK 282 PLAYBACK_PAUSE"]
        chooseLayout("dynamic")
        try await check(challenges, controls, keys: keys)
        // A tap in the player must never activate an invisible TV button.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        try await check(challenges, controls, keys: keys)
        try await checkRuler(&keys)
        try await check(challenges, controls, keys: keys)
        try await checkScrubbing(&keys)
        chooseLayout("classic")
        XCTAssertEqual(centers(), classic)
        XCTAssertFalse(item("transport-forward").isEnabled)
        try await check(challenges, controls, keys: keys)
        item("NETFLIX").tap()
        item("netflix-toggle").tap()
        XCTAssertFalse(item("transport-back").isEnabled)
        keys += ["Google Netflix", "Google 85 3"]
        try await check(challenges, controls, keys: keys)
        XCTAssertEqual(item("dpad-23").frame.midX, classic[0].x)
        XCTAssertEqual(item("netflix-toggle").frame.midY, classic[1].y)
    }

    @MainActor private func checkRuler(_ keys: inout [String]) async throws {
        let ruler = item("cast-ruler")
        XCTAssertFalse(app.descendants(matching: .any)["dpad-23"].exists)
        let anchors = [item("media-toggle").frame, item("volume-slider").frame]
        let start = ruler.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        for sign in [1.0, -1.0] {
            let end = start.withOffset(CGVector(dx: 90 * sign, dy: 0))
            start.press(forDuration: 0.08, thenDragTo: end)
            let received = try await events()
            XCTAssertEqual(received.dropLast(), keys[...])
            let target = try XCTUnwrap(received.last).split(separator: " ")
            XCTAssertEqual(target.count, 3)
            XCTAssertEqual(target[0], "SEEK")
            XCTAssertEqual(try XCTUnwrap(Double(target[1])), 282 + 12 * sign, accuracy: 1)
            XCTAssertEqual(target[2], "PLAYBACK_PAUSE")
            keys = received
            item("cast-undo").tap()
            keys.append("SEEK 282 PLAYBACK_PAUSE")
            try await delivery(keys)
            XCTAssertFalse(app.buttons["cast-undo"].exists)
        }
        let switchFrame = item("show-directions").frame
        item("show-directions").tap()
        XCTAssertFalse(ruler.exists)
        XCTAssertEqual(item("show-player").frame, switchFrame)
        XCTAssertEqual([item("media-toggle").frame, item("volume-slider").frame], anchors)
        item("dpad-22").tap()
        item("dpad-23").tap()
        keys += ["Google 22 3", "Google 23 3"]
        item("show-player").tap()
        XCTAssertTrue(ruler.waitForExistence(timeout: 3))
        XCTAssertEqual([item("media-toggle").frame, item("volume-slider").frame], anchors)
        try await delivery(keys)
    }

    @MainActor private func centers() -> [CGPoint] {
        let anchors = ["dpad-23", "media-toggle", "volume-slider"]
        return anchors.map { let frame = item($0).frame; return CGPoint(x: frame.midX, y: frame.midY) }
    }

    @MainActor func testGoogleVolume() async throws {
        continueAfterFailure = false
        app.launch()
        try await pairGoogle()
        var keys = [String]()
        try await checkGoogleVolume(&keys, challenges: 1, controls: 1)
    }

    @MainActor func testPlayback() async throws {
        continueAfterFailure = false
        app.launchArguments.append("-LabCast")
        app.launch()
        try await pairGoogle()
        let forward = item("transport-forward")
        if !forward.isEnabled {
            let enabled = NSPredicate(format: "enabled == true")
            await fulfillment(of: [XCTNSPredicateExpectation(predicate: enabled, object: forward)], timeout: 8)
        }
        var keys = [String]()
        try await checkPlayback(&keys, classic: centers(), challenges: 1, controls: 1)
    }

    @MainActor func testBraviaInputs() async throws {
        continueAfterFailure = false
        app.launch()
        try await pairGoogle()
        item("more").tap()
        // The TV publishes only two discrete input keys, out of order.
        let second = item("hdmi-2")
        XCTAssertFalse(app.buttons["hdmi-1"].exists)
        XCTAssertFalse(app.buttons["hdmi-3"].exists)
        XCTAssertTrue(item("hdmi-4").exists)
        try await check(1, 1)
        second.tap()
        try await check(1, 1, keys: ["Google 244 3"])
        chooseLayout("dynamic")
        item("more").tap()
        item("hdmi-4").tap()
        XCTAssertTrue(item("電視未接受此操作。").exists)
        var keys = ["Google 244 3", "Google 246 3"]
        try await check(1, 1, keys: keys)
        try await pin("ports")
        item("more").tap()
        // Direct ports take precedence. A connected cable does not imply selection.
        for port in 1...4 {
            let button = item("hdmi-\(port)")
            XCTAssertTrue(button.isEnabled && !button.isSelected)
            XCTAssertGreaterThanOrEqual(button.frame.width.rounded(), 44)
        }
        item("hdmi-1").tap()
        keys.append("Google 243 3")
        try await check(1, 1, keys: keys)
        item("more").tap()
        item("hdmi-3").tap()
        keys.append("Google 245 3")
        try await check(1, 1, keys: keys)
        try await pin("no-ports")
        item("more").tap()
        let source = item("切換輸入來源")
        XCTAssertTrue(app.buttons["hdmi-2"].waitForNonExistence(timeout: 5))
        source.tap()
        try await check(1, 1, keys: keys + ["Google 178 3"])
    }

    @MainActor func testBraviaNative() async throws {
        continueAfterFailure = false
        app.launch()
        try await pairGoogle()
        item("more").tap()
        let link = item("sony-direct")
        link.tap()
        app.alerts.buttons["取消"].tap()
        try await check(1, 1)  // Visiting More or cancelling never requests a PIN.
        for valid in [false, true] {
            link.tap()
            app.alerts.buttons["啟用"].tap()
            let field = app.alerts.secureTextFields.firstMatch
            XCTAssertTrue(field.waitForExistence(timeout: 6))
            let code = String(decoding: try await read("sony-pin"), as: UTF8.self)
            XCTAssertEqual(code.count, 4)
            field.tap()
            let wrong = (code.first == "0" ? "1" : "0") + code.dropFirst()
            field.typeText(valid ? code : wrong)
            app.alerts.buttons["確認配對"].tap()
            if !valid { XCTAssertTrue(item("sony-notice").label.contains("配對")) }
        }
        var log = ["Sony PIN", "Sony rejected", "Sony PIN", "Sony paired"]
        let second = item("hdmi-2")
        XCTAssertTrue(second.wait(for: \.isEnabled, toEqual: true, timeout: 6))
        XCTAssertFalse(second.isSelected)
        try await check(1, 1, keys: log)
        second.tap()
        XCTAssertTrue(second.wait(for: \.isSelected, toEqual: true, timeout: 6))
        log.append("Sony extInput:hdmi?port=2")
        try await check(1, 1, keys: log)
        app.terminate()
        app.launch()
        await ready()
        item("more").tap()
        XCTAssertTrue(second.wait(for: \.isSelected, toEqual: true, timeout: 6))
        item("hdmi-4").tap()
        XCTAssertTrue(item("sony-notice").label.contains("未確認"))
        XCTAssertFalse(item("hdmi-4").isSelected)
        XCTAssertTrue(second.isSelected)
        log.append("Sony extInput:hdmi?port=4")
        try await check(1, 2, keys: log)
        try await pin("redirect")
        second.tap()
        log.append("Sony extInput:hdmi?port=2")
        XCTAssertTrue(item("sony-notice").label.contains("未接受"))
        try await pin("expired")
        second.tap()
        log.append("Sony extInput:hdmi?port=2")
        XCTAssertTrue(item("sony-notice").label.contains("配對"))
        // Revocation affects only Sony's extra authorization. Keep Remote v2
        // paired and never send a second command for a denied selection.
        try await check(1, 2, keys: log)
        app.terminate()
        app.launch()
        await ready()
        item("more").tap()
        XCTAssertFalse(item("hdmi-2").isSelected)
        item("hdmi-2").tap()
        try await check(1, 3, keys: log + ["Google 244 3"])
    }

    @MainActor func testSonyWake() async throws {
        continueAfterFailure = false
        app.launch()
        try await pairGoogle()
        app.terminate()
        try await pin("sleep")
        app.launchArguments.append("-LabAsleep")
        app.launch()
        XCTAssertTrue(item("wake-saved").isEnabled)
        item("devices").tap()
        XCTAssertTrue(item("tv-Google Test").label.contains("目前未搜尋到"))
        XCTAssertTrue(item("tv-wake-Google Test").isHittable)
        item("關閉").tap()
        try await check(1, 1) // Auto-reconnect alone must never emit a wake packet.
        item("wake-saved").tap()
        await ready()
        let expected = ["Sony wake", "Google 224 3"]
        try await check(1, 2, keys: expected)
        app.terminate()
        app.launch()
        await ready()
        try await check(1, 3, keys: expected)

        // Stay in the app this time. The last standby report can outlive the TV socket.
        chooseLayout("dynamic")
        item("電源").tap()
        let wake = item("開機")
        XCTAssertTrue(app.staticTexts["需要電視支援網路開機"].exists)
        wake.tap()
        let earlyError = app.staticTexts["尚未收到電源狀態，請確認電視畫面。"]
        XCTAssertFalse(earlyError.waitForExistence(timeout: 1.2))
        await ready()
        try await check(1, 4, keys: expected + ["Google 26 3", "Google 224 3", "Sony wake"])
    }

    @MainActor func testBraviaPicker() async throws {
        continueAfterFailure = false
        app.launch()
        try await pairGoogle()
        chooseLayout("dynamic")
        app.terminate()
        try await pin("sleep")
        // The service may still be listed even though its control port is asleep.
        app.launch()
        item("devices").tap()
        XCTAssertTrue(item("tv-Google Test").label.contains("已配對"))
        XCTAssertFalse(app.buttons["tv-wake-Samsung Test"].exists)
        let wakeRow = item("tv-wake-Google Test")
        XCTAssertTrue(wakeRow.isHittable)
        XCTAssertEqual(wakeRow.label, "開機")
        item("tv-Google Test").tap()
        let timeout = app.staticTexts["電視未回應。若電視在待機，請點「開機」。"]
        // The app waits 15 seconds for the TV before it says so.
        XCTAssertTrue(timeout.waitForExistence(timeout: 20))
        try await check(1, 1)
        XCTAssertTrue(wakeRow.exists && wakeRow.isHittable, "A listed paired Sony needs an explicit wake action after timeout")
        wakeRow.tap()
        let toggle = "Google 26 3"
        // The first unicast was lost. Retry only the network wake, never the key.
        let keys = ["Sony wake", "Sony wake", toggle]
        await ready()
        try await check(1, 2, keys: keys)
        item("devices").tap()
        XCTAssertTrue(item("tv-Google Test").label.contains("已連線"))
        XCTAssertFalse(app.buttons["tv-wake-Google Test"].exists)
        item("關閉").tap()

        item("電源").tap()
        XCTAssertTrue(item("開機").isEnabled)
        try await check(1, 3, keys: keys + [toggle])
        item("devices").tap()
        XCTAssertTrue(item("tv-Google Test").label.contains("待機中"))
        item("tv-wake-Google Test").tap()
        await ready()
        try await check(1, 4, keys: keys + [toggle, "Sony wake", toggle])
    }

    @MainActor func testBraviaLegacyPairing() async throws {
        continueAfterFailure = false
        // The original pairing had no usable wake adapter.
        app.launchArguments += ["-LabBravia", "-LabIPv4Only"]
        app.launch()
        try await pairGoogle("KD-Test")
        app.terminate()
        try await pin("sleep")
        app.launchArguments.append("-LabAsleep")
        app.launch()
        item("devices").tap()
        XCTAssertTrue(item("tv-KD-Test").label.contains("目前未搜尋到"))
        item("tv-wake-KD-Test").tap()
        let prompt = NSPredicate(format: "label CONTAINS '電視電源鍵' AND label CONTAINS '重連'")
        // The app waits 15 seconds for the TV before it says so.
        XCTAssertTrue(app.staticTexts.matching(prompt).firstMatch.waitForExistence(timeout: 20))
        try await check(1, 1)

        // Follow the recovery prompt while Bonjour is still unavailable.
        try await pin("manual-on")
        item("關閉").tap()
        item("重連").tap()
        await ready("KD-Test")
        try await check(1, 2)

        // The next authenticated session with complete discovery can learn the adapter.
        app.terminate()
        app.launchArguments.removeAll { $0 == "-LabIPv4Only" || $0 == "-LabAsleep" }
        app.launch()
        await ready("KD-Test")
        try await check(1, 3)
        app.terminate()
        try await pin("sleep")
        app.launchArguments.append("-LabAsleep")
        app.launch()
        item("wake-saved").tap()
        await ready("KD-Test")
        try await check(1, 4, keys: ["Sony wake", "Sony wake", "Google 26 3"])
    }

    @MainActor func testBraviaPower() async throws {
        continueAfterFailure = false
        app.launch()
        try await pairGoogle()
        chooseLayout("dynamic")
        app.terminate()
        try await pin("sleep")
        app.launchArguments.append("-LabAsleep")
        app.launch()
        let offlineWake = item("wake-saved")
        try await check(1, 1)
        offlineWake.tap()
        let toggle = "Google 26 3"
        // The first unicast was lost. Retry only the network wake, never the key.
        var keys = ["Sony wake", "Sony wake", toggle]
        await ready()
        try await check(1, 2, keys: keys)

        let earlyError = app.staticTexts["尚未收到電源狀態，請確認電視畫面。"]
        // A separate remote has already turned it off. Do not turn it back on.
        try await pin("already-off")
        item("電源").tap()
        let sleeping = item("開機")
        try await check(1, 3, keys: keys)
        sleeping.tap()
        keys += ["Sony wake", toggle]
        await ready()
        try await check(1, 4, keys: keys)

        for (index, scenario) in ["standby", "already-on", "settling"].enumerated() {
            item("電源").tap()
            keys.append(toggle)
            XCTAssertFalse(earlyError.waitForExistence(timeout: 1.1))
            let wake = item("開機")
            if scenario != "standby" { try await pin(scenario) }
            wake.tap()
            keys.append("Sony wake")
            if scenario == "standby" { keys.append(toggle) }
            await ready()
            try await check(1, 6 + 2 * index, keys: keys)
        }

        // The panel lit up, but its acknowledgement was lost. A second user tap
        // must read the new state instead of undoing the first one.
        item("電源").tap()
        let retry = item("開機")
        try await pin("lost-reply")
        retry.tap()
        keys += [toggle, "Sony wake", toggle]
        XCTAssertTrue(earlyError.waitForExistence(timeout: 8))
        try await check(1, 12, keys: keys)
        retry.tap()
        await ready()
        keys.append("Sony wake")
        try await check(1, 13, keys: keys)

        // A new TV at the saved address must never receive the switch command.
        try await pin("other")
        item("電源").tap()
        XCTAssertTrue(item("電視身分已變更，請確認裝置後重新配對。").exists)
        try await check(1, 13, keys: keys)
    }

    @MainActor func testPairing() async throws {
        continueAfterFailure = false
        app.launch()
        try await lifecycle(includeControls: false)
    }

    // Nothing answers: a new user must find the way in, what to check and a report that explains it.
    @MainActor func testFirstConnection() async throws {
        continueAfterFailure = false
        app.launchArguments.append("-LabEmpty")
        app.launch()
        let connect = item("connect-tv")
        XCTAssertFalse(app.descendants(matching: .any)["dpad-23"].exists)
        connect.tap()
        let again = item("search-again")
        XCTAssertTrue(again.isHittable)
        XCTAssertTrue(item("open-settings").isHittable)
        XCTAssertTrue(item("connection-help").isHittable)
        again.tap()
        XCTAssertTrue(again.exists, "The checklist must stay while searching again")
        let idle = NSPredicate(format: "enabled == true")
        await fulfillment(of: [XCTNSPredicateExpectation(predicate: idle, object: again)], timeout: 8)
        item("report-missing-tv").tap()
        let preview = item("report-preview")
        for line in ["問題回報 · 搜尋或配對失敗", "尚未找到電視", "電視品牌：未選擇", "搜尋錯誤碼：無",
                     "找到：Google TV 0 台、Samsung 0 台", "配對過：0 台"] {
            XCTAssertTrue(preview.label.contains(line), line)
        }
        item("report-tv-brand").tap()
        item("Sony").tap()
        let brand = NSPredicate(format: "label CONTAINS %@", "電視品牌：Sony")
        await fulfillment(of: [XCTNSPredicateExpectation(predicate: brand, object: preview)], timeout: 5)
        item("關閉").tap()
        item("connection-help").tap()
        let address = item("address")
        address.tap()
        address.typeText("127.0.0.1")
        item("用 IP 連線").tap()
        let input = item("code")
        let code = String(decoding: try await read("challenge"), as: UTF8.self)
        input.tap()
        input.typeText(code)
        item("確認配對").tap()
        XCTAssertTrue(input.waitForNonExistence(timeout: 8))
        await ready("127.0.0.1")
        // Discovery never saw this TV. Losing it must not leave an endless search indicator.
        item("devices").tap()
        try await Task.sleep(for: .seconds(4))
        item("管理127.0.0.1").tap()
        item("中斷連線").tap()
        XCTAssertTrue(item("search-again").exists)
        item("管理127.0.0.1").tap()
        item("忘記此裝置").tap()
        item("忘記").tap()
        XCTAssertTrue(item("search-again").exists)
        item("關閉").tap()
        XCTAssertTrue(item("connect-tv").isHittable)
    }

    @MainActor private func checkReport(privacy: String) async {
        // More has a link with the same label. Identify the new sheet before
        // checking that its own link accepts touches after presentation.
        XCTAssertTrue(item("report-preview").label.contains("TVRemote 問題回報"))
        let link = item(privacy)
        if !link.isHittable {
            let visible = NSPredicate(format: "hittable == true")
            await fulfillment(of: [XCTNSPredicateExpectation(predicate: visible, object: link)], timeout: 5)
        }
        XCTAssertTrue(link.isHittable)
    }

    @MainActor func testLifecycle() async throws {
        continueAfterFailure = false
        // Run the offline help flow in English, then pair with the original Chinese labels.
        let originalLanguage = app.launchArguments
        app.launchArguments = ["-AppleLanguages", "(en)", "-AppleLocale", "en_US"]
        app.launch()
        XCTAssertTrue(item("devices").label.contains("Select TV"))
        item("more").tap()
        XCTAssertTrue(item("Help & Support").isHittable)
        item("Report a Problem").tap()
        await checkReport(privacy: "Privacy Policy")
        item("Close").tap()
        chooseLayout("dynamic")
        app.terminate()
        app.launchArguments = originalLanguage
        app.launch()
        XCTAssertTrue(item("connect-tv").isEnabled)
        // The preference must survive process death and locale changes, even offline.
        XCTAssertTrue(item("remote-apps").exists)
        chooseLayout("classic")
        // A user who cannot pair still needs help and the policy before sharing diagnostics.
        item("more").tap()
        XCTAssertTrue(item("使用說明與支援").isHittable)
        XCTAssertTrue(item("隱私權政策").isHittable)
        item("回報問題").tap()
        await checkReport(privacy: "隱私權政策")
        item("關閉").tap()
        try await lifecycle(includeControls: true)
    }

    @MainActor private func lifecycle(includeControls: Bool) async throws {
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
        XCTAssertTrue(input.waitForNonExistence(timeout: 5))
        let close = item("關閉")
        close.tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        foreground()
        XCTAssertTrue(item("connect-tv").isEnabled)
        try await check(1, 0)

        try await pairGoogle()
        try await check(2, 1)
        try await pin("other")
        foreground()
        XCTAssertTrue(item("電視身分已變更，請確認裝置後重新配對。").exists)
        XCTAssertFalse(item("dpad-23").isEnabled)
        try await check(2, 1)
        try await pin("original")
        foreground()
        await ready()
        try await check(2, 2)
        app.terminate()
        if includeControls { app.launchArguments.append("-LabCast") }
        app.launch()
        await ready()
        try await check(2, 3)
        var keys = [String]()
        if includeControls {
            let classic = centers()
            item("dpad-23").tap()
            keys.append("Google 23 3")
            try await checkGoogleVolume(&keys, challenges: 2, controls: 3)
            item("more").tap()
            item("鍵盤").tap()
            let field = item("輸入文字")
            field.tap()
            field.typeText("test42")
            item("傳送文字").tap()
            item("完成").tap()
            keys.append("Google text")
            try await check(2, 3, keys: keys)
            try await checkPlayback(&keys, classic: classic, challenges: 2, controls: 3)
            item("返回").tap()
            item("首頁").tap()
            item("more").tap()
            XCTAssertFalse(app.buttons["hdmi-2"].exists)
            item("切換輸入來源").tap()
            keys += ["Google 4 3", "Google 3 3", "Google 178 3"]
            try await check(2, 3, keys: keys)
        }
        item("devices").tap()
        item("管理Google Test").tap()
        item("中斷連線").tap()
        item("關閉").tap()
        XCTAssertTrue(close.waitForNonExistence(timeout: 5))
        foreground()
        try await Task.sleep(for: .milliseconds(1500))
        XCTAssertFalse(item("dpad-23").isEnabled)
        try await check(2, 3, keys: keys)
        item("devices").tap()
        item("管理Google Test").tap()
        item("忘記此裝置").tap()
        item("忘記").tap()
        XCTAssertTrue(item("tv-Google Test").label.contains("點一下配對"))
        app.terminate()
        app.launch()
        item("devices").tap()
        item("tv-Google Test").tap()
        XCTAssertTrue(item("code").exists)
        try await check(3, 3, keys: keys)
    }

    @MainActor private func checkSamsungVolume(_ expected: inout [String]) async throws {
        await volume("音量 11，最高 100")
        let initialOpens = try await read("lounge-opens")
        XCTAssertEqual(String(decoding: initialOpens, as: UTF8.self), "0")
        item("youtube-settings").tap()
        XCTAssertTrue(item("YouTube Kids").exists)
        XCTAssertFalse(app.buttons["rate-1.0"].exists)
        XCTAssertFalse(app.textFields["queue-link"].exists)
        item("kids-pause").tap()
        item("kids-play").tap()
        item("降低音量").tap()
        await volume("音量 10，最高 100")
        item("提高音量").tap()
        await volume("音量 11，最高 100")
        expected += ["PAUSE", "PLAY", "VOLDOWN", "VOLUP"].map { "Samsung Click KEY_" + $0 }
        try await delivery(expected)
        item("youtube-done").tap()
        XCTAssertTrue(app.buttons["youtube-done"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(item("dpad-23").isEnabled)
        item("youtube-settings").tap()
        XCTAssertTrue(item("這次 YouTube 未開放進階控制").exists)
        item("重新連線").tap()
        XCTAssertTrue(item("rate-1.0").isHittable)
        XCTAssertTrue(item("youtube-autoplay").exists)
        item("youtube-done").tap()
        XCTAssertTrue(app.buttons["youtube-done"].waitForNonExistence(timeout: 5))
        let opens = try await read("lounge-opens")
        XCTAssertEqual(String(decoding: opens, as: UTF8.self), "3")
        for (label, code) in [("返回", "RETURN"), ("首頁", "HOME"), ("提高音量", "VOLUP"),
                              ("降低音量", "VOLDOWN"), ("靜音", "MUTE"), ("取消靜音", "MUTE"), ("播放", "PLAY"),
                              ("暫停", "PAUSE"), ("切換輸入來源", "SOURCE")] {
            if code == "SOURCE" {
                item("more").tap()
                XCTAssertFalse(app.buttons["hdmi-2"].exists)
            }
            item(label).tap()
            expected.append("Samsung Click KEY_" + code)
            try await delivery(expected)
            if code == "HOME" { XCTAssertTrue(app.buttons["youtube-settings"].waitForNonExistence(timeout: 6)) }
            if code == "VOLUP" { await volume("音量 12，最高 100") }
            if code == "VOLDOWN" { await volume("音量 11，最高 100") }
            if code == "MUTE" { await volume(label == "靜音" ? "靜音" : "音量 11，最高 100") }
        }
    }

    @MainActor private func delivery(_ expected: [String]) async throws {
        let actual = try await events()
        XCTAssertEqual(actual, expected, "DELIVERY expected=\(expected) received=\(actual)")
    }

    @MainActor func testShortcuts() async throws {
        continueAfterFailure = false
        app.launch()
        try await pairGoogle()
        chooseLayout("dynamic")
        XCTAssertTrue(item("YouTube").isHittable && item("NETFLIX").isHittable)
        // Offer only an app this TV has shown to be installed.
        XCTAssertFalse(app.buttons["Prime Video"].exists)
        try await pin("prime")
        try await Task.sleep(for: .seconds(1))
        try await pin("home")
        try await Task.sleep(for: .seconds(1))
        // Buttons never move during a connection. The next one starts with the new order.
        XCTAssertFalse(app.buttons["Prime Video"].exists)
        app.terminate()
        app.launch()
        await ready()
        XCTAssertTrue(item("Prime Video").isHittable && item("Prime Video").isEnabled)
        XCTAssertLessThan(item("Prime Video").frame.midX, item("YouTube").frame.midX)
        item("Prime Video").tap()
        try await arrives(["Google Prime"])
        // Never shown on the other TV.
        select("Samsung Test")
        await ready("Samsung Test")
        XCTAssertFalse(app.buttons["Prime Video"].exists)
    }

    // The card follows the simulator language, which is English.
    // The simulator has no passcode. A phone may still ask for Face ID on the card.
    @MainActor private func key(_ label: String) -> XCUIElement {
        XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons[label].firstMatch
    }

    @MainActor private func lock() async throws {
        try await pressLockButton()
        try await pressLockButton()
    }

    @MainActor private func pressLockButton() async throws {
        XCUIDevice.shared.perform(NSSelectorFromString("pressLockButton"))
        try await Task.sleep(for: .seconds(2))
    }

    // The simulator sometimes shows a new card late, for a reason not yet known. Allow two more wakes.
    @MainActor private func cardAppears() async throws -> Bool {
        for _ in 0..<3 {
            if key("Pause").waitForExistence(timeout: 6) {
                return true
            }
            try await lock()
        }
        return false
    }

    @MainActor private func unlock() {
        XCUIDevice.shared.press(.home)
        app.activate()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 8))
    }

    @MainActor private func enableLockScreen() async throws {
        item("more").tap()
        item("鎖定畫面遙控").tap()
        let enable = app.alerts.buttons["啟用"]
        // The alert follows a closing panel, and runs its action after its own animation.
        // iOS refuses a card from a locked app.
        XCTAssertTrue(enable.waitForExistence(timeout: 5))
        try await Task.sleep(for: .seconds(1))
        enable.tap()
        XCTAssertTrue(enable.waitForNonExistence(timeout: 5))
        try await Task.sleep(for: .seconds(1))
        try await lock()
        let shown = try await cardAppears()
        XCTAssertTrue(shown)
        // iOS asks once if the app may keep showing its card.
        for label in ["Always Allow", "Allow"] where key(label).exists { key(label).tap(); break }
    }

    @MainActor func testLockConsent() async throws {
        app.launch()
        try await pairGoogle()
        select("Samsung Test")
        await ready("Samsung Test")
        select("Google Test")
        await ready()
        try await enableLockScreen()
        unlock()
        await ready()
        // A failed switch leaves the TV last connected under control.
        try await pin("samsung-off")
        select("Samsung Test")
        try await Task.sleep(for: .seconds(4))
        XCTAssertFalse(app.descendants(matching: .any)["dpad-23"].firstMatch.isEnabled)
        try await lock()
        let shown = try await cardAppears()
        XCTAssertTrue(shown, "A failed switch must keep the card")
        if key("Pause").exists {
            key("Pause").tap()
            try await arrives(["Google 127 3"])
        }
        // Reinstalling clears the preferences but not the Keychain. Without consent, nothing stays armed.
        unlock()
        app.terminate()
        app.launchArguments += ["-quickTVs", "()"]
        app.launch()
        await ready()
        try await lock()
        XCTAssertFalse(key("Pause").exists, "A grant without consent must end")
    }

    @MainActor func testLockScreen() async throws {
        continueAfterFailure = false
        app.launch()
        try await pairGoogle()
        try await enableLockScreen()
        var keys = [String]()
        key("Pause").tap()
        keys.append("Google 127 3")
        try await arrives(keys)
        key("Play").tap()
        keys.append("Google 126 3")
        try await arrives(keys)
        // Every quick tap must arrive, in order.
        for (label, code) in [("Volume up", 24), ("Volume down", 25)] {
            let button = key(label)
            let center = button.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            for _ in 0..<4 { center.tap() }
            keys += Array(repeating: "Google \(code) 3", count: 4)
            try await arrives(keys)
        }

        // Access follows the TV in use, without another prompt on return.
        unlock()
        await ready()
        select("Samsung Test")
        await ready("Samsung Test")
        try await lock()
        XCTAssertFalse(key("Pause").exists)
        unlock()
        await ready("Samsung Test")
        select("Google Test")
        await ready()
        try await lock()
        let shown = try await cardAppears()
        XCTAssertTrue(shown)
        key("Pause").tap()
        keys.append("Google 127 3")
        try await arrives(keys)

        // A restart keeps the consent. Turning it off removes the card for good.
        unlock()
        app.terminate()
        app.launch()
        await ready()
        item("more").tap()
        item("結束鎖定畫面遙控").tap()
        app.terminate()
        app.launch()
        await ready()
        item("more").tap()
        XCTAssertTrue(item("鎖定畫面遙控").exists)
        try await lock()
        XCTAssertFalse(key("Pause").exists)
        try await arrives(keys)
    }

    @MainActor func testSamsungLockScreen() async throws {
        continueAfterFailure = false
        app.launch()
        select("Samsung Test")
        await ready("Samsung Test")
        try await enableLockScreen()
        var keys = [String]()
        for (label, name, taps) in [("Pause", "PAUSE", 1), ("Play", "PLAY", 1), ("Volume up", "VOLUP", 4), ("Volume down", "VOLDOWN", 4)] {
            let center = key(label).coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            for _ in 0..<taps { center.tap() }
            keys += Array(repeating: "Samsung Click KEY_\(name)", count: taps)
            try await arrives(keys)
        }

        // Another TV takes over. Returning needs no new prompt.
        unlock()
        await ready("Samsung Test")
        try await pairGoogle()
        try await lock()
        XCTAssertFalse(key("Pause").exists)
        unlock()
        await ready()
        select("Samsung Test")
        await ready("Samsung Test")
        try await lock()
        let shown = try await cardAppears()
        XCTAssertTrue(shown)
        key("Pause").tap()
        keys.append("Samsung Click KEY_PAUSE")
        try await arrives(keys)

        // Turning it off lasts across a restart, with the TV on and connected.
        unlock()
        await ready("Samsung Test")
        item("more").tap()
        item("結束鎖定畫面遙控").tap()
        app.terminate()
        app.launch()
        await ready("Samsung Test")
        try await lock()
        XCTAssertFalse(key("Pause").exists)

        // A TV that reports standby needs no card.
        unlock()
        await ready("Samsung Test")
        try await enableLockScreen()
        unlock()
        await ready("Samsung Test")
        item("電源").tap()
        keys.append("Samsung Click KEY_POWER")
        try await arrives(keys)
        try await Task.sleep(for: .seconds(2))
        try await lock()
        XCTAssertFalse(key("Pause").exists, "A sleeping TV must not keep its card")
        try await arrives(keys)
    }

    @MainActor func testShare() async throws {
        continueAfterFailure = false
        app.launch()
        try await pairGoogle()
        let safari = XCUIApplication(bundleIdentifier: "com.apple.mobilesafari")
        safari.launch()
        safari.open(URL(string: "http://127.0.0.1:18217/share")!)
        let send = safari.webViews.buttons["Send"].firstMatch
        XCTAssertTrue(send.waitForExistence(timeout: 20))
        send.tap()
        let ours = safari.descendants(matching: .any).matching(NSPredicate(format: "label == 'WhereMote'")).firstMatch
        XCTAssertTrue(ours.waitForExistence(timeout: 15), safari.debugDescription)
        ours.tap()
        // The sheet follows the simulator language, which is English.
        let play = safari.buttons["Play Now"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 15), safari.debugDescription)
        let target = safari.descendants(matching: .any)
            .matching(NSPredicate(format: "label CONTAINS 'Google Test' OR value CONTAINS 'Google Test'")).firstMatch
        XCTAssertTrue(target.waitForExistence(timeout: 6), safari.debugDescription)
        play.tap()
        try await arrives(["Google Video"])
        XCTAssertTrue(safari.buttons["Done"].firstMatch.waitForExistence(timeout: 5))
    }

    @MainActor private func arrives(_ expected: [String]) async throws {
        let deadline = ContinuousClock.now + .seconds(8)
        while try await events().count < expected.count, .now < deadline {
            try await Task.sleep(for: .milliseconds(100))
        }
        try await Task.sleep(for: .milliseconds(300))
        try await delivery(expected)
    }

    // Off by default, survives a relaunch, and turning it off deletes the totals.
    @MainActor func testUsageLog() async throws {
        continueAfterFailure = false
        app.launch()
        try await pairGoogle()
        item("dpad-23").tap()
        func open() {
            item("more").tap()
            // The list builds this row only after scrolling.
            let row = app.buttons["usage-log"]
            _ = item("layout-classic")
            for _ in 0..<4 where !row.isHittable { app.swipeUp() }
            row.tap()
        }
        func toggle() { item("usage-toggle").switches.firstMatch.tap() }
        open()
        XCTAssertFalse(app.staticTexts["usage-preview"].exists)
        toggle()
        XCTAssertTrue(item("usage-preview").label.contains("尚無紀錄"))
        item("關閉").tap()
        for _ in 0..<2 { item("dpad-23").tap() }
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(app.wait(for: .runningBackground, timeout: 5) || app.state == .runningBackgroundSuspended)
        app.terminate()
        app.launch()
        await ready()
        open()
        let preview = item("usage-preview").label
        XCTAssertTrue(preview.contains("確認：2"), preview)
        XCTAssertTrue(preview.contains("成功 1 次，平均"), preview)
        XCTAssertTrue(item("usage-share").isHittable)
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "usage-log"
        shot.lifetime = .keepAlways
        add(shot)
        toggle()
        XCTAssertTrue(app.staticTexts["usage-preview"].waitForNonExistence(timeout: 5))
        item("關閉").tap()
        open()
        toggle()
        XCTAssertTrue(item("usage-preview").label.contains("尚無紀錄"))
    }

    @MainActor func testSamsungVolume() async throws {
        continueAfterFailure = false
        app.launch()
        select("Samsung Test")
        await ready("Samsung Test")
        var keys = [String]()
        try await checkSamsungVolume(&keys)
        try await check(0, 0, keys: keys)
    }

    @MainActor func testSwitching() async throws {
        continueAfterFailure = false
        try await switchTVs(includeControls: false)
    }

    @MainActor func testPadAfterSwitch() async throws {
        continueAfterFailure = false
        try await switchTVs(includeControls: true)
    }

    @MainActor private func switchTVs(includeControls: Bool) async throws {
        var expected = [String]()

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
            let ok = item("dpad-23")
            let center = ok.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            let radius = item("dpad-22").frame.midX - ok.frame.midX
            let end = center.withOffset(CGVector(dx: dx * radius, dy: dy * radius))
            center.press(forDuration: 0.05, thenDragTo: end, withVelocity: .fast, thenHoldForDuration: hold)
        }

        app.launch()
        try await pairGoogle()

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
            try await delivery(expected)
            item("dpad-23").tap()
            expected.append(key)
            try await Task.sleep(for: .seconds(1))
            try await delivery(expected)
            if index == 1 {
                XCTAssertFalse(app.buttons["youtube-settings"].exists)
                await volume("音量 12，最高 25")
            }
            if index == 2 {
                if includeControls { try await checkSamsungVolume(&expected) }
                break
            }

            let started = ContinuousClock.now
            let directions = [(19, "UP"), (20, "DOWN"), (21, "LEFT"), (22, "RIGHT")]
            func tap(_ id: Int, _ direction: String) -> String {
                index == 0 ? "Samsung Click KEY_\(direction)" : "Google \(id) 3"
            }
            for (id, direction) in directions {
                item("dpad-\(id)").tap()
                expected.append(tap(id, direction))
                try await delivery(expected)
            }
            item("dpad-21").press(forDuration: 0.95)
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
        guard includeControls else { return }
        // An authorized Samsung may be missing from discovery on restart.
        // The other saved TV must not silently become the Watch destination.
        item("more").tap()
        item("手錶背景遙控").tap()
        item("啟用").tap()
        app.terminate()
        app.launch()
        await ready("Samsung Test")
        item("more").tap()
        XCTAssertTrue(item("關閉手錶背景遙控").exists)
        item("關閉手錶背景遙控").tap()
        item("more").tap()
        item("手錶背景遙控").tap()
        item("啟用").tap()
        select("Google Test")
        await ready("Google Test")
        item("more").tap()
        XCTAssertTrue(item("手錶背景遙控").exists)
        XCTAssertFalse(app.buttons["關閉手錶背景遙控"].exists)
        // Return from the menu without sending a key. Each transition must
        // come from the receiver, including the empty Google standby frame.
        item("手錶背景遙控").tap()
        app.alerts.buttons["取消"].firstMatch.tap()
        for (name, sleep, wake) in [("Google Test", "Google 26 3", "Google 224 3"),
                                    ("Samsung Test", "Samsung Click KEY_POWER", "Samsung wake")] {
            if name == "Samsung Test" { select(name) }
            await ready(name)
            if name == "Samsung Test" { chooseLayout("dynamic") }
            item("電源").tap()
            expected.append(sleep)
            XCTAssertTrue(app.buttons["開機"].waitForExistence(timeout: 10))
            try await delivery(expected)
            if name == "Samsung Test" {
                XCTAssertFalse(app.descendants(matching: .any)["volume-slider"].exists)
                XCTAssertFalse(app.descendants(matching: .any)["dpad-23"].exists)
            }
            app.buttons["開機"].tap()
            expected.append(wake)
            await ready(name)
            try await delivery(expected)
        }
        chooseLayout("classic")
        // Reuse the same saved pairing in an RTL locale. Check real hit targets
        // and delivery, not just translated text or symbol names.
        app.terminate()
        app.launchArguments = ["-AppleLanguages", "(ar, en)", "-AppleLocale", "ar_SA"]
        app.launch()
        await ready("Samsung Test")
        let left = item("dpad-21"), right = item("dpad-22")
        XCTAssertEqual(left.label, "يسار")
        XCTAssertLessThan(left.frame.midX, right.frame.midX)
        left.tap()
        right.tap()
        expected += ["Samsung Click KEY_LEFT", "Samsung Click KEY_RIGHT"]
        let lower = item("خفض الصوت"), raise = item("رفع الصوت")
        XCTAssertLessThan(lower.frame.midX, raise.frame.midX)
        lower.tap()
        await volume("الصوت 10 من 100")
        raise.tap()
        await volume("الصوت 11 من 100")
        expected += ["Samsung Click KEY_VOLDOWN", "Samsung Click KEY_VOLUP"]
        try await delivery(expected)
        app.terminate()
    }
}

private func read(_ path: String) async throws -> Data {
    let url = URL(string: "http://127.0.0.1:18217/" + path)!
    let (data, _) = try await URLSession.shared.data(from: url)
    return data
}
