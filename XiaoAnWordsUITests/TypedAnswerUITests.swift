import XCTest

/// 手打释义模式的端到端 UI 测试
///
/// 验证真人操作路径：点输入框 → 键盘弹出 → 键入 → 提交 → 看到反馈。
/// 这些是单元测试覆盖不到的部分（键盘避让、焦点、按钮状态）。
final class TypedAnswerUITests: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
    }

    private func launch(_ arguments: [String]) {
        app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
    }

    // MARK: - 输入与答对

    func testTypingCorrectAnswerShowsSuccess() throws {
        launch(["--demo-typed", "--demo-quiz"])

        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 15), "未进入手打答题页")

        // 键盘能弹出时，顺便验证输入框没被遮挡（模拟器偶发用硬件键盘，此时跳过该检查）
        if focusAndWaitForKeyboard(field) {
            let keyboardTop = app.keyboards.firstMatch.frame.minY
            XCTAssertLessThan(field.frame.maxY, keyboardTop, "输入框被键盘遮挡")
        } else {
            print("⚠️ 模拟器未弹出软键盘（可能连着硬件键盘），跳过遮挡检查")
            field.tap()
        }

        let word = currentWordText()
        let gloss = standardGloss(for: word)
        field.typeText(gloss)

        let confirm = app.buttons["确认"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 3), "找不到确认按钮")
        XCTAssertTrue(confirm.isEnabled, "有内容时确认按钮应可点")
        XCTAssertTrue(confirm.isHittable, "确认按钮应可点击")
        confirm.tap()

        XCTAssertTrue(app.staticTexts["答对了！"].waitForExistence(timeout: 8), "未出现答对反馈")
    }

    // MARK: - 首次答错给重试

    func testWrongAnswerGivesRetryChance() throws {
        launch(["--demo-typed", "--demo-quiz", "--demo-cloud-wrong"])

        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 15), "找不到输入框")
        focusAndWaitForKeyboard(field)
        field.typeText("完全不相干")

        let confirm = app.buttons["确认"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 3))
        confirm.tap()

        XCTAssertTrue(app.staticTexts["再想想～"].waitForExistence(timeout: 8),
                      "首次答错应提示重试，而不是直接判错")
        XCTAssertTrue(app.buttons["再答一次"].exists, "按钮文字应变为「再答一次」")
        // 首次答错不计分
        XCTAssertTrue(app.staticTexts["0 ✓"].exists, "首次答错不应计分")
    }

    // MARK: - 工具

    /// 点击输入框并等待键盘；模拟器偶发不弹软键盘，重试一次后返回结果
    @discardableResult
    private func focusAndWaitForKeyboard(_ field: XCUIElement) -> Bool {
        field.tap()
        if app.keyboards.firstMatch.waitForExistence(timeout: 8) { return true }
        field.tap()
        return app.keyboards.firstMatch.waitForExistence(timeout: 8)
    }

    /// 取屏幕上显示的单词（单词卡里最大的那段文字）
    private func currentWordText() -> String {
        let texts = app.staticTexts.allElementsBoundByIndex
        // 排除进度、提示、按钮等已知文案，剩下的最长英文串即单词
        let known: Set<String> = ["输入中文意思", "写出它的中文意思", "确认", "再答一次", "下一题", "查看结果"]
        for element in texts where !known.contains(element.label) {
            let label = element.label
            if label.range(of: "^[A-Za-z][A-Za-z .'-]*$", options: .regularExpression) != nil,
               label.count > 1 {
                return label
            }
        }
        return ""
    }

    /// 从内置词库读取标准释义（UI 测试跑在独立进程，直接读 app bundle 里的 json）
    private func standardGloss(for word: String) -> String {
        let bundle = Bundle(for: TypedAnswerUITests.self)
        let candidates = [
            bundle.url(forResource: "words", withExtension: "json"),
            Bundle.main.url(forResource: "words", withExtension: "json")
        ]
        for url in candidates.compactMap({ $0 }) {
            guard let data = try? Data(contentsOf: url),
                  let list = try? JSONSerialization.jsonObject(with: data) as? [[String: Any]]
            else { continue }
            for item in list where (item["en"] as? String)?.lowercased() == word.lowercased() {
                if let zh = item["zh"] as? String {
                    return zh.split(separator: "/").first.map(String.init) ?? zh
                }
            }
        }
        return word
    }
}
