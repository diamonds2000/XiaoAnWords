import XCTest

/// 「不知道」按钮：跳过本题、不计分，并把该词记进错题
final class DontKnowUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    func testUnknownButtonSkipsQuestionAndRecordsWrong() throws {
        app = XCUIApplication()
        app.launchArguments = ["--demo-typed"]
        app.launch()

        let startButton = app.buttons["开始学习"]
        XCTAssertTrue(startButton.waitForExistence(timeout: 15), "未进入首页")
        let wrongBefore = wrongCount()
        XCTAssertNotNil(wrongBefore, "读不到首页「只练错题」数量")

        startButton.tap()

        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 12), "未进入手打答题页")

        let unknown = app.buttons["unknownButton"]
        XCTAssertTrue(unknown.waitForExistence(timeout: 5), "右上角没有「不知道」按钮")
        XCTAssertEqual(unknown.label, "不知道")

        let progressBefore = currentProgress()
        XCTAssertNotNil(progressBefore, "读不到题号进度")

        unknown.tap()

        XCTAssertTrue(waitUntil { self.currentProgress() != progressBefore },
                      "点「不知道」应跳到下一题")
        let progressAfter = currentProgress() ?? ""
        XCTAssertTrue(progressAfter.hasPrefix("2 /"),
                      "应进入第 2 题，实际「\(progressAfter)」")
        XCTAssertTrue(app.staticTexts["0 ✓"].exists, "「不知道」不应增加答对数")

        // 退出回首页：错词数应 +1
        app.buttons["quitQuizButton"].tap()
        let wrongAfter = waitForWrongCountChange(from: wrongBefore)
        XCTAssertEqual(wrongAfter, (wrongBefore ?? 0) + 1,
                       "该词应进入首页的「只练错题」列表（原 \(wrongBefore ?? -1) → 现 \(wrongAfter ?? -1)）")
    }

    // MARK: - 工具

    private func waitUntil(timeout: TimeInterval = 8, _ condition: () -> Bool) -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return true }
            usleep(200_000)
        }
        return condition()
    }

    private func currentProgress() -> String? {
        let pred = NSPredicate(format: "label MATCHES %@", "^[0-9]+ / [0-9]+$")
        let el = app.staticTexts.matching(pred).firstMatch
        return el.exists ? el.label : nil
    }

    /// 首页「只练错题（N）」里的 N
    private func wrongCount() -> Int? {
        let pred = NSPredicate(format: "label CONTAINS %@", "只练错题")
        let btn = app.buttons.matching(pred).firstMatch
        guard btn.exists else { return nil }
        let text = btn.label
        guard let start = text.firstIndex(of: "（"), let end = text.lastIndex(of: "）") else { return nil }
        return Int(text[text.index(after: start)..<end])
    }

    private func waitForWrongCountChange(from previous: Int?) -> Int? {
        let deadline = Date().addingTimeInterval(8)
        while Date() < deadline {
            if wrongCount() != previous { return wrongCount() }
            usleep(200_000)
        }
        return wrongCount()
    }
}
