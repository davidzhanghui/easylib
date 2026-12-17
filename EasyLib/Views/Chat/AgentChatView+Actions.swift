import PhotosUI
import SwiftData
import SwiftUI
import UIKit

extension AgentChatView {
    // MARK: - Actions

    func toggleVoiceInput() {
        if speechService.isRecording {
            speechService.stopRecording()
            return
        }
        if audioService.isRecordingASR {
            finishDeepSeekASRTranscription()
            return
        }

        switch store.deepSeekToolsConfig.voiceInputEngine {
        case .appleSystem:
            let snapshot = inputText
            Task {
                await speechService.startRecording(existingText: snapshot) { updated in
                    inputText = updated
                }
            }
        case .deepSeekASR:
            if store.resolvedDeepSeekToolsAPIKey(for: store.activeProvider) == nil {
                openLLMSettings(tab: .tools)
                showToast("请先在「模型与工具 → 增强工具」中填写 DeepSeek API Key")
                return
            }
            Task {
                _ = await audioService.startASRRecording {
                    finishDeepSeekASRTranscription()
                }
            }
        }
    }

    func finishDeepSeekASRTranscription() {
        let apiKey = store.resolvedDeepSeekToolsAPIKey(for: store.activeProvider)
        let baseURL = store.deepSeekToolsConfig.baseURL
        audioService.stopAndTranscribeASR(
            apiKey: apiKey,
            baseURL: baseURL,
            onResult: { text in
                inputText = SpeechRecognizerService.mergeText(base: inputText, addition: text)
                showToast("DeepSeek ASR 转写完成")
            },
            onError: { err in
                showToast(err)
            }
        )
    }

    func toggleTTSPlayback(for msg: ChatMessage) {
        let apiKey = store.resolvedDeepSeekToolsAPIKey(for: store.activeProvider)
        let cfg = store.deepSeekToolsConfig
        audioService.toggleSpeak(
            messageID: msg.id,
            text: msg.content,
            voice: cfg.ttsVoice,
            apiKey: apiKey,
            baseURL: cfg.baseURL,
            cacheDirectory: store.ttsCacheDirectoryURL,
            onError: { err in
                if err.contains("API Key") {
                    openLLMSettings(tab: .tools)
                }
                showToast(err)
            }
        )
    }

    func handleImportedDocuments(_ result: Result<[URL], Error>) {
        switch result {
        case .failure(let error):
            showToast("选择文档失败：\(error.localizedDescription)")
        case .success(let urls):
            var addedCount = 0
            var firstError: String?
            for url in urls {
                do {
                    let attachment = try store.saveFileAttachment(from: url)
                    pendingFiles.append(attachment)
                    addedCount += 1
                } catch {
                    if firstError == nil {
                        firstError = error.localizedDescription
                    }
                }
            }
            if let firstError {
                showToast(firstError)
            } else if addedCount > 0 {
                showToast("已添加 \(addedCount) 份文档")
            }
        }
    }

    func sendCurrentInput() {
        guard !isBusy else { return }
        speechService.stopRecording()
        let text = inputText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty || !pendingImages.isEmpty || !pendingFiles.isEmpty else { return }

        // Intercept slash commands so they execute locally and are NEVER sent as plain chat prompts
        if pendingImages.isEmpty && pendingFiles.isEmpty,
           let slashCmd = ChatSlashCommand.exactMatch(for: text) {
            executeSlashCommand(slashCmd)
            return
        }

        guard let selection = store.activeSelection else {
            openLLMSettings(tab: .models)
            showToast(store.providers.isEmpty ? "请先添加供应商并勾选模型" : "请先在配置中勾选至少一个模型")
            return
        }
        let provider = selection.requestConfig

        // If generic web search mode is active, verify DeepSeek Tools API key upfront
        if isWebSearchEnabled && store.resolvedWebSearchMode(for: provider) == .genericAPI {
            if store.resolvedDeepSeekToolsAPIKey(for: provider) == nil {
                openLLMSettings(tab: .tools)
                showToast("请先在「增强工具 → 联网搜索」中填写 DeepSeek API Key")
                return
            }
        }

        let conv = store.ensureActiveConversation()
        let savedAttachments = pendingImages.compactMap { store.saveImageAttachment($0.image) }
        let attachedFiles = pendingFiles

        let userMsg = ChatMessage(
            role: .user,
            content: text,
            attachments: savedAttachments,
            fileAttachments: attachedFiles
        )
        store.appendMessage(userMsg, to: conv.id)
        store.recordChatTabActivity()

        inputText = ""
        pendingImages = []
        pendingFiles = []
        dismissKeyboard()
        isAutoScrollEnabled = true
        isNearBottom = true

        runAssistantGeneration(
            conversationID: conv.id,
            provider: provider,
            modelDisplayName: selection.model.effectiveDisplayName
        )
    }

    func executeSlashCommand(_ command: ChatSlashCommand) {
        guard !isBusy else {
            showToast("当前任务执行中，请稍候")
            return
        }
        inputText = ""
        dismissKeyboard()

        switch command {
        case .clear:
            stopStreaming()
            if store.isInDraftConversation
                || (currentConversation?.messages.isEmpty == true && currentConversation?.compressedContext == nil) {
                showToast("当前已是全新对话")
            } else {
                _ = store.startNewConversation()
                showToast("已开启全新对话 (/clear)")
            }

        case .fork:
            guard let current = currentConversation, !current.messages.isEmpty || current.compressedContext != nil else {
                showToast("当前会话暂无内容，无需分叉")
                return
            }
            stopStreaming()
            if store.forkConversation(id: current.id) != nil {
                showToast("已分叉创建新会话分支 (/fork)")
            }

        case .compact:
            guard let conv = currentConversation else {
                showToast("当前暂无可压缩的会话")
                return
            }
            guard let selection = store.activeSelection else {
                openLLMSettings(tab: .models)
                showToast("请先配置供应商并勾选模型后再执行 /compact")
                return
            }
            let provider = selection.requestConfig
            guard let payload = ChatContextHelper.manualCompactPayload(for: conv) else {
                showToast("当前会话暂无可压缩的上下文")
                return
            }

            isCompressingContext = true
            let convID = conv.id
            streamingTask = Task {
                do {
                    // Strictly uses ONLY existing compressed context + newer uncompressed turns (never raw older turns)
                    let summary = try await LLMChatService.compressConversationContext(
                        provider: provider,
                        existingSummary: payload.existingSummary,
                        messagesToCompress: payload.activeMessages
                    )
                    await MainActor.run {
                        store.applyCompressedContext(
                            conversationID: convID,
                            summary: summary,
                            throughMessageCount: payload.targetCompressedCount
                        )
                        isCompressingContext = false
                        streamingTask = nil
                        UINotificationFeedbackGenerator().notificationOccurred(.success)
                        showToast("上下文压缩完成，后续对话将携带压缩记忆")
                    }
                } catch is CancellationError {
                    await MainActor.run {
                        isCompressingContext = false
                        streamingTask = nil
                    }
                } catch {
                    await MainActor.run {
                        isCompressingContext = false
                        streamingTask = nil
                        showToast("压缩失败：\(error.localizedDescription)")
                    }
                }
            }
        }
    }

    func scrollToBottom(proxy: ScrollViewProxy, animated: Bool) {
        lastAutoScrollAt = Date()
        if animated {
            withAnimation(.easeOut(duration: 0.2)) {
                proxy.scrollTo(bottomAnchorID, anchor: .bottom)
            }
        } else {
            proxy.scrollTo(bottomAnchorID, anchor: .bottom)
        }
    }

    func followStreamIfPinned(proxy: ScrollViewProxy) {
        guard isStreaming, isAutoScrollEnabled, !isUserScrollActive else { return }
        let now = Date()
        guard now.timeIntervalSince(lastAutoScrollAt) >= 0.12 else { return }
        lastAutoScrollAt = now
        proxy.scrollTo(bottomAnchorID, anchor: .bottom)
    }

    func regenerateLastReply() {
        guard !isBusy,
              let conv = currentConversation,
              let selection = store.activeSelection else { return }
        store.removeTrailingAssistantMessageIfNeeded(in: conv.id)
        runAssistantGeneration(
            conversationID: conv.id,
            provider: selection.requestConfig,
            modelDisplayName: selection.model.effectiveDisplayName
        )
    }

    func formattedMessageStats(_ msg: ChatMessage) -> ChatMessageStatsSummary? {
        ChatMessageStatsSummary.make(
            createdAt: msg.createdAt,
            durationSeconds: msg.durationSeconds,
            tokenUsage: msg.tokenUsage
        )
    }

    func runAssistantGeneration(
        conversationID: UUID,
        provider: LLMProviderConfig,
        modelDisplayName: String? = nil
    ) {
        guard !isBusy else { return }
        stopStreaming()

        let resolvedModelLabel: String = {
            if let modelDisplayName, !modelDisplayName.isEmpty {
                return modelDisplayName
            }
            let trimmed = provider.model.trimmingCharacters(in: .whitespacesAndNewlines)
            return trimmed.isEmpty ? provider.name : trimmed
        }()

        let assistantMsg = ChatMessage(
            role: .assistant,
            content: "",
            modelName: resolvedModelLabel
        )
        store.appendMessage(assistantMsg, to: conversationID)
        isStreaming = true
        let generationStart = Date()
        activeGenerationStartedAt = generationStart

        let msgID = assistantMsg.id
        let webSearchRequested = isWebSearchEnabled
        let resolvedSearchMode = store.resolvedWebSearchMode(for: provider)
        let deepSeekToolsKey = store.resolvedDeepSeekToolsAPIKey(for: provider)
        let deepSeekToolsBase = store.deepSeekToolsConfig.baseURL
        let deepSeekSearchCount = store.deepSeekToolsConfig.searchResultCount

        streamingTask = Task {
            do {
                // 1. Bounded single-pass auto-compression check when active context exceeds 200k tokens
                let cooldownActive = await MainActor.run {
                    if let lastFail = lastAutoCompactFailedAt {
                        return Date().timeIntervalSince(lastFail) < 30
                    }
                    return false
                }

                if !cooldownActive,
                   let snapshot = await MainActor.run(body: {
                       var copy = store.conversation(id: conversationID)
                       if copy?.messages.last?.id == msgID {
                           copy?.messages.removeLast()
                       }
                       return copy
                   }),
                   let plan = ChatContextHelper.compressionPlan(
                       for: snapshot,
                       systemPrompt: provider.systemPrompt
                   ) {
                    await MainActor.run {
                        isCompressingContext = true
                    }
                    do {
                        let summary = try await LLMChatService.compressConversationContext(
                            provider: provider,
                            existingSummary: snapshot.compressedContext,
                            messagesToCompress: plan.toCompress
                        )
                        await MainActor.run {
                            store.applyCompressedContext(
                                conversationID: conversationID,
                                summary: summary,
                                throughMessageCount: plan.newCompressedThroughCount
                            )
                            isCompressingContext = false
                            lastAutoCompactFailedAt = nil
                            showToast("历史上下文超过 20 万 Token，已自动压缩")
                        }
                    } catch {
                        await MainActor.run {
                            isCompressingContext = false
                            lastAutoCompactFailedAt = Date()
                        }
                    }
                }

                // 2. Build multi-turn context payload (compressed memory + active uncompressed turns)
                let contextPayload: (messages: [ChatMessage], compressedContext: String?) = await MainActor.run {
                    guard var conv = store.conversation(id: conversationID) else {
                        return ([], nil)
                    }
                    if conv.messages.last?.id == msgID {
                        conv.messages.removeLast()
                    }
                    return (
                        ChatContextHelper.activeContextMessages(for: conv),
                        conv.compressedContext
                    )
                }

                // 3. Execute LLM generation (Client-side Bounded ReAct for Generic Search, OR Server-side ReAct / direct stream)
                let useGenericReAct = webSearchRequested && resolvedSearchMode == .genericAPI
                let useNativeWebTools = webSearchRequested && resolvedSearchMode == .deepseekNative

                let final: LLMStreamResult
                if useGenericReAct {
                    final = try await LLMChatService.streamChatWithGenericReAct(
                        provider: provider,
                        messages: contextPayload.messages,
                        compressedContext: contextPayload.compressedContext,
                        deepSeekToolsAPIKey: deepSeekToolsKey ?? "",
                        deepSeekToolsBaseURL: deepSeekToolsBase,
                        defaultSearchCount: deepSeekSearchCount,
                        imageBase64Provider: { att in
                            store.loadAttachmentBase64(att)
                        },
                        fileTextProvider: { file in
                            store.loadFileAttachmentText(file)
                        },
                        onStatusUpdate: { status in
                            webSearchStatusText = status
                            isSearchingWeb = (status != nil)
                        },
                        onDelta: { content, reasoning in
                            store.updateMessage(
                                id: msgID,
                                in: conversationID,
                                content: content,
                                reasoningContent: reasoning,
                                isError: false,
                                persist: false,
                                debouncedPersist: true
                            )
                        }
                    )
                } else {
                    final = try await LLMChatService.streamChat(
                        provider: provider,
                        messages: contextPayload.messages,
                        compressedContext: contextPayload.compressedContext,
                        enableDeepSeekNativeWebTools: useNativeWebTools,
                        imageBase64Provider: { att in
                            store.loadAttachmentBase64(att)
                        },
                        fileTextProvider: { file in
                            store.loadFileAttachmentText(file)
                        },
                        onStatusUpdate: { status in
                            webSearchStatusText = status
                            isSearchingWeb = (status != nil)
                        },
                        onDelta: { content, reasoning in
                            store.updateMessage(
                                id: msgID,
                                in: conversationID,
                                content: content,
                                reasoningContent: reasoning,
                                isError: false,
                                persist: false,
                                debouncedPersist: true
                            )
                        }
                    )
                }

                let titleTaskInput: (userText: String, replyText: String)? = await MainActor.run {
                    store.updateMessage(
                        id: msgID,
                        in: conversationID,
                        content: final.content,
                        reasoningContent: final.reasoning,
                        isError: false,
                        webSources: final.webSources,
                        tokenUsage: final.usage,
                        durationSeconds: final.durationSeconds,
                        completedAt: Date(),
                        persist: true
                    )
                    isStreaming = false
                    isCompressingContext = false
                    isSearchingWeb = false
                    webSearchStatusText = nil
                    activeGenerationStartedAt = nil
                    streamingTask = nil

                    guard let conv = store.conversation(id: conversationID),
                          !conv.hasLLMTitle,
                          !conv.isTitleManuallyEdited,
                          let firstUser = conv.messages.first(where: { $0.role == .user }) else {
                        return nil
                    }
                    // Mark attempted BEFORE firing so a failed title request NEVER retries on subsequent turns
                    store.markLLMTitleAttempted(id: conversationID)
                    return (firstUser.content, final.content)
                }

                // 5. Bounded single-shot LLM title generation after the first completed turn
                if let titleInput = titleTaskInput {
                    Task {
                        if let generated = await LLMChatService.generateConversationTitle(
                            provider: provider,
                            firstUserMessage: titleInput.userText,
                            firstAssistantReply: titleInput.replyText
                        ) {
                            await MainActor.run {
                                store.applyGeneratedTitle(id: conversationID, title: generated)
                            }
                        }
                    }
                }
            } catch is CancellationError {
                await MainActor.run {
                    finalizeStoppedMessage(id: msgID, in: conversationID, startedAt: generationStart)
                }
            } catch LLMChatError.cancelled {
                await MainActor.run {
                    finalizeStoppedMessage(id: msgID, in: conversationID, startedAt: generationStart)
                }
            } catch let urlErr as URLError where urlErr.code == .cancelled {
                await MainActor.run {
                    finalizeStoppedMessage(id: msgID, in: conversationID, startedAt: generationStart)
                }
            } catch {
                await MainActor.run {
                    let nsErr = error as NSError
                    if nsErr.domain == NSURLErrorDomain && nsErr.code == NSURLErrorCancelled {
                        finalizeStoppedMessage(id: msgID, in: conversationID, startedAt: generationStart)
                        return
                    }
                    let current = store.conversation(id: conversationID)?
                        .messages.first(where: { $0.id == msgID })
                    if let cur = current, !cur.content.isEmpty {
                        finalizeStoppedMessage(id: msgID, in: conversationID, startedAt: generationStart)
                    } else {
                        store.updateMessage(
                            id: msgID,
                            in: conversationID,
                            content: error.localizedDescription,
                            reasoningContent: "",
                            isError: true,
                            completedAt: Date(),
                            persist: true
                        )
                    }
                    isStreaming = false
                    isCompressingContext = false
                    isSearchingWeb = false
                    webSearchStatusText = nil
                    activeGenerationStartedAt = nil
                    streamingTask = nil
                }
            }
        }
    }

    func finalizeStoppedMessage(id msgID: UUID, in conversationID: UUID, startedAt: Date) {
        let elapsed = max(0.05, Date().timeIntervalSince(startedAt))
        if let conv = store.conversation(id: conversationID),
           let cur = conv.messages.first(where: { $0.id == msgID }) {
            if !cur.content.isEmpty {
                let estOut = ChatContextHelper.estimateTokens(for: cur.content)
                    + ChatContextHelper.estimateTokens(for: cur.reasoningContent)
                let estIn = ChatContextHelper.estimatedActiveContextTokens(for: conv)
                store.updateMessage(
                    id: msgID,
                    in: conversationID,
                    content: cur.content,
                    reasoningContent: cur.reasoningContent,
                    isError: false,
                    tokenUsage: ChatTokenUsage(promptTokens: estIn, completionTokens: estOut, isEstimated: true),
                    durationSeconds: elapsed,
                    completedAt: Date(),
                    persist: true
                )
            } else {
                // Remove empty placeholder so stopping early doesn't leave an empty or red-error bubble
                store.removeTrailingAssistantMessageIfNeeded(in: conversationID)
            }
        } else {
            store.saveConversations()
        }
        isStreaming = false
        isCompressingContext = false
        isSearchingWeb = false
        webSearchStatusText = nil
        activeGenerationStartedAt = nil
        streamingTask = nil
        showToast("已停止生成")
    }

    func stopStreaming() {
        streamingTask?.cancel()
        streamingTask = nil
        isCompressingContext = false
        isSearchingWeb = false
        webSearchStatusText = nil
        if isStreaming {
            store.saveConversations()
            isStreaming = false
        }
        activeGenerationStartedAt = nil
    }

    // MARK: - Export to QuickNote (灵感 / 待办) with Duplicate Prevention

    func isConversationExported(_ conversation: ChatConversation, kind: QuickNoteKind) -> Bool {
        let formatted = conversation.formattedForQuickNote(kind: kind)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !formatted.isEmpty else { return false }
        let savedFingerprint = (kind == .idea) ? conversation.exportedIdeaFingerprint : conversation.exportedTaskFingerprint
        guard savedFingerprint == formatted else { return false }
        // Verify the exported note still exists in SwiftData (allows re-exporting if user deleted it in 速记)
        return quickNoteAlreadyExists(content: formatted, kind: kind)
    }

    func quickNoteAlreadyExists(content: String, kind: QuickNoteKind) -> Bool {
        let descriptor = FetchDescriptor<QuickNote>()
        guard let allNotes = try? modelContext.fetch(descriptor) else { return false }
        return allNotes.contains {
            $0.kind == kind && $0.content.trimmingCharacters(in: .whitespacesAndNewlines) == content
        }
    }

    func exportConversationToQuickNote(_ conversation: ChatConversation, kind: QuickNoteKind) {
        let formatted = conversation.formattedForQuickNote(kind: kind)
        saveTextToQuickNote(formatted, kind: kind, sourceConversationID: conversation.id)
    }

    func saveTextToQuickNote(_ text: String, kind: QuickNoteKind, sourceConversationID: UUID? = nil) {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        if quickNoteAlreadyExists(content: trimmed, kind: kind) {
            if let sourceConversationID {
                store.markConversationExported(id: sourceConversationID, kind: kind, contentFingerprint: trimmed)
            }
            UINotificationFeedbackGenerator().notificationOccurred(.warning)
            showToast(kind == .idea ? "速记中已存在相同「灵感」，未重复生成" : "速记中已存在相同「待办」，未重复生成")
            return
        }

        let note = QuickNote(
            content: trimmed,
            kind: kind,
            tags: ["AI对话"],
            inputMethod: .text
        )
        modelContext.insert(note)
        try? modelContext.save()
        if let sourceConversationID {
            store.markConversationExported(id: sourceConversationID, kind: kind, contentFingerprint: trimmed)
        }
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        showToast(kind == .idea ? "已生成「灵感」并存入速记" : "已生成「待办」并存入速记")
    }

    // MARK: - Export Message & Conversation (MD / HTML / PDF)

    func exportMessage(_ msg: ChatMessage, format: ChatExportFormat) {
        let markdown = msg.content.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !markdown.isEmpty else {
            showToast("没有可导出的内容")
            return
        }
        let titleHint = ChatArtifactExportService.extractTitle(fromMarkdown: markdown)
            ?? currentConversation?.title
        exportMarkdownDocument(
            markdown,
            titleHint: titleHint,
            fallbackPrefix: "ai-reply",
            format: format
        )
    }

    func exportConversation(_ conv: ChatConversation, format: ChatExportFormat) {
        let markdown = ChatArtifactExportService.buildConversationMarkdown(conv)
        guard !markdown.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            showToast("当前会话暂无可导出内容")
            return
        }
        exportMarkdownDocument(
            markdown,
            titleHint: conv.title,
            fallbackPrefix: "conversation",
            format: format
        )
    }

    private func exportMarkdownDocument(
        _ markdown: String,
        titleHint: String?,
        fallbackPrefix: String,
        format: ChatExportFormat
    ) {
        guard !isExportingChatFile else { return }
        isExportingChatFile = true
        let docTitle = (titleHint?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false)
            ? titleHint!
            : "轻阅对话导出"

        Task { @MainActor in
            defer { isExportingChatFile = false }
            do {
                let fileName = ChatArtifactExportService.suggestedFileName(
                    titleHint: titleHint,
                    fallbackPrefix: fallbackPrefix,
                    fileExtension: format.fileExtension
                )
                let url: URL
                switch format {
                case .markdown:
                    url = try ChatArtifactExportService.writeTextFile(markdown, fileName: fileName)
                case .html:
                    let html = ChatArtifactExportService.buildMarkdownHTML(
                        markdown: markdown,
                        title: docTitle,
                        isDark: false,
                        includeBundledAssets: true
                    )
                    url = try ChatArtifactExportService.writeTextFile(html, fileName: fileName)
                case .pdf:
                    let html = ChatArtifactExportService.buildMarkdownHTML(
                        markdown: markdown,
                        title: docTitle,
                        isDark: false,
                        includeBundledAssets: true
                    )
                    let pdfData = try await ChatArtifactExportService.renderPDF(fromHTML: html)
                    url = try ChatArtifactExportService.writeExportFile(data: pdfData, fileName: fileName)
                }
                exportedChatFileItem = ChatShareFileItem(url: url)
            } catch {
                showToast("导出失败：\(error.localizedDescription)")
            }
        }
    }

    func openLLMSettings(tab: LLMSettingsTab = .models) {
        modelPickerAnchor = nil
        dismissKeyboard()
        llmSettingsInitialTab = tab
        showLLMSettings = true
    }

    func dismissKeyboard() {
        isInputFocused = false
        isKeyboardVisible = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    func showToast(_ text: String) {
        toastMessage = text
        Task {
            try? await Task.sleep(for: .seconds(2.2))
            if toastMessage == text {
                toastMessage = nil
            }
        }
    }
}
