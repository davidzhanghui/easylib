import ImageIO
import SwiftUI
import UIKit

// MARK: - Slide-Over Sessions Drawer (Right-swipe open, Left-swipe close)

struct ChatSessionsDrawerView: View {
    private let store = ChatStore.shared

    let onSelect: (UUID) -> Void
    let onNewConversation: () -> Void
    let onExportQuickNote: (UUID, QuickNoteKind) -> Void
    let onDeleteConversation: (UUID) -> Void
    let onClose: () -> Void

    @State private var searchText = ""
    @State private var renamingEntry: ChatConversationIndexEntry?
    @State private var renameDraft = ""

    private var filteredEntries: [ChatConversationIndexEntry] {
        store.filteredConversationIndex(matching: searchText)
    }

    var body: some View {
        VStack(spacing: 0) {
            // Drawer header
            HStack(spacing: 10) {
                Text("会话列表")
                    .font(EasyLibTypography.displaySmall)
                    .foregroundStyle(WeReadColors.ink)
                Spacer()
                Button {
                    onNewConversation()
                } label: {
                    Image(systemName: "square.and.pencil")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(WeReadColors.accent)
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
            .background(WeReadColors.surfaceSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            .padding(.horizontal, 14)
            .padding(.bottom, 10)

            Divider()

            // Minimal single-title session list (backed by lightweight index)
            if store.conversationIndex.isEmpty {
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
            } else if filteredEntries.isEmpty {
                Spacer()
                Text("未找到匹配的会话")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                Spacer()
            } else {
                ScrollView {
                    LazyVStack(spacing: 4) {
                        ForEach(filteredEntries) { entry in
                            let isActive = entry.id == store.activeConversationID
                            HStack(spacing: 8) {
                                Button {
                                    onSelect(entry.id)
                                } label: {
                                    VStack(alignment: .leading, spacing: 2.5) {
                                        HStack(spacing: 6) {
                                            if entry.isPinned {
                                                Image(systemName: "pin.fill")
                                                    .font(.system(size: 10))
                                                    .foregroundStyle(WeReadColors.warmOrange)
                                            }
                                            Text(entry.title)
                                                .font(.system(size: 14, weight: isActive ? .semibold : .regular))
                                                .foregroundStyle(isActive ? WeReadColors.accent : .primary)
                                                .lineLimit(1)
                                                .truncationMode(.tail)
                                            Spacer(minLength: 0)
                                        }

                                        HStack(spacing: 5) {
                                            Text(entry.messageCount == 0 ? "空白对话" : "\(entry.messageCount) 条消息")
                                            Text("·")
                                            Text(entry.createdAt, format: .dateTime.month().day().hour().minute())
                                        }
                                        .font(.system(size: 10.5).monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                        .lineLimit(1)
                                    }
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)

                                Menu {
                                    Button {
                                        store.togglePinConversation(id: entry.id)
                                    } label: {
                                        Label(entry.isPinned ? "取消置顶" : "置顶会话", systemImage: entry.isPinned ? "pin.slash" : "pin")
                                    }

                                    Button {
                                        renameDraft = entry.title
                                        renamingEntry = entry
                                    } label: {
                                        Label("重命名", systemImage: "pencil")
                                    }

                                    if entry.messageCount > 0 {
                                        Divider()
                                        Button {
                                            onExportQuickNote(entry.id, .idea)
                                        } label: {
                                            Label(
                                                entry.isIdeaExported ? "已生成「灵感」" : "复制生成「灵感」",
                                                systemImage: entry.isIdeaExported ? "checkmark.circle.fill" : "lightbulb.fill"
                                            )
                                        }
                                        Button {
                                            onExportQuickNote(entry.id, .task)
                                        } label: {
                                            Label(
                                                entry.isTaskExported ? "已生成「待办」" : "复制生成「待办」",
                                                systemImage: entry.isTaskExported ? "checkmark.circle.fill" : "checklist"
                                            )
                                        }
                                    }

                                    Divider()
                                    Button(role: .destructive) {
                                        onDeleteConversation(entry.id)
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
                            .padding(.vertical, 9)
                            .background(
                                isActive ? WeReadColors.secondaryCardBackground : WeReadColors.cardBackground,
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                            .contextMenu {
                                Button {
                                    store.togglePinConversation(id: entry.id)
                                } label: {
                                    Label(entry.isPinned ? "取消置顶" : "置顶会话", systemImage: entry.isPinned ? "pin.slash" : "pin")
                                }
                                Button {
                                    renameDraft = entry.title
                                    renamingEntry = entry
                                } label: {
                                    Label("重命名", systemImage: "pencil")
                                }
                                if entry.messageCount > 0 {
                                    Divider()
                                    Button {
                                        onExportQuickNote(entry.id, .idea)
                                    } label: {
                                        Label(
                                            entry.isIdeaExported ? "已生成「灵感」" : "复制生成「灵感」",
                                            systemImage: entry.isIdeaExported ? "checkmark.circle.fill" : "lightbulb.fill"
                                        )
                                    }
                                    Button {
                                        onExportQuickNote(entry.id, .task)
                                    } label: {
                                        Label(
                                            entry.isTaskExported ? "已生成「待办」" : "复制生成「待办」",
                                            systemImage: entry.isTaskExported ? "checkmark.circle.fill" : "checklist"
                                        )
                                    }
                                }
                                Divider()
                                Button(role: .destructive) {
                                    onDeleteConversation(entry.id)
                                } label: {
                                    Label("删除会话", systemImage: "trash")
                                }
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                }
                .scrollDismissesKeyboard(.immediately)
            }
        }
        .alert("重命名会话", isPresented: Binding(
            get: { renamingEntry != nil },
            set: { if !$0 { renamingEntry = nil } }
        )) {
            TextField("会话标题", text: $renameDraft)
            Button("取消", role: .cancel) { renamingEntry = nil }
            Button("保存") {
                if let target = renamingEntry {
                    store.renameConversation(id: target.id, title: renameDraft)
                }
                renamingEntry = nil
            }
        }
    }
}

struct ChatScrollTrackingModifier: ViewModifier {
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

enum AnimatedGIFCache {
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

struct AnimatedGIFView: UIViewRepresentable {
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

struct TypingDotsView: View {
    @State private var animate = false

    var body: some View {
        HStack(spacing: 4) {
            ForEach(0..<3, id: \.self) { index in
                Circle()
                    .fill(WeReadColors.accent.opacity(0.85))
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

struct VoiceWaveformView: View {
    @State private var active = false
    private let heights: [CGFloat] = [6, 13, 9, 15, 7]

    var body: some View {
        HStack(spacing: 2.5) {
            ForEach(0..<heights.count, id: \.self) { idx in
                RoundedRectangle(cornerRadius: 1.5, style: .continuous)
                    .fill(WeReadColors.danger)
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

// MARK: - Deep Thinking Reasoning Sheet

struct ChatReasoningSheetTarget: Identifiable, Equatable {
    let id: UUID
}

struct ChatReasoningSheetView: View {
    let message: ChatMessage
    let isStreaming: Bool
    let onClose: () -> Void

    @State private var selectedDetent: PresentationDetent = .large
    @State private var didCopy = false
    @State private var feedbackMessage: String?
    @State private var copyResetTask: Task<Void, Never>?
    @State private var feedbackTask: Task<Void, Never>?
    @Environment(\.colorScheme) private var colorScheme

    private var trimmedReasoning: String {
        ChatReasoningPresentation.trimmedText(for: message.reasoningContent)
    }

    private var modelDisplayName: String {
        if let name = message.modelName, !name.isEmpty {
            return name
        }
        return "AI 助手"
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    // Header summary bar
                    HStack(spacing: 8) {
                        ZStack {
                            Circle()
                                .fill(WeReadColors.accent.opacity(0.14))
                                .frame(width: 24, height: 24)
                            Image(systemName: "brain.head.profile")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(WeReadColors.accent)
                        }

                        Text(modelDisplayName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(WeReadColors.ink)

                        Spacer(minLength: 8)

                        if isStreaming {
                            HStack(spacing: 6) {
                                TypingDotsView()
                                Text("思考中 · \(trimmedReasoning.count) 字")
                                    .font(.caption.monospacedDigit())
                                    .foregroundStyle(WeReadColors.mutedText)
                            }
                        } else {
                            Text("共 \(trimmedReasoning.count) 字")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(WeReadColors.mutedText)
                        }
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(
                        WeReadColors.surfaceSoft,
                        in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .stroke(WeReadColors.hairline, lineWidth: 0.6)
                    )

                    // Reasoning content card
                    ChatMarkdownView(
                        text: message.reasoningContent,
                        isStreaming: isStreaming,
                        baseFontSize: 13.5,
                        onCopyFeedback: { showFeedback($0) }
                    )
                    .foregroundStyle(WeReadColors.bodyText)
                    .textSelection(.enabled)
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(
                        WeReadColors.cardBackground,
                        in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .stroke(WeReadColors.cardBorder(for: colorScheme), lineWidth: 0.6)
                    )
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .weReadReadableWidth(maxWidth: WeReadAdaptiveLayout.chatContentMaxWidth)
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
            .navigationTitle("深度思考过程")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItemGroup(placement: .topBarTrailing) {
                    Button {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        UIPasteboard.general.string = message.reasoningContent
                        didCopy = true
                        showFeedback("已复制思考过程")
                        copyResetTask?.cancel()
                        copyResetTask = Task {
                            try? await Task.sleep(for: .milliseconds(1500))
                            guard !Task.isCancelled else { return }
                            didCopy = false
                        }
                    } label: {
                        Label(didCopy ? "已复制" : "复制", systemImage: didCopy ? "checkmark" : "doc.on.doc")
                            .font(.subheadline)
                            .foregroundStyle(didCopy ? WeReadColors.freshGreen : WeReadColors.accent)
                    }

                    Button("关闭") {
                        onClose()
                    }
                    .foregroundStyle(WeReadColors.bodyText)
                }
            }
        }
        .presentationDetents([.medium, .large], selection: $selectedDetent)
        .presentationDragIndicator(.visible)
        .presentationBackground(WeReadColors.pageBackground)
        .onDisappear {
            copyResetTask?.cancel()
            feedbackTask?.cancel()
        }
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
}
