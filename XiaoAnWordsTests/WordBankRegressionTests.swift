import XCTest
@testable import XiaoAnWords

/// 词库与判定口径的回归测试
///
/// 目的：accept 清单一旦被改动（扩充、清理），能立刻发现是否破坏了既有可接受写法，
/// 或是否把「应该判错」的答案放进了白名单。
@MainActor
final class WordBankRegressionTests: XCTestCase {

    private static let words: [Word] = {
        let bundle = Bundle(for: WordBankRegressionTests.self)
        guard let url = bundle.url(forResource: "words", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([Word].self, from: data)
        else { return [] }
        return decoded
    }()

    private var judgeNoKey: TypedAnswerJudge {
        TypedAnswerJudge(
            words: Self.words,
            cache: InMemoryVerdictCache(),
            cloud: MockCloud(),
            hasAPIKey: { false }
        )
    }

    override func setUpWithError() throws {
        try XCTSkipIf(Self.words.isEmpty, "测试 bundle 内未找到 words.json")
    }

    // MARK: - 数据完整性

    func testEveryWordHasAcceptedAnswers() {
        for word in Self.words {
            XCTAssertFalse(word.acceptedAnswers.isEmpty, "\(word.en) 缺少可接受写法")
        }
    }

    func testStandardGlossAlwaysAccepted() {
        for word in Self.words {
            for sense in word.zh.split(separator: "/").map(String.init) {
                XCTAssertTrue(
                    word.acceptedAnswers.contains(sense),
                    "\(word.en) 的标准释义「\(sense)」不在 accept 中：\(word.acceptedAnswers)"
                )
            }
        }
    }

    func testNoDuplicateOrOverlongEntries() {
        for word in Self.words {
            let forms = word.acceptedAnswers
            XCTAssertEqual(Set(forms).count, forms.count, "\(word.en) 的 accept 有重复项")
            for form in forms {
                XCTAssertFalse(form.isEmpty, "\(word.en) 含空写法")
                XCTAssertLessThanOrEqual(form.count, 6, "\(word.en) 的「\(form)」过长")
            }
        }
    }

    // MARK: - 每条可接受写法都必须判对

    func testAllAcceptedAnswersPassOffline() async {
        let judge = judgeNoKey
        var checked = 0
        for word in Self.words {
            for accepted in word.acceptedAnswers {
                let verdict = await judge.judge(word: word, answer: accepted)
                XCTAssertTrue(
                    verdict.correct,
                    "\(word.en) 的 acceptable 写法「\(accepted)」未被判对（source=\(verdict.source))"
                )
                XCTAssertEqual(
                    verdict.source, .exact,
                    "\(word.en) 的「\(accepted)」应原样命中，实际走了 \(verdict.source)"
                )
                checked += 1
            }
        }
        XCTAssertGreaterThan(checked, 1000, "可接受写法总数异常：\(checked)")
    }

    // MARK: - 负例：这些答案必须走到云端（即不在白名单里）

    func testKnownWrongAnswersAreNotWhitelisted() async {
        let judge = judgeNoKey
        // (单词, 错误答案, 说明)
        let negatives: [(String, String, String)] = [
            ("red", "粉色", "另一种颜色"),
            ("red", "黑的", "另一种颜色"),
            ("chick", "小鸭", "另一种动物"),
            ("picture", "画画", "动词而非名词"),
            ("study", "上学", "去学校 ≠ 学习"),
            ("want", "需要", "need ≠ want"),
            ("climb", "爬山", "climb 是爬，爬山是短语"),
            ("way", "小路", "road/path"),
            ("give", "递给", "加了方向"),
            ("sleep", "睡着", "fall asleep"),
            ("buy", "买入", "金融用语"),
            ("big", "巨大", "不必然等价"),
            ("my", "我", "I 才是「我」"),
            ("car", "卡车", "另一种车"),
            ("borrow", "还", "反义"),
        ]

        for (en, answer, reason) in negatives {
            guard let word = Self.words.first(where: { $0.en == en }) else {
                XCTFail("词库中找不到 \(en)")
                continue
            }
            let verdict = await judge.judge(word: word, answer: answer)
            XCTAssertEqual(
                verdict.source, .configError,
                "「\(en) → \(answer)」（\(reason)）不应被白名单命中，实际 source=\(verdict.source)"
            )
        }
    }

    // MARK: - 冠词

    func testArticleAcceptListIsMinimal() {
        for word in Self.words where word.isTypedSkipped {
            XCTAssertLessThanOrEqual(word.acceptedAnswers.count, 2, "\(word.en) 冠词的 accept 过长")
        }
    }
}
