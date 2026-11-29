import XCTest
@testable import XiaoAnWords

final class AnswerNormalizerTests: XCTestCase {

    private func candidates(_ text: String) -> [String] {
        AnswerNormalizer.candidates(for: text)
    }

    // MARK: - canonical

    func testCanonicalRemovesWhitespaceAndPunctuation() {
        XCTAssertEqual(AnswerNormalizer.canonical("  汽 车 "), "汽车")
        XCTAssertEqual(AnswerNormalizer.canonical("汽车。"), "汽车")
        XCTAssertEqual(AnswerNormalizer.canonical("汽车，"), "汽车")
    }

    func testCanonicalConvertsFullWidth() {
        XCTAssertEqual(AnswerNormalizer.canonical("ＡＢＣ"), "abc")
    }

    func testCanonicalEmptyReturnsEmpty() {
        XCTAssertEqual(AnswerNormalizer.canonical("   "), "")
        XCTAssertEqual(AnswerNormalizer.canonical("，。"), "")
    }

    // MARK: - 程度前缀

    func testStripsDegreePrefix() {
        XCTAssertTrue(candidates("很大").contains("大"))
        XCTAssertTrue(candidates("好热").contains("热"))
        XCTAssertTrue(candidates("非常漂亮").contains("漂亮"))
        XCTAssertTrue(candidates("特别难").contains("难"))
    }

    func testStripsDegreePrefixAndTrailingParticleTogether() {
        // 「太热了」→ 去语气词「了」→ 剥「太」，需要多轮
        let forms = candidates("太热了")
        XCTAssertTrue(forms.contains("热"), "实际候选: \(forms)")
    }

    func testDoesNotStripWhenPrefixIsWholeWord() {
        // 「好」本身是完整答案时不应被剥成空串
        let forms = candidates("好")
        XCTAssertEqual(forms, ["好"])
    }

    // MARK: - 关键边界：不剥离「的」

    func testDoesNotStripTrailingDe() {
        // 「我的」不能折叠成「我」，否则 my 会与 I 互通
        XCTAssertFalse(candidates("我的").contains("我"))
        XCTAssertEqual(candidates("我的"), ["我的"])
    }

    func testAdjectiveWithoutDeIsProvidedByDataNotNormalizer() {
        // 「热的」不去「的」—— 由 accept 清单覆盖「热」
        XCTAssertFalse(candidates("热的").contains("热"))
    }

    // MARK: - 语气词

    func testStripsTrailingParticle() {
        XCTAssertTrue(candidates("找到了").contains("找到"))
        XCTAssertTrue(candidates("太好了").contains("太好"))
    }

    func testDoesNotStripSingleCharacterToEmpty() {
        // 长度为 1 时保留，避免剥成空串
        XCTAssertEqual(candidates("了"), ["了"])
    }
}
