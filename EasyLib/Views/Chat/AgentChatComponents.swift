import ImageIO
import SwiftUI
import UIKit

// MARK: - Slide-Over Sessions Drawer (Right-swipe open, Left-swipe close)

struct ChatSessionsDrawerView: View {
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
            .background(WeReadColors.cardBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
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
                                    VStack(alignment: .leading, spacing: 2.5) {
                                        HStack(spacing: 6) {
                                            if conv.isPinned {
                                                Image(systemName: "pin.fill")
                                                    .font(.system(size: 10))
                                                    .foregroundStyle(WeReadColors.warmOrange)
                                            }
                                            Text(conv.title)
                                                .font(.system(size: 14, weight: isActive ? .semibold : .regular))
                                                .foregroundStyle(isActive ? WeReadColors.accent : .primary)
                                                .lineLimit(1)
                                                .truncationMode(.tail)
                                            Spacer(minLength: 0)
                                        }

                                        HStack(spacing: 5) {
                                            Text(conv.messages.isEmpty ? "空白对话" : "\(conv.messages.count) 条消息")
                                            Text("·")
                                            Text(conv.updatedAt, format: .dateTime.month().day().hour().minute())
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
                            .padding(.vertical, 9)
                            .background(
                                isActive ? WeReadColors.accent.opacity(0.11) : WeReadColors.cardBackground,
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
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

struct VoiceWaveformView: View {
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
