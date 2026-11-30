import XCTest

/// 语音输入：点麦克风 → 识别文字落到输入框
///
/// 真实录音在 CI / 模拟器里不可控，这里用 `--demo-voice` 走假识别路径
/// （逐字吐出「小汽车」后自动停止），验证按钮接线、回填、按钮状态复原。
final class VoiceInputUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(_ arguments: [String]) {
        app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
    }

    func testVoiceInputFillsTextField() throws {
        launch(["--demo-typed", "--demo-quiz", "--demo-voice"])

        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 15), "未进入手打答题页")

        let mic = app.buttons["voiceInputButton"]
        XCTAssertTrue(mic.waitForExistence(timeout: 5), "输入框里没有麦克风按钮")
        XCTAssertTrue(mic.isHittable, "麦克风按钮应可点击")
        XCTAssertEqual(mic.label, "语音输入")

        mic.tap()

        let text = waitForFieldText(field, equals: "小汽车", timeout: 12)
        XCTAssertEqual(text, "小汽车", "语音识别结果应回填到输入框")

        // 假识别结束后按钮应复原，并且文字留在框里不消失
        XCTAssertTrue(waitForLabel(mic, equals: "语音输入", timeout: 6), "识别结束后按钮应恢复为麦克风")
        XCTAssertEqual(field.value as? String, "小汽车")

        let confirm = app.buttons["确认"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        XCTAssertTrue(confirm.isEnabled, "有语音结果时确认按钮应可点")
    }

    func testVoiceButtonDisabledAfterAnswering() throws {
        launch(["--demo-typed", "--demo-quiz", "--demo-voice"])

        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 15))

        let mic = app.buttons["voiceInputButton"]
        XCTAssertTrue(mic.waitForExistence(timeout: 5))
        mic.tap()
        _ = waitForFieldText(field, equals: "小汽车", timeout: 12)

        app.buttons["确认"].tap()
        let answered = waitUntil(timeout: 12) {
            self.app.buttons["再答一次"].exists
                || self.app.buttons["下一题"].exists
                || self.app.buttons["查看结果"].exists
        }
        XCTAssertTrue(answered, "提交后应进入已作答状态")
        XCTAssertFalse(mic.isEnabled, "已作答后不应再录音")
    }

    // MARK: - 真实引擎路径

    /// 不带 `--demo-voice`，走真实的权限申请与 AVAudioEngine。
    /// 不断言识别结果（模拟器没有稳定音源），只验证：点下去不崩、有可见反馈。
    func testRealVoicePathDoesNotCrash() throws {
        launch(["--demo-typed", "--demo-quiz"])

        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 15))

        let mic = app.buttons["voiceInputButton"]
        XCTAssertTrue(mic.waitForExistence(timeout: 5))

        addUIInterruptionMonitor(withDescription: "麦克风与语音识别权限") { alert in
            for label in ["允许", "好", "OK", "Allow", "使用 App 时允许"] {
                let button = alert.buttons[label]
                if button.exists {
                    button.tap()
                    return true
                }
            }
            return false
        }

        mic.tap()
        app.tap() // 触发权限弹窗的 interruption monitor

        let gotFeedback = waitUntil(timeout: 20) {
            self.app.staticTexts["正在听，说完点一下红按钮"].exists
                || self.app.staticTexts["准备中…"].exists
                || self.app.alerts.firstMatch.exists
        }
        XCTAssertTrue(gotFeedback, "点麦克风后应有可见反馈（录音中或权限/错误提示）")
        XCTAssertEqual(app.state, .runningForeground, "语音按钮不应导致崩溃")
    }

    // MARK: - 工具

    private func waitUntil(timeout: TimeInterval, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            usleep(200_000)
        }
        return condition()
    }

    private func waitForFieldText(_ field: XCUIElement, equals expected: String,
                                 timeout: TimeInterval) -> String {
        var current = ""
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            current = (field.value as? String) ?? ""
            if current == expected { return current }
            usleep(200_000)
        }
        return current
    }

    private func waitForLabel(_ element: XCUIElement, equals expected: String,
                              timeout: TimeInterval) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if element.label == expected { return true }
            usleep(200_000)
        }
        return element.label == expected
    }
}
