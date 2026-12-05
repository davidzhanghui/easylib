import ImageIO
import PhotosUI
import SwiftData
import SwiftUI
import UIKit
import UniformTypeIdentifiers

private struct PendingChatImage: Identifiable {
    let id = UUID()
    let image: UIImage
}

private struct PreviewImageItem: Identifiable {
    let id = UUID()
    let image: UIImage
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
        case .clear: return .blue
        case .fork: return .purple
        case .compact: return .orange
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

private enum ChatTimestampFormatter {
    static let replyDateFormatter: DateFormatter = {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "zh_CN")
        fmt.dateFormat = "yyyy-MM-dd HH:mm"
        return fmt
    }()
}

struct AgentChatView: View {
    @Binding var toastMessage: String?

    @Environment(\.modelContext) private var modelContext
    private let store = ChatStore.shared

    @State private var inputText = ""
    @State private var pendingImages: [PendingChatImage] = []
    @State private var pendingFiles: [ChatFileAttachment] = []
    @State private var selectedPhotoItems: [PhotosPickerItem] = []
    @State private var showPhotoPicker = false
    @State private var showDocumentPicker = false
    @State private var documentPickerTypes: [UTType] = [.pdf, .plainText]
    @State private var speechService = SpeechRecognizerService()
    @State private var audioService = DeepSeekAudioService()

    @State private var isStreaming = false
    @State private var isCompressingContext = false
    @State private var isSearchingWeb = false
    @State private var webSearchStatusText: String?
    @State private var isWebSearchEnabled = false
    @State private var lastAutoCompactFailedAt: Date?
    @State private var activeGenerationStartedAt: Date?
    @State private var streamingTask: Task<Void, Never>?
    @State private var expandedReasoningIDs: Set<UUID> = []
    @State private var expandedSourceIDs: Set<UUID> = []

    @State private var isAutoScrollEnabled = true
    @State private var isNearBottom = true
    @State private var isUserScrollActive = false
    @State private var lastAutoScrollAt: Date = .distantPast
    private let bottomAnchorID = "agent-chat-bottom-anchor"

    @State private var isDrawerOpen = false
    @State private var drawerDragOffset: CGFloat = 0
    @State private var showCompressedContextSheet = false
    @State private var showLLMSettings = false
    @State private var previewImage: PreviewImageItem?
    @State private var previewFileAttachment: ChatFileAttachment?
    @State private var copiedMessageID: UUID?
    @FocusState private var isInputFocused: Bool
    @Environment(\.colorScheme) private var colorScheme

    private var currentConversation: ChatConversation? {
        store.activeConversation
    }

    private var currentMessages: [ChatMessage] {
        currentConversation?.messages ?? []
    }

    private var isVoiceRecordingActive: Bool {
        speechService.isRecording || audioService.isRecordingASR
    }

    private var isBusy: Bool {
        isStreaming || isCompressingContext || isSearchingWeb
    }

    private var matchingSlashCommands: [ChatSlashCommand] {
        ChatSlashCommand.matching(input: inputText)
    }

    private var canSend: Bool {
        !isBusy
            && (!inputText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                || !pendingImages.isEmpty
                || !pendingFiles.isEmpty)
    }

    var body: some View {
        GeometryReader { rootGeo in
            let drawerWidth = min(rootGeo.size.width * 0.80, 316)
            let drawerProgress: CGFloat = {
                if isDrawerOpen {
                    return min(1, max(0, 1 + drawerDragOffset / drawerWidth))
                } else {
                    return min(1, max(0, drawerDragOffset / drawerWidth))
                }
            }()

            ZStack(alignment: .leading) {
                NavigationStack {
                    VStack(spacing: 0) {
                        if store.enabledProviders.isEmpty {
                            missingProviderBanner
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
                            .background(Color.blue.opacity(0.10))
                        } else if let conv = currentConversation,
                                  let summary = conv.compressedContext,
                                  !summary.isEmpty {
                            Button {
                                showCompressedContextSheet = true
                            } label: {
                                HStack(spacing: 6) {
                                    Image(systemName: "arrow.triangle.2.circlepath.circle.fill")
                                        .font(.caption)
                                        .foregroundStyle(Color("AccentColor"))
                                    Text("已自动压缩前 \(conv.compressedThroughMessageCount) 条历史上下文（第 \(max(1, conv.compressionCount)) 次）")
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    Spacer()
                                    Text("查看记忆")
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(Color("AccentColor"))
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .background(Color(.secondarySystemGroupedBackground))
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
                                        .padding(.horizontal, 12)
                                        .padding(.top, 10)
                                        .padding(.bottom, 16)
                                    }
                                }
                                .scrollDismissesKeyboard(.interactively)
                                .modifier(
                                    ChatScrollTrackingModifier(
                                        isAutoScrollEnabled: $isAutoScrollEnabled,
                                        isNearBottom: $isNearBottom,
                                        isUserScrollActive: $isUserScrollActive
                                    )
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
                                .onChange(of: currentConversation?.id) { _, _ in
                                    isAutoScrollEnabled = true
                                    isNearBottom = true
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
                                    .padding(.trailing, 14)
                                    .padding(.bottom, 12)
                                    .transition(.opacity.combined(with: .scale(scale: 0.9)))
                                }
                            }
                        }

                        // Floating elevated composer bar
                        composerBar
                    }
                    .background(Color(.systemGroupedBackground))
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .topBarLeading) {
                            Button {
                                isInputFocused = false
                                withAnimation(.spring(response: 0.30, dampingFraction: 0.88)) {
                                    isDrawerOpen.toggle()
                                }
                            } label: {
                                HStack(spacing: 5) {
                                    Image(systemName: "sidebar.left")
                                    Text("会话")
                                        .font(.subheadline)
                                }
                            }
                            .accessibilityLabel("打开会话列表")
                        }

                        ToolbarItem(placement: .principal) {
                            modelSwitcherHeader
                        }

                        ToolbarItemGroup(placement: .topBarTrailing) {
                            Menu {
                                Button {
                                    stopStreaming()
                                    _ = store.createConversation()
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
                                showLLMSettings = true
                            } label: {
                                Image(systemName: "slider.horizontal.3")
                            }
                            .accessibilityLabel("模型配置")
                        }
                    }
                    .sheet(isPresented: $showLLMSettings) {
                        LLMSettingsSheet()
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
                .simultaneousGesture(
                    DragGesture(minimumDistance: 18, coordinateSpace: .local)
                        .onChanged { value in
                            guard !isDrawerOpen else { return }
                            let dx = value.translation.width
                            let dy = value.translation.height
                            if dx > 12 && abs(dx) > abs(dy) * 1.5 {
                                if drawerDragOffset == 0 {
                                    isInputFocused = false
                                }
                                drawerDragOffset = min(drawerWidth, max(0, dx))
                            }
                        }
                        .onEnded { value in
                            guard !isDrawerOpen, drawerDragOffset > 0 else { return }
                            let shouldOpen = value.translation.width > drawerWidth * 0.28
                                || value.predictedEndTranslation.width > drawerWidth * 0.45
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                                isDrawerOpen = shouldOpen
                                drawerDragOffset = 0
                            }
                        }
                )

                // Dimmed backdrop bounded to the chat area (does not bleed under bottom floating tab bar)
                if drawerProgress > 0.001 {
                    Color.black
                        .opacity(0.32 * drawerProgress)
                        .ignoresSafeArea(edges: .top)
                        .onTapGesture {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                                isDrawerOpen = false
                                drawerDragOffset = 0
                            }
                        }
                        .gesture(drawerCloseDragGesture(drawerWidth: drawerWidth))
                        .zIndex(10)
                }

                // Left-side slide-over sessions drawer cleanly bounded above bottom Tab Bar
                if drawerProgress > 0.001 || isDrawerOpen {
                    ChatSessionsDrawerView(
                        onSelect: { conv in
                            stopStreaming()
                            store.selectConversation(id: conv.id)
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                                isDrawerOpen = false
                                drawerDragOffset = 0
                            }
                        },
                        onNewConversation: {
                            stopStreaming()
                            _ = store.createConversation()
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                                isDrawerOpen = false
                                drawerDragOffset = 0
                            }
                        },
                        onExportQuickNote: { conv, kind in
                            exportConversationToQuickNote(conv, kind: kind)
                        },
                        onDeleteConversation: { conv in
                            if conv.id == store.activeConversationID {
                                stopStreaming()
                                audioService.stopTTS()
                            }
                            store.deleteConversation(id: conv.id)
                        },
                        onClose: {
                            withAnimation(.spring(response: 0.28, dampingFraction: 0.88)) {
                                isDrawerOpen = false
                                drawerDragOffset = 0
                            }
                        }
                    )
                    .frame(width: drawerWidth, height: max(200, rootGeo.size.height - 12))
                    .background(
                        Color(.systemBackground),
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
    }

    private func drawerCloseDragGesture(drawerWidth: CGFloat) -> some Gesture {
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
                withAnimation(.spring(response: 0.26, dampingFraction: 0.88)) {
                    if shouldClose {
                        isDrawerOpen = false
                    }
                    drawerDragOffset = 0
                }
            }
    }

    // MARK: - Header & Banners

    private var modelSwitcherHeader: some View {
        Menu {
            if store.enabledProviders.isEmpty {
                Button {
                    showLLMSettings = true
                } label: {
                    Label("添加并启用模型配置", systemImage: "plus.circle")
                }
            } else {
                ForEach(store.enabledProviders) { provider in
                    Button {
                        store.selectProvider(id: provider.id)
                    } label: {
                        if store.activeProvider?.id == provider.id {
                            Label("\(provider.name) (\(provider.apiProtocol.displayName))", systemImage: "checkmark")
                        } else {
                            Text("\(provider.name) (\(provider.apiProtocol.displayName))")
                        }
                    }
                }
                Divider()
                Button {
                    showLLMSettings = true
                } label: {
                    Label("管理模型配置…", systemImage: "slider.horizontal.3")
                }
            }
        } label: {
            VStack(spacing: 1) {
                Text(currentConversation?.title ?? "Agent 聊天")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                HStack(spacing: 3) {
                    Text(store.activeProvider?.name ?? "未配置模型")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Image(systemName: "chevron.down")
                        .font(.system(size: 8, weight: .bold))
                        .foregroundStyle(.tertiary)
                }
            }
            .frame(maxWidth: 190)
        }
    }

    /// 输入框内的紧凑模型切换胶囊，仅在启用多个模型时显示
    private var modelChipMenu: some View {
        Menu {
            ForEach(store.enabledProviders) { provider in
                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    store.selectProvider(id: provider.id)
                } label: {
                    if store.activeProvider?.id == provider.id {
                        Label(provider.name, systemImage: "checkmark")
                    } else {
                        Text(provider.name)
                    }
                }
            }
            Divider()
            Button {
                showLLMSettings = true
            } label: {
                Label("管理模型配置…", systemImage: "slider.horizontal.3")
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: "cpu")
                    .font(.system(size: 10, weight: .semibold))
                    .foregroundStyle(Color("AccentColor"))
                Text(store.activeProvider?.name ?? "未配置模型")
                    .font(.system(size: 12, weight: .medium))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Image(systemName: "chevron.down")
                    .font(.system(size: 8, weight: .bold))
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 9)
            .padding(.vertical, 5)
            .background(Color("AccentColor").opacity(colorScheme == .dark ? 0.18 : 0.10), in: Capsule())
            .overlay(
                Capsule()
                    .stroke(Color("AccentColor").opacity(colorScheme == .dark ? 0.35 : 0.22), lineWidth: 0.75)
            )
            .contentShape(Capsule())
        }
        .accessibilityLabel("切换模型，当前 \(store.activeProvider?.name ?? "未配置模型")")
    }

    private var missingProviderBanner: some View {
        HStack(spacing: 10) {
            Image(systemName: "sparkles")
                .foregroundStyle(.orange)
            Text("尚未配置或启用大模型，先配置 API 即可开始对话")
                .font(.caption)
                .foregroundStyle(.secondary)
            Spacer(minLength: 4)
            Button("去配置") {
                showLLMSettings = true
            }
            .font(.caption.weight(.semibold))
            .buttonStyle(.borderedProminent)
            .controlSize(.mini)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(Color.orange.opacity(0.10))
    }

    private var timeOfDayGreeting: String {
        let hour = Calendar.current.component(.hour, from: Date())
        switch hour {
        case 5..<11: return "早上好，今天想聊点什么？"
        case 11..<14: return "中午好，有什么灵感要聊聊？"
        case 14..<18: return "下午好，需要我帮你梳理什么？"
        default: return "晚上好，一起读点什么或聊两句？"
        }
    }

    private var emptyChatHero: some View {
        VStack(spacing: 18) {
            Spacer(minLength: 28)

            // Cute animated mascot GIF framed in a soft squircle with subtle ambient glow
            ZStack {
                RoundedRectangle(cornerRadius: 32, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color.orange.opacity(colorScheme == .dark ? 0.16 : 0.14),
                                Color.purple.opacity(colorScheme == .dark ? 0.18 : 0.12)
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
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(.primary)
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
                    tint: .orange,
                    title: "梳理今日待办",
                    subtitle: "按优先级列出最重要的 3 件事",
                    prompt: "帮我梳理今天最重要的 3 件待办事项，按优先级列出清单"
                )
                quickPromptCard(
                    icon: "book.pages.fill",
                    tint: .blue,
                    title: "拆解一本书",
                    subtitle: "用第一性原理提炼核心框架",
                    prompt: "我最近在读一本书，帮我用第一性原理提炼核心框架"
                )
                quickPromptCard(
                    icon: "lightbulb.fill",
                    tint: .yellow,
                    title: "头脑风暴灵感",
                    subtitle: "生成 5 个值得记录的思考选题",
                    prompt: "帮我头脑风暴 5 个值得记录的深度思考选题"
                )
                quickPromptCard(
                    icon: "point.3.connected.trianglepath.dotted",
                    tint: .purple,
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

    private func quickPromptCard(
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
            .padding(12)
            .background(
                Color(.secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 16, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.05), lineWidth: 0.75)
            )
            .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.18 : 0.03), radius: 6, y: 2)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Message Bubbles

    @ViewBuilder
    private func messageRow(_ msg: ChatMessage) -> some View {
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
                        Color(.secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.05), lineWidth: 0.6)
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
                    .padding(.horizontal, 13)
                    .padding(.vertical, 11)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        Color(.secondarySystemGroupedBackground),
                        in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(Color.primary.opacity(colorScheme == .dark ? 0.10 : 0.05), lineWidth: 0.6)
                    )
                }

                // Inline quick action bar + token usage & duration stats on completed replies
                if !msg.content.isEmpty && !isMessageStreaming {
                    let isCopied = copiedMessageID == msg.id
                    VStack(alignment: .leading, spacing: 5) {
                        HStack(spacing: 14) {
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
                                    .foregroundStyle(isCopied ? .green : .secondary)
                            }

                            if !msg.isError {
                                let isTTSLoading = audioService.loadingTTSMessageID == msg.id
                                let isTTSPlaying = audioService.playingTTSMessageID == msg.id
                                Button {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    toggleTTSPlayback(for: msg)
                                } label: {
                                    if isTTSLoading {
                                        HStack(spacing: 4) {
                                            ProgressView().controlSize(.mini)
                                            Text("合成中")
                                        }
                                        .foregroundStyle(Color("AccentColor"))
                                    } else if isTTSPlaying {
                                        Label("停止", systemImage: "stop.circle.fill")
                                            .foregroundStyle(Color("AccentColor"))
                                    } else {
                                        Label("朗读", systemImage: "speaker.wave.2")
                                    }
                                }

                                Button {
                                    saveTextToQuickNote(msg.content, kind: .idea)
                                } label: {
                                    Label("转灵感", systemImage: "lightbulb")
                                }

                                Button {
                                    saveTextToQuickNote(msg.content, kind: .task)
                                } label: {
                                    Label("转待办", systemImage: "checklist")
                                }
                            }

                            if msg.id == currentMessages.last?.id {
                                Button {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    regenerateLastReply()
                                } label: {
                                    Label("重试", systemImage: "arrow.clockwise")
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
    private func attachmentGrid(_ attachments: [ChatImageAttachment]) -> some View {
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

    private func fileAttachmentColor(_ file: ChatFileAttachment) -> Color {
        if file.isPDF { return .red }
        if file.isMarkdown { return .purple }
        return .blue
    }

    private func fileAttachmentIcon(_ file: ChatFileAttachment) -> String {
        if file.isPDF { return "doc.richtext.fill" }
        if file.isMarkdown { return "doc.plaintext.fill" }
        return "doc.text.fill"
    }

    private func fileAttachmentList(_ files: [ChatFileAttachment]) -> some View {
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

    private func webSourcesCard(for msg: ChatMessage) -> some View {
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

    // MARK: - Elevated Multimodal Composer Bar

    private var composerBar: some View {
        VStack(spacing: 8) {
            // Slash command auto-complete popup when input starts with "/"
            if !matchingSlashCommands.isEmpty && !isBusy {
                VStack(alignment: .leading, spacing: 0) {
                    HStack(spacing: 6) {
                        Image(systemName: "command")
                            .font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Text("快捷斜杠命令")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(.secondary)
                        Spacer()
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 7)

                    Divider()

                    ForEach(Array(matchingSlashCommands.enumerated()), id: \.element.id) { index, cmd in
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            executeSlashCommand(cmd)
                        } label: {
                            HStack(spacing: 10) {
                                ZStack {
                                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                                        .fill(cmd.tintColor.opacity(0.14))
                                        .frame(width: 28, height: 28)
                                    Image(systemName: cmd.iconName)
                                        .font(.system(size: 12.5, weight: .semibold))
                                        .foregroundStyle(cmd.tintColor)
                                }

                                VStack(alignment: .leading, spacing: 2) {
                                    Text(cmd.displayTitle)
                                        .font(.system(size: 13, weight: .semibold, design: .monospaced))
                                        .foregroundStyle(.primary)
                                    Text(cmd.subtitle)
                                        .font(.system(size: 11.5))
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }

                                Spacer()
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 9)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if index < matchingSlashCommands.count - 1 {
                            Divider()
                                .padding(.leading, 50)
                        }
                    }
                }
                .background(
                    Color(.secondarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08), lineWidth: 0.75)
                )
                .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.30 : 0.08), radius: 12, y: 4)
                .padding(.horizontal, 12)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            // Active web search pill above composer when enabled
            if isWebSearchEnabled {
                let effectiveModeLabel: String = {
                    guard let p = store.activeProvider else { return store.deepSeekToolsConfig.searchMode.shortBadge }
                    return store.resolvedWebSearchMode(for: p) == .deepseekNative ? "DeepSeek 原生" : "DeepSeek 通用"
                }()
                HStack(spacing: 6) {
                    Button {
                        showLLMSettings = true
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "globe")
                                .font(.system(size: 11, weight: .semibold))
                            Text("联网搜索已开启 · \(effectiveModeLabel)")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(.blue)
                    }
                    .buttonStyle(.plain)

                    Spacer()

                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                            isWebSearchEnabled = false
                        }
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.blue.opacity(0.75))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(Color.blue.opacity(colorScheme == .dark ? 0.16 : 0.09), in: Capsule())
                .padding(.horizontal, 14)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            // Voice recording live banner (Apple System live dictation OR DeepSeek ASR recording/transcribing)
            if speechService.isRecording {
                HStack(spacing: 10) {
                    VoiceWaveformView()

                    Text("系统实时语音 · \(speechService.elapsedSeconds)s")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.red)

                    Spacer()

                    Button(speechService.language.shortLabel) {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        speechService.language = speechService.language == .zhCN ? .enUS : .zhCN
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(Color(.tertiarySystemFill), in: Capsule())

                    Button("取消") {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        speechService.cancelRecording()
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)

                    Button("完成") {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        speechService.stopRecording()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color("AccentColor"), in: Capsule())
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    Color.red.opacity(colorScheme == .dark ? 0.16 : 0.08),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color.red.opacity(0.22), lineWidth: 0.75)
                )
                .padding(.horizontal, 12)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if audioService.isRecordingASR {
                HStack(spacing: 10) {
                    VoiceWaveformView()

                    Text("DeepSeek 录音中 · \(audioService.asrElapsedSeconds)s")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(.red)

                    Spacer()

                    Button("取消") {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        audioService.cancelASRRecording()
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)

                    Button("完成转写") {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        finishDeepSeekASRTranscription()
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color("AccentColor"), in: Capsule())
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    Color.red.opacity(colorScheme == .dark ? 0.16 : 0.08),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(Color.red.opacity(0.22), lineWidth: 0.75)
                )
                .padding(.horizontal, 12)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if audioService.isTranscribingASR {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.mini)
                    Text("正在通过 DeepSeek ASR 转写语音…")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.horizontal, 12)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if let speechErr = speechService.errorMessage ?? audioService.asrErrorMessage {
                HStack(spacing: 6) {
                    Image(systemName: "mic.slash")
                        .font(.caption)
                        .foregroundStyle(.orange)
                    Text(speechErr)
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("关闭") {
                        speechService.clearError()
                        audioService.clearASRError()
                    }
                    .font(.caption2.weight(.medium))
                }
                .padding(.horizontal, 16)
            }

            // Unified floating rounded composer container
            VStack(spacing: 6) {
                // Pending images & documents preview strip inside the elevated card
                if !pendingImages.isEmpty || !pendingFiles.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(pendingImages) { item in
                                ZStack(alignment: .topTrailing) {
                                    Image(uiImage: item.image)
                                        .resizable()
                                        .scaledToFill()
                                        .frame(width: 56, height: 56)
                                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                        .onTapGesture {
                                            previewImage = PreviewImageItem(image: item.image)
                                        }

                                    Button {
                                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                            pendingImages.removeAll { $0.id == item.id }
                                        }
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.caption)
                                            .foregroundStyle(.white, Color.black.opacity(0.68))
                                    }
                                    .offset(x: 4, y: -4)
                                }
                                .padding(.top, 4)
                            }

                            ForEach(pendingFiles) { file in
                                ZStack(alignment: .topTrailing) {
                                    Button {
                                        previewFileAttachment = file
                                    } label: {
                                        HStack(spacing: 8) {
                                            let accent = fileAttachmentColor(file)
                                            ZStack {
                                                RoundedRectangle(cornerRadius: 8, style: .continuous)
                                                    .fill(accent.opacity(0.14))
                                                    .frame(width: 30, height: 30)
                                                Image(systemName: fileAttachmentIcon(file))
                                                    .font(.system(size: 13))
                                                    .foregroundStyle(accent)
                                            }
                                            VStack(alignment: .leading, spacing: 2) {
                                                Text(file.displayName)
                                                    .font(.system(size: 12, weight: .medium))
                                                    .foregroundStyle(.primary)
                                                    .lineLimit(1)
                                                Text(file.subtitleText)
                                                    .font(.caption2)
                                                    .foregroundStyle(.secondary)
                                                    .lineLimit(1)
                                            }
                                            .frame(maxWidth: 140, alignment: .leading)
                                        }
                                        .padding(.horizontal, 9)
                                        .padding(.vertical, 7)
                                        .frame(height: 56)
                                        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    }
                                    .buttonStyle(.plain)

                                    Button {
                                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                                            pendingFiles.removeAll { $0.id == file.id }
                                        }
                                        store.deleteUnreferencedFileAttachment(file)
                                    } label: {
                                        Image(systemName: "xmark.circle.fill")
                                            .font(.caption)
                                            .foregroundStyle(.white, Color.black.opacity(0.68))
                                    }
                                    .offset(x: 4, y: -4)
                                }
                                .padding(.top, 4)
                            }
                        }
                        .padding(.horizontal, 12)
                        .padding(.top, 6)
                    }
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }

                // Model switcher chip row (only when more than one model is enabled)
                if store.enabledProviders.count > 1 {
                    HStack(spacing: 6) {
                        modelChipMenu
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 10)
                    .padding(.top, 8)
                }

                // Controls row: Left (+) attachments | Center TextField | Right WebSearch + Voice + Send/Stop
                HStack(alignment: .bottom, spacing: 5) {
                    Menu {
                        Button {
                            showPhotoPicker = true
                        } label: {
                            Label("上传图片", systemImage: "photo.on.rectangle.angled")
                        }

                        Button {
                            documentPickerTypes = [.pdf]
                            showDocumentPicker = true
                        } label: {
                            Label("上传 PDF 文档", systemImage: "doc.richtext")
                        }

                        Button {
                            let mdType = UTType(filenameExtension: "md") ?? .plainText
                            documentPickerTypes = [mdType, .plainText]
                            showDocumentPicker = true
                        } label: {
                            Label("上传 Markdown 文档", systemImage: "doc.plaintext.fill")
                        }

                        Button {
                            documentPickerTypes = [.plainText]
                            showDocumentPicker = true
                        } label: {
                            Label("上传 TXT 文档", systemImage: "doc.plaintext")
                        }
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(.primary.opacity(0.75))
                            .frame(width: 34, height: 34)
                            .background(Color(.tertiarySystemFill), in: Circle())
                    }
                    .accessibilityLabel("添加图片或文档")

                    TextField("输入消息、/ 命令…", text: $inputText, axis: .vertical)
                        .font(.system(size: 15))
                        .lineLimit(1...6)
                        .focused($isInputFocused)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 7)

                    // Right-side Web Search toggle button
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        withAnimation(.spring(response: 0.25, dampingFraction: 0.85)) {
                            isWebSearchEnabled.toggle()
                        }
                    } label: {
                        Image(systemName: "globe")
                            .font(.system(size: 16.5, weight: isWebSearchEnabled ? .semibold : .medium))
                            .foregroundStyle(isWebSearchEnabled ? .blue : .secondary)
                            .frame(width: 32, height: 34)
                            .background(
                                isWebSearchEnabled ? Color.blue.opacity(0.14) : Color.clear,
                                in: Circle()
                            )
                            .scaleEffect(isWebSearchEnabled ? 1.05 : 1.0)
                    }
                    .accessibilityLabel(isWebSearchEnabled ? "关闭联网搜索" : "开启联网搜索")

                    // Right-side Voice input button (Apple System OR DeepSeek ASR)
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        toggleVoiceInput()
                    } label: {
                        Image(systemName: isVoiceRecordingActive ? "waveform.circle.fill" : "mic.fill")
                            .font(.system(size: isVoiceRecordingActive ? 23 : 16.5, weight: .medium))
                            .foregroundStyle(isVoiceRecordingActive ? .red : .secondary)
                            .frame(width: 32, height: 34)
                            .background(
                                isVoiceRecordingActive ? Color.red.opacity(0.12) : Color.clear,
                                in: Circle()
                            )
                            .scaleEffect(isVoiceRecordingActive ? 1.06 : 1.0)
                            .animation(.easeInOut(duration: 0.2), value: isVoiceRecordingActive)
                    }
                    .disabled(audioService.isTranscribingASR)
                    .accessibilityLabel(isVoiceRecordingActive ? "停止语音输入" : "开始语音输入")

                    if isBusy {
                        Button {
                            UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                            stopStreaming()
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(Color.red)
                                    .frame(width: 34, height: 34)
                                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                    .fill(.white)
                                    .frame(width: 11, height: 11)
                            }
                            .shadow(color: Color.red.opacity(0.32), radius: 5, y: 2)
                        }
                        .accessibilityLabel("停止生成")
                        .transition(.scale.combined(with: .opacity))
                    } else {
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            sendCurrentInput()
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(
                                        canSend
                                            ? LinearGradient(
                                                colors: [Color("AccentColor"), Color("AccentColor").opacity(0.84)],
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            )
                                            : LinearGradient(
                                                colors: [Color(.tertiarySystemFill), Color(.tertiarySystemFill)],
                                                startPoint: .topLeading,
                                                endPoint: .bottomTrailing
                                            )
                                    )
                                    .frame(width: 34, height: 34)

                                Image(systemName: "arrow.up")
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundStyle(canSend ? .white : Color.secondary.opacity(0.55))
                            }
                            .shadow(color: canSend ? Color("AccentColor").opacity(0.30) : .clear, radius: 5, y: 2)
                            .scaleEffect(canSend ? 1.0 : 0.94)
                            .animation(.spring(response: 0.24, dampingFraction: 0.78), value: canSend)
                        }
                        .disabled(!canSend)
                        .accessibilityLabel("发送消息")
                        .transition(.scale.combined(with: .opacity))
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 7)
            }
            .background(
                Color(.secondarySystemGroupedBackground),
                in: RoundedRectangle(cornerRadius: 24, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .stroke(
                        isInputFocused
                            ? Color("AccentColor").opacity(0.45)
                            : Color.primary.opacity(colorScheme == .dark ? 0.14 : 0.08),
                        lineWidth: isInputFocused ? 1.2 : 0.8
                    )
            )
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? 0.28 : 0.06),
                radius: 10,
                y: 3
            )
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            .animation(.spring(response: 0.28, dampingFraction: 0.86), value: isInputFocused)
            .animation(.spring(response: 0.28, dampingFraction: 0.86), value: speechService.isRecording)
            .animation(.spring(response: 0.28, dampingFraction: 0.86), value: pendingImages.count + pendingFiles.count)
        }
        .padding(.top, 6)
        .background(
            LinearGradient(
                colors: [
                    Color(.systemGroupedBackground).opacity(0.0),
                    Color(.systemGroupedBackground).opacity(0.92),
                    Color(.systemGroupedBackground)
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }

    // MARK: - Actions

    private func toggleVoiceInput() {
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
                showLLMSettings = true
                showToast("请先在「模型配置 → DeepSeek 增强工具」中填写 DeepSeek API Key")
                return
            }
            Task {
                _ = await audioService.startASRRecording {
                    finishDeepSeekASRTranscription()
                }
            }
        }
    }

    private func finishDeepSeekASRTranscription() {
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

    private func toggleTTSPlayback(for msg: ChatMessage) {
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
                    showLLMSettings = true
                }
                showToast(err)
            }
        )
    }

    private func handleImportedDocuments(_ result: Result<[URL], Error>) {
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

    private func sendCurrentInput() {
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

        guard let provider = store.activeProvider else {
            showLLMSettings = true
            showToast("请先添加并启用一个大模型配置")
            return
        }

        // If generic web search mode is active, verify DeepSeek Tools API key upfront
        if isWebSearchEnabled && store.resolvedWebSearchMode(for: provider) == .genericAPI {
            if store.resolvedDeepSeekToolsAPIKey(for: provider) == nil {
                showLLMSettings = true
                showToast("请先在「模型配置 → 联网搜索」中填写 DeepSeek API Key")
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

        inputText = ""
        pendingImages = []
        pendingFiles = []
        isInputFocused = false
        isAutoScrollEnabled = true
        isNearBottom = true

        runAssistantGeneration(conversationID: conv.id, provider: provider)
    }

    private func executeSlashCommand(_ command: ChatSlashCommand) {
        guard !isBusy else {
            showToast("当前任务执行中，请稍候")
            return
        }
        inputText = ""
        isInputFocused = false

        switch command {
        case .clear:
            stopStreaming()
            if let current = currentConversation, current.messages.isEmpty, current.compressedContext == nil {
                showToast("当前已是全新对话")
            } else {
                _ = store.createConversation()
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
            guard let provider = store.activeProvider else {
                showLLMSettings = true
                showToast("请先配置并启用大模型后再执行 /compact")
                return
            }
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

    private func scrollToBottom(proxy: ScrollViewProxy, animated: Bool) {
        lastAutoScrollAt = Date()
        if animated {
            withAnimation(.easeOut(duration: 0.2)) {
                proxy.scrollTo(bottomAnchorID, anchor: .bottom)
            }
        } else {
            proxy.scrollTo(bottomAnchorID, anchor: .bottom)
        }
    }

    private func followStreamIfPinned(proxy: ScrollViewProxy) {
        guard isStreaming, isAutoScrollEnabled, !isUserScrollActive else { return }
        let now = Date()
        guard now.timeIntervalSince(lastAutoScrollAt) >= 0.12 else { return }
        lastAutoScrollAt = now
        proxy.scrollTo(bottomAnchorID, anchor: .bottom)
    }

    private func regenerateLastReply() {
        guard !isBusy,
              let conv = currentConversation,
              let provider = store.activeProvider else { return }
        store.removeTrailingAssistantMessageIfNeeded(in: conv.id)
        runAssistantGeneration(conversationID: conv.id, provider: provider)
    }

    private func formattedMessageStats(_ msg: ChatMessage) -> String? {
        var segments: [String] = [
            ChatTimestampFormatter.replyDateFormatter.string(from: msg.createdAt)
        ]
        if let duration = msg.durationSeconds, duration > 0 {
            if duration >= 60 {
                let mins = Int(duration) / 60
                let secs = Int(duration) % 60
                segments.append("耗时 \(mins)m\(secs)s")
            } else {
                segments.append(String(format: "耗时 %.1fs", duration))
            }
        }
        if let usage = msg.tokenUsage, !usage.isEmpty {
            let prefix = usage.isEstimated ? "~" : ""
            let totalStr = usage.totalTokens.formatted(.number)
            if usage.promptTokens > 0 || usage.completionTokens > 0 {
                let pStr = usage.promptTokens.formatted(.number)
                let cStr = usage.completionTokens.formatted(.number)
                segments.append("Token \(prefix)\(totalStr) (输入 \(pStr) / 输出 \(cStr))")
            } else {
                segments.append("Token \(prefix)\(totalStr)")
            }
        }
        return segments.joined(separator: " · ")
    }

    private func runAssistantGeneration(conversationID: UUID, provider: LLMProviderConfig) {
        guard !isBusy else { return }
        stopStreaming()

        let assistantMsg = ChatMessage(
            role: .assistant,
            content: "",
            modelName: provider.name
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
                       var copy = store.conversations.first(where: { $0.id == conversationID })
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
                    guard var conv = store.conversations.first(where: { $0.id == conversationID }) else {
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
                                persist: false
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
                                persist: false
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

                    guard let conv = store.conversations.first(where: { $0.id == conversationID }),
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
                    let current = store.conversations
                        .first(where: { $0.id == conversationID })?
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

    private func finalizeStoppedMessage(id msgID: UUID, in conversationID: UUID, startedAt: Date) {
        let elapsed = max(0.05, Date().timeIntervalSince(startedAt))
        if let conv = store.conversations.first(where: { $0.id == conversationID }),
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

    private func stopStreaming() {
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

    private func isConversationExported(_ conversation: ChatConversation, kind: QuickNoteKind) -> Bool {
        let formatted = conversation.formattedForQuickNote(kind: kind)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !formatted.isEmpty else { return false }
        let savedFingerprint = (kind == .idea) ? conversation.exportedIdeaFingerprint : conversation.exportedTaskFingerprint
        guard savedFingerprint == formatted else { return false }
        // Verify the exported note still exists in SwiftData (allows re-exporting if user deleted it in 速记)
        return quickNoteAlreadyExists(content: formatted, kind: kind)
    }

    private func quickNoteAlreadyExists(content: String, kind: QuickNoteKind) -> Bool {
        let descriptor = FetchDescriptor<QuickNote>()
        guard let allNotes = try? modelContext.fetch(descriptor) else { return false }
        return allNotes.contains {
            $0.kind == kind && $0.content.trimmingCharacters(in: .whitespacesAndNewlines) == content
        }
    }

    private func exportConversationToQuickNote(_ conversation: ChatConversation, kind: QuickNoteKind) {
        let formatted = conversation.formattedForQuickNote(kind: kind)
        saveTextToQuickNote(formatted, kind: kind, sourceConversationID: conversation.id)
    }

    private func saveTextToQuickNote(_ text: String, kind: QuickNoteKind, sourceConversationID: UUID? = nil) {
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

    private func showToast(_ text: String) {
        toastMessage = text
        Task {
            try? await Task.sleep(for: .seconds(2.2))
            if toastMessage == text {
                toastMessage = nil
            }
        }
    }
}

// MARK: - Slide-Over Sessions Drawer (Right-swipe open, Left-swipe close)

private struct ChatSessionsDrawerView: View {
    private let store = ChatStore.shared

    let onSelect: (ChatConversation) -> Void
    let onNewConversation: () -> Void
    let onExportQuickNote: (ChatConversation, QuickNoteKind) -> Void
    let onDeleteConversation: (ChatConversation) -> Void
    let onClose: () -> Void

    @State private var searchText = ""
    @State private var renamingConv: ChatConversation?
    @State private var renameDraft = ""

    private var filteredConversations: [ChatConversation] {
        let all = store.sortedConversations
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return all }
        return all.filter { conv in
            conv.title.lowercased().contains(q)
                || conv.messages.contains(where: { $0.content.lowercased().contains(q) })
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            // Drawer header
            HStack(spacing: 10) {
                Text("会话列表")
                    .font(.headline)
                Spacer()
                Button {
                    onNewConversation()
                } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(Color("AccentColor"))
                        .frame(width: 30, height: 30)
                }
                .accessibilityLabel("新建对话")

                Button {
                    onClose()
                } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.secondary)
                        .frame(width: 28, height: 28)
                }
                .accessibilityLabel("收起会话列表")
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 10)

            // Search bar
            HStack(spacing: 7) {
                Image(systemName: "magnifyingglass")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("搜索会话…", text: $searchText)
                    .font(.subheadline)
                    .textInputAutocapitalization(.never)
                if !searchText.isEmpty {
                    Button {
                        searchText = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(.horizontal, 14)
            .padding(.bottom, 10)

            Divider()

            // Minimal single-title session list
            if store.conversations.isEmpty {
                Spacer()
                VStack(spacing: 8) {
                    Image(systemName: "bubble.left.and.bubble.right")
                        .font(.title2)
                        .foregroundStyle(.tertiary)
                    Text("还没有对话记录")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            } else if filteredConversations.isEmpty {
                Spacer()
                Text("未找到匹配的会话")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(filteredConversations) { conv in
                            let isActive = conv.id == store.activeConversationID
                            HStack(spacing: 8) {
                                Button {
                                    onSelect(conv)
                                } label: {
                                    HStack(spacing: 6) {
                                        if conv.isPinned {
                                            Image(systemName: "pin.fill")
                                                .font(.system(size: 10))
                                                .foregroundStyle(.orange)
                                        }
                                        Text(conv.title)
                                            .font(.system(size: 14, weight: isActive ? .semibold : .regular))
                                            .foregroundStyle(isActive ? Color("AccentColor") : .primary)
                                            .lineLimit(1)
                                            .truncationMode(.tail)
                                        Spacer(minLength: 0)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                Menu {
                                    Button {
                                        store.togglePinConversation(id: conv.id)
                                    } label: {
                                        Label(conv.isPinned ? "取消置顶" : "置顶会话", systemImage: conv.isPinned ? "pin.slash" : "pin")
                                    }

                                    Button {
                                        renameDraft = conv.title
                                        renamingConv = conv
                                    } label: {
                                        Label("重命名", systemImage: "pencil")
                                    }

                                    if !conv.messages.isEmpty {
                                        let ideaDone = conv.exportedIdeaFingerprint == conv.formattedForQuickNote(kind: .idea).trimmingCharacters(in: .whitespacesAndNewlines)
                                        let taskDone = conv.exportedTaskFingerprint == conv.formattedForQuickNote(kind: .task).trimmingCharacters(in: .whitespacesAndNewlines)
                                        Divider()
                                        Button {
                                            onExportQuickNote(conv, .idea)
                                        } label: {
                                            Label(
                                                ideaDone ? "已生成「灵感」" : "复制生成「灵感」",
                                                systemImage: ideaDone ? "checkmark.circle.fill" : "lightbulb.fill"
                                            )
                                        }
                                        Button {
                                            onExportQuickNote(conv, .task)
                                        } label: {
                                            Label(
                                                taskDone ? "已生成「待办」" : "复制生成「待办」",
                                                systemImage: taskDone ? "checkmark.circle.fill" : "checklist"
                                            )
                                        }
                                    }

                                    Divider()
                                    Button(role: .destructive) {
                                        onDeleteConversation(conv)
                                    } label: {
                                        Label("删除会话", systemImage: "trash")
                                    }
                                } label: {
                                    Image(systemName: "ellipsis")
                                        .font(.caption)
                                        .foregroundStyle(.tertiary)
                                        .frame(width: 26, height: 26)
                                        .contentShape(Rectangle())
                                }
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 10)
                            .background(
                                isActive ? Color("AccentColor").opacity(0.11) : Color.clear,
                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                            )
                            .contextMenu {
                                Button {
                                    store.togglePinConversation(id: conv.id)
                                } label: {
                                    Label(conv.isPinned ? "取消置顶" : "置顶会话", systemImage: conv.isPinned ? "pin.slash" : "pin")
                                }
                                Button {
                                    renameDraft = conv.title
                                    renamingConv = conv
                                } label: {
                                    Label("重命名", systemImage: "pencil")
                                }
                                if !conv.messages.isEmpty {
                                    let ideaDone = conv.exportedIdeaFingerprint == conv.formattedForQuickNote(kind: .idea).trimmingCharacters(in: .whitespacesAndNewlines)
                                    let taskDone = conv.exportedTaskFingerprint == conv.formattedForQuickNote(kind: .task).trimmingCharacters(in: .whitespacesAndNewlines)
                                    Divider()
                                    Button {
                                        onExportQuickNote(conv, .idea)
                                    } label: {
                                        Label(
                                            ideaDone ? "已生成「灵感」" : "复制生成「灵感」",
                                            systemImage: ideaDone ? "checkmark.circle.fill" : "lightbulb.fill"
                                        )
                                    }
                                    Button {
                                        onExportQuickNote(conv, .task)
                                    } label: {
                                        Label(
                                            taskDone ? "已生成「待办」" : "复制生成「待办」",
                                            systemImage: taskDone ? "checkmark.circle.fill" : "checklist"
                                        )
                                    }
                                }
                                Divider()
                                Button(role: .destructive) {
                                    onDeleteConversation(conv)
                                } label: {
                                    Label("删除会话", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                }
            }
        }
        .alert("重命名会话", isPresented: Binding(
            get: { renamingConv != nil },
            set: { if !$0 { renamingConv = nil } }
        )) {
            TextField("会话标题", text: $renameDraft)
            Button("取消", role: .cancel) { renamingConv = nil }
            Button("保存") {
                if let target = renamingConv {
                    store.renameConversation(id: target.id, title: renameDraft)
                }
                renamingConv = nil
            }
        }
    }
}

private struct ChatScrollTrackingModifier: ViewModifier {
    @Binding var isAutoScrollEnabled: Bool
    @Binding var isNearBottom: Bool
    @Binding var isUserScrollActive: Bool

    func body(content: Content) -> some View {
        if #available(iOS 18.0, *) {
            content
                .onScrollPhaseChange { _, newPhase in
                    switch newPhase {
                    case .interacting, .decelerating:
                        isUserScrollActive = true
                    case .idle, .tracking, .animating:
                        if newPhase == .idle {
                            isUserScrollActive = false
                        }
                    @unknown default:
                        break
                    }
                }
                .onScrollGeometryChange(for: CGFloat.self) { geo in
                    let visibleBottom = geo.contentOffset.y + geo.containerSize.height
                    let contentBottom = geo.contentSize.height + geo.contentInsets.bottom
                    return max(0, contentBottom - visibleBottom)
                } action: { _, distanceFromBottom in
                    let near = distanceFromBottom < 44
                    if isNearBottom != near {
                        isNearBottom = near
                    }
                    if isUserScrollActive {
                        if distanceFromBottom > 52 {
                            isAutoScrollEnabled = false
                        } else if distanceFromBottom < 20 {
                            isAutoScrollEnabled = true
                        }
                    }
                }
        } else {
            content
        }
    }
}

// MARK: - Native Animated GIF View & Micro-Animation Components

private enum AnimatedGIFCache {
    static var cache: [String: UIImage] = [:]

    static func animatedImage(named resourceName: String) -> UIImage? {
        if let cached = cache[resourceName] {
            return cached
        }
        guard let url = Bundle.main.url(forResource: resourceName, withExtension: "gif"),
              let data = try? Data(contentsOf: url),
              let source = CGImageSourceCreateWithData(data as CFData, nil) else {
            return nil
        }

        let count = CGImageSourceGetCount(source)
        guard count > 0 else { return nil }

        var frames: [UIImage] = []
        var totalDuration: Double = 0
        for idx in 0..<count {
            guard let cgImage = CGImageSourceCreateImageAtIndex(source, idx, nil) else { continue }
            frames.append(UIImage(cgImage: cgImage))
            totalDuration += frameDuration(source: source, index: idx)
        }
        guard !frames.isEmpty else { return nil }
        let animated = UIImage.animatedImage(with: frames, duration: max(0.4, totalDuration))
        if let animated {
            cache[resourceName] = animated
        }
        return animated
    }

    private static func frameDuration(source: CGImageSource, index: Int) -> Double {
        guard let props = CGImageSourceCopyPropertiesAtIndex(source, index, nil) as? [CFString: Any],
              let gifProps = props[kCGImagePropertyGIFDictionary] as? [CFString: Any] else {
            return 0.06
        }
        if let unclamped = gifProps[kCGImagePropertyGIFUnclampedDelayTime] as? Double, unclamped > 0.01 {
            return unclamped
        }
        if let delay = gifProps[kCGImagePropertyGIFDelayTime] as? Double, delay > 0.01 {
            return delay
        }
        return 0.06
    }
}

private struct AnimatedGIFView: UIViewRepresentable {
    let resourceName: String

    func makeUIView(context: Context) -> UIImageView {
        let imageView = UIImageView()
        imageView.contentMode = .scaleAspectFill
        imageView.clipsToBounds = true
        imageView.setContentHuggingPriority(.defaultLow, for: .horizontal)
        imageView.setContentHuggingPriority(.defaultLow, for: .vertical)
        imageView.setContentCompressionResistancePriority(.defaultLow, for: .horizontal)
        imageView.setContentCompressionResistancePriority(.defaultLow, for: .vertical)
        if let img = AnimatedGIFCache.animatedImage(named: resourceName) {
            imageView.image = img
        }
        return imageView
    }

    func updateUIView(_ uiView: UIImageView, context: Context) {
        if uiView.image == nil, let img = AnimatedGIFCache.animatedImage(named: resourceName) {
            uiView.image = img
        }
    }
}

private struct TypingDotsView: View {
    @State private var animate = false

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .fill(Color("AccentColor").opacity(0.85))
                    .frame(width: 6, height: 6)
                    .scaleEffect(animate ? 1.0 : 0.45)
                    .opacity(animate ? 1.0 : 0.35)
                    .animation(
                        .easeInOut(duration: 0.55)
                            .repeatForever(autoreverses: true)
                            .delay(Double(index) * 0.16),
                        value: animate
                    )
            }
        }
        .onAppear {
            animate = true
        }
    }
}

private struct VoiceWaveformView: View {
    @State private var active = false
    private let heights: [CGFloat] = [6, 13, 9, 15, 7]

    var body: some View {
        HStack(spacing: 2.5) {
            ForEach(0..<heights.count, id: \.self) { idx in
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(Color.red)
                    .frame(width: 2.5, height: active ? heights[idx] : 4)
                    .animation(
                        .easeInOut(duration: 0.42)
                            .repeatForever(autoreverses: true)
                            .delay(Double(idx) * 0.09),
                        value: active
                    )
            }
        }
        .frame(height: 16)
        .onAppear {
            active = true
        }
    }
}
