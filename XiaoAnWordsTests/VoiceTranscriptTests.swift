import AVFoundation
import XCTest
@testable import XiaoAnWords

/// 语音输入的纯逻辑：识别结果清理与并入输入框
final class VoiceTranscriptTests: XCTestCase {

    // MARK: - clean

    func testCleanStripsTrailingPunctuation() {
        XCTAssertEqual(VoiceTranscript.clean("小汽车。"), "小汽车")
        XCTAssertEqual(VoiceTranscript.clean("小汽车，"), "小汽车")
        XCTAssertEqual(VoiceTranscript.clean("小汽车！？"), "小汽车")
        XCTAssertEqual(VoiceTranscript.clean("小汽车..."), "小汽车")
    }

    func testCleanRemovesSpacesBetweenChineseCharacters() {
        // 识别引擎偶尔会在汉字之间插空格
        XCTAssertEqual(VoiceTranscript.clean("小 汽 车"), "小汽车")
        XCTAssertEqual(VoiceTranscript.clean(" 苹果 。"), "苹果")
    }

    func testCleanKeepsSpaceInsideEnglish() {
        XCTAssertEqual(VoiceTranscript.clean("come on"), "come on")
        XCTAssertEqual(VoiceTranscript.clean("  come   on  "), "come on")
    }

    func testCleanOfPurePunctuationIsEmpty() {
        XCTAssertEqual(VoiceTranscript.clean("。"), "")
        XCTAssertEqual(VoiceTranscript.clean("   "), "")
        XCTAssertEqual(VoiceTranscript.clean(""), "")
    }

    // MARK: - merge

    func testMergeIntoEmptyField() {
        XCTAssertEqual(VoiceTranscript.merge(base: "", transcript: "小汽车。"), "小汽车")
    }

    func testMergeAppendsAfterExistingText() {
        XCTAssertEqual(VoiceTranscript.merge(base: "小", transcript: "汽车"), "小汽车")
        XCTAssertEqual(VoiceTranscript.merge(base: "小汽车", transcript: "和大象"), "小汽车和大象")
    }

    func testMergeKeepsBaseWhenTranscriptIsEmpty() {
        XCTAssertEqual(VoiceTranscript.merge(base: "小汽车", transcript: ""), "小汽车")
        XCTAssertEqual(VoiceTranscript.merge(base: "小汽车", transcript: "。"), "小汽车")
    }

    func testMergeTrimsBaseTrailingSpace() {
        XCTAssertEqual(VoiceTranscript.merge(base: "小汽车  ", transcript: "大象"), "小汽车大象")
    }
}

/// 音量电平：喂静音应该接近 0，喂满幅正弦应该接近 1
final class AudioMeterTests: XCTestCase {

    private func makeBuffer(amplitude: Float) -> AVAudioPCMBuffer {
        let format = AVAudioFormat(standardFormatWithSampleRate: 16_000, channels: 1)!
        let buffer = AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 1_024)!
        buffer.frameLength = 1_024
        if let data = buffer.floatChannelData?[0] {
            for i in 0..<1_024 {
                data[i] = amplitude * sinf(2 * .pi * 440 * Float(i) / 16_000)
            }
        }
        return buffer
    }

    func testSilenceIsZero() {
        let level = AudioMeter.level(of: makeBuffer(amplitude: 0))
        XCTAssertEqual(level, 0, accuracy: 0.01)
    }

    func testLoudSignalIsNearFull() {
        let level = AudioMeter.level(of: makeBuffer(amplitude: 0.5))
        XCTAssertGreaterThan(level, 0.7)
        XCTAssertLessThanOrEqual(level, 1)
    }

    func testLevelStaysInBounds() {
        let level = AudioMeter.level(of: makeBuffer(amplitude: 1.0))
        XCTAssertGreaterThanOrEqual(level, 0)
        XCTAssertLessThanOrEqual(level, 1)
    }
}
