import SwiftUI

struct QuizView: View {
    @ObservedObject var vm: LearnViewModel
    var onQuit: () -> Void
    var onFinished: () -> Void

    @FocusState private var inputFocused: Bool
    @State private var showRetryShake = false
    @StateObject private var voice = VoiceInputService()
    @State private var showVoiceAlert = false
    @State private var voiceAlertMessage = ""

    var body: some View {
        VStack(spacing: 0) {
            header
            if vm.mode == .typed {
                typedContent
            } else {
                choiceContent
            }
        }
        .background(Theme.bg.ignoresSafeArea())
        .onChange(of: vm.finished) { _, finished in
            if finished { onFinished() }
        }
        .onChange(of: vm.index) { _, _ in
            // 切题：丢掉上一题残留的语音状态
            voice.reset()
            // 不把焦点交给输入框：本应用默认走语音，自动弹键盘会把答题区顶上去。
            // 需要打字时点一下输入框即可。
            if vm.mode == .typed { inputFocused = false }
        }
        .onChange(of: voice.transcript) { _, _ in
            // 边听边回填，识别到哪写到哪
            guard !vm.isAnswered else { return }
            let merged = voice.mergedText
            if !merged.isEmpty { vm.typedText = merged }
        }
        .onChange(of: voice.state) { _, newState in
            switch newState {
            case .denied(let reason), .failed(let reason):
                voiceAlertMessage = reason
                showVoiceAlert = true
            default:
                break
            }
        }
        .alert("无法使用语音输入", isPresented: $showVoiceAlert) {
            Button("知道了", role: .cancel) { voice.reset() }
        } message: {
            Text(voiceAlertMessage)
        }
        .onDisappear { voice.stop() }
        .task {
            await handleDemoArguments()
        }
    }

    // MARK: - 顶栏

    private var header: some View {
        HStack(spacing: 16) {
            Button { onQuit() } label: {
                Image(systemName: "xmark.circle.fill")
                    .font(.system(size: 28))
                    .foregroundColor(Theme.inkSoft.opacity(0.6))
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("quitQuizButton")
            VStack(alignment: .leading, spacing: 4) {
                Text("\(vm.index + 1) / \(vm.total)")
                    .font(.system(size: 15, weight: .bold, design: .rounded))
                    .foregroundColor(Theme.inkSoft)
                ProgressView(value: vm.progress + (vm.isAnswered ? Double(1)/Double(max(vm.total,1)) : 0), total: 1)
                    .tint(Theme.mintDeep)
                    .frame(height: 8)
            }
            Text("\(vm.correctCount) ✓")
                .font(.system(size: 17, weight: .bold, design: .rounded))
                .foregroundColor(Theme.correct)
            unknownButton
        }
        .padding(.horizontal, 28).padding(.top, 20)
    }

    /// 右上角小按钮：不会就跳过本题，算一次错
    private var unknownButton: some View {
        Button {
            voice.stop()
            vm.markUnknown()
        } label: {
            Text("不知道")
                .font(.system(size: 15, weight: .semibold, design: .rounded))
                .foregroundColor(Theme.inkSoft)
                .frame(height: 34)
                .padding(.horizontal, 14)
                .background(Capsule().fill(Theme.card))
                .overlay(Capsule().stroke(Theme.inkSoft.opacity(0.28), lineWidth: 1.5))
                .contentShape(Capsule())
                // 视觉上小一点，但点击区域补到 44pt
                .padding(.vertical, 5)
        }
        .buttonStyle(.plain)
        .disabled(vm.isAnswered || vm.isJudging)
        .opacity(vm.isAnswered || vm.isJudging ? 0.35 : 1)
        .accessibilityIdentifier("unknownButton")
    }

    // MARK: - 六选一

    private var choiceContent: some View {
        VStack(spacing: 0) {
            Spacer()

            if let q = vm.current {
                wordCard(for: q, feedback: choiceFeedback(q))
                    .padding(.horizontal, 36)
            }

            Spacer()

            if let q = vm.current {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 14),
                                    GridItem(.flexible(), spacing: 14)], spacing: 14) {
                    ForEach(Array(q.options.enumerated()), id: \.offset) { idx, opt in
                        optionButton(idx: idx, text: opt)
                    }
                }
                .padding(.horizontal, 28)

                if !vm.autoNext {
                    nextButton
                        .padding(.horizontal, 28).padding(.top, 18)
                }
            }
            Spacer().frame(height: 28)
        }
    }

    private func choiceFeedback(_ q: QuizQuestion) -> (text: String, color: Color)? {
        guard vm.isAnswered else { return nil }
        if vm.selected == q.correctIndex {
            return ("答对了！", Theme.correct)
        }
        return ("正确释义：\(q.options[q.correctIndex])", Theme.wrong)
    }

    // MARK: - 手打释义

    private var typedContent: some View {
        VStack(spacing: 0) {
            if !KeychainStore.hasAPIKey {
                apiKeyWarning
                    .padding(.horizontal, 28)
                    .padding(.top, 16)
            }

            GeometryReader { geo in
                ScrollView {
                    VStack(spacing: 0) {
                        Spacer(minLength: 20)

                        if let q = vm.current {
                            wordCard(for: q, feedback: nil)
                                .padding(.horizontal, 36)
                        }

                        Spacer().frame(height: 30)

                        inputField

                        Spacer().frame(height: 16)

                        feedbackLine
                            .frame(height: 44)

                        Spacer().frame(height: 20)

                        typedActionButton

                        Spacer(minLength: 20)
                    }
                    .frame(minHeight: geo.size.height, alignment: .center)
                }
                .scrollDismissesKeyboard(.interactively)
            }
        }
    }

    /// 未配置 Key 的常驻警告：必须在答题前就可见，否则孩子会莫名全错
    private var apiKeyWarning: some View {
        HStack(spacing: 10) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundColor(Theme.warn)
            VStack(alignment: .leading, spacing: 2) {
                Text("未配置 API Key")
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .foregroundColor(Theme.ink)
                Text("只能在词库已有写法内判定，请到设置页填写")
                    .font(.system(size: 13))
                    .foregroundColor(Theme.inkSoft)
            }
            Spacer()
        }
        .padding(.horizontal, 16).padding(.vertical, 12)
        .background(
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .fill(Theme.warn.opacity(0.14))
        )
    }

    private var inputField: some View {
        let border: Color = {
            switch vm.typedFeedback {
            case .correct: return Theme.correct
            case .wrong, .needsConfig: return Theme.wrong
            case .retry: return Theme.warn
            default: return Theme.mint.opacity(0.5)
            }
        }()

        // 用 HStack 而不是把按钮叠在 TextField 上：TextField 是 UIKit 包装视图，
        // 叠放时会抢走点击，导致麦克风按钮偶发点不动
        return HStack(spacing: 0) {
            TextField("输入中文意思", text: $vm.typedText)
                .font(.system(size: 30, weight: .semibold, design: .rounded))
                .multilineTextAlignment(.center)
                .foregroundColor(Theme.ink)
                .tint(Theme.mintDeep)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.done)
                .focused($inputFocused)
                .onSubmit { Task { await submit() } }
                .disabled(vm.isAnswered || vm.isJudging)
                // 左边留出与右侧按钮区等宽的空间，文字仍然是居中
                .padding(.leading, 68)
                .padding(.vertical, 22)

            micButton
                .padding(.leading, 8)
                .padding(.trailing, 14)
        }
        .frame(maxWidth: 560)
        .background(
            RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Theme.card)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .stroke(border, lineWidth: 2.5)
        )
        .offset(x: showRetryShake ? 8 : 0)
        .animation(.default, value: showRetryShake)
        .padding(.horizontal, 36)
    }

    /// 输入框右端的麦克风按钮：点一下开始听，再点一下结束
    private var micButton: some View {
        let listening = voice.state == .listening
        let preparing = voice.state == .preparing
        let active = listening || preparing
        let tint = active ? Theme.wrong : Theme.mintDeep

        return Button {
            Task { await toggleVoice() }
        } label: {
            ZStack {
                // 录音时才有环：轨道 + 随音量生长的弧，内圆缩小让环露在外面
                if active {
                    Circle()
                        .stroke(tint.opacity(0.16), lineWidth: 3)
                    Circle()
                        .trim(from: 0, to: max(0.03, voice.level))
                        .stroke(tint, style: StrokeStyle(lineWidth: 3, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                Circle()
                    .fill(active ? Theme.wrong : Theme.mint.opacity(0.16))
                    .padding(active ? 6 : 5)
                Image(systemName: active ? "stop.fill" : "mic.fill")
                    .font(.system(size: active ? 13 : 18, weight: .bold))
                    .foregroundColor(active ? .white : Theme.mintDeep)
            }
            .frame(width: 46, height: 46)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .disabled(vm.isAnswered || vm.isJudging)
        .opacity(vm.isAnswered || vm.isJudging ? 0.32 : 1)
        .animation(.easeInOut(duration: 0.18), value: active)
        .animation(.linear(duration: 0.08), value: voice.level)
        .accessibilityIdentifier("voiceInputButton")
        .accessibilityLabel(active ? "结束语音输入" : "语音输入")
    }

    private func toggleVoice() async {
        if voice.isBusy {
            voice.stop()
            return
        }
        // 录音前收起键盘：屏幕干净，反馈文字也不用跟键盘抢位置
        inputFocused = false
        await voice.start(baseText: vm.typedText)
    }

    @ViewBuilder
    private var feedbackLine: some View {
        if voice.state == .listening || voice.state == .preparing {
            HStack(spacing: 10) {
                Circle()
                    .fill(Theme.wrong)
                    .frame(width: 10, height: 10)
                Text(voice.state == .preparing ? "准备中…" : "正在听，说完点一下红按钮")
                    .font(Theme.bodyFont)
                    .foregroundColor(Theme.inkSoft)
            }
        } else if vm.isJudging {
            HStack(spacing: 8) {
                ProgressView().tint(Theme.mintDeep)
                Text("判定中…").font(Theme.bodyFont).foregroundColor(Theme.inkSoft)
            }
        } else if let feedback = vm.typedFeedback {
            switch feedback {
            case .correct:
                Text("答对了！")
                    .font(.system(size: 22, weight: .bold, design: .rounded))
                    .foregroundColor(Theme.correct)
            case .retry:
                VStack(spacing: 2) {
                    Text("再想想～")
                        .font(.system(size: 22, weight: .bold, design: .rounded))
                        .foregroundColor(Theme.warn)
                    Text("还有一次机会，换个说法试试")
                        .font(.system(size: 14))
                        .foregroundColor(Theme.inkSoft)
                }
            case .wrong:
                if let q = vm.current {
                    Text("正确释义：\(q.word.zh)")
                        .font(.system(size: 20, weight: .semibold, design: .rounded))
                        .foregroundColor(Theme.wrong)
                        .multilineTextAlignment(.center)
                }
            case .needsConfig:
                Text("请在设置中填写有效的 API Key")
                    .font(.system(size: 18, weight: .semibold, design: .rounded))
                    .foregroundColor(Theme.wrong)
            case .unverified:
                Text("本题未联网校验，暂记为正确")
                    .font(.system(size: 16, weight: .medium, design: .rounded))
                    .foregroundColor(Theme.inkSoft)
            }
        } else {
            Text("写出它的中文意思，或者点麦克风说出来")
                .font(.system(size: 15))
                .foregroundColor(Theme.inkSoft.opacity(0.8))
        }
    }

    private var typedActionButton: some View {
        Button {
            if vm.isAnswered {
                vm.next()
            } else {
                Task { await submit() }
            }
        } label: {
            HStack(spacing: 8) {
                if vm.isJudging {
                    ProgressView().tint(.white)
                }
                Text(typedButtonTitle)
                    .font(.system(size: 22, weight: .bold, design: .rounded))
            }
            .foregroundColor(.white)
            .frame(maxWidth: .infinity).frame(height: 60)
            .background(
                RoundedRectangle(cornerRadius: 30, style: .continuous)
                    .fill(buttonEnabled ? Theme.mintDeep : Theme.mintDeep.opacity(0.4))
            )
        }
        .buttonStyle(.plain)
        .disabled(!buttonEnabled)
        .animation(.easeInOut(duration: 0.2), value: vm.isAnswered)
        .frame(maxWidth: 560)
        .padding(.horizontal, 36)
    }

    private var typedButtonTitle: String {
        if vm.isAnswered {
            return vm.index + 1 < vm.total ? "下一题" : "查看结果"
        }
        return vm.typedRetried ? "再答一次" : "确认"
    }

    private var buttonEnabled: Bool {
        if vm.isJudging { return false }
        if vm.isAnswered { return true }
        return !vm.typedText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private func submit() async {
        // 提交时先掐掉录音，避免麦克风白开着
        voice.stop()
        let wasRetried = vm.typedRetried
        await vm.submitTyped()
        if !wasRetried, vm.typedFeedback == .retry {
            // 轻微抖动，提示再看一眼。不抢焦点：语音用户直接再说一次就好
            showRetryShake = true
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { showRetryShake = false }
        }
    }

    // MARK: - 公共部件

    private func wordCard(for q: QuizQuestion, feedback: (text: String, color: Color)?) -> some View {
        VStack(spacing: 10) {
            Text(q.word.en)
                .font(Theme.wordFont)
                .foregroundColor(Theme.ink)
                .minimumScaleFactor(0.5)
                .lineLimit(2)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 24)
            if let feedback {
                Text(feedback.text)
                    .font(Theme.bodyFont)
                    .foregroundColor(feedback.color)
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .cardStyle()
    }

    private var nextButton: some View {
        Button { vm.next() } label: {
            Text(vm.index + 1 < vm.total ? "下一题" : "查看结果")
                .font(.system(size: 22, weight: .bold, design: .rounded))
                .foregroundColor(.white)
                .frame(maxWidth: .infinity).frame(height: 60)
                .background(
                    RoundedRectangle(cornerRadius: 30, style: .continuous)
                        .fill(vm.isAnswered ? Theme.mintDeep : Theme.mintDeep.opacity(0.4))
                )
        }
        .buttonStyle(.plain)
        .disabled(!vm.isAnswered)
        .animation(.easeInOut(duration: 0.2), value: vm.isAnswered)
    }

    private func optionButton(idx: Int, text: String) -> some View {
        let q = vm.current
        let isCorrect = idx == q?.correctIndex
        let isSelected = idx == vm.selected
        let bg: Color = {
            if !vm.isAnswered { return Theme.card }
            if isCorrect { return Theme.correct.opacity(0.22) }
            if isSelected { return Theme.wrong.opacity(0.22) }
            return Theme.card
        }()
        let border: Color = {
            if !vm.isAnswered { return Theme.mint.opacity(0.35) }
            if isCorrect { return Theme.correct }
            if isSelected { return Theme.wrong }
            return Theme.inkSoft.opacity(0.2)
        }()

        return Button {
            vm.answer(idx)
        } label: {
            HStack {
                if vm.isAnswered && isCorrect {
                    Image(systemName: "checkmark.circle.fill").foregroundColor(Theme.correct)
                } else if vm.isAnswered && isSelected && !isCorrect {
                    Image(systemName: "xmark.circle.fill").foregroundColor(Theme.wrong)
                }
                Text(text)
                    .font(Theme.optionFont)
                    .foregroundColor(Theme.ink)
                    .multilineTextAlignment(.center)
                Spacer()
            }
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, minHeight: Theme.optionHeight, alignment: .leading)
            .background(RoundedRectangle(cornerRadius: Theme.optionCorner, style: .continuous).fill(bg))
            .overlay(
                RoundedRectangle(cornerRadius: Theme.optionCorner, style: .continuous)
                    .stroke(border, lineWidth: 2.5)
            )
        }
        .disabled(vm.isAnswered)
        .buttonStyle(.plain)
    }

    // MARK: - 演示参数（截图/自测用）

    private func handleDemoArguments() async {
        let args = ProcessInfo.processInfo.arguments
        guard !vm.isAnswered, let q = vm.current else { return }

        if args.contains("--demo-focus") {
            try? await Task.sleep(nanoseconds: 900_000_000)
            inputFocused = true
        }

        // 截图用：直接点一次麦克风（配合 --demo-voice/--demo-voice-hold）
        if args.contains("--demo-voice-auto"), vm.mode == .typed {
            try? await Task.sleep(nanoseconds: 900_000_000)
            await toggleVoice()
        }

        if vm.mode == .typed {
            if args.contains("--demo-type-correct") {
                try? await Task.sleep(nanoseconds: 400_000_000)
                vm.typedText = q.word.acceptedAnswers.first ?? q.word.zh
                await vm.submitTyped()
            } else if args.contains("--demo-type-retry") {
                try? await Task.sleep(nanoseconds: 400_000_000)
                vm.typedText = "完全不相干的答案"
                await vm.submitTyped()
            } else if args.contains("--demo-type-wrongtwice") {
                try? await Task.sleep(nanoseconds: 400_000_000)
                vm.typedText = "完全不相干的答案"
                await vm.submitTyped()
                try? await Task.sleep(nanoseconds: 300_000_000)
                vm.typedText = "还是不对的答案"
                await vm.submitTyped()
            }
        } else if args.contains("--demo-answer") {
            try? await Task.sleep(nanoseconds: 400_000_000)
            vm.answer(q.correctIndex)
        } else if args.contains("--demo-wrong") {
            try? await Task.sleep(nanoseconds: 400_000_000)
            let pick = q.options.indices.first(where: { $0 != q.correctIndex }) ?? 0
            vm.answer(pick)
        }
    }
}
