import Foundation

/// DeepSeek 云端判定客户端
///
/// 实测要点（2026-11）：
/// - 该模型默认开启思考，`max_tokens` 会被 reasoning 吃光导致 content 为空；
///   必须传 `"reasoning_effort": "none"` 才会直接输出（约 0.4s，实测 66 次 0 翻转）
/// - 只让它输出 1/0，避免 JSON 解析失败与多余解释
final class DeepSeekClient: CloudJudging {

    private let apiKey: String
    private let model: String
    private let session: URLSession

    init(apiKey: String, model: String = "deepseek-flash", timeout: TimeInterval = 4) {
        self.apiKey = apiKey
        self.model = model
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = timeout
        configuration.timeoutIntervalForResource = timeout
        configuration.waitsForConnectivity = false
        self.session = URLSession(configuration: configuration)
    }

    private static let systemPrompt = """
    你在判断小学生写的单词中文释义是否正确。只输出 1（算对）或 0（算错），不要输出任何其他字符。
    规则：
    1. 与学生答案表达同一事物的算对。
    2. 近义词、上下位词、同类词算错。
    3. 容忍同音错字。
    4. 题目要求中文，答英文一律算错。
    5. 只要答出标准释义中任一义项就算对。
    6. 多了其他成分、构成另一个事物的算错。
    """

    func judge(word: Word, answer: String) async throws -> Bool {
        let userContent = """
        单词：\(word.en)
        标准释义：\(word.zh)
        参考写法：\(word.acceptedAnswers.joined(separator: "、"))
        学生答案：\(answer)
        """

        let payload: [String: Any] = [
            "model": model,
            "temperature": 0,
            "max_tokens": 8,
            "reasoning_effort": "none",
            "messages": [
                ["role": "system", "content": Self.systemPrompt],
                ["role": "user", "content": userContent]
            ]
        ]

        var request = URLRequest(url: URL(string: "https://api.deepseek.com/chat/completions")!)
        request.httpMethod = "POST"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONSerialization.data(withJSONObject: payload)

        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw CloudJudgeError.unavailable
        }

        guard let http = response as? HTTPURLResponse else {
            throw CloudJudgeError.unavailable
        }
        if http.statusCode == 401 || http.statusCode == 403 {
            throw CloudJudgeError.unauthorized
        }
        guard (200..<300).contains(http.statusCode) else {
            throw CloudJudgeError.unavailable
        }

        guard
            let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
            let choices = json["choices"] as? [[String: Any]],
            let message = choices.first?["message"] as? [String: Any],
            let content = message["content"] as? String
        else {
            throw CloudJudgeError.unavailable
        }

        let text = content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let first = text.first else { throw CloudJudgeError.unavailable }
        if first == "1" { return true }
        if first == "0" { return false }
        throw CloudJudgeError.unavailable
    }
}
