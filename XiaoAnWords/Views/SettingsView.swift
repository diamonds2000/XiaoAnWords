import SwiftUI
import SwiftData

struct SettingsView: View {
    @EnvironmentObject var settings: AppSettings
    @Environment(\.modelContext) private var modelContext
    @Environment(\.dismiss) private var dismiss

    @State private var showResetAlert = false
    @State private var showClearCacheAlert = false
    @State private var apiKeyInput = ""
    @State private var keyRevealed = false
    @State private var status: KeyStatus = .unknown
    @State private var cacheCount = 0

    enum KeyStatus: Equatable {
        case unknown
        case unconfigured
        case testing
        case ok
        case authFailed
        case networkFailed

        var text: String {
            switch self {
            case .unknown: return "未检查"
            case .unconfigured: return "未配置"
            case .testing: return "测试中…"
            case .ok: return "已连接"
            case .authFailed: return "认证失败：Key 无效"
            case .networkFailed: return "网络不可用"
            }
        }

        var color: Color {
            switch self {
            case .ok: return Theme.correct
            case .authFailed: return Theme.wrong
            case .networkFailed, .testing: return Theme.warn
            default: return Theme.inkSoft
            }
        }
    }

    var body: some View {
        NavigationStack {
            Form {
                Section("学习") {
                    Picker("每轮单词数", selection: $settings.wordCount) {
                        Text("10").tag(10); Text("20").tag(20)
                        Text("30").tag(30); Text("50").tag(50)
                    }.pickerStyle(.segmented)
                    Picker("学习年级", selection: Binding(
                        get: { settings.gradeLevel },
                        set: { settings.gradeLevel = $0 }
                    )) {
                        ForEach(GradeLevel.allCases) { Text($0.rawValue).tag($0) }
                    }.pickerStyle(.segmented)
                }

                Section {
                    Toggle("音效反馈", isOn: $settings.soundEnabled)
                    Toggle("答对后自动下一题", isOn: $settings.autoNext)
                    Toggle("手打释义模式", isOn: $settings.typedModeEnabled)
                } header: {
                    Text("答题")
                } footer: {
                    Text("开启后不再六选一，而是自己写出中文意思。冠词 a / an / the 不会出现在手打模式中。")
                }

                Section {
                    HStack {
                        if keyRevealed {
                            TextField("sk-...", text: $apiKeyInput)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .font(.system(.body, design: .monospaced))
                        } else {
                            SecureField("sk-...", text: $apiKeyInput)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .font(.system(.body, design: .monospaced))
                        }
                        Button {
                            keyRevealed.toggle()
                        } label: {
                            Image(systemName: keyRevealed ? "eye.slash" : "eye")
                                .foregroundColor(Theme.inkSoft)
                        }
                        .buttonStyle(.plain)
                    }

                    HStack {
                        Button("保存并测试") {
                            Task { await saveAndTest() }
                        }
                        .disabled(apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        Spacer()
                        if status == .testing {
                            ProgressView().controlSize(.small)
                        }
                        Text(status.text)
                            .font(.footnote)
                            .foregroundColor(status.color)
                    }

                    Button(role: .destructive) {
                        clearKey()
                    } label: {
                        Label("移除 API Key", systemImage: "key.slash")
                    }
                    .disabled(!KeychainStore.hasAPIKey)
                } header: {
                    Text("释义校验服务（DeepSeek）")
                } footer: {
                    Text("未填写时仍可答题：只有词库里已有的写法会被判对，其他答案会被判错。Key 保存在系统钥匙串中，仅用于本机判定。")
                }

                Section {
                    HStack {
                        Text("已缓存判定结果")
                        Spacer()
                        Text("\(cacheCount) 条").foregroundColor(Theme.inkSoft)
                    }
                    Button {
                        showClearCacheAlert = true
                    } label: {
                        Label("清空判定缓存", systemImage: "arrow.clockwise")
                    }
                    .disabled(cacheCount == 0)
                } footer: {
                    Text("模型偶尔会判错，缓存会把结论固化下来。清空后会重新联网判定。")
                }

                Section {
                    Button(role: .destructive) { showResetAlert = true } label: {
                        Label("重置学习记录", systemImage: "trash")
                    }
                } footer: {
                    Text("重置后所有错词统计清空，无法恢复。")
                }

                Section {
                    Text("小安背单词 · v1.0").font(.footnote).foregroundColor(Theme.inkSoft)
                }
            }
            .navigationTitle("设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
            .task {
                apiKeyInput = KeychainStore.read(account: KeychainStore.apiKeyAccount) ?? ""
                status = KeychainStore.hasAPIKey ? .unknown : .unconfigured
                refreshCacheCount()
            }
        }
        .alert("确认重置？", isPresented: $showResetAlert) {
            Button("取消", role: .cancel) {}
            Button("重置", role: .destructive) { resetStats() }
        } message: {
            Text("将清空全部错词统计与学习进度，此操作不可撤销。")
        }
        .alert("清空判定缓存？", isPresented: $showClearCacheAlert) {
            Button("取消", role: .cancel) {}
            Button("清空", role: .destructive) { clearVerdictCache() }
        } message: {
            Text("共 \(cacheCount) 条。清空后相同答案会重新联网判定。")
        }
    }

    // MARK: - 动作

    private func saveAndTest() async {
        let key = apiKeyInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !key.isEmpty else { status = .unconfigured; return }
        KeychainStore.save(key, account: KeychainStore.apiKeyAccount)
        status = .testing

        let probe = Word(id: "car", en: "car", zh: "小汽车", grade: "2A",
                         theme: "交通", syn: nil, accept: ["小汽车"], skipTyped: nil)
        let client = DeepSeekClient(apiKey: key)
        do {
            _ = try await client.judge(word: probe, answer: "小汽车")
            status = .ok
        } catch CloudJudgeError.unauthorized {
            status = .authFailed
        } catch {
            status = .networkFailed
        }
    }

    private func clearKey() {
        KeychainStore.delete(account: KeychainStore.apiKeyAccount)
        apiKeyInput = ""
        status = .unconfigured
    }

    private func refreshCacheCount() {
        cacheCount = SwiftDataVerdictCache(context: modelContext).count()
    }

    private func clearVerdictCache() {
        SwiftDataVerdictCache(context: modelContext).clearAll()
        refreshCacheCount()
    }

    private func resetStats() {
        do {
            let all = try modelContext.fetch(FetchDescriptor<WordStats>())
            for s in all { modelContext.delete(s) }
            try modelContext.save()
        } catch {
            print("重置失败: \(error)")
        }
    }
}
