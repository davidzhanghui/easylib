import SwiftUI
import UIKit

extension AgentChatView {
    // MARK: - Message Bubbles

    @ViewBuilder
    var messageListStack: some View {
        if currentMessages.count <= 60 {
            VStack(spacing: 12) {
                ForEach(currentMessages) { msg in
                    messageRow(msg)
                        .id(msg.id)
                }

                Color.clear
                    .frame(height: 1)
                    .id(bottomAnchorID)
            }
        } else {
            LazyVStack(spacing: 12) {
                ForEach(currentMessages) { msg in
                    messageRow(msg)
                        .id(msg.id)
                }

                Color.clear
                    .frame(height: 1)
                    .id(bottomAnchorID)
            }
        }
    }

    @ViewBuilder
    func messageRow(_ msg: ChatMessage) -> some View {
        if msg.role == .user {
            HStack {
                Spacer(minLength: 42)
                VStack(alignment: .trailing, spacing: 8) {
                    if !msg.attachments.isEmpty {
                        attachmentGrid(msg.attachments)
                    }
                    if !msg.fileAttachments.isEmpty {
                        fileAttachmentList(msg.fileAttachments)
                    }
                    if !msg.content.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        Text(msg.content)
                            .font(.system(size: 14.5))
                            .lineSpacing(3)
                            .foregroundStyle(WeReadColors.ink)
                            .textSelection(.enabled)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(
                                WeReadColors.secondaryCardBackground,
                                in: UnevenRoundedRectangle(
                                    topLeadingRadius: 18,
                                    bottomLeadingRadius: 18,
                                    bottomTrailingRadius: 5,
                                    topTrailingRadius: 18,
                                    style: .continuous
                                )
                            )
                            .overlay(
                                UnevenRoundedRectangle(
                                    topLeadingRadius: 18,
                                    bottomLeadingRadius: 18,
                                    bottomTrailingRadius: 5,
                                    topTrailingRadius: 18,
                                    style: .continuous
                                )
                                .stroke(WeReadColors.cardBorder(for: colorScheme), lineWidth: 0.75)
                            )
                    }
                }
                .contextMenu {
                    if !msg.content.isEmpty {
                        Button {
                            UIPasteboard.general.string = msg.content
                            showToast("已复制")
                        } label: {
                            Label("复制文本", systemImage: "doc.on.doc")
                        }
                        Button {
                            saveTextToQuickNote(msg.content, kind: .idea)
                        } label: {
                            Label("生成「灵感」", systemImage: "lightbulb.fill")
                        }
                        Button {
                            saveTextToQuickNote(msg.content, kind: .task)
                        } label: {
                            Label("生成「待办」", systemImage: "checklist")
                        }
                    }
                }
            }
        } else {
            let isMessageStreaming = isStreaming && msg.id == currentMessages.last?.id
            VStack(alignment: .leading, spacing: 6) {
                HStack(spacing: 6) {
                    ZStack {
                        Circle()
                            .fill(msg.isError ? WeReadColors.danger.opacity(0.14) : WeReadColors.accent.opacity(0.14))
                            .frame(width: 22, height: 22)
                        Image(systemName: msg.isError ? "exclamationmark.triangle.fill" : "sparkles")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(msg.isError ? WeReadColors.danger : WeReadColors.accent)
                    }

                    Text((msg.modelName?.isEmpty == false ? msg.modelName! : "AI 助手"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)

                    Spacer(minLength: 0)
                }

                // Collapsible deep thinking block (inline for short thoughts, modal sheet for long thoughts)
                let trimmedReasoning = ChatReasoningPresentation.trimmedText(for: msg.reasoningContent)
                if !trimmedReasoning.isEmpty {
                    let isThinkingStreaming = isMessageStreaming && msg.content.isEmpty
                    let shouldPresentSheet = ChatReasoningPresentation.shouldPresentInSheet(for: trimmedReasoning)
                    let isExpanded = !shouldPresentSheet && expandedReasoningIDs.contains(msg.id)
                    VStack(alignment: .leading, spacing: 0) {
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            if shouldPresentSheet {
                                isInputFocused = false
                                expandedReasoningIDs.remove(msg.id)
                                reasoningSheetTarget = ChatReasoningSheetTarget(id: msg.id)
                            } else {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    if isExpanded {
                                        expandedReasoningIDs.remove(msg.id)
                                    } else {
                                        expandedReasoningIDs.insert(msg.id)
                                    }
                                }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "brain.head.profile")
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(shouldPresentSheet ? WeReadColors.accent : WeReadColors.mutedText)
                                Text(shouldPresentSheet
                                     ? (isThinkingStreaming ? "深度思考中…" : "深度思考过程")
                                     : (isExpanded ? "收起深度思考" : "深度思考过程"))
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(shouldPresentSheet ? WeReadColors.bodyText : WeReadColors.mutedText)
                                if shouldPresentSheet {
                                    Text("· \(trimmedReasoning.count) 字")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(WeReadColors.mutedSoftText)
                                }
                                Spacer(minLength: 8)
                                if shouldPresentSheet {
                                    HStack(spacing: 4) {
                                        Text("弹窗查看")
                                            .font(.caption2.weight(.medium))
                                        Image(systemName: "arrow.up.left.and.arrow.down.right")
                                            .font(.system(size: 10.5, weight: .semibold))
                                    }
                                    .foregroundStyle(WeReadColors.accent)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 4)
                                    .background(WeReadColors.accent.opacity(0.10), in: Capsule())
                                } else {
                                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(WeReadColors.mutedText)
                                        .frame(width: 30, height: 30)
                                        .contentShape(Rectangle())
                                }
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 4)
                            .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if isExpanded {
                            Divider()
                                .padding(.horizontal, 10)
                            ChatMarkdownView(
                                text: msg.reasoningContent,
                                isStreaming: isThinkingStreaming,
                                baseFontSize: 12.5,
                                onCopyFeedback: { showToast($0) }
                            )
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                        }
                    }
                    .background(WeReadColors.surfaceSoft, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .stroke(WeReadColors.hairline, lineWidth: 0.6)
                    )
                }

                // Main reply content
                if msg.content.isEmpty && isMessageStreaming {
                    HStack(spacing: 9) {
                        TypingDotsView()
                        Text(
                            isCompressingContext
                                ? "正在自动压缩历史上下文…"
                                : (isSearchingWeb
                                    ? (webSearchStatusText ?? "正在联网检索实时资料…")
                                    : (!msg.reasoningContent.isEmpty
                                        ? "深度思考中（已生成 \(msg.reasoningContent.count) 字）…"
                                        : "正在思考并生成回复…"))
                        )
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .background(
                        WeReadColors.cardBackground,
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(WeReadColors.cardBorder(for: colorScheme), lineWidth: 0.6)
                    )
                } else if msg.isError {
                    Text(msg.content)
                        .font(.system(size: 14))
                        .foregroundStyle(WeReadColors.danger)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(WeReadColors.danger.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                } else {
                    if !msg.webSources.isEmpty {
                        webSourcesCard(for: msg)
                    }

                    ChatMarkdownView(
                        text: msg.content,
                        isStreaming: isMessageStreaming,
                        baseFontSize: 14.5,
                        onCopyFeedback: { feedback in
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            showToast(feedback)
                        }
                    )
                    .textSelection(.enabled)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        WeReadColors.cardBackground,
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(WeReadColors.cardBorder(for: colorScheme), lineWidth: 0.6)
                    )
                    .shadow(
                        color: WeReadColors.cardShadow(for: colorScheme),
                        radius: 8,
                        x: 0,
                        y: 2
                    )
                }

                // Inline quick action bar + token usage & duration stats on completed replies
                if !msg.content.isEmpty && !isMessageStreaming {
                    let isCopied = copiedMessageID == msg.id
                    VStack(alignment: .leading, spacing: 5) {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                Button {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    UIPasteboard.general.string = msg.content
                                    copiedMessageID = msg.id
                                    showToast("已复制回复")
                                    DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                                        if copiedMessageID == msg.id {
                                            copiedMessageID = nil
                                        }
                                    }
                                } label: {
                                    Label(isCopied ? "已复制" : "复制", systemImage: isCopied ? "checkmark" : "doc.on.doc")
                                        .foregroundStyle(isCopied ? WeReadColors.freshGreen : .secondary)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(WeReadColors.cardBackground, in: Capsule())
                                }

                                if !msg.isError {
                                    let isTTSLoading = audioService.loadingTTSMessageID == msg.id
                                    let isTTSPlaying = audioService.playingTTSMessageID == msg.id
                                    Button {
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        toggleTTSPlayback(for: msg)
                                    } label: {
                                        Group {
                                            if isTTSLoading {
                                                HStack(spacing: 4) {
                                                    ProgressView().controlSize(.mini)
                                                    Text("合成中")
                                                }
                                                .foregroundStyle(WeReadColors.accent)
                                            } else if isTTSPlaying {
                                                Label("停止", systemImage: "stop.circle.fill")
                                                    .foregroundStyle(WeReadColors.accent)
                                            } else {
                                                Label("朗读", systemImage: "speaker.wave.2")
                                            }
                                        }
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(WeReadColors.cardBackground, in: Capsule())
                                    }

                                    if ChatReplyQuickNotePolicy.canConvertToQuickNote(msg.content) {
                                        Button {
                                            saveTextToQuickNote(msg.content, kind: .idea)
                                        } label: {
                                            Label("转灵感", systemImage: "lightbulb")
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 4)
                                                .background(WeReadColors.cardBackground, in: Capsule())
                                        }

                                        Button {
                                            saveTextToQuickNote(msg.content, kind: .task)
                                        } label: {
                                            Label("转待办", systemImage: "checklist")
                                                .padding(.horizontal, 8)
                                                .padding(.vertical, 4)
                                                .background(WeReadColors.cardBackground, in: Capsule())
                                        }
                                    }

                                    Menu {
                                        ForEach(ChatExportFormat.allCases) { format in
                                            Button {
                                                exportMessage(msg, format: format)
                                            } label: {
                                                Label(format.menuTitle, systemImage: format.systemImage)
                                            }
                                        }
                                    } label: {
                                        Label("导出", systemImage: "square.and.arrow.up")
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(WeReadColors.cardBackground, in: Capsule())
                                    }
                                    .disabled(isExportingChatFile)
                                }

                                if msg.id == currentMessages.last?.id {
                                    Button {
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        regenerateLastReply()
                                    } label: {
                                        Label("重试", systemImage: "arrow.clockwise")
                                            .padding(.horizontal, 8)
                                            .padding(.vertical, 4)
                                            .background(WeReadColors.cardBackground, in: Capsule())
                                    }
                                }
                            }
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(.secondary)
                            .buttonStyle(.plain)
                        }
                        .fixedSize(horizontal: false, vertical: true)

                        if !msg.isError, let stats = formattedMessageStats(msg) {
                            let isExpanded = expandedStatsIDs.contains(msg.id)
                            Button {
                                guard stats.isExpandable else { return }
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    if isExpanded {
                                        expandedStatsIDs.remove(msg.id)
                                    } else {
                                        expandedStatsIDs.insert(msg.id)
                                    }
                                }
                            } label: {
                                HStack(alignment: isExpanded ? .top : .center, spacing: 5) {
                                    Image(systemName: "chart.bar.xaxis")
                                        .font(.system(size: 9.5))
                                        .padding(.top, isExpanded ? 2 : 0)
                                    Text(isExpanded ? stats.full : stats.compact)
                                        .font(.system(size: 11, design: .monospaced))
                                        .lineLimit(isExpanded ? nil : 1)
                                        .truncationMode(.tail)
                                        .fixedSize(horizontal: false, vertical: isExpanded)
                                    if stats.isExpandable {
                                        Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                            .font(.system(size: 8.5, weight: .semibold))
                                            .padding(.top, isExpanded ? 2.5 : 0)
                                    }
                                }
                                .foregroundStyle(.tertiary)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.leading, 4)
                }
            }
        }
    }

    @ViewBuilder
    func attachmentGrid(_ attachments: [ChatImageAttachment]) -> some View {
        let content = HStack(spacing: 8) {
            ForEach(attachments) { att in
                if let uiImage = store.loadAttachmentImage(att) {
                    Image(uiImage: uiImage)
                        .resizable()
                        .scaledToFill()
                        .frame(width: attachments.count == 1 ? 140 : 108, height: attachments.count == 1 ? 140 : 108)
                        .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .stroke(Color.primary.opacity(colorScheme == .dark ? 0.18 : 0.10), lineWidth: 0.75)
                        )
                        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.25 : 0.06), radius: 5, y: 2)
                        .onTapGesture {
                            previewImage = PreviewImageItem(image: uiImage)
                        }
                }
            }
        }

        if attachments.count <= 2 {
            content
        } else {
            ScrollView(.horizontal, showsIndicators: false) {
                content
            }
        }
    }

    func fileAttachmentColor(_ file: ChatFileAttachment) -> Color {
        if file.isPDF { return WeReadColors.danger }
        if file.isMarkdown { return WeReadColors.accent }
        return WeReadColors.accentTeal
    }

    func fileAttachmentIcon(_ file: ChatFileAttachment) -> String {
        if file.isPDF { return "doc.richtext.fill" }
        if file.isMarkdown { return "doc.plaintext.fill" }
        return "doc.text.fill"
    }

    func fileAttachmentList(_ files: [ChatFileAttachment]) -> some View {
        VStack(alignment: .trailing, spacing: 6) {
            ForEach(files) { file in
                let accent = fileAttachmentColor(file)
                Button {
                    previewFileAttachment = file
                } label: {
                    HStack(spacing: 9) {
                        ZStack {
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(accent.opacity(0.14))
                                .frame(width: 34, height: 34)
                            Image(systemName: fileAttachmentIcon(file))
                                .font(.system(size: 15))
                                .foregroundStyle(accent)
                        }

                        VStack(alignment: .leading, spacing: 2) {
                            Text(file.displayName)
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            Text(file.subtitleText)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(WeReadColors.surfaceSoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(WeReadColors.hairline, lineWidth: 0.75)
                    )
                }
                .buttonStyle(.plain)
            }
        }
    }

    func webSourcesCard(for msg: ChatMessage) -> some View {
        let isExpanded = expandedSourceIDs.contains(msg.id)
        return VStack(alignment: .leading, spacing: 0) {
            Button {
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                withAnimation(.easeInOut(duration: 0.2)) {
                    if isExpanded {
                        expandedSourceIDs.remove(msg.id)
                    } else {
                        expandedSourceIDs.insert(msg.id)
                    }
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "globe")
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(WeReadColors.accentTeal)
                    Text("已参考 \(msg.webSources.count) 个联网来源")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 30, height: 30)
                        .contentShape(Rectangle())
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isExpanded {
                Divider()
                    .padding(.horizontal, 10)

                VStack(alignment: .leading, spacing: 7) {
                    ForEach(Array(msg.webSources.enumerated()), id: \.element.id) { idx, src in
                        let resolvedURL = URL(string: src.url)
                            ?? src.url.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed).flatMap { URL(string: $0) }
                        let rowBody = HStack(alignment: .top, spacing: 6) {
                            Text("[\(idx + 1)]")
                                .font(.system(size: 11, weight: .semibold, design: .monospaced))
                                .foregroundStyle(WeReadColors.accentTeal)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(src.title.isEmpty ? src.url : src.title)
                                    .font(.system(size: 12, weight: .medium))
                                    .foregroundStyle(.primary)
                                    .lineLimit(1)
                                Text(src.siteName ?? resolvedURL?.host ?? src.url)
                                    .font(.system(size: 10.5))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer(minLength: 4)
                            if resolvedURL != nil {
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 10))
                                    .foregroundStyle(.tertiary)
                                    .padding(.top, 2)
                            }
                        }
                        .padding(.vertical, 2)
                        .contentShape(Rectangle())

                        if let url = resolvedURL {
                            Link(destination: url) {
                                rowBody
                            }
                        } else {
                            rowBody
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
            }
        }
        .background(WeReadColors.accentTeal.opacity(colorScheme == .dark ? 0.13 : 0.07), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(WeReadColors.accentTeal.opacity(colorScheme == .dark ? 0.24 : 0.16), lineWidth: 0.6)
        )
    }
}
