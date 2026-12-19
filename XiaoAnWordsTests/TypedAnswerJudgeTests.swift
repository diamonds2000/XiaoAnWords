import XCTest
@testable import XiaoAnWords

/// 可控的云端桩
final class MockCloud: CloudJudging {
    var result: Result<Bool, Error> = .success(true)
    private(set) var callCount = 0
    private(set) var lastAnswer: String?

    func judge(word: Word, answer: String) async throws -> Bool {
        callCount += 1
        lastAnswer = answer
        return try result.get()
    }
}

@MainActor
final class TypedAnswerJudgeTests: XCTestCase {

    private var words: [Word] = []
    private var red: Word!
    private var big: Word!
    private var hot: Word!
    private var mine: Word!   // my

    override func setUpWithError() throws {
        words = WordBank.all
        XCTAssertFalse(words.isEmpty, "词库未加载")
        red = words.first { $0.en == "red" }
        big = words.first { $0.en == "big" }
        hot = words.first { $0.en == "hot" }
        mine = words.first { $0.en == "my" }
    }

    private func makeJudge(
        cloud: MockCloud = MockCloud(),
        cache: VerdictCaching = InMemoryVerdictCache(),
        hasKey: Bool = true
    ) -> TypedAnswerJudge {
        TypedAnswerJudge(words: words, cache: cache, cloud: cloud, hasAPIKey: { hasKey })
    }

    // MARK: - 离线路径

    func testExactMatchDoesNotCallCloud() async {
        let cloud = MockCloud()
        let judge = makeJudge(cloud: cloud)
        let verdict = await judge.judge(word: red, answer: "红的")
        XCTAssertTrue(verdict.correct)
        XCTAssertEqual(verdict.source, .exact)
        XCTAssertEqual(cloud.callCount, 0, "精确命中不应联网")
    }

    func testNormalizedMatchHandlesDegreePrefix() async {
        let cloud = MockCloud()
        let judge = makeJudge(cloud: cloud)
        // big 的 accept 含「大」，「很大」应归一化命中
        let verdict = await judge.judge(word: big, answer: "很大")
        XCTAssertTrue(verdict.correct)
        XCTAssertEqual(verdict.source, .normalized)
        XCTAssertEqual(cloud.callCount, 0)
    }

    func testNormalizedMatchHandlesParticle() async {
        let judge = makeJudge()
        // hot 的 accept 含「热」，「太热了」应归一化命中
        let verdict = await judge.judge(word: hot, answer: "太热了")
        XCTAssertTrue(verdict.correct)
        XCTAssertEqual(verdict.source, .normalized)
    }

    func testWhitespaceAndPunctuationTolerated() async {
        let judge = makeJudge()
        let verdict = await judge.judge(word: red, answer: " 红 ")
        XCTAssertTrue(verdict.correct)
    }

    // MARK: - 数字写法

    /// 语音识别常把「十二」转写成「12」，不能被判错
    func testArabicDigitsMatchChineseNumeral() async {
        let twelve = words.first { $0.en == "twelve" }
        XCTAssertNotNil(twelve, "词库缺少 twelve")
        let cloud = MockCloud()
        let judge = makeJudge(cloud: cloud)

        // 词库 accept 已含「12」，原样（含首尾空白）走精确命中
        for answer in ["12", " 12 ", "十二"] {
            let verdict = await judge.judge(word: twelve!, answer: answer)
            XCTAssertTrue(verdict.correct, "「\(answer)」应该等于「十二」")
            XCTAssertEqual(verdict.source, .exact, "「\(answer)」应精确命中")
        }

        // 全角 / 带标点走归一化
        for answer in ["１２", "12."] {
            let verdict = await judge.judge(word: twelve!, answer: answer)
            XCTAssertTrue(verdict.correct, "「\(answer)」应该等于「十二」")
            XCTAssertEqual(verdict.source, .normalized, "「\(answer)」应在本地归一化命中")
        }

        XCTAssertEqual(cloud.callCount, 0, "数字写法差异不该联网")
    }

    func testHundredAcceptsArabicHundred() async {
        let hundred = words.first { $0.en == "hundred" }
        XCTAssertNotNil(hundred)
        let judge = makeJudge(cloud: MockCloud())
        let verdict = await judge.judge(word: hundred!, answer: "100")
        XCTAssertTrue(verdict.correct, "「100」应该等于「一百」")
        XCTAssertEqual(verdict.source, .normalized, "应在本地命中，不依赖云端")
    }

    /// 反向不能乱命中：数字只对得上数字词
    func testArabicDigitsDoNotMatchUnrelatedWord() async {
        let cloud = MockCloud()
        cloud.result = .success(false)
        let judge = makeJudge(cloud: cloud)
        let verdict = await judge.judge(word: red, answer: "12")
        XCTAssertFalse(verdict.correct, "「12」不应等于 red 的释义")
    }

    // MARK: - 不应命中的边界

    func testMyDoesNotAcceptWo() async {
        // my = 我的，答「我」应判错（I 才是「我」）
        let cloud = MockCloud()
        cloud.result = .success(false)
        let judge = makeJudge(cloud: cloud)
        let verdict = await judge.judge(word: mine, answer: "我")
        XCTAssertFalse(verdict.correct)
        XCTAssertEqual(cloud.callCount, 1, "未命中 accept 应交给云端")
    }

    func testDifferentColorGoesToCloud() async {
        let cloud = MockCloud()
        cloud.result = .success(false)
        let judge = makeJudge(cloud: cloud)
        let verdict = await judge.judge(word: red, answer: "粉色")
        XCTAssertFalse(verdict.correct)
        XCTAssertEqual(verdict.source, .cloud)
    }

    // MARK: - 缓存

    func testCacheShortCircuitsCloud() async {
        let cache = InMemoryVerdictCache()
        let cloud = MockCloud()
        cloud.result = .success(false)
        let judge = makeJudge(cloud: cloud, cache: cache)

        let first = await judge.judge(word: red, answer: "粉色")
        XCTAssertEqual(first.source, .cloud)
        XCTAssertEqual(cloud.callCount, 1)

        let second = await judge.judge(word: red, answer: "粉色")
        XCTAssertEqual(second.source, .cache)
        XCTAssertEqual(cloud.callCount, 1, "第二次应命中缓存")
        XCTAssertFalse(second.correct)
    }

    // MARK: - 云端口径

    func testCloudCorrect() async {
        let cloud = MockCloud()
        cloud.result = .success(true)
        let judge = makeJudge(cloud: cloud)
        let verdict = await judge.judge(word: red, answer: "赤色")
        XCTAssertTrue(verdict.correct)
        XCTAssertEqual(verdict.source, .cloud)
        XCTAssertTrue(verdict.source.recordsStats)
    }

    func testMissingKeyJudgesWrongAndFlagsConfig() async {
        let cloud = MockCloud()
        let judge = makeJudge(cloud: cloud, hasKey: false)
        let verdict = await judge.judge(word: red, answer: "赤色")
        XCTAssertFalse(verdict.correct, "未配置 Key 必须判错，否则正确率虚高")
        XCTAssertEqual(verdict.source, .configError)
        XCTAssertTrue(verdict.source.recordsStats)
        XCTAssertEqual(cloud.callCount, 0)
    }

    func testUnauthorizedJudgesWrongAndFlagsConfig() async {
        let cloud = MockCloud()
        cloud.result = .failure(CloudJudgeError.unauthorized)
        let judge = makeJudge(cloud: cloud)
        let verdict = await judge.judge(word: red, answer: "赤色")
        XCTAssertFalse(verdict.correct)
        XCTAssertEqual(verdict.source, .configError)
    }

    func testNetworkFailureIsUnverifiedAndNotCounted() async {
        let cloud = MockCloud()
        cloud.result = .failure(CloudJudgeError.unavailable)
        let judge = makeJudge(cloud: cloud)
        let verdict = await judge.judge(word: red, answer: "赤色")
        XCTAssertTrue(verdict.correct, "网络问题不能算孩子错")
        XCTAssertEqual(verdict.source, .unverified)
        XCTAssertFalse(verdict.source.recordsStats, "未校验不得计入统计")
    }

    func testFailedJudgementIsNotCached() async {
        let cache = InMemoryVerdictCache()
        let cloud = MockCloud()
        cloud.result = .failure(CloudJudgeError.unavailable)
        let judge = makeJudge(cloud: cloud, cache: cache)
        _ = await judge.judge(word: red, answer: "赤色")
        XCTAssertTrue(cache.storage.isEmpty, "失败的判定不应写缓存")
    }

    // MARK: - 空输入

    func testEmptyInput() async {
        let cloud = MockCloud()
        let judge = makeJudge(cloud: cloud)
        let verdict = await judge.judge(word: red, answer: "   ")
        XCTAssertFalse(verdict.correct)
        XCTAssertEqual(verdict.source, .empty)
        XCTAssertFalse(verdict.source.recordsStats)
        XCTAssertEqual(cloud.callCount, 0)
    }

    // MARK: - 冠词跳过

    func testArticlesMarkedSkipTyped() {
        let articles = words.filter { $0.isTypedSkipped }
                       .map(\.en)
                       .sorted()
        XCTAssertEqual(articles, ["a", "an", "the"])
    }
}
