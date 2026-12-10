import SwiftUI
import UIKit

struct QuickNoteEditorSheet: View {
    let existingNote: QuickNote?
    let suggestedTags: [String]
    let onSave: (
        _ content: String,
        _ kind: QuickNoteKind,
        _ isCompleted: Bool,
        _ isPinned: Bool,
        _ tags: [String],
        _ inputMethod: QuickNoteInputMethod
    ) -> Void
    let onDelete: (() -> Void)?

    @State private var content: String
    @State private var kind: QuickNoteKind
    @State private var isCompleted: Bool
    @State private var isPinned: Bool
    @State private var selectedTags: [String]
    @State private var customTagText = ""
    @State private var usedVoice: Bool
    @State private var isPreviewMode: Bool
    @State private var selectedDetent: PresentationDetent
    @State private var feedbackMessage: String?
    @State private var feedbackTask: Task<Void, Never>?

    @State private var speech = SpeechRecognizerService()

    @Environment(\.dismiss) private var dismiss
    @FocusState private var isContentFocused: Bool

    private static let defaultPresetTags = ["灵感", "工作", "生活", "阅读", "待办", "想法"]

    init(
        existingNote: QuickNote?,
        initialKind: QuickNoteKind,
        suggestedTags: [String],
        onSave: @escaping (String, QuickNoteKind, Bool, Bool, [String], QuickNoteInputMethod) -> Void,
        onDelete: (() -> Void)?
    ) {
        self.existingNote = existingNote
        self.suggestedTags = suggestedTags
        self.onSave = onSave
        self.onDelete = onDelete

        _content = State(initialValue: existingNote?.content ?? "")
        _kind = State(initialValue: existingNote?.kind ?? initialKind)
        _isCompleted = State(initialValue: existingNote?.isCompleted ?? false)
        _isPinned = State(initialValue: existingNote?.isPinned ?? false)
        _selectedTags = State(initialValue: existingNote?.manualTags ?? [])
        _usedVoice = State(initialValue: existingNote?.inputMethod == .voice)

        let shouldDefaultPreview = existingNote.map {
            QuickNoteRichContentHelper.containsRichMarkdown($0.content)
        } ?? false
        _isPreviewMode = State(initialValue: shouldDefaultPreview)
        _selectedDetent = State(initialValue: shouldDefaultPreview ? .large : .medium)
    }

    private var availableTags: [String] {
        var seen = Set<String>()
        var result: [String] = []
        for tag in selectedTags + suggestedTags + Self.defaultPresetTags {
            let key = tag.lowercased()
            if seen.insert(key).inserted {
                result.append(tag)
            }
        }
        return result
    }

    private var trimmedContent: String {
        content.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // Kind & Pin/Complete options
                    VStack(spacing: 12) {
                        Picker("类型", selection: $kind) {
                            ForEach(QuickNoteKind.allCases) { item in
                                Label(item.displayName, systemImage: item.systemImage)
                                    .tag(item)
                            }
                        }
                        .pickerStyle(.segmented)

                        HStack(spacing: 12) {
                            Toggle(isOn: $isPinned) {
                                Label("置顶显示", systemImage: "pin")
                                    .font(.subheadline)
                            }
                            .toggleStyle(.switch)
                            .tint(WeReadColors.warmAmber)
                        }

                        if kind == .task {
                            Divider()
                            Toggle(isOn: $isCompleted) {
                                Label("已完成", systemImage: "checkmark.circle")
                                    .font(.subheadline)
                            }
                            .toggleStyle(.switch)
                            .tint(WeReadColors.freshGreen)
                        }
                    }
                    .weReadCard(cornerRadius: 14, padding: 14)

                    // Content preview / editor with embedded voice dictation bar
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Text(kind == .task ? "任务内容" : "灵感内容")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            if usedVoice {
                                Label("含语音输入", systemImage: "waveform")
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                            if isPreviewMode && !trimmedContent.isEmpty {
                                Button {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    UIPasteboard.general.string = content
                                    showFeedback("已复制内容")
                                } label: {
                                    Label("复制", systemImage: "doc.on.doc")
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(WeReadColors.mutedText)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 4)
                                        .background(WeReadColors.surfaceSoft, in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                            if !trimmedContent.isEmpty {
                                HStack(spacing: 2) {
                                    previewEditModeButton(title: "预览", active: isPreviewMode) {
                                        speech.stopRecording()
                                        isContentFocused = false
                                        withAnimation(.easeInOut(duration: 0.16)) {
                                            isPreviewMode = true
                                        }
                                    }
                                    previewEditModeButton(title: "编辑", active: !isPreviewMode) {
                                        withAnimation(.easeInOut(duration: 0.16)) {
                                            isPreviewMode = false
                                        }
                                    }
                                }
                                .padding(2)
                                .background(WeReadColors.surfaceSoft, in: Capsule())
                            }
                        }

                        if isPreviewMode && !trimmedContent.isEmpty {
                            ChatMarkdownView(
                                text: content,
                                isStreaming: false,
                                baseFontSize: 14.5,
                                onCopyFeedback: { showFeedback($0) }
                            )
                            .textSelection(.enabled)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .weReadCard(cornerRadius: 14, padding: 14)
                        } else {
                            ZStack(alignment: .topLeading) {
                                if content.isEmpty {
                                    Text(kind == .task ? "写下需要完成的事项，可随时点击下方语音输入..." : "捕捉此刻的灵感、备忘或想法，支持 #标签 ...")
                                        .font(.body)
                                        .foregroundStyle(.tertiary)
                                        .padding(.top, 8)
                                        .padding(.leading, 5)
                                }

                                TextEditor(text: $content)
                                    .font(.body)
                                    .focused($isContentFocused)
                                    .frame(minHeight: 150)
                                    .scrollContentBackground(.hidden)
                            }
                            .weReadCard(cornerRadius: 14, padding: 10)

                            // Embedded voice dictation bar
                            voiceDictationBar
                        }
                    }

                    // Tags section
                    VStack(alignment: .leading, spacing: 10) {
                        Text("标签")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(availableTags, id: \.self) { tag in
                                    let active = selectedTags.contains { $0.caseInsensitiveCompare(tag) == .orderedSame }
                                    Button {
                                        toggleTag(tag)
                                    } label: {
                                        Text("#\(tag)")
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(active ? .white : .primary)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .background(
                                                active ? WeReadColors.accent : WeReadColors.surfaceSoft,
                                                in: Capsule()
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }

                        HStack(spacing: 8) {
                            TextField("新增自定义标签...", text: $customTagText)
                                .font(.subheadline)
                                .textInputAutocapitalization(.never)
                                .submitLabel(.done)
                                .onSubmit {
                                    addCustomTag()
                                }

                            Button("添加") {
                                addCustomTag()
                            }
                            .font(.subheadline.weight(.medium))
                            .disabled(customTagText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 8)
                        .background(WeReadColors.surfaceSoft, in: RoundedRectangle(cornerRadius: 10))
                    }
                    .weReadCard(cornerRadius: 14, padding: 14)

                    if existingNote != nil, let onDelete {
                        Button(role: .destructive) {
                            speech.stopRecording()
                            onDelete()
                            dismiss()
                        } label: {
                            Label("删除这条速记", systemImage: "trash")
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(16)
            }
            .background(WeReadColors.pageBackground)
            .overlay(alignment: .bottom) {
                if let feedbackMessage {
                    Text(feedbackMessage)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(WeReadColors.onDark)
                        .padding(.horizontal, 14)
                        .padding(.vertical, 8)
                        .background(WeReadColors.surfaceDark, in: Capsule())
                        .padding(.bottom, 18)
                        .transition(.opacity.combined(with: .move(edge: .bottom)))
                }
            }
            .navigationTitle(existingNote == nil ? "新建速记" : (isPreviewMode ? "速记详情" : "编辑速记"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") {
                        speech.stopRecording()
                        dismiss()
                    }
                }

                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        speech.stopRecording()
                        onSave(
                            trimmedContent,
                            kind,
                            kind == .task ? isCompleted : false,
                            isPinned,
                            selectedTags,
                            usedVoice ? .voice : .text
                        )
                        dismiss()
                    }
                    .fontWeight(.semibold)
                    .disabled(trimmedContent.isEmpty)
                }
            }
            .onAppear {
                if existingNote == nil {
                    isContentFocused = true
                }
            }
            .onDisappear {
                speech.stopRecording()
                feedbackTask?.cancel()
            }
        }
        .presentationDetents([.medium, .large], selection: $selectedDetent)
        .presentationDragIndicator(.visible)
        .presentationBackground(WeReadColors.pageBackground)
    }

    private func previewEditModeButton(
        title: String,
        active: Bool,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption2.weight(.semibold))
                .foregroundStyle(active ? .white : WeReadColors.mutedText)
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(active ? WeReadColors.accent : Color.clear, in: Capsule())
        }
        .buttonStyle(.plain)
    }

    private func showFeedback(_ text: String) {
        feedbackTask?.cancel()
        withAnimation(.easeInOut(duration: 0.18)) {
            feedbackMessage = text
        }
        feedbackTask = Task {
            try? await Task.sleep(for: .milliseconds(1600))
            guard !Task.isCancelled else { return }
            withAnimation(.easeInOut(duration: 0.2)) {
                feedbackMessage = nil
            }
        }
    }

    private var voiceDictationBar: some View {
        VStack(spacing: 8) {
            HStack(spacing: 10) {
                Button {
                    Task {
                        if speech.isRecording {
                            speech.stopRecording()
                        } else {
                            isContentFocused = false
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            await speech.startRecording(existingText: content) { updated in
                                content = updated
                                usedVoice = true
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 6) {
                        Image(systemName: speech.isRecording ? "stop.circle.fill" : "mic.fill")
                        Text(speech.isRecording ? "停止语音 (\(SpeechRecognizerService.formatDuration(speech.elapsedSeconds)))" : "语音输入")
                            .font(.subheadline.weight(.medium))
                            .monospacedDigit()
                    }
                    .foregroundStyle(speech.isRecording ? .white : WeReadColors.accent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .background(
                        speech.isRecording ? WeReadColors.danger : WeReadColors.accent.opacity(0.14),
                        in: Capsule()
                    )
                }
                .buttonStyle(.plain)

                if speech.isRecording {
                    VoiceWaveformBars(level: speech.audioLevel, barColor: WeReadColors.danger)
                        .frame(width: 44, height: 18)
                }

                Spacer()

                Picker("识别语言", selection: $speech.language) {
                    ForEach(SpeechLanguage.allCases) { lang in
                        Text(lang.shortLabel).tag(lang)
                    }
                }
                .pickerStyle(.segmented)
                .frame(width: 108)
                .disabled(speech.isRecording)
            }

            if let errorMsg = speech.errorMessage {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(WeReadColors.warmAmber)
                    Text(errorMsg)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer()
                    if speech.permissionDenied, let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                        Button("去设置") {
                            UIApplication.shared.open(settingsURL)
                        }
                        .font(.caption.weight(.semibold))
                    }
                }
            }
        }
        .padding(10)
        .background(WeReadColors.surfaceSoft, in: RoundedRectangle(cornerRadius: 12))
    }

    private func toggleTag(_ tag: String) {
        if let idx = selectedTags.firstIndex(where: { $0.caseInsensitiveCompare(tag) == .orderedSame }) {
            selectedTags.remove(at: idx)
        } else {
            selectedTags.append(tag)
        }
    }

    private func addCustomTag() {
        let cleaned = customTagText
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "#"))
        guard !cleaned.isEmpty else { return }
        if !selectedTags.contains(where: { $0.caseInsensitiveCompare(cleaned) == .orderedSame }) {
            selectedTags.append(cleaned)
        }
        customTagText = ""
    }
}
