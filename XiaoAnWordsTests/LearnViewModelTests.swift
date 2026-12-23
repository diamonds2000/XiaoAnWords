import XCTest
import SwiftData
@testable import XiaoAnWords

/// 答题状态机：「不知道」按钮的记错与跳题
@MainActor
final class LearnViewModelTests: XCTestCase {

    private var container: ModelContainer!
    private var context: ModelContext!

    override func setUpWithError() throws {
        container = try ModelContainer(
            for: WordStats.self,
            configurations: ModelConfiguration(isStoredInMemoryOnly: true)
        )
        context = ModelContext(container)
    }

    private func question(_ id: String) -> QuizQuestion {
        let word = Word(id: id, en: id, zh: "释义\(id)", grade: "1A", theme: "测试",
                        syn: nil, accept: ["释义\(id)"], skipTyped: nil)
        return QuizQuestion(word: word, options: [word.zh, "干扰项"], correctIndex: 0)
    }

    private func makeVM(_ questions: [QuizQuestion], mode: AnswerMode = .typed) -> LearnViewModel {
        LearnViewModel(questions: questions, modelContext: context, soundEnabled: false,
                       autoNext: false, mode: mode)
    }

    // MARK: - 不知道

    func testMarkUnknownSkipsToNextQuestion() throws {
        let vm = makeVM([question("a"), question("b")])
        vm.typedText = "乱写的"
        vm.markUnknown()

        XCTAssertEqual(vm.index, 1, "点「不知道」应直接进入下一题")
        XCTAssertFalse(vm.isAnswered, "新题应回到未作答")
        XCTAssertNil(vm.typedFeedback, "新题不应残留上一题的反馈")
        XCTAssertEqual(vm.typedText, "", "输入内容应清空")
        XCTAssertEqual(vm.correctCount, 0, "「不知道」不应计分")
    }

    func testMarkUnknownAddsToWrongList() throws {
        let vm = makeVM([question("a"), question("b")])
        let first = vm.current!.word.id
        vm.markUnknown()

        XCTAssertEqual(vm.wrongRecords.count, 1, "「不知道」应进入本轮错题列表")
        XCTAssertEqual(vm.wrongRecords.first?.question.word.id, first)
        XCTAssertEqual(vm.wrongRecords.first?.selectedZh, "不知道")
    }

    func testMarkUnknownPersistsWrongStats() throws {
        let vm = makeVM([question("a"), question("b")])
        let id = vm.current!.word.id
        vm.markUnknown()

        let stats = try context.fetch(FetchDescriptor<WordStats>())
        let s = try XCTUnwrap(stats.first { $0.wordId == id }, "应写入该词的统计")
        XCTAssertEqual(s.seenCount, 1)
        XCTAssertEqual(s.wrongCount, 1, "「只练错题」靠 wrongCount 识别")
        XCTAssertEqual(s.correctCount, 0)
        XCTAssertEqual(s.correctStreak, 0, "错一次应清零连胜")
        XCTAssertNotNil(s.lastSeen)
    }

    func testMarkUnknownOnLastQuestionFinishesSession() throws {
        let vm = makeVM([question("a")])
        vm.markUnknown()

        XCTAssertTrue(vm.finished, "最后一题点「不知道」应结束本轮")
        XCTAssertEqual(vm.wrongRecords.count, 1)
    }

    func testMarkUnknownIgnoredWhenAlreadyAnswered() throws {
        let vm = makeVM([question("a"), question("b")])
        vm.answer(0) // 答对
        let indexBefore = vm.index

        vm.markUnknown()

        XCTAssertEqual(vm.wrongRecords.count, 0, "已作答后点「不知道」不应再记错")
        XCTAssertEqual(vm.index, indexBefore, "已作答后不应再跳题")
        XCTAssertEqual(vm.correctCount, 1)
    }

    func testMarkUnknownWorksInChoiceMode() throws {
        let vm = makeVM([question("a"), question("b")], mode: .choice)
        vm.markUnknown()

        XCTAssertEqual(vm.index, 1)
        XCTAssertEqual(vm.wrongRecords.count, 1)
        XCTAssertEqual(vm.wrongRecords.first?.selectedZh, "不知道")
    }

    // MARK: - 与答错行为一致

    func testMarkUnknownMatchesWrongAnswerStats() throws {
        let vm = makeVM([question("a"), question("b")])
        vm.markUnknown()

        let stats = try context.fetch(FetchDescriptor<WordStats>())
        let s = try XCTUnwrap(stats.first { $0.wordId == "a" })
        // 答错也只加 these：seen +1, wrong +1, streak 归零
        XCTAssertEqual(s.seenCount, 1)
        XCTAssertEqual(s.wrongCount, 1)
        XCTAssertEqual(s.correctCount, 0)
    }
}
