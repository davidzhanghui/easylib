import ImageIO
import PhotosUI
import SwiftData
import SwiftUI
import UIKit
import UniformTypeIdentifiers

struct PendingChatImage: Identifiable {
    let id = UUID()
    let image: UIImage
}

struct PreviewImageItem: Identifiable {
    let id = UUID()
    let image: UIImage
}

/// 模型选择面板的锚点：顶部标题栏入口或输入框上方胶囊入口。
/// 系统 `Menu` / `Popover` 字号与内边距不可控，故改用轻量浮动面板分别锚定到两处入口。
enum ModelPickerAnchor {
    case header
    case composerChip
}

private struct ModelChipFramePreferenceKey: PreferenceKey {
    static var defaultValue: CGRect = .zero
    static func reduce(value: inout CGRect, nextValue: () -> CGRect) {
        value = nextValue()
    }
}

enum ChatSlashCommand: String, CaseIterable, Identifiable {
    case clear
    case fork
    case compact

    var id: String { rawValue }

    var primaryCommand: String {
        switch self {
        case .clear: return "/clear"
        case .fork: return "/fork"
        case .compact: return "/compact"
        }
    }

    var aliases: [String] {
        switch self {
        case .clear: return ["/clear", "/new"]
        case .fork: return ["/fork"]
        case .compact: return ["/compact"]
        }
    }

    var displayTitle: String {
        switch self {
        case .clear: return "/clear (/new)"
        case .fork: return "/fork"
        case .compact: return "/compact"
        }
    }

    var subtitle: String {
        switch self {
        case .clear: return "开启一段全新空白对话"
        case .fork: return "复制当前会话上下文，创建独立分支继续聊"
        case .compact: return "立即调用模型压缩当前会话上下文（已压缩则仅精炼压缩记忆）"
        }
    }

    var iconName: String {
        switch self {
        case .clear: return "square.and.pencil"
        case .fork: return "arrow.triangle.branch"
        case .compact: return "arrow.triangle.2.circlepath"
        }
    }

    var tintColor: Color {
        switch self {
        case .clear: return WeReadColors.accentTeal
        case .fork: return WeReadColors.accent
        case .compact: return WeReadColors.warmAmber
        }
    }

    static func matching(input: String) -> [ChatSlashCommand] {
        let trimmed = input.trimmingCharacters(in: .whitespaces)
        guard trimmed.hasPrefix("/"), !trimmed.contains("\n") else { return [] }
        let query = trimmed.lowercased()
        if query == "/" {
            return Self.allCases
        }
        return Self.allCases.filter { cmd in
            cmd.aliases.contains(where: { $0.hasPrefix(query) })
        }
    }

    static func exactMatch(for input: String) -> ChatSlashCommand? {
        let trimmed = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard trimmed.hasPrefix("/") else { return nil }
        return Self.allCases.first { cmd in
            cmd.aliases.contains(trimmed)
        }
    }
}

enum ChatTimestampFormatter {
    static let replyDateFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "zh_CN")
        fmt.dateFormat = "yyyy-MM-dd HH:mm"
        return fmt
    }()
}

struct AgentChatView: View {
    @Binding var toastMessage: String?
    var isActiveTab: Bool = true

    @Environment(\.modelContext) var modelContext
    @Environment(\.scenePhase) var scenePhase
    let store = ChatStore.shared

    @State var inputText = ""
    @State var pendingImages: [PendingChatImage] = []
    @State var pendingFiles: [ChatFileAttachment] = []
    @State var selectedPhotoItems: [PhotosPickerItem] = []
    @State var showPhotoPicker = false
    @State var showDocumentPicker = false
    @State var documentPickerTypes: [UTType] = [.pdf, .plainText]
    @State var speechService = SpeechRecognizerService()
    @State var audioService = DeepSeekAudioService()

    @State var isStreaming = false
    @State var isCompressingContext = false
    @State var isSearchingWeb = false
    @State var webSearchStatusText: String?
    @State var isWebSearchEnabled = false
    @State var lastAutoCompactFailedAt: Date?
    @State var activeGenerationStartedAt: Date?
    @State var streamingTask: Task<Void, Never>?
    @State var expandedReasoningIDs: Set<UUID> = []
    @State var expandedStatsIDs: Set<UUID> = []
    @State var reasoningSheetTarget: ChatReasoningSheetTarget?
    @State var expandedSourceIDs: Set<UUID> = []

    @State var isAutoScrollEnabled = true
    @State var isNearBottom = true
    @State var isUserScrollActive = false
    @State var lastAutoScrollAt: Date = .distantPast
    let bottomAnchorID = "agent-chat-bottom-anchor"

    @State var isDrawerOpen = false
    @State var isSplitSidebarVisible = true
    @State var drawerDragOffset: CGFloat = 0
    @State var showCompressedContextSheet = false
    @State var showLLMSettings = false
    @State var modelPickerAnchor: ModelPickerAnchor?
    @State var modelChipFrame: CGRect = .zero
    @State var llmSettingsInitialTab: LLMSettingsTab = .models
    @State var previewImage: PreviewImageItem?
    @State var previewFileAttachment: ChatFileAttachment?
    @State var exportedChatFileItem: ChatShareFileItem?
    @State var isExportingChatFile = false
    @State var copiedMessageID: UUID?
    @FocusState var isInputFocused: Bool
    @State var isKeyboardVisible = false
    @Environment(\.colorScheme) var colorScheme
    @Environment(\.horizontalSizeClass) var horizontalSizeClass

    var isAnyKeyboardActive: Bool {
        isInputFocused || (isKeyboardVisible && isActiveTab)
    }

    var isRegularWidth: Bool {
        horizontalSizeClass == .regular
    }

    var currentConversation: ChatConversation? {
        store.activeConversation
    }

    var currentMessages: [ChatMessage] {
        currentConversation?.messages ?? []
    }

    var isVoiceRecordingActive: Bool {
        speechService.isRecording || audioService.isRecordingASR
    }

    var isBusy: Bool {
        isStreaming || isCompressingContext || isSearchingWeb
    }

    var matchingSlashCommands: [ChatSlashCommand] {
        ChatSlashCommand.matching(input: inputText)
    }

    var canSend: Bool {
        !isBusy
            && (!inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !pendingImages.isEmpty
                || !pendingFiles.isEmpty)
    }

    var body: some View {
        GeometryReader { rootGeo in
            let usePersistentSidebar = WeReadAdaptiveLayout.shouldUsePersistentChatSidebar(
                isRegular: isRegularWidth,
                availableWidth: rootGeo.size.width
            )
            let drawerWidth = min(rootGeo.size.width * 0.80, 316)
            let drawerProgress: CGFloat = {
                if usePersistentSidebar { return 0 }
                if isDrawerOpen {
                    return min(1, max(0, 1 + drawerDragOffset / drawerWidth))
                } else {
                    return min(1, max(0, drawerDragOffset / drawerWidth))
                }
            }()

            ZStack(alignment: .leading) {
                HStack(spacing: 0) {
                    if usePersistentSidebar && isSplitSidebarVisible {
                        ChatSessionsDrawerView(
                            onSelect: { convID in
                                stopStreaming()
                                store.selectConversation(id: convID)
                            },
                            onNewConversation: {
                                stopStreaming()
                                let wasAlreadyDraft = store.isInDraftConversation
                                _ = store.startNewConversation()
                                if wasAlreadyDraft {
                                    showToast("当前已是全新对话")
                                }
                            },
                            onExportQuickNote: { convID, kind in
                                if let conv = store.conversation(id: convID) {
                                    exportConversationToQuickNote(conv, kind: kind)
                                }
                            },
                            onDeleteConversation: { convID in
                                if convID == store.activeConversationID {
                                    stopStreaming()
                                    audioService.stopTTS()
                                }
                                store.deleteConversation(id: convID)
                            },
                            onClose: {
                                withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                                    isSplitSidebarVisible = false
                                }
                            }
                        )
                        .frame(width: 276)
                        .background(WeReadColors.pageBackground)
                        .transition(.move(edge: .leading).combined(with: .opacity))

                        Rectangle()
                            .fill(colorScheme == .dark ? Color.white.opacity(0.08) : Color.black.opacity(0.07))
                            .frame(width: 0.5)
                    }

                    NavigationStack {
                        VStack(spacing: 0) {
                            if store.selectableProviders.isEmpty {
                                missingProviderBanner
                                    .weReadReadableWidth(maxWidth: WeReadAdaptiveLayout.chatContentMaxWidth)
                            }

                            if isCompressingContext {
                                HStack(spacing: 8) {
                                    ProgressView()
                                        .controlSize(.mini)
                                    Text("正在调用模型压缩会话上下文…")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .weReadReadableWidth(maxWidth: WeReadAdaptiveLayout.chatContentMaxWidth)
                                .background(Color("AccentColor").opacity(0.10))
                            } else if isSearchingWeb {
                                HStack(spacing: 8) {
                                    ProgressView()
                                        .controlSize(.mini)
                                    Text(webSearchStatusText ?? "正在通过 DeepSeek 联网检索实时资料…")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    Spacer()
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .weReadReadableWidth(maxWidth: WeReadAdaptiveLayout.chatContentMaxWidth)
                                .background(WeReadColors.accentTeal.opacity(0.11))
                            } else if isExportingChatFile {
                                HStack(spacing: 8) {
                                    ProgressView()
                                        .controlSize(.mini)
                                    Text("正在生成导出文件…")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Spacer()
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .weReadReadableWidth(maxWidth: WeReadAdaptiveLayout.chatContentMaxWidth)
                                .background(WeReadColors.surfaceSoft)
                            } else if let conv = currentConversation,
                                      let summary = conv.compressedContext,
                                      !summary.isEmpty {
                                Button {
                                    showCompressedContextSheet = true
                                } label: {
                                    HStack(spacing: 6) {
                                        Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                                            .font(.caption)
                                            .foregroundStyle(WeReadColors.accent)
                                        Text("已自动压缩前 \(conv.compressedThroughMessageCount) 条历史上下文（第 \(max(1, conv.compressionCount)) 次）")
                                            .font(.caption2.weight(.medium))
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                        Spacer()
                                        Text("查看记忆")
                                            .font(.caption2.weight(.semibold))
                                            .foregroundStyle(WeReadColors.accent)
                                    }
                                    .padding(.horizontal, 14)
                                    .padding(.vertical, 7)
                                    .weReadReadableWidth(maxWidth: WeReadAdaptiveLayout.chatContentMaxWidth)
                                    .background(WeReadColors.surfaceSoft)
                                }
                                .buttonStyle(.plain)
                                Divider()
                            }

                            // Message stream
                            ScrollViewReader { proxy in
                                ZStack(alignment: .bottomTrailing) {
                                    ScrollView {
                                        if currentMessages.isEmpty {
                                            emptyChatHero
                                                .weReadReadableWidth(maxWidth: 640)
                                        } else {
                                            messageListStack
                                                .padding(.horizontal, isRegularWidth ? 20 : 12)
                                                .padding(.top, 10)
                                                .padding(.bottom, 16)
                                                .weReadReadableWidth(maxWidth: WeReadAdaptiveLayout.chatContentMaxWidth)
                                        }
                                    }
                                    .scrollDismissesKeyboard(.immediately)
                                    .scrollBounceBehavior(.always, axes: .vertical)
                                    .contentShape(Rectangle())
                                    .modifier(
                                        ChatScrollTrackingModifier(
                                            isAutoScrollEnabled: $isAutoScrollEnabled,
                                            isNearBottom: $isNearBottom,
                                            isUserScrollActive: $isUserScrollActive
                                        )
                                    )
                                    .simultaneousGesture(
                                        TapGesture().onEnded {
                                            if isAnyKeyboardActive {
                                                dismissKeyboard()
                                            }
                                        }
                                    )
                                    .simultaneousGesture(
                                        DragGesture(minimumDistance: 12)
                                            .onChanged { value in
                                                // Finger dragging down scrolls content up toward older messages
                                                if value.translation.height > 10 && abs(value.translation.height) > abs(value.translation.width) {
                                                    isAutoScrollEnabled = false
                                                    if #unavailable(iOS 18.0) {
                                                        isNearBottom = false
                                                    }
                                                }
                                            }
                                    )
                                    .task(id: currentConversation?.id) {
                                        reasoningSheetTarget = nil
                                        isAutoScrollEnabled = true
                                        isNearBottom = true
                                        isUserScrollActive = false
                                        guard !currentMessages.isEmpty else { return }
                                        await Task.yield()
                                        guard !Task.isCancelled else { return }
                                        scrollToBottom(proxy: proxy, animated: false)
                                        try? await Task.sleep(for: .milliseconds(50))
                                        guard !Task.isCancelled, isAutoScrollEnabled, !isUserScrollActive else { return }
                                        scrollToBottom(proxy: proxy, animated: false)
                                    }
                                    .onChange(of: currentMessages.count) { _, _ in
                                        if isAutoScrollEnabled {
                                            scrollToBottom(proxy: proxy, animated: true)
                                        }
                                    }
                                    .onChange(of: currentMessages.last?.content) { _, _ in
                                        followStreamIfPinned(proxy: proxy)
                                    }
                                    .onChange(of: currentMessages.last?.reasoningContent) { _, _ in
                                        followStreamIfPinned(proxy: proxy)
                                    }

                                    if !isNearBottom && !currentMessages.isEmpty {
                                        Button {
                                            isAutoScrollEnabled = true
                                            isNearBottom = true
                                            scrollToBottom(proxy: proxy, animated: true)
                                        } label: {
                                            HStack(spacing: 5) {
                                                Image(systemName: "arrow.down")
                                                    .font(.system(size: 12, weight: .bold))
                                                if isStreaming {
                                                    Text("回到底部")
                                                        .font(.system(size: 11.5, weight: .semibold))
                                                }
                                            }
                                            .foregroundStyle(.primary)
                                            .padding(.horizontal, isStreaming ? 11 : 10)
                                            .padding(.vertical, 8)
                                            .background(.ultraThinMaterial, in: Capsule())
                                            .overlay(
                                                Capsule()
                                                    .stroke(Color.primary.opacity(0.12), lineWidth: 0.75)
                                            )
                                            .shadow(color: .black.opacity(0.10), radius: 6, y: 2)
                                        }
                                        .buttonStyle(.plain)
                                        .padding(.trailing, isRegularWidth ? 24 : 14)
                                        .padding(.bottom, 12)
                                        .transition(.opacity.combined(with: .scale(scale: 0.9)))
                                    }
                                }
                            }
                            .id(currentConversation?.id)

                            // Floating elevated composer bar
                            composerBar
                                .weReadReadableWidth(maxWidth: WeReadAdaptiveLayout.chatContentMaxWidth)
                        }
                        .coordinateSpace(name: "chatModelPickerSpace")
                        .onPreferenceChange(ModelChipFramePreferenceKey.self) { frame in
                            if modelChipFrame != frame {
                                modelChipFrame = frame
                            }
                        }
                        .overlay { modelPickerOverlay }
                        .background(WeReadColors.pageBackground)
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .topBarLeading) {
                                Button {
                                    dismissKeyboard()
                                    modelPickerAnchor = nil
                                    withAnimation(.spring(response: 0.30, dampingFraction: 0.88)) {
                                        if usePersistentSidebar {
                                            isSplitSidebarVisible.toggle()
                                        } else {
                                            isDrawerOpen.toggle()
                                        }
                                    }
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: "sidebar.left")
                                        Text("会话")
                                            .font(.subheadline)
                                    }
                                }
                                .accessibilityLabel(usePersistentSidebar ? (isSplitSidebarVisible ? "收起会话分栏" : "展开会话分栏") : "打开会话列表")
                            }

                        ToolbarItem(placement: .principal) {
                            modelSwitcherHeader
                        }

                        ToolbarItemGroup(placement: .topBarTrailing) {
                            Menu {
                                Button {
                                    stopStreaming()
                                    let wasAlreadyDraft = store.isInDraftConversation
                                    _ = store.startNewConversation()
                                    if wasAlreadyDraft {
                                        showToast("当前已是全新对话")
                                    }
                                } label: {
                                    Label("新建对话", systemImage: "square.and.pencil")
                                }

                                if let conv = currentConversation, !conv.messages.isEmpty {
                                    let ideaExported = isConversationExported(conv, kind: .idea)
                                    let taskExported = isConversationExported(conv, kind: .task)
                                    Divider()

                                    Button {
                                        exportConversationToQuickNote(conv, kind: .idea)
                                    } label: {
                                        Label(
                                            ideaExported ? "已生成「灵感」" : "复制本会话生成「灵感」",
                                            systemImage: ideaExported ? "checkmark.circle.fill" : "lightbulb.fill"
                                        )
                                    }

                                    Button {
                                        exportConversationToQuickNote(conv, kind: .task)
                                    } label: {
                                        Label(
                                            taskExported ? "已生成「待办」" : "复制本会话生成「待办」",
                                            systemImage: taskExported ? "checkmark.circle.fill" : "checklist"
                                        )
                                    }

                                    Menu {
                                        ForEach(ChatExportFormat.allCases) { format in
                                            Button {
                                                exportConversation(conv, format: format)
                                            } label: {
                                                Label(format.menuTitle, systemImage: format.systemImage)
                                            }
                                        }
                                    } label: {
                                        Label("导出整段会话", systemImage: "square.and.arrow.up")
                                    }
                                    .disabled(isExportingChatFile)

                                    Divider()

                                    Button(role: .destructive) {
                                        stopStreaming()
                                        audioService.stopTTS()
                                        store.clearMessages(in: conv.id)
                                        showToast("已清空当前会话")
                                    } label: {
                                        Label("清空当前会话", systemImage: "trash")
                                    }
                                }
                            } label: {
                                Image(systemName: "ellipsis.circle")
                            }
                            .accessibilityLabel("会话操作")

                            Button {
                                openLLMSettings(tab: .models)
                            } label: {
                                Image(systemName: "slider.horizontal.3")
                            }
                            .accessibilityLabel("模型与工具配置")
                        }
                    }
                    .sheet(isPresented: $showLLMSettings) {
                        LLMSettingsSheet(initialTab: llmSettingsInitialTab)
                            .presentationDetents([.large])
                    }
                    .sheet(isPresented: $showCompressedContextSheet) {
                        NavigationStack {
                            ScrollView {
                                Text(currentConversation?.compressedContext ?? "")
                                    .font(.system(size: 14))
                                    .lineSpacing(4)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(16)
                            }
                            .navigationTitle("已压缩的历史上下文")
                            .navigationBarTitleDisplayMode(.inline)
                            .toolbar {
                                ToolbarItem(placement: .topBarTrailing) {
                                    Button("关闭") { showCompressedContextSheet = false }
                                }
                            }
                        }
                        .presentationDetents([.medium, .large])
                    }
                    .sheet(item: $previewImage) { item in
                        NavigationStack {
                            ZStack {
                                Color.black.ignoresSafeArea()
                                Image(uiImage: item.image)
                                    .resizable()
                                    .scaledToFit()
                                    .padding()
                            }
                            .toolbar {
                                ToolbarItem(placement: .topBarTrailing) {
                                    Button("关闭") { previewImage = nil }
                                        .foregroundStyle(.white)
                                }
                            }
                        }
                    }
                    .sheet(item: $previewFileAttachment) { file in
                        NavigationStack {
                            ScrollView {
                                Text(store.loadFileAttachmentText(file, maxChars: 200_000) ?? "无法读取文档内容")
                                    .font(.system(size: 13.5))
                                    .lineSpacing(4)
                                    .textSelection(.enabled)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .padding(16)
                            }
                            .navigationTitle(file.displayName)
                            .navigationBarTitleDisplayMode(.inline)
                            .toolbar {
                                ToolbarItem(placement: .topBarTrailing) {
                                    Button("关闭") { previewFileAttachment = nil }
                                }
                            }
                        }
                        .presentationDetents([.medium, .large])
                    }
                    .sheet(item: $reasoningSheetTarget) { target in
                        if let msg = currentMessages.first(where: { $0.id == target.id }) {
                            ChatReasoningSheetView(
                                message: msg,
                                isStreaming: isStreaming && msg.id == currentMessages.last?.id && msg.content.isEmpty,
                                onClose: { reasoningSheetTarget = nil }
                            )
                        } else {
                            Color.clear
                                .onAppear { reasoningSheetTarget = nil }
                        }
                    }
                    .sheet(item: $exportedChatFileItem) { item in
                        ChatActivityShareSheet(items: [item.url])
                    }
                    .photosPicker(
                        isPresented: $showPhotoPicker,
                        selection: $selectedPhotoItems,
                        maxSelectionCount: 6,
                        matching: .images
                    )
                    .fileImporter(
                        isPresented: $showDocumentPicker,
                        allowedContentTypes: documentPickerTypes,
                        allowsMultipleSelection: true
                    ) { result in
                        handleImportedDocuments(result)
                    }
                    .onChange(of: selectedPhotoItems) { _, newItems in
                        guard !newItems.isEmpty else { return }
                        let picked = newItems
                        selectedPhotoItems = []
                        Task {
                            for item in picked {
                                if let data = try? await item.loadTransferable(type: Data.self),
                                   let uiImg = UIImage(data: data) {
                                    pendingImages.append(PendingChatImage(image: uiImg))
                                }
                            }
                        }
                    }
                    .onDisappear {
                        speechService.stopRecording()
                        audioService.stopTTS()
                        audioService.cancelASRRecording()
                    }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 18, coordinateSpace: .local)
                        .onChanged { value in
                            guard !usePersistentSidebar, !isDrawerOpen else { return }
                            let dx = value.translation.width
                            let dy = value.translation.height
                            if dx > 12 && abs(dx) > abs(dy) * 1.5 {
                                if drawerDragOffset == 0 {
                                    dismissKeyboard()
                                }
                                drawerDragOffset = min(drawerWidth, max(0, dx))
                            }
                        }
                        .onEnded { value in
                            guard !usePersistentSidebar, !isDrawerOpen, drawerDragOffset > 0 else { return }
                            let shouldOpen = value.translation.width > drawerWidth * 0.28
                                || value.predictedEndTranslation.width > drawerWidth * 0.45
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                                isDrawerOpen = shouldOpen
                                drawerDragOffset = 0
                            }
                        }
                )

                // Dimmed backdrop bounded to the chat area (does not bleed under bottom floating tab bar)
                if !usePersistentSidebar && drawerProgress > 0.001 {
                    Color.black
                        .opacity(0.32 * drawerProgress)
                        .ignoresSafeArea(edges: .top)
                        .onTapGesture {
                            dismissKeyboard()
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                                isDrawerOpen = false
                                drawerDragOffset = 0
                            }
                        }
                        .gesture(drawerCloseDragGesture(drawerWidth: drawerWidth))
                        .zIndex(10)
                }

                // Left-side slide-over sessions drawer cleanly bounded above bottom Tab Bar
                if !usePersistentSidebar && (drawerProgress > 0.001 || isDrawerOpen) {
                    ChatSessionsDrawerView(
                        onSelect: { convID in
                            dismissKeyboard()
                            stopStreaming()
                            store.selectConversation(id: convID)
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                                isDrawerOpen = false
                                drawerDragOffset = 0
                            }
                        },
                        onNewConversation: {
                            dismissKeyboard()
                            stopStreaming()
                            let wasAlreadyDraft = store.isInDraftConversation
                            _ = store.startNewConversation()
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                                isDrawerOpen = false
                                drawerDragOffset = 0
                            }
                            if wasAlreadyDraft {
                                showToast("当前已是全新对话")
                            }
                        },
                        onExportQuickNote: { convID, kind in
                            if let conv = store.conversation(id: convID) {
                                exportConversationToQuickNote(conv, kind: kind)
                            }
                        },
                        onDeleteConversation: { convID in
                            if convID == store.activeConversationID {
                                stopStreaming()
                                audioService.stopTTS()
                            }
                            store.deleteConversation(id: convID)
                        },
                        onClose: {
                            dismissKeyboard()
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                                isDrawerOpen = false
                                drawerDragOffset = 0
                            }
                        }
                    )
                    .frame(width: drawerWidth, height: max(200, rootGeo.size.height - 12))
                    .background(
                        WeReadColors.pageBackground,
                        in: UnevenRoundedRectangle(
                            topLeadingRadius: 0,
                            bottomLeadingRadius: 0,
                            bottomTrailingRadius: 22,
                            topTrailingRadius: 22,
                            style: .continuous
                        )
                    )
                    .overlay(
                        UnevenRoundedRectangle(
                            topLeadingRadius: 0,
                            bottomLeadingRadius: 0,
                            bottomTrailingRadius: 22,
                            topTrailingRadius: 22,
                            style: .continuous
                        )
                        .stroke(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.07), lineWidth: 0.75)
                    )
                    .shadow(color: .black.opacity(0.18 * drawerProgress), radius: 14, x: 4, y: 2)
                    .frame(maxHeight: .infinity, alignment: .top)
                    .padding(.bottom, 12)
                    .offset(x: -drawerWidth * (1 - drawerProgress))
                    .simultaneousGesture(drawerCloseDragGesture(drawerWidth: drawerWidth))
                    .zIndex(20)
                }
            }
        }
        .onAppear {
            if isActiveTab {
                handleChatTabBecameActive()
            }
        }
        .onChange(of: isActiveTab) { oldValue, newValue in
            if !oldValue && newValue {
                handleChatTabBecameActive()
            } else if oldValue && !newValue {
                modelPickerAnchor = nil
                isInputFocused = false
                isKeyboardVisible = false
                store.recordChatTabActivity()
            }
        }
        .onChange(of: isDrawerOpen) { _, isOpen in
            if isOpen { modelPickerAnchor = nil }
        }
        .onChange(of: scenePhase) { oldPhase, newPhase in
            guard isActiveTab else { return }
            if oldPhase == .active && newPhase != .active {
                modelPickerAnchor = nil
                store.recordChatTabActivity()
            } else if newPhase == .active && oldPhase != .active {
                handleChatTabBecameActive()
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            guard isActiveTab,
                  !showLLMSettings,
                  !showCompressedContextSheet,
                  reasoningSheetTarget == nil else { return }
            withAnimation(.easeOut(duration: 0.18)) {
                isKeyboardVisible = true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            withAnimation(.easeOut(duration: 0.20)) {
                isKeyboardVisible = false
            }
        }
    }

    private func handleChatTabBecameActive() {
        modelPickerAnchor = nil
        if store.handleChatTabEntered(isBusy: isBusy) {
            isDrawerOpen = false
            drawerDragOffset = 0
            showCompressedContextSheet = false
            reasoningSheetTarget = nil
        }
    }

    func drawerCloseDragGesture(drawerWidth: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .local)
            .onChanged { value in
                guard isDrawerOpen else { return }
                let dx = value.translation.width
                let dy = value.translation.height
                if dx < 0 && abs(dx) > abs(dy) * 1.15 {
                    drawerDragOffset = max(-drawerWidth, dx)
                }
            }
            .onEnded { value in
                guard isDrawerOpen else { return }
                let shouldClose = value.translation.width < -drawerWidth * 0.24
                    || value.predictedEndTranslation.width < -drawerWidth * 0.40
                if shouldClose {
                    dismissKeyboard()
                }
                withAnimation(.spring(response: 0.26, dampingFraction: 0.88)) {
                    if shouldClose {
                        isDrawerOpen = false
                    }
                    drawerDragOffset = 0
                }
            }
    }

    // MARK: - Header & Banners

    var modelSwitcherHeader: some View {
        Button {
            toggleModelPicker(.header)
        } label: {
            VStack(spacing: 1) {
                Text(currentConversation?.title ?? "新对话")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                HStack(spacing: 3) {
                    if let sel = store.activeSelection {
                        Text("\(sel.provider.name) · \(sel.model.effectiveDisplayName)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    } else {
                        Text("未选择模型")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.tertiary)
                        .rotationEffect(.degrees(modelPickerAnchor == .header ? 180 : 0))
                }
            }
            .frame(maxWidth: 210)
            .opacity(modelPickerAnchor == .header ? 0.72 : 1)
            .animation(.easeOut(duration: 0.16), value: modelPickerAnchor == .header)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("切换模型")
    }

    /// 输入框内的模型切换胶囊（点击弹出轻量的供应商分组模型面板）
    var modelChipMenu: some View {
        let currentModelLabel = store.activeSelection?.model.effectiveDisplayName ?? "选择模型"
        let isOpen = modelPickerAnchor == .composerChip
        return Button {
            dismissKeyboard()
            toggleModelPicker(.composerChip)
        } label: {
            HStack(spacing: 3) {
                Image(systemName: "cpu")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(WeReadColors.accent)
                Text(currentModelLabel)
                    .font(.system(size: 11.5, weight: .medium))
                    .foregroundStyle(WeReadColors.bodyText)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Image(systemName: "chevron.down")
                    .font(.system(size: 7.5, weight: .bold))
                    .foregroundStyle(WeReadColors.mutedSoftText)
                    .rotationEffect(.degrees(isOpen ? 180 : 0))
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 4.5)
            .background(
                isOpen
                    ? WeReadColors.accent.opacity(colorScheme == .dark ? 0.18 : 0.10)
                    : WeReadColors.surfaceSoft,
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        isOpen
                            ? WeReadColors.accent.opacity(0.32)
                            : WeReadColors.cardBorder(for: colorScheme),
                        lineWidth: 0.75
                    )
            )
            .contentShape(Capsule())
            .animation(.spring(response: 0.24, dampingFraction: 0.86), value: isOpen)
        }
        .buttonStyle(.plain)
        .background(
            GeometryReader { proxy in
                Color.clear.preference(
                    key: ModelChipFramePreferenceKey.self,
                    value: proxy.frame(in: .named("chatModelPickerSpace"))
                )
            }
        )
        .accessibilityLabel("切换模型，当前 \(currentModelLabel)")
    }

    // MARK: - Model Picker Floating Panel

    private var modelPickerPanelMaxWidth: CGFloat { 260 }

    private var modelPickerListHeight: CGFloat {
        let providers = store.selectableProviders
        let totalModels = providers.reduce(0) { $0 + $1.selectedModels.count }
        guard totalModels > 0, !providers.isEmpty else { return 0 }
        let estimated = 10
            + CGFloat(providers.count) * 21.5
            + CGFloat(totalModels) * 27.5
            + CGFloat(max(0, providers.count - 1)) * 8.5
        return min(max(estimated, 48), 224)
    }

    private var modelPickerPanelHeight: CGFloat {
        if store.selectableProviders.isEmpty { return 81 }
        return modelPickerListHeight + 35
    }

    func toggleModelPicker(_ anchor: ModelPickerAnchor) {
        if modelPickerAnchor == anchor {
            closeModelPicker()
        } else {
            withAnimation(.spring(response: 0.26, dampingFraction: 0.86)) {
                modelPickerAnchor = anchor
            }
        }
    }

    func closeModelPicker() {
        guard modelPickerAnchor != nil else { return }
        withAnimation(.easeOut(duration: 0.16)) {
            modelPickerAnchor = nil
        }
    }

    @ViewBuilder
    var modelPickerOverlay: some View {
        if let anchor = modelPickerAnchor {
            GeometryReader { geo in
                let panelWidth = min(modelPickerPanelMaxWidth, max(220, geo.size.width - 24))
                let panelHeight = modelPickerPanelHeight
                let origin: CGPoint = {
                    switch anchor {
                    case .header:
                        return CGPoint(x: (geo.size.width - panelWidth) / 2, y: 6)
                    case .composerChip:
                        let chip = modelChipFrame
                        if chip.width > 0 {
                            let x = min(
                                max(chip.minX - 4, 12),
                                max(12, geo.size.width - panelWidth - 12)
                            )
                            let y = max(chip.minY - panelHeight - 10, 8)
                            return CGPoint(x: x, y: y)
                        }
                        return CGPoint(x: 12, y: max(geo.size.height - panelHeight - 84, 8))
                    }
                }()
                ZStack(alignment: .topLeading) {
                    Color.black.opacity(0.001)
                        .contentShape(Rectangle())
                        .onTapGesture { closeModelPicker() }

                    modelPickerPanel(width: panelWidth)
                        .offset(x: origin.x, y: origin.y)
                        .transition(.opacity.combined(with: .scale(scale: 0.95)))
                }
            }
            .transition(.opacity)
        }
    }

    func modelPickerPanel(width: CGFloat) -> some View {
        let providers = store.selectableProviders
        let listHeight = modelPickerListHeight
        return VStack(alignment: .leading, spacing: 0) {
            if providers.isEmpty {
                VStack(alignment: .leading, spacing: 2) {
                    Text("还没有可用的模型")
                        .font(.system(size: 12.5, weight: .medium))
                        .foregroundStyle(WeReadColors.ink)
                    Text("先配置供应商并勾选模型")
                        .font(.system(size: 11))
                        .foregroundStyle(WeReadColors.mutedText)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 12)
                .padding(.top, 10)
                .padding(.bottom, 6)

                Rectangle()
                    .fill(WeReadColors.hairline)
                    .frame(height: 0.5)

                modelPickerManageRow(title: "去配置供应商与模型", systemImage: "plus.circle")
            } else {
                ScrollView(.vertical, showsIndicators: false) {
                    VStack(alignment: .leading, spacing: 0) {
                        ForEach(Array(providers.enumerated()), id: \.element.id) { index, provider in
                            if index > 0 {
                                Rectangle()
                                    .fill(WeReadColors.hairline.opacity(0.75))
                                    .frame(height: 0.5)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 4)
                            }

                            Text(provider.name)
                                .font(.system(size: 10.5, weight: .semibold))
                                .foregroundStyle(WeReadColors.mutedSoftText)
                                .lineLimit(1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(.horizontal, 12)
                                .padding(.top, 7)
                                .padding(.bottom, 2)

                            ForEach(provider.selectedModels) { model in
                                let isCurrent = store.activeSelection?.provider.id == provider.id
                                    && store.activeSelection?.model.id == model.id
                                Button {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    store.selectModel(providerID: provider.id, modelID: model.id)
                                    closeModelPicker()
                                } label: {
                                    HStack(spacing: 6) {
                                        Text(model.effectiveDisplayName)
                                            .font(.system(size: 13, weight: isCurrent ? .semibold : .regular))
                                            .foregroundStyle(isCurrent ? WeReadColors.accent : WeReadColors.ink)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                        Spacer(minLength: 4)
                                        if isCurrent {
                                            Image(systemName: "checkmark")
                                                .font(.system(size: 10.5, weight: .bold))
                                                .foregroundStyle(WeReadColors.accent)
                                        }
                                    }
                                    .padding(.horizontal, 9)
                                    .padding(.vertical, 6)
                                    .background(
                                        isCurrent
                                            ? WeReadColors.accent.opacity(colorScheme == .dark ? 0.16 : 0.10)
                                            : Color.clear,
                                        in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    )
                                    .contentShape(RoundedRectangle(cornerRadius: 9, style: .continuous))
                                }
                                .buttonStyle(.plain)
                                .padding(.horizontal, 5)
                                .accessibilityLabel(model.effectiveDisplayName)
                                .accessibilityAddTraits(isCurrent ? .isSelected : [])
                            }
                        }
                    }
                    .padding(.vertical, 5)
                }
                .frame(height: listHeight)
                .scrollBounceBehavior(.basedOnSize)

                Rectangle()
                    .fill(WeReadColors.hairline)
                    .frame(height: 0.5)

                modelPickerManageRow(title: "管理供应商与模型…", systemImage: "slider.horizontal.3")
            }
        }
        .frame(width: width)
        .background(
            WeReadColors.cardBackground,
            in: RoundedRectangle(cornerRadius: 16, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .strokeBorder(WeReadColors.cardBorder(for: colorScheme), lineWidth: 0.75)
        )
        .shadow(
            color: Color.black.opacity(colorScheme == .dark ? 0.38 : 0.13),
            radius: 16,
            x: 0,
            y: 7
        )
    }

    private func modelPickerManageRow(title: String, systemImage: String) -> some View {
        Button {
            closeModelPicker()
            openLLMSettings(tab: .models)
        } label: {
            HStack(spacing: 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 11, weight: .medium))
                    .foregroundStyle(WeReadColors.accent)
                Text(title)
                    .font(.system(size: 12.5, weight: .medium))
                    .foregroundStyle(WeReadColors.bodyText)
                    .lineLimit(1)
                Spacer(minLength: 0)
                Image(systemName: "chevron.right")
                    .font(.system(size: 8.5, weight: .semibold))
                    .foregroundStyle(WeReadColors.mutedSoftText)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    var missingProviderBanner: some View {
        let hasProviders = !store.providers.isEmpty
        return HStack(spacing: 10) {
            Image(systemName: "sparkles")
                .foregroundStyle(WeReadColors.warmAmber)
            Text(hasProviders
                 ? "当前供应商尚未勾选可用模型，去配置页勾选模型即可开始对话"
                 : "尚未配置供应商，添加并勾选模型后即可开始对话")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Button("去配置") {
                openLLMSettings(tab: .models)
            }
            .font(.caption.weight(.semibold))
            .buttonStyle(.borderedProminent)
            .controlSize(.mini)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(WeReadColors.warmAmber.opacity(0.10))
    }

    var timeOfDayGreeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5..<11: return "早上好，今天想聊点什么？"
        case 11..<14: return "中午好，有什么灵感要聊聊？"
        case 14..<18: return "下午好，需要我帮你梳理什么？"
        default: return "晚上好，一起读点什么或聊两句？"
        }
    }

    var emptyChatHero: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 28)

            // Cute animated mascot GIF framed in a soft squircle with subtle ambient glow
            ZStack {
                RoundedRectangle(cornerRadius: 32, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                WeReadColors.accent.opacity(colorScheme == .dark ? 0.20 : 0.16),
                                WeReadColors.warmOrange.opacity(colorScheme == .dark ? 0.14 : 0.10)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        )
                    )
                    .frame(width: 120, height: 120)
                    .blur(radius: 14)

                AnimatedGIFView(resourceName: "chat_mascot")
                    .frame(width: 112, height: 112)
                    .clipShape(RoundedRectangle(cornerRadius: 28, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 28, style: .continuous)
                            .stroke(
                                LinearGradient(
                                    colors: [
                                        Color.white.opacity(colorScheme == .dark ? 0.22 : 0.85),
                                        Color("AccentColor").opacity(0.22)
                                    ],
                                    startPoint: .topLeading,
                                    endPoint: .bottomTrailing
                                ),
                                lineWidth: 1.5
                            )
                    )
                    .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.35 : 0.08), radius: 14, y: 6)
            }

            VStack(spacing: 7) {
                Text(timeOfDayGreeting)
                    .font(EasyLibTypography.displayMedium)
                    .foregroundStyle(WeReadColors.ink)
                    .multilineTextAlignment(.center)

                Text("我是你的轻阅 AI 搭子 ✨ 发文字、拍张图、丢份 PDF/TXT，或直接开口说给我听")
                    .font(.system(size: 13.5))
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .lineSpacing(3)
                    .padding(.horizontal, 26)
            }

            // Refined 2x2 starter prompt cards
            LazyVGrid(
                columns: [
                    GridItem(.flexible(), spacing: 10),
                    GridItem(.flexible(), spacing: 10)
                ],
                spacing: 10
            ) {
                quickPromptCard(
                    icon: "checklist",
                    tint: WeReadColors.warmAmber,
                    title: "梳理今日待办",
                    subtitle: "按优先级列出最重要的 3 件事",
                    prompt: "帮我梳理今天最重要的 3 件待办事项，按优先级列出清单"
                )
                quickPromptCard(
                    icon: "book.pages.fill",
                    tint: WeReadColors.accent,
                    title: "拆解一本书",
                    subtitle: "用第一性原理提炼核心框架",
                    prompt: "我最近在读一本书，帮我用第一性原理提炼核心框架"
                )
                quickPromptCard(
                    icon: "lightbulb.fill",
                    tint: WeReadColors.warmAmber,
                    title: "头脑风暴灵感",
                    subtitle: "生成 5 个值得记录的思考选题",
                    prompt: "帮我头脑风暴 5 个值得记录的深度思考选题"
                )
                quickPromptCard(
                    icon: "point.3.connected.trianglepath.dotted",
                    tint: WeReadColors.accentTeal,
                    title: "画张架构图",
                    subtitle: "用 Mermaid 图解一个技术概念",
                    prompt: "用 Mermaid 流程图帮我清晰图解 HTTP/HTTPS 握手与数据传输过程"
                )
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)

            Spacer(minLength: 24)
        }
        .frame(maxWidth: .infinity)
    }

    func quickPromptCard(
        icon: String,
        tint: Color,
        title: String,
        subtitle: String,
        prompt: String
    ) -> some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            inputText = prompt
            sendCurrentInput()
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(tint.opacity(0.14))
                        .frame(width: 28, height: 28)
                    Image(systemName: icon)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(tint)
                }

                Text(title)
                    .font(.system(size: 13.5, weight: .semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)

                Text(subtitle)
                    .font(.system(size: 11.5))
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .multilineTextAlignment(.leading)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .weReadCard(cornerRadius: 16, padding: 12)
        }
        .buttonStyle(.plain)
    }
}
