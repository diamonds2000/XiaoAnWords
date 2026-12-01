import XCTest
@testable import XiaoAnWords

/// 数字写法互换：语音识别把「十二」转成「12」时仍能判对
final class NumeralConverterTests: XCTestCase {

    // MARK: - 中文 → 阿拉伯

    func testArabicFromChinese() {
        let cases: [(String, Int)] = [
            ("零", 0), ("一", 1), ("两", 2), ("十", 10),
            ("十一", 11), ("十二", 12), ("十五", 15), ("二十", 20),
            ("二十三", 23), ("百", 100), ("一百", 100),
            ("一百零一", 101), ("一百一十", 110), ("一千", 1000)
        ]
        for (text, expected) in cases {
            XCTAssertEqual(NumeralConverter.toArabic(text), expected, "「\(text)」应解析为 \(expected)")
        }
    }

    func testArabicRejectsInvalidForms() {
        // 连写的中文数字不是规范写法，不能算成 3，否则「一二」会误判成 two
        for text in ["一二", "十十", "百十", "hello", "", "十二三", "零百"] {
            XCTAssertNil(NumeralConverter.toArabic(text), "「\(text)」不应被解析为数字")
        }
    }

    // MARK: - 阿拉伯 → 中文

    func testChineseFromArabic() {
        let cases: [(Int, String)] = [
            (0, "零"), (1, "一"), (10, "十"), (12, "十二"), (20, "二十"),
            (23, "二十三"), (100, "一百"), (101, "一百零一"),
            (110, "一百一十"), (1000, "一千")
        ]
        for (number, expected) in cases {
            XCTAssertEqual(NumeralConverter.toChinese(number), expected, "\(number) 应写作「\(expected)」")
        }
    }

    func testChineseFromArabicOutOfRange() {
        XCTAssertNil(NumeralConverter.toChinese(-1))
        XCTAssertNil(NumeralConverter.toChinese(10000))
    }

    // MARK: - 往返一致

    func testRoundTripForSmallNumbers() {
        for number in 0...999 {
            guard let chinese = NumeralConverter.toChinese(number) else {
                XCTFail("\(number) 应能转成中文")
                continue
            }
            XCTAssertEqual(NumeralConverter.toArabic(chinese), number,
                           "\(number) → 「\(chinese)」→ 应还原为 \(number)")
        }
    }

    // MARK: - 归一化层接线

    func testNormalizerOffersBothNotations() {
        // 「12」应产生「十二」候选，反之亦然
        XCTAssertTrue(AnswerNormalizer.candidates(for: "12").contains("十二"))
        XCTAssertTrue(AnswerNormalizer.candidates(for: "十二").contains("12"))
        // 全角数字也要能对
        XCTAssertTrue(AnswerNormalizer.candidates(for: "１２").contains("十二"))
    }

    func testNormalizerLeavesNonNumbersAlone() {
        let candidates = AnswerNormalizer.candidates(for: "汽车站")
        XCTAssertEqual(candidates, ["汽车站"], "非数字不应被改写")
    }
}
