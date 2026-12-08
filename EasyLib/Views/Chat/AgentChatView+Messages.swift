import SwiftUI
import UIKit

extension AgentChatView {
    // MARK: - Message Bubbles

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
                            .foregroundStyle(.white)
                            .textSelection(.enabled)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 10)
                            .background(
                                LinearGradient(
                                    colors: [
                                        Color("AccentColor"),
                                        Color("AccentColor").opacity(0.88)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                in: UnevenRoundedRectangle(
                                    topLeadingRadius: 18,
                                    bottomLeadingRadius: 18,
                                    bottomTrailingRadius: 5,
                                    topTrailingRadius: 18,
                                    style: .continuous
                                )
                            )
                            .shadow(color: Color("AccentColor").opacity(0.20), radius: 6, y: 2)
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
                            .fill(msg.isError ? Color.red.opacity(0.14) : Color("AccentColor").opacity(0.14))
                            .frame(width: 22, height: 22)
                        Image(systemName: msg.isError ? "exclamationmark.triangle.fill" : "sparkles")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(msg.isError ? .red : Color("AccentColor"))
                    }

                    Text((msg.modelName?.isEmpty == false ? msg.modelName! : "AI 助手"))
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.secondary)

                    Spacer(minLength: 0)
                }

                // Collapsible deep thinking block (full-width reliable tap target)
                if !msg.reasoningContent.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                    let isExpanded = expandedReasoningIDs.contains(msg.id)
                    VStack(alignment: .leading, spacing: 0) {
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            withAnimation(.easeInOut(duration: 0.2)) {
                                if isExpanded {
                                    expandedReasoningIDs.remove(msg.id)
                                } else {
                                    expandedReasoningIDs.insert(msg.id)
                                }
                            }
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "brain.head.profile")
                                    .font(.system(size: 12, weight: .medium))
                                Text(isExpanded ? "收起深度思考" : "深度思考过程")
                                    .font(.caption.weight(.medium))
                                Spacer(minLength: 8)
                                Image(systemName: isExpanded ? "chevron.up" : "chevron.down")
                                    .font(.system(size: 12, weight: .semibold))
                                    .frame(width: 30, height: 30)
                                    .contentShape(Rectangle())
                            }
                            .foregroundStyle(.secondary)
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
                                isStreaming: isMessageStreaming && msg.content.isEmpty,
                                baseFontSize: 12.5,
                                onCopyFeedback: { showToast($0) }
                            )
                            .foregroundStyle(.secondary)
                            .textSelection(.enabled)
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                        }
                    }
                    .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 11, style: .continuous)
                            .stroke(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.05), lineWidth: 0.6)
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
                        .foregroundStyle(.red)
                        .lineSpacing(3)
                        .textSelection(.enabled)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.red.opacity(0.08), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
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

                        if !msg.isError, let statsLine = formattedMessageStats(msg) {
                            HStack(spacing: 5) {
                                Image(systemName: "chart.bar.xaxis")
                                    .font(.system(size: 9.5))
                                Text(statsLine)
                                    .font(.system(size: 11, design: .monospaced))
                            }
                            .foregroundStyle(.tertiary)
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
        if file.isPDF { return .red }
        if file.isMarkdown { return .purple }
        return .blue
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
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(Color.primary.opacity(0.08), lineWidth: 0.75)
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
                        .foregroundStyle(.blue)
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
                                .foregroundStyle(.blue)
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
        .background(Color.blue.opacity(colorScheme == .dark ? 0.12 : 0.06), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .stroke(Color.blue.opacity(colorScheme == .dark ? 0.20 : 0.12), lineWidth: 0.6)
        )
    }
}
