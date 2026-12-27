import SwiftUI

/// AI 乱码体检、字体反爬全章精校（Gemini / OpenAI 通用）与网页编码切换面板
struct AIProofreadSheetView: View {
    @ObservedObject var viewModel: ReaderViewModel
    @EnvironmentObject private var settingsStore: SettingsStore
    let theme: ReaderTheme
    let onClose: () -> Void

    @State private var apiKeyDraft: String = ""
    @State private var baseURLDraft: String = ""
    @State private var modelDraft: String = ""
    @State private var isTestingConnection = false
    @State private var connectionResultText: String?
    @State private var connectionResultOK = false
    @State private var showAdvancedEndpoint = false

    private let charsetOptions: [(label: String, value: String?)] = [
        ("自动", nil),
        ("UTF-8", "utf-8"),
        ("GB18030", "gb18030"),
        ("Big5", "big5"),
    ]

    private let geminiQuickModels: [(label: String, model: String)] = [
        ("3.5 Flash（精准推荐）", "gemini-3.5-flash"),
        ("3.5 Flash-Lite（极速）", "gemini-3.5-flash-lite"),
    ]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                sheetHeader(title: "AI 乱码精校与编码修复", theme: theme, onClose: onClose)

                // 1. 当前章本地乱码体检状态 + 全章深度精校主操作
                qualityStatusCard

                // 2. 本站自动全章 AI 精校（专治正常汉字互换型字体反爬网站）
                if !viewModel.currentHostForAI.isEmpty {
                    hostAutoFullChapterCard
                }

                // 3. 手动切换网页编码（零费用无损修复编码乱码）
                VStack(alignment: .leading, spacing: 8) {
                    HStack {
                        Text("网页编码重抓（修复整章“锟斤拷”类编码乱码）")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.mutedColor)
                        Spacer()
                        if let currentCharset = viewModel.activeChapter?.charset, !currentCharset.isEmpty {
                            Text("当前 \(currentCharset.uppercased())")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(theme.mutedColor)
                        }
                    }

                    HStack(spacing: 8) {
                        ForEach(charsetOptions, id: \.label) { opt in
                            Button {
                                Task { await viewModel.reloadCurrentChapterWithCharset(opt.value) }
                            } label: {
                                Text(opt.label)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(theme.titleColor)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(theme.cardColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                            }
                            .buttonStyle(.plain)
                            .disabled(viewModel.isRefreshingChapter)
                        }
                    }
                }

                Divider().overlay(theme.borderColor)

                // 4. AI 接口配置（原生支持 Gemini 与 OpenAI 兼容协议）
                VStack(alignment: .leading, spacing: 12) {
                    Text("AI 精校接口配置（推荐 gemini-3.5-flash，错字还原更准）")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(theme.mutedColor)

                    // 服务商一键预设
                    HStack(spacing: 6) {
                        ForEach(AIProviderPreset.allCases) { preset in
                            let active = settingsStore.settings.aiProvider == preset
                            Button {
                                selectProvider(preset)
                            } label: {
                                Text(preset.displayName)
                                    .font(.caption.weight(active ? .semibold : .medium))
                                    .foregroundStyle(active ? theme.accentColor : theme.mutedColor)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.85)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(
                                        active ? theme.surfaceColor : .clear,
                                        in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                    )
                                    .shadow(color: active ? .black.opacity(0.08) : .clear, radius: 4, y: 1)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(4)
                    .background(theme.cardColor, in: RoundedRectangle(cornerRadius: 10, style: .continuous))

                    VStack(alignment: .leading, spacing: 6) {
                        Text("API Key")
                            .font(.caption)
                            .foregroundStyle(theme.mutedColor)
                        SecureField(
                            settingsStore.settings.aiProvider == .gemini
                                ? "粘贴 Google AI Studio API Key（AIza... 或 AQ...）"
                                : "粘贴 API Key（sk-...）",
                            text: $apiKeyDraft
                        )
                        .font(.footnote)
                        .foregroundStyle(theme.titleColor)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .padding(10)
                        .background(theme.cardColor, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                        .onChange(of: apiKeyDraft) { newVal in
                            settingsStore.update { $0.aiAPIKey = newVal.trimmingCharacters(in: .whitespacesAndNewlines) }
                        }
                    }

                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Text("模型名称")
                                .font(.caption)
                                .foregroundStyle(theme.mutedColor)
                            Spacer()
                            Button(showAdvancedEndpoint ? "收起接口地址" : "修改接口地址/反代") {
                                showAdvancedEndpoint.toggle()
                            }
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(theme.accentColor)
                        }

                        if settingsStore.settings.aiProvider == .gemini {
                            HStack(spacing: 8) {
                                ForEach(geminiQuickModels, id: \.model) { opt in
                                    let isSelected = modelDraft == opt.model
                                    Button {
                                        modelDraft = opt.model
                                        settingsStore.update { $0.aiModel = opt.model }
                                    } label: {
                                        Text(opt.label)
                                            .font(.caption2.weight(isSelected ? .semibold : .medium))
                                            .foregroundStyle(isSelected ? theme.accentColor : theme.mutedColor)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 7)
                                            .background(
                                                isSelected ? theme.accentSoftColor : theme.cardColor,
                                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        TextField("例如 gemini-3.5-flash", text: $modelDraft)
                            .font(.footnote)
                            .foregroundStyle(theme.titleColor)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .padding(10)
                            .background(theme.cardColor, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                            .onChange(of: modelDraft) { newVal in
                                settingsStore.update { $0.aiModel = newVal.trimmingCharacters(in: .whitespacesAndNewlines) }
                            }
                    }

                    if showAdvancedEndpoint {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("API Base URL")
                                .font(.caption)
                                .foregroundStyle(theme.mutedColor)
                            TextField("https://...", text: $baseURLDraft)
                                .font(.footnote)
                                .foregroundStyle(theme.titleColor)
                                .textInputAutocapitalization(.never)
                                .autocorrectionDisabled()
                                .keyboardType(.URL)
                                .padding(10)
                                .background(theme.cardColor, in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                .onChange(of: baseURLDraft) { newVal in
                                    settingsStore.update { $0.aiBaseURL = newVal.trimmingCharacters(in: .whitespacesAndNewlines) }
                                }
                        }
                    }

                    Toggle(isOn: Binding(
                        get: { settingsStore.settings.aiAutoFixOnDetect },
                        set: { val in settingsStore.update { $0.aiAutoFixOnDetect = val } }
                    )) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("检出明显乱码时自动 AI 修复")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(theme.titleColor)
                            Text("适用于星号/拼音/网址水印站点，正常章节零调用")
                                .font(.caption2)
                                .foregroundStyle(theme.mutedColor)
                        }
                    }
                    .tint(theme.accentColor)

                    HStack(spacing: 10) {
                        Button {
                            runConnectionTest()
                        } label: {
                            HStack(spacing: 6) {
                                if isTestingConnection {
                                    ProgressView()
                                        .scaleEffect(0.75)
                                        .tint(theme.accentColor)
                                } else {
                                    Image(systemName: "bolt.horizontal.circle")
                                }
                                Text(isTestingConnection ? "测试中…" : "测试 API 连通性")
                            }
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(theme.accentColor)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(theme.accentSoftColor, in: Capsule())
                        }
                        .disabled(isTestingConnection)

                        Spacer()
                    }

                    if let res = connectionResultText {
                        Text(res)
                            .font(.caption2)
                            .foregroundStyle(connectionResultOK ? .green : .red)
                            .fixedSize(horizontal: false, vertical: true)
                    }

                    Text("提示：针对把“人/地/命/题/承/静”替换成其他汉字的反爬站点，建议使用 gemini-3.5-flash 并开启上方「本站每章自动全章 AI 精校」。修完自动写入本地缓存，不重复消耗额度。")
                        .font(.caption2)
                        .foregroundStyle(theme.mutedColor)
                }
            }
            .padding(.horizontal, 18)
            .padding(.top, 12)
            .padding(.bottom, 22)
        }
        .frame(maxHeight: UIScreen.main.bounds.height * 0.78)
        .onAppear {
            apiKeyDraft = settingsStore.settings.aiAPIKey
            baseURLDraft = settingsStore.settings.aiBaseURL
            modelDraft = settingsStore.settings.aiModel
            viewModel.inspectActiveChapterQuality(allowAutoFix: false)
        }
    }

    private var hostAutoFullChapterCard: some View {
        Toggle(isOn: Binding(
            get: { viewModel.isCurrentHostFullChapterAI },
            set: { val in viewModel.setCurrentHostFullChapterAI(val) }
        )) {
            VStack(alignment: .leading, spacing: 2) {
                Text("本站每章自动全章 AI 精校")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(theme.titleColor)
                Text("仅对 \(viewModel.currentHostForAI) 生效 · 专治字体换字反爬（修完缓存不重复调）")
                    .font(.caption2)
                    .foregroundStyle(theme.mutedColor)
            }
        }
        .tint(theme.accentColor)
        .padding(12)
        .background(theme.cardColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private var qualityStatusCard: some View {
        let report = viewModel.activeChapterQuality
        let badgeColor: Color = {
            switch report.kind {
            case .clean: return .green
            case .localNoiseOrCorruption: return theme.accentColor
            case .possibleFontSwap, .possibleEncodingError, .possibleFontEncryption: return .orange
            }
        }()

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: report.hasIssues ? "exclamationmark.triangle.fill" : "checkmark.seal.fill")
                    .foregroundStyle(badgeColor)
                Text(report.summary)
                    .font(.caption.weight(.medium))
                    .foregroundStyle(theme.titleColor)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
            }

            if let note = viewModel.aiLastStatusMessage {
                Text(note)
                    .font(.caption2)
                    .foregroundStyle(theme.mutedColor)
                    .fixedSize(horizontal: false, vertical: true)
            }

            HStack(spacing: 10) {
                Button {
                    Task { await viewModel.runAIProofread(forceFullChapter: true) }
                } label: {
                    HStack(spacing: 6) {
                        if viewModel.isAIProofreading {
                            ProgressView()
                                .scaleEffect(0.75)
                                .tint(.white)
                        } else {
                            Image(systemName: "sparkles")
                        }
                        Text(
                            viewModel.isAIProofreading
                                ? (viewModel.aiProgressText ?? "AI 精校中…")
                                : "AI 全章深度精校"
                        )
                    }
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 10)
                    .background(theme.accentColor, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                }
                .disabled(viewModel.isAIProofreading)

                if !report.anomalousParagraphs.isEmpty {
                    Button {
                        Task { await viewModel.runAIProofread(forceFullChapter: false) }
                    } label: {
                        Text("仅修 \(report.anomalousParagraphs.count) 处")
                            .font(.footnote.weight(.medium))
                            .foregroundStyle(theme.accentColor)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(theme.accentSoftColor, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                    .disabled(viewModel.isAIProofreading)
                }
            }

            if viewModel.canRestoreActiveChapterOriginal {
                Button {
                    Task { await viewModel.restoreOriginalChapterBeforeAI() }
                } label: {
                    Label("还原 AI 精校前原文", systemImage: "arrow.uturn.backward")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(theme.mutedColor)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .background(theme.surfaceColor, in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
        }
        .padding(12)
        .background(theme.cardColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func selectProvider(_ preset: AIProviderPreset) {
        settingsStore.update {
            $0.aiProvider = preset
            $0.aiBaseURL = preset.defaultBaseURL
            $0.aiModel = preset.defaultModel
        }
        baseURLDraft = preset.defaultBaseURL
        modelDraft = preset.defaultModel
        connectionResultText = nil
    }

    private func runConnectionTest() {
        isTestingConnection = true
        connectionResultText = nil
        let snapshot = settingsStore.settings
        Task {
            do {
                let message = try await AIProofreadService.shared.testConnection(settings: snapshot)
                await MainActor.run {
                    isTestingConnection = false
                    connectionResultOK = true
                    connectionResultText = message
                }
            } catch {
                await MainActor.run {
                    isTestingConnection = false
                    connectionResultOK = false
                    connectionResultText = error.localizedDescription
                }
            }
        }
    }
}
