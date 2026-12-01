import AVFoundation
import Foundation
import Speech

/// 语音输入：把中文口述实时转成文字，回填到手打释义的输入框
///
/// 只用系统 `SFSpeechRecognizer` + `AVAudioEngine`，不依赖任何第三方 SDK。
/// 结束录音有三种触发：用户再点一次按钮、识别出最终结果、连续静音超过阈值。
@MainActor
final class VoiceInputService: ObservableObject {

    enum VoiceState: Equatable {
        case idle
        /// 正在申请权限 / 启动音频引擎
        case preparing
        case listening
        /// 权限被拒，需要在系统设置里开启
        case denied(reason: String)
        /// 设备不支持、服务不可用、识别出错
        case failed(reason: String)
    }

    @Published private(set) var state: VoiceState = .idle
    /// 本次录音识别到的文字（不含开始录音前输入框里已有的内容）
    @Published private(set) var transcript = ""
    /// 输入音量 0...1，用于按钮外圈的音量环
    @Published private(set) var level: Double = 0

    /// 是否处在「正在录音」的流程中（含准备阶段）
    var isBusy: Bool { state == .preparing || state == .listening }

    /// 开始录音前的输入框内容 + 本次识别结果，即输入框应显示的文字
    var mergedText: String {
        VoiceTranscript.merge(base: baseText, transcript: transcript)
    }

    private var baseText = ""
    private var engine: AVAudioEngine?
    private var request: SFSpeechAudioBufferRecognitionRequest?
    private var task: SFSpeechRecognitionTask?
    private var silenceWatcher: Task<Void, Never>?
    private var mockTask: Task<Void, Never>?
    private var lastSpeechAt = Date.distantPast
    private var hasHeardSpeech = false
    /// 主动停止时忽略回调里的错误（cancel 必然回吐一次 error）
    private var isStopping = false

    /// 说完多久没新结果就自动结束
    private static let silenceLimit: TimeInterval = 2.2

    // MARK: - 对外

    func start(baseText: String) async {
        guard !isBusy else { return }
        self.baseText = baseText
        transcript = ""
        level = 0
        hasHeardSpeech = false
        isStopping = false
        state = .preparing

        if ProcessInfo.processInfo.arguments.contains("--demo-voice") {
            runMockRecognition()
            return
        }

        guard let recognizer = SFSpeechRecognizer(locale: Locale(identifier: "zh-CN")) else {
            state = .failed(reason: "这台设备暂不支持中文语音识别。")
            return
        }
        guard recognizer.isAvailable else {
            state = .failed(reason: "语音识别服务暂时不可用，请稍后再试。")
            return
        }

        switch await requestPermissions() {
        case .granted:
            break
        case .micDenied:
            state = .denied(reason: "需要麦克风权限才能语音输入。\n请到 设置 › 隐私与安全性 › 麦克风 中打开「小安背单词」。")
            return
        case .speechDenied:
            state = .denied(reason: "需要语音识别权限才能把说的话转成文字。\n请到 设置 › 隐私与安全性 › 语音识别 中打开「小安背单词」。")
            return
        }

        do {
            try startEngine(recognizer: recognizer)
            state = .listening
            startSilenceWatcher()
        } catch let error as VoiceInputError {
            stopEngine()
            state = .failed(reason: error.errorDescription ?? "无法开始录音。")
        } catch {
            stopEngine()
            state = .failed(reason: "无法开始录音：\(error.localizedDescription)")
        }
    }

    func stop() {
        mockTask?.cancel()
        mockTask = nil
        silenceWatcher?.cancel()
        silenceWatcher = nil
        stopEngine()
        level = 0
        if isBusy { state = .idle }
    }

    /// 丢弃当前状态与识别文字（切题、关闭提示时调用）
    func reset() {
        stop()
        transcript = ""
        baseText = ""
        state = .idle
    }

    // MARK: - 权限

    private enum PermissionResult { case granted, micDenied, speechDenied }

    private func requestPermissions() async -> PermissionResult {
        let speechStatus = await withCheckedContinuation { (cont: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { cont.resume(returning: $0) }
        }
        guard speechStatus == .authorized else { return .speechDenied }

        let micGranted = await AVAudioApplication.requestRecordPermission()
        return micGranted ? .granted : .micDenied
    }

    // MARK: - 音频与识别

    private func startEngine(recognizer: SFSpeechRecognizer) throws {
        let session = AVAudioSession.sharedInstance()
        // measurement 关闭系统音效处理，识别更准；duckOthers 避免影响背景音
        try session.setCategory(.playAndRecord, mode: .measurement, options: [.duckOthers, .defaultToSpeaker])
        try session.setActive(true, options: .notifyOthersOnDeactivation)

        // 没有输入设备时访问 engine.inputNode 会直接 abort（SIGABRT，抛不出错误），
        // 必须先确认设备可用。模拟器未接麦克风时就会命中。
        guard session.isInputAvailable else {
            try? session.setActive(false, options: .notifyOthersOnDeactivation)
            throw VoiceInputError.noInputDevice
        }

        let engine = AVAudioEngine()
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = true
        req.taskHint = .dictation
        // 不强制设备端识别：有网时走服务器更准，弱网时系统会自动回落设备端

        let input = engine.inputNode
        let format = input.outputFormat(forBus: 0)
        // 音频回调在后台线程，把 request 装进盒子里，避免跨线程访问 @MainActor 状态
        let box = RequestBox(request: req)
        input.installTap(onBus: 0, bufferSize: 1024, format: format) { buffer, _ in
            box.request?.append(buffer)
            let measured = AudioMeter.level(of: buffer)
            Task { @MainActor [weak self] in
                self?.applyLevel(measured)
            }
        }

        engine.prepare()
        try engine.start()

        self.engine = engine
        self.request = req
        self.task = recognizer.recognitionTask(with: req) { [weak self] result, error in
            Task { @MainActor in
                self?.handle(result: result, error: error)
            }
        }
    }

    private func stopEngine() {
        isStopping = true
        if let engine {
            if engine.isRunning { engine.stop() }
            engine.inputNode.removeTap(onBus: 0)
        }
        request?.endAudio()
        task?.cancel()
        engine = nil
        request = nil
        task = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func handle(result: SFSpeechRecognitionResult?, error: Error?) {
        if let result {
            let cleaned = VoiceTranscript.clean(result.bestTranscription.formattedString)
            if cleaned != transcript { transcript = cleaned }
            hasHeardSpeech = !cleaned.isEmpty
            lastSpeechAt = Date()
            if result.isFinal {
                stop()
                return
            }
        }
        if error != nil, !isStopping {
            stopEngine()
            state = .failed(reason: "没听清，请再说一次。")
            level = 0
        }
    }

    private func applyLevel(_ value: Double) {
        guard state == .listening else { return }
        // 变化太小就不刷新，避免每帧都触发界面重绘
        if abs(value - level) > 0.06 { level = value }
    }

    /// 说话后静默超过阈值就自动停下来，孩子不必再找按钮
    private func startSilenceWatcher() {
        silenceWatcher?.cancel()
        silenceWatcher = Task { [weak self] in
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: 400_000_000)
                guard let self else { return }
                guard self.state == .listening else { return }
                if self.hasHeardSpeech,
                   Date().timeIntervalSince(self.lastSpeechAt) > Self.silenceLimit {
                    self.stop()
                    return
                }
            }
        }
    }

    // MARK: - 演示 / UI 测试用的假识别

    private func runMockRecognition() {
        state = .listening
        hasHeardSpeech = true
        lastSpeechAt = Date()
        mockTask?.cancel()
        mockTask = Task { [weak self] in
            for step in ["小", "小汽", "小汽车"] {
                try? await Task.sleep(nanoseconds: 400_000_000)
                guard let self, !Task.isCancelled else { return }
                self.transcript = step
                self.level = 0.72
            }
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard let self, !Task.isCancelled else { return }
            // 截图用：停在「正在听」的状态，不自动收尾
            if ProcessInfo.processInfo.arguments.contains("--demo-voice-hold") { return }
            self.stop()
        }
    }
}

// MARK: - 错误

enum VoiceInputError: LocalizedError {
    case noInputDevice

    var errorDescription: String? {
        switch self {
        case .noInputDevice:
            return "没有找到可用的麦克风。"
        }
    }
}

// MARK: - 音频回调用的无隔离盒子

/// 音频 tap 回调运行在实时线程，不能碰 `@MainActor` 的状态，
/// 因此把 request 存进这个普通对象里带进闭包。
private final class RequestBox: @unchecked Sendable {
    var request: SFSpeechAudioBufferRecognitionRequest?
    init(request: SFSpeechAudioBufferRecognitionRequest?) {
        self.request = request
    }
}

/// 从 PCM 缓冲估音量，映射到 0...1 供 UI 做音量环
enum AudioMeter {
    static func level(of buffer: AVAudioPCMBuffer) -> Double {
        guard let channel = buffer.floatChannelData?[0] else { return 0 }
        let frames = Int(buffer.frameLength)
        guard frames > 0 else { return 0 }
        var sum: Float = 0
        for i in 0..<frames {
            let v = channel[i]
            sum += v * v
        }
        let rms = sqrt(sum / Float(frames))
        let db = 20 * log10(max(rms, 1e-7))
        // -50 dB 当作静音，0 dB 当作满格
        return Double(min(1, max(0, (db + 50) / 50)))
    }
}

// MARK: - 文本处理

enum VoiceTranscript {
    /// 把识别结果并入输入框：保留开始前已有的内容，把口述接在后面
    static func merge(base: String, transcript: String) -> String {
        let tail = clean(transcript)
        guard !tail.isEmpty else { return base }
        let head = base.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !head.isEmpty else { return tail }
        return head + tail
    }

    /// 清理识别结果：压缩空白、去首尾空白与句末标点
    ///
    /// 语音识别常自带「小汽车。」这种句号，进输入框既难看也没意义。
    static func clean(_ raw: String) -> String {
        var s = raw.replacingOccurrences(of: "\\s+", with: " ", options: .regularExpression)
        // 识别引擎有时在汉字之间插空格，中文不需要
        s = s.replacingOccurrences(of: "(?<=[一-龥]) (?=[一-龥])", with: "", options: .regularExpression)
        s = s.trimmingCharacters(in: .whitespacesAndNewlines)
        let trailing: Set<Character> = [
            "。", "．", ".", "，", ",", "、", "！", "!", "？", "?",
            "；", ";", "：", ":", "…", "~", "～"
        ]
        while let last = s.last, trailing.contains(last) {
            s.removeLast()
        }
        return s.trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
