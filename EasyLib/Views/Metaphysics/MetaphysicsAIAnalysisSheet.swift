import SwiftUI
import UIKit

/// 私人命理通用 AI 深度解盘与多轮追问面板（复用 ChatStore 与 LLMChatService）
struct MetaphysicsAIAnalysisSheet: View {
    let system: MetaphysicsSystem
    let title: String
    let question: String
    let profileID: UUID?
    let profileName: String?
    let targetDate: Date
    let summaryLine: String
    let chartPromptMarkdown: String
    let chartDetailJSON: String
    @Binding var savedRecordID: UUID?
    @Binding var toastMessage: String?

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    private let store = MetaphysicsStore.shared
    private let chatStore = ChatStore.shared

    @State private var messages: [MetaphysicsAIMessage] = []
    @State private var inputText = ""
    @State private var isStreaming = false
    @State private var streamingContent = ""
    @State private var streamingReasoning = ""
    @State private var expandedReasoningIDs: Set<UUID> = []
    @State private var streamTask: Task<Void, Never>?
    @State private var showLLMSettings = false
    @State private var showChartContext = false

    private var activeSelection: ActiveLLMSelection? {
        chatStore.activeSelection
    }

    private var quickOptions: [MetaphysicsAIService.QuickPromptOption] {
        MetaphysicsAIService.quickPrompts(for: system, question: question)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                topStatusBar

                ScrollViewReader { proxy in
                    ScrollView {
                        VStack(alignment: .leading, spacing: 14) {
                            chartContextCard

                            if activeSelection == nil {
                                missingModelCard
                            } else if messages.isEmpty && !isStreaming {
                                quickPromptsStarter
                            }

                            ForEach(messages) { msg in
                                messageBubble(msg)
                                    .id(msg.id)
                            }

                            if isStreaming {
                                streamingBubble
                                    .id("streaming-anchor")
                            }
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 14)
                        .weReadReadableWidth(maxWidth: WeReadAdaptiveLayout.chatContentMaxWidth)
                    }
                    .onChange(of: messages.count) { _, _ in
                        scrollToBottom(proxy: proxy)
                    }
                    .onChange(of: streamingContent.count) { _, _ in
                        scrollToBottom(proxy: proxy)
                    }
                }

                composerBar
            }
            .background(WeReadColors.pageBackground.ignoresSafeArea())
            .navigationTitle("AI 深度解盘")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("关闭") {
                        streamTask?.cancel()
                        dismiss()
                    }
                    .foregroundStyle(WeReadColors.mutedText)
                }

                ToolbarItem(placement: .topBarTrailing) {
                    HStack(spacing: 12) {
                        if !messages.isEmpty {
                            Button {
                                copyFullReport()
                            } label: {
                                Image(systemName: "doc.on.doc")
                                    .font(.system(size: 14, weight: .medium))
                            }
                            .accessibilityLabel("复制解读报告")
                        }

                        Button {
                            showLLMSettings = true
                        } label: {
                            Image(systemName: "slider.horizontal.3")
                                .font(.system(size: 14, weight: .medium))
                        }
                        .accessibilityLabel("模型配置")
                    }
                    .foregroundStyle(WeReadColors.accent)
                }
            }
            .onAppear {
                if let rid = savedRecordID, let existing = store.record(id: rid) {
                    messages = existing.aiMessages
                }
            }
            .onDisappear {
                streamTask?.cancel()
            }
            .sheet(isPresented: $showLLMSettings) {
                LLMSettingsSheet(initialTab: .models)
            }
        }
    }

    // MARK: - Top Status & Context

    private var topStatusBar: some View {
        HStack(spacing: 8) {
            Image(systemName: system.symbolName)
                .font(.caption.weight(.semibold))
                .foregroundStyle(system.accentColor)
            Text(system.title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(WeReadColors.ink)
            Text("·")
                .foregroundStyle(WeReadColors.mutedSoftText)
            if let sel = activeSelection {
                Text("\(sel.provider.name) · \(sel.model.effectiveDisplayName)")
                    .font(.caption)
                    .foregroundStyle(WeReadColors.mutedText)
                    .lineLimit(1)
            } else {
                Text("未配置模型")
                    .font(.caption)
                    .foregroundStyle(WeReadColors.danger)
            }
            Spacer()
            if savedRecordID != nil {
                Label("已自动归档", systemImage: "checkmark.circle.fill")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(WeReadColors.freshGreen)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 9)
        .background(WeReadColors.surfaceSoft)
        .overlay(alignment: .bottom) {
            Rectangle()
                .fill(WeReadColors.hairline)
                .frame(height: 0.5)
        }
    }

    private var chartContextCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    showChartContext.toggle()
                }
            } label: {
                HStack(spacing: 8) {
                    WeReadIconBadge(systemName: system.symbolName, color: system.accentColor, size: 28, cornerRadius: 7)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(summaryLine)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(WeReadColors.ink)
                            .lineLimit(2)
                            .multilineTextAlignment(.leading)
                        if !question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Text("事由：\(question)")
                                .font(.caption)
                                .foregroundStyle(WeReadColors.mutedText)
                                .lineLimit(1)
                        }
                    }
                    Spacer()
                    Image(systemName: showChartContext ? "chevron.up" : "chevron.down")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(WeReadColors.mutedSoftText)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if showChartContext {
                Divider()
                Text(chartPromptMarkdown)
                    .font(.caption.monospaced())
                    .foregroundStyle(WeReadColors.bodyText)
                    .textSelection(.enabled)
            }
        }
        .weReadCard(cornerRadius: 14, padding: 12)
    }

    private var missingModelCard: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "exclamationmark.triangle.fill")
                    .foregroundStyle(WeReadColors.warmAmber)
                Text("尚未配置可用的 AI 模型")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(WeReadColors.ink)
            }
            Text("本地排盘已完整生成。如需 AI 结合传统典籍为您进行深度解盘与多轮追问，请先在模型设置中启用并配置 API Key。")
                .font(.caption)
                .foregroundStyle(WeReadColors.mutedText)

            Button {
                showLLMSettings = true
            } label: {
                Label("前往配置模型", systemImage: "gearshape.fill")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(WeReadColors.onDark)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(WeReadColors.accent, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .weReadCard(cornerRadius: 14, padding: 14)
    }

    private var quickPromptsStarter: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("选择解盘切入点")
                .font(EasyLibTypography.editorialHeading(size: 16, weight: .medium))
                .foregroundStyle(WeReadColors.ink)

            Text("以下维度的提问将自动注入当前精准排盘结果，确保分析有据可查、不偏离盘面。")
                .font(.caption)
                .foregroundStyle(WeReadColors.mutedText)

            VStack(spacing: 8) {
                ForEach(quickOptions) { option in
                    Button {
                        sendPrompt(option.prompt, displayTitle: option.title)
                    } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "sparkles")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(system.accentColor)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(option.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(WeReadColors.ink)
                                Text(option.prompt)
                                    .font(.caption)
                                    .foregroundStyle(WeReadColors.mutedText)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(WeReadColors.accent)
                        }
                        .padding(12)
                        .background(
                            WeReadColors.surfaceSoft,
                            in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(WeReadColors.cardBorder(for: colorScheme), lineWidth: 0.75)
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .weReadCard(cornerRadius: 14, padding: 14)
    }

    // MARK: - Messages

    @ViewBuilder
    private func messageBubble(_ msg: MetaphysicsAIMessage) -> some View {
        if msg.role == .user {
            HStack {
                Spacer(minLength: 40)
                Text(msg.content)
                    .font(.subheadline)
                    .foregroundStyle(WeReadColors.onDark)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 10)
                    .background(WeReadColors.accent, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .textSelection(.enabled)
            }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: msg.isError ? "exclamationmark.circle.fill" : "sparkles")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(msg.isError ? WeReadColors.danger : system.accentColor)
                    Text(msg.modelName ?? "命理顾问")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(WeReadColors.mutedText)
                    Spacer()
                    if !msg.isError {
                        Button {
                            UIPasteboard.general.string = msg.content
                            showLocalToast("已复制本条解读")
                        } label: {
                            Image(systemName: "doc.on.doc")
                                .font(.caption2)
                                .foregroundStyle(WeReadColors.mutedSoftText)
                        }
                        .buttonStyle(.plain)
                    }
                }

                if !msg.reasoning.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let isExpanded = expandedReasoningIDs.contains(msg.id)
                    VStack(alignment: .leading, spacing: 6) {
                        Button {
                            if isExpanded {
                                expandedReasoningIDs.remove(msg.id)
                            } else {
                                expandedReasoningIDs.insert(msg.id)
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "brain.head.profile")
                                    .font(.caption2)
                                Text(isExpanded ? "收起推演思考" : "查看推演思考")
                                    .font(.caption2.weight(.medium))
                                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                    .font(.caption2)
                            }
                            .foregroundStyle(WeReadColors.mutedText)
                        }
                        .buttonStyle(.plain)

                        if isExpanded {
                            Text(msg.reasoning)
                                .font(.caption)
                                .foregroundStyle(WeReadColors.mutedText)
                                .padding(10)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .background(WeReadColors.surfaceSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                .textSelection(.enabled)
                        }
                    }
                }

                if msg.isError {
                    Text(msg.content)
                        .font(.subheadline)
                        .foregroundStyle(WeReadColors.danger)
                } else {
                    ChatMarkdownView(
                        text: msg.content,
                        isStreaming: false,
                        baseFontSize: 14.5,
                        onCopyFeedback: { showLocalToast($0) }
                    )
                }
            }
            .weReadCard(cornerRadius: 14, padding: 14)
        }
    }

    private var streamingBubble: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                ProgressView()
                    .controlSize(.small)
                    .tint(system.accentColor)
                Text("正在结合盘面推演解读…")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(WeReadColors.mutedText)
            }

            if !streamingReasoning.isEmpty {
                Text(streamingReasoning)
                    .font(.caption)
                    .foregroundStyle(WeReadColors.mutedText)
                    .padding(10)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(WeReadColors.surfaceSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            if !streamingContent.isEmpty {
                ChatMarkdownView(
                    text: streamingContent,
                    isStreaming: true,
                    baseFontSize: 14.5
                )
            }
        }
        .weReadCard(cornerRadius: 14, padding: 14)
    }

    // MARK: - Composer

    private var composerBar: some View {
        VStack(spacing: 8) {
            if !messages.isEmpty && !isStreaming && activeSelection != nil {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(quickOptions) { opt in
                            Button {
                                sendPrompt(opt.prompt, displayTitle: opt.title)
                            } label: {
                                Text(opt.title)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(WeReadColors.accent)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(WeReadColors.accent.opacity(0.10), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }

            HStack(alignment: .bottom, spacing: 10) {
                TextField("针对此盘继续追问（如：明年事业调动如何？）", text: $inputText, axis: .vertical)
                    .lineLimit(1...4)
                    .font(.subheadline)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
                    .background(
                        WeReadColors.cardBackground,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .strokeBorder(WeReadColors.cardBorder(for: colorScheme), lineWidth: 0.75)
                    )

                if isStreaming {
                    Button {
                        streamTask?.cancel()
                    } label: {
                        Image(systemName: "stop.circle.fill")
                            .font(.system(size: 30))
                            .foregroundStyle(WeReadColors.danger)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("停止生成")
                } else {
                    Button {
                        let trimmed = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !trimmed.isEmpty else { return }
                        inputText = ""
                        sendPrompt(trimmed, displayTitle: nil)
                    } label: {
                        Image(systemName: "arrow.up.circle.fill")
                            .font(.system(size: 30))
                            .foregroundStyle(
                                inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || activeSelection == nil
                                    ? WeReadColors.mutedSoftText
                                    : WeReadColors.accent
                            )
                    }
                    .buttonStyle(.plain)
                    .disabled(inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || activeSelection == nil)
                    .accessibilityLabel("发送追问")
                }
            }
            .padding(.horizontal, 16)
            .padding(.bottom, 10)
        }
        .padding(.top, 8)
        .background(WeReadColors.surfaceSoft)
        .overlay(alignment: .top) {
            Rectangle()
                .fill(WeReadColors.hairline)
                .frame(height: 0.5)
        }
    }

    // MARK: - Actions

    private func sendPrompt(_ fullPrompt: String, displayTitle: String?) {
        guard let selection = activeSelection, !isStreaming else { return }

        let visibleUserContent = displayTitle.map { "【\($0)】\n\(fullPrompt)" } ?? fullPrompt
        let userMsg = MetaphysicsAIMessage(role: .user, content: visibleUserContent)
        messages.append(userMsg)
        persistRecordIfNeeded()

        isStreaming = true
        streamingContent = ""
        streamingReasoning = ""

        let priorHistory = Array(messages.dropLast())
        streamTask = Task {
            do {
                let result = try await MetaphysicsAIService.streamAnalysis(
                    system: system,
                    chartPromptMarkdown: chartPromptMarkdown,
                    history: priorHistory,
                    userPrompt: fullPrompt,
                    selection: selection,
                    onDelta: { content, reasoning in
                        streamingContent = content
                        streamingReasoning = reasoning
                    }
                )

                await MainActor.run {
                    let reply = MetaphysicsAIMessage(
                        role: .assistant,
                        content: result.content,
                        reasoning: result.reasoning,
                        modelName: selection.model.effectiveDisplayName
                    )
                    messages.append(reply)
                    isStreaming = false
                    streamingContent = ""
                    streamingReasoning = ""
                    persistRecordIfNeeded()
                }
            } catch {
                await MainActor.run {
                    let partial = streamingContent.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !partial.isEmpty {
                        messages.append(MetaphysicsAIMessage(
                            role: .assistant,
                            content: partial + "\n\n（已中断）",
                            reasoning: streamingReasoning,
                            modelName: selection.model.effectiveDisplayName
                        ))
                    } else {
                        messages.append(MetaphysicsAIMessage(
                            role: .assistant,
                            content: error.localizedDescription,
                            isError: true
                        ))
                    }
                    isStreaming = false
                    streamingContent = ""
                    streamingReasoning = ""
                    persistRecordIfNeeded()
                }
            }
        }
    }

    private func persistRecordIfNeeded() {
        if let rid = savedRecordID {
            store.updateRecordAIMessages(id: rid, messages: messages)
        } else {
            let created = store.saveRecord(MetaphysicsRecord(
                system: system,
                title: title,
                question: question,
                profileID: profileID,
                profileName: profileName,
                targetDate: targetDate,
                summaryLine: summaryLine,
                chartPromptMarkdown: chartPromptMarkdown,
                chartDetailJSON: chartDetailJSON,
                aiMessages: messages
            ))
            savedRecordID = created.id
        }
    }

    private func copyFullReport() {
        var chunks: [String] = [chartPromptMarkdown]
        for msg in messages where !msg.isError {
            let prefix = msg.role == .user ? "## 提问\n" : "## AI 解盘\n"
            chunks.append(prefix + msg.content)
        }
        UIPasteboard.general.string = chunks.joined(separator: "\n\n---\n\n")
        showLocalToast("已复制完整命理报告")
    }

    private func scrollToBottom(proxy: ScrollViewProxy) {
        withAnimation(.easeOut(duration: 0.2)) {
            if isStreaming {
                proxy.scrollTo("streaming-anchor", anchor: .bottom)
            } else if let lastID = messages.last?.id {
                proxy.scrollTo(lastID, anchor: .bottom)
            }
        }
    }

    private func showLocalToast(_ text: String) {
        toastMessage = text
        Task {
            try? await Task.sleep(for: .seconds(2.5))
            if toastMessage == text {
                toastMessage = nil
            }
        }
    }
}
