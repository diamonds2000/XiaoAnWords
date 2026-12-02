import Foundation

/// 中文数字与阿拉伯数字互转，只为答题判定服务。
///
/// 背景：语音识别经常把「十二」直接转写成「12」，而词库 accept 里存的是中文写法。
/// 不转换的话这类答案只能落到云端判定，没配 Key 时就会被判错。
///
/// 只做**严格**解析：不接受「一二」这种连写，避免「一二」被算成 2 而误判。
enum NumeralConverter {

    private static let digitChars: [Character: Int] = [
        "零": 0, "〇": 0, "一": 1, "二": 2, "两": 2, "三": 3, "四": 4,
        "五": 5, "六": 6, "七": 7, "八": 8, "九": 9
    ]
    private static let unitChars: [Character: Int] = ["十": 10, "百": 100, "千": 1000]
    private static let digitNames = ["零", "一", "二", "三", "四", "五", "六", "七", "八", "九"]
    private static let unitNames = ["", "十", "百", "千"]

    // MARK: - 中文 → 阿拉伯

    /// 「十二」→ 12，「一百零一」→ 101；不是规范中文数字时返回 nil
    static func toArabic(_ text: String) -> Int? {
        guard !text.isEmpty, text.count <= 8 else { return nil }

        var total = 0
        var pending: Int? = nil
        var lastUnit = Int.max
        var sawUnit = false

        for character in text {
            if let digit = digitChars[character] {
                // 连写非法，唯一例外是「零」后面接数字（一百零一）
                if let current = pending, current != 0 { return nil }
                pending = digit
            } else if let unit = unitChars[character] {
                guard unit < lastUnit else { return nil }
                // 「零百」这种把 0 当系数的不合法
                guard pending != 0 else { return nil }
                // 「百十」这种连续无系数单位不合法（应为「一百一十」）
                if pending == nil, sawUnit { return nil }
                total += (pending ?? 1) * unit
                lastUnit = unit
                pending = nil
                sawUnit = true
            } else {
                return nil
            }
        }

        if let last = pending { total += last }
        guard sawUnit || pending != nil else { return nil }
        guard total >= 0, total <= 9999 else { return nil }
        return total
    }

    // MARK: - 阿拉伯 → 中文

    /// 12 → 「十二」，100 → 「一百」；超出 0...9999 返回 nil
    static func toChinese(_ number: Int) -> String? {
        guard number >= 0, number <= 9999 else { return nil }
        if number == 0 { return "零" }

        var result = ""
        var remaining = number
        var unitIndex = 0
        var pendingZero = false

        while remaining > 0 {
            let digit = remaining % 10
            if digit == 0 {
                if !result.isEmpty { pendingZero = true }
            } else {
                if pendingZero {
                    result = "零" + result
                    pendingZero = false
                }
                result = digitNames[digit] + unitNames[unitIndex] + result
            }
            remaining /= 10
            unitIndex += 1
        }

        // 10-19 说「十X」而不是「一十X」
        if result.hasPrefix("一十") { result.removeFirst() }
        return result
    }
}
