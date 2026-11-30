import Foundation

/// 判定来源，决定统计口径与界面提示
enum JudgeSource: String {
    /// 命中 accept 原样清单
    case exact
    /// 归一化后命中 accept（全半角/标点/程度前缀差异）
    case normalized
    /// 命中本地判定缓存
    case cache
    /// 云端模型判定
    case cloud
    /// 未联网校验：暂按正确，**不计入任何统计**
    case unverified
    /// 未配置 Key 或 Key 无效：按错处理，提醒用户配置
    case configError
    /// 输入为空或仅为标点
    case empty

    /// 是否写入正确率/错误率统计
    var recordsStats: Bool {
        switch self {
        case .unverified, .empty: return false
        default: return true
        }
    }

    /// 是否需要在界面上提示「未校验」
    var needsWarning: Bool { self == .unverified || self == .configError }
}

/// 判定结果
struct Verdict {
    let correct: Bool
    let source: JudgeSource
    /// 云端判定的说明（用于结果页展示，可比空）
    let note: String?

    init(correct: Bool, source: JudgeSource, note: String? = nil) {
        self.correct = correct
        self.source = source
        self.note = note
    }
}

/// 判定器抽象（便于测试注入）
protocol AnswerJudging: AnyObject {
    func judge(word: Word, answer: String) async -> Verdict
}

/// 云端判定抽象
protocol CloudJudging: AnyObject {
    /// 返回 true=算对 / false=算错；抛错表示「无法判定」
    func judge(word: Word, answer: String) async throws -> Bool
}

/// 判定缓存抽象
protocol VerdictCaching: AnyObject {
    func lookup(wordId: String, key: String) -> Bool?
    func store(wordId: String, key: String, correct: Bool)
}

/// 云端判定的错误分类：决定「判错」还是「暂按正确」
enum CloudJudgeError: Error {
    /// 401/403 —— Key 未配置或无效
    case unauthorized
    /// 超时、无网、5xx、返回内容不可解析 —— 属于环境问题，不能算孩子错
    case unavailable
}

/// 固定结果的云端桩：仅用于截图/自测，配合 `--demo-cloud-*` 启动参数
final class StubCloud: CloudJudging {
    private let result: Result<Bool, Error>
    init(result: Result<Bool, Error>) { self.result = result }
    func judge(word: Word, answer: String) async throws -> Bool { try result.get() }
}

// MARK: - 主判定器

/// 手打释义判定：accept 精确命中 → 归一化命中 → 本地缓存 → 云端兜底
@MainActor
final class TypedAnswerJudge: AnswerJudging {

    /// wordId → 归一化后的可接受写法集合
    private let acceptIndex: [String: Set<String>]
    private let cache: VerdictCaching
    private let cloud: CloudJudging
    private let hasAPIKey: () -> Bool

    init(
        words: [Word],
        cache: VerdictCaching,
        cloud: CloudJudging,
        hasAPIKey: @escaping () -> Bool
    ) {
        self.cache = cache
        self.cloud = cloud
        self.hasAPIKey = hasAPIKey
        self.acceptIndex = Self.buildIndex(words)
    }

    static func buildIndex(_ words: [Word]) -> [String: Set<String>] {
        var index: [String: Set<String>] = [:]
        for word in words {
            var forms: Set<String> = []
            for accepted in word.acceptedAnswers {
                for variant in AnswerNormalizer.candidates(for: accepted) {
                    forms.insert(variant)
                }
            }
            index[word.id] = forms
        }
        return index
    }

    func judge(word: Word, answer: String) async -> Verdict {
        let trimmed = answer.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !AnswerNormalizer.canonical(trimmed).isEmpty else {
            return Verdict(correct: false, source: .empty)
        }

        // 1. 原样精确命中（不联网）
        if word.acceptedAnswers.contains(trimmed) {
            return Verdict(correct: true, source: .exact)
        }

        // 2. 归一化后命中（不联网）
        let candidates = AnswerNormalizer.candidates(for: trimmed)
        if let forms = acceptIndex[word.id], candidates.contains(where: { forms.contains($0) }) {
            return Verdict(correct: true, source: .normalized)
        }

        // 3. 本地缓存
        let cacheKey = AnswerNormalizer.canonical(trimmed)
        if let hit = cache.lookup(wordId: word.id, key: cacheKey) {
            return Verdict(correct: hit, source: .cache)
        }

        // 4. 未配置 Key：按错处理，让用户立刻发现配置问题
        //    （若这里也「暂按正确」，所有答案都会算对，统计彻底失真）
        guard hasAPIKey() else {
            return Verdict(correct: false, source: .configError, note: "请在设置中填写 API Key")
        }

        // 5. 云端判定
        do {
            let correct = try await cloud.judge(word: word, answer: trimmed)
            cache.store(wordId: word.id, key: cacheKey, correct: correct)
            return Verdict(correct: correct, source: .cloud)
        } catch CloudJudgeError.unauthorized {
            return Verdict(correct: false, source: .configError, note: "API Key 无效或已过期")
        } catch {
            // 网络超时等：暂按正确，且不计入统计
            return Verdict(correct: true, source: .unverified, note: "本题未联网校验")
        }
    }
}
