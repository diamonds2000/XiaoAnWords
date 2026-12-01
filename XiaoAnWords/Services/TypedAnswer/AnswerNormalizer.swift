import Foundation

/// 手打释义的归一化。
///
/// 只做「不改变词义」的形态归一，**不做同义扩展**——同义判断交给 `accept` 清单和 LLM。
/// 特别地：不剥离词尾「的」，因为 `我的 → 我` 会与 `I` 的释义撞车；
/// 「热的 ↔ 热」这类差异已由词库的 accept 清单直接覆盖。
enum AnswerNormalizer {

    /// 程度副词前缀：`很大 → 大`、`好热 → 热`、`太热了 → 热`
    private static let degreePrefixes = ["非常", "特别", "很", "好", "真", "太", "超", "挺", "最"]

    /// 句末语气词：`找到了 → 找到`
    private static let trailingParticles: Set<Character> = ["了", "啦", "呀", "哦", "呢", "吧"]

    /// 主入口：返回全部等价候选形式（首项为最保守的原样形式）
    static func candidates(for raw: String) -> [String] {
        let base = canonical(raw)
        guard !base.isEmpty else { return [] }

        var out: [String] = [base]
        var queue: [String] = [base]
        var seen: Set<String> = [base]

        // 反复剥离，直到稳定（如「太好了」→ 去语气词 → 剥「太」）
        var guardCount = 0
        while let current = queue.popLast(), guardCount < 8 {
            guardCount += 1
            var next: [String] = []

            let noTail = stripTrailingParticles(current)
            if noTail != current, !noTail.isEmpty { next.append(noTail) }

            let noPrefix = stripDegreePrefix(current)
            if noPrefix != current, !noPrefix.isEmpty { next.append(noPrefix) }

            for candidate in next where !seen.contains(candidate) {
                seen.insert(candidate)
                out.append(candidate)
                queue.append(candidate)
            }
        }

        // 数字写法互换：「十二」↔「12」。
        // 语音识别常把中文数字转成阿拉伯数字，而 accept 里存的是中文写法。
        if let number = NumeralConverter.toArabic(base) {
            let arabic = String(number)
            if !seen.contains(arabic) {
                seen.insert(arabic)
                out.append(arabic)
            }
        }
        if let number = Int(base),
           let chinese = NumeralConverter.toChinese(number),
           !seen.contains(chinese) {
            seen.insert(chinese)
            out.append(chinese)
        }

        return out
    }

    /// 判定的标准形式：全半角、繁转简、去空白与标点、小写化
    static func canonical(_ raw: String) -> String {
        var text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return "" }

        // 全角 → 半角
        text = text.applyingTransform(.fullwidthToHalfwidth, reverse: false) ?? text
        // 繁 → 简（ICU transform 名称，StringTransform 无内置成员）
        text = text.applyingTransform(StringTransform(rawValue: "Traditional-Simplified"), reverse: false) ?? text
        // 去掉空白与常见标点
        text = text.filter { character in
            !character.isWhitespace && !character.isPunctuation && !character.isSymbol
        }
        return text.lowercased()
    }

    // MARK: - 私有

    private static func stripTrailingParticles(_ text: String) -> String {
        var result = text
        while let last = result.last, result.count > 1, trailingParticles.contains(last) {
            result.removeLast()
        }
        return result
    }

    private static func stripDegreePrefix(_ text: String) -> String {
        for prefix in degreePrefixes where text.hasPrefix(prefix) && text.count > prefix.count {
            return String(text.dropFirst(prefix.count))
        }
        return text
    }
}
