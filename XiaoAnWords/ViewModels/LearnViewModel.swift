import Foundation
import SwiftData
import SwiftUI
import AudioToolbox

/// 构建/读取本轮题目
enum SessionBuilder {
    /// - Parameter skipArticles: 手打模式下跳过冠词（a/an/the 打字成本高且无学习价值）
    static func build(level: Int, count: Int, wrongOnly: Bool,
                      modelContext: ModelContext,
                      skipArticles: Bool = false) -> [QuizQuestion] {
        var pool = WordBank.words(for: level)
        if skipArticles {
            pool = pool.filter { !$0.isTypedSkipped }
        }
        let desc = FetchDescriptor<WordStats>()
        let all = (try? modelContext.fetch(desc)) ?? []
        let dict = Dictionary(uniqueKeysWithValues: all.map { ($0.wordId, $0) })
        return QuizEngine.makeSession(pool: pool, stats: dict,
                                      count: count, wrongOnly: wrongOnly)
    }
}

/// 答题方式
enum AnswerMode {
    case choice   // 六选一
    case typed    // 手打中文释义
}

/// 手打模式的反馈状态
enum TypedFeedback: Equatable {
    case retry        // 首次答错，给一次重试机会（不计错）
    case correct      // 答对
    case wrong        // 两次都错，揭示答案
    case needsConfig  // 未配置 / Key 无效，需要用户去设置
    case unverified   // 未联网校验，暂按正确
}

/// 答题状态机
@MainActor
final class LearnViewModel: ObservableObject {
    let questions: [QuizQuestion]
    private let modelContext: ModelContext
    private let soundEnabled: Bool
    let autoNext: Bool
    let mode: AnswerMode
    private let judge: TypedAnswerJudge?

    @Published var index = 0
    @Published var selected: Int? = nil
    @Published var isAnswered = false
    @Published var correctCount = 0
    @Published var wrongRecords: [WrongRecord] = []
    @Published var finished = false
    @Published var startTime = Date()

    // 手打模式状态
    @Published var typedText = ""
    @Published var typedFeedback: TypedFeedback? = nil
    @Published var isJudging = false
    /// 是否已用过重试机会
    @Published private(set) var typedRetried = false

    init(questions: [QuizQuestion], modelContext: ModelContext,
         soundEnabled: Bool, autoNext: Bool,
         mode: AnswerMode = .choice, judge: TypedAnswerJudge? = nil) {
        self.questions = questions
        self.modelContext = modelContext
        self.soundEnabled = soundEnabled
        self.autoNext = autoNext
        self.mode = mode
        self.judge = judge
    }

    var current: QuizQuestion? {
        guard index < questions.count else { return nil }
        return questions[index]
    }
    var total: Int { questions.count }
    var progress: Double { total == 0 ? 0 : Double(index) / Double(total) }

    func answer(_ optionIndex: Int) {
        guard !isAnswered, let q = current else { return }
        selected = optionIndex
        isAnswered = true
        let correct = (optionIndex == q.correctIndex)
        if correct { correctCount += 1 }
        else { wrongRecords.append(WrongRecord(question: q, selectedZh: q.options[optionIndex])) }
        recordStats(wordId: q.word.id, correct: correct)
        playFeedback(correct: correct)

        if autoNext {
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.2) { [weak self] in
                self?.next()
            }
        }
    }

    /// 「不知道」：直接判错并跳到下一题
    ///
    /// 不占「再想想」的重试机会，也不展示正确释义——点了就是不会。
    /// 错词进 wrongRecords（结果页展示）并写入统计（「只练错题」能再练到）。
    func markUnknown() {
        guard !isAnswered, !isJudging, let q = current else { return }
        isAnswered = true
        wrongRecords.append(WrongRecord(question: q, selectedZh: "不知道"))
        recordStats(wordId: q.word.id, correct: false)
        playFeedback(correct: false)
        next()
    }

    func next() {
        guard isAnswered else { return }
        if index + 1 < total {
            index += 1
            selected = nil
            isAnswered = false
            typedText = ""
            typedFeedback = nil
            typedRetried = false
        } else {
            finished = true
            save()
        }
    }

    // MARK: - 手打模式判定

    var canSubmitTyped: Bool {
        !isJudging && !isAnswered
            && !typedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    func submitTyped() async {
        guard mode == .typed, !isAnswered, !isJudging,
              let q = current, let judge else { return }
        let answer = typedText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !answer.isEmpty else { return }

        isJudging = true
        let verdict = await judge.judge(word: q.word, answer: answer)
        isJudging = false

        switch verdict.source {
        case .empty:
            return

        case .configError:
            // 配置问题：直接判错并提示，否则正确率会虚高
            markWrong(question: q, selectedZh: answer)
            typedFeedback = .needsConfig

        case .unverified:
            // 网络问题不算孩子错：判对但**不计入任何统计**
            isAnswered = true
            correctCount += 1
            typedFeedback = .unverified

        case .exact, .normalized, .cache, .cloud:
            if verdict.correct {
                isAnswered = true
                correctCount += 1
                typedFeedback = .correct
                recordStats(wordId: q.word.id, correct: true,
                            advanceStreak: !typedRetried)
                playFeedback(correct: true)
                scheduleAutoNext()
            } else if !typedRetried {
                // 首次答错：给一次「再想想」，不计错、不写统计
                typedRetried = true
                typedFeedback = .retry
            } else {
                markWrong(question: q, selectedZh: answer)
                typedFeedback = .wrong
            }
        }
    }

    private func markWrong(question q: QuizQuestion, selectedZh: String) {
        isAnswered = true
        wrongRecords.append(WrongRecord(question: q, selectedZh: selectedZh))
        recordStats(wordId: q.word.id, correct: false)
        playFeedback(correct: false)
        scheduleAutoNext(delay: 2.5)
    }

    private func scheduleAutoNext(delay: TimeInterval = 1.2) {
        guard autoNext else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + delay) { [weak self] in
            self?.next()
        }
    }

    // MARK: - 统计更新
    /// - Parameter advanceStreak: 是否推进「掌握」进度。重试后答对不推进，
    ///   否则「错一次 → 蒙对」会被计入已掌握
    private func recordStats(wordId: String, correct: Bool, advanceStreak: Bool = true) {
        let desc = FetchDescriptor<WordStats>(predicate: #Predicate { $0.wordId == wordId })
        let existing = (try? modelContext.fetch(desc))?.first
        let s = existing ?? WordStats(wordId: wordId)
        if existing == nil { modelContext.insert(s) }
        s.seenCount += 1
        if correct {
            s.correctCount += 1
            if advanceStreak { s.correctStreak += 1 }
        } else {
            s.wrongCount += 1
            s.correctStreak = 0
        }
        s.lastSeen = Date()
    }

    private func save() {
        try? modelContext.save()
    }

    private func playFeedback(correct: Bool) {
        guard soundEnabled else { return }
        // 系统短音：正确 1004(也可用 1057)，错误 1003
        let id = correct ? SystemSoundID(1057) : SystemSoundID(1003)
        AudioServicesPlaySystemSound(id)
    }

    var accuracy: Double {
        total == 0 ? 0 : Double(correctCount) / Double(total)
    }
    var elapsed: TimeInterval { Date().timeIntervalSince(startTime) }
}
