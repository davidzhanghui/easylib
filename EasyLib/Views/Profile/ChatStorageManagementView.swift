import SwiftUI
import UIKit

struct ChatStorageManagementView: View {
    @Binding var toastMessage: String?

    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    private let store = ChatStore.shared

    @State private var breakdown: ChatStorageBreakdown = ChatStore.shared.storageBreakdown()
    @State private var showPruneReasoningDialog = false
    @State private var showPruneOldSessionsDialog = false

    private var isRegularWidth: Bool {
        horizontalSizeClass == .regular
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                overviewCard
                policySection
                cleanupActionsSection
            }
            .weReadReadableWidth(maxWidth: WeReadAdaptiveLayout.compactReadingFormMaxWidth)
            .padding(.horizontal, WeReadAdaptiveLayout.horizontalPadding(isRegular: isRegularWidth))
            .padding(.top, 12)
            .padding(.bottom, 28)
        }
        .background(WeReadColors.pageBackground)
        .navigationTitle("聊天存储与瘦身")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .onAppear {
            refreshBreakdown()
        }
        .confirmationDialog(
            "仅移除 AI 深度思考过程，保留对话正文、代码与 HTML 产物。",
            isPresented: $showPruneReasoningDialog,
            titleVisibility: .visible
        ) {
            Button("仅清理非置顶会话中的思考内容", role: .destructive) {
                let result = store.pruneReasoningContent(olderThanDays: nil, includePinned: false)
                refreshBreakdown()
                feedbackAndToast(
                    result.affectedMessages > 0
                        ? "已清理 \(result.affectedConversations) 个会话共 \(result.affectedMessages) 条思考内容"
                        : "非置顶会话暂无可清理的思考内容"
                )
            }
            Button("清理全部会话中的思考内容", role: .destructive) {
                let result = store.pruneReasoningContent(olderThanDays: nil, includePinned: true)
                refreshBreakdown()
                feedbackAndToast(
                    result.affectedMessages > 0
                        ? "已清理全部 \(result.affectedConversations) 个会话共 \(result.affectedMessages) 条思考内容"
                        : "当前暂无可清理的思考内容"
                )
            }
            Button("取消", role: .cancel) {}
        }
        .confirmationDialog(
            "按时间清理早期非置顶会话，关联图片、文档与外置大产物将一并回收（置顶会话受保护）。",
            isPresented: $showPruneOldSessionsDialog,
            titleVisibility: .visible
        ) {
            Button("清理 30 天前非置顶会话", role: .destructive) {
                let result = store.deleteUnpinnedConversations(olderThanDays: 30)
                refreshBreakdown()
                feedbackAndToast(
                    result.affectedConversations > 0
                        ? "已清理 \(result.affectedConversations) 个 30 天前会话，释放 \(formatByteCount(result.freedBytes))"
                        : "暂无超过 30 天的非置顶会话"
                )
            }
            Button("清理 90 天前非置顶会话", role: .destructive) {
                let result = store.deleteUnpinnedConversations(olderThanDays: 90)
                refreshBreakdown()
                feedbackAndToast(
                    result.affectedConversations > 0
                        ? "已清理 \(result.affectedConversations) 个 90 天前会话，释放 \(formatByteCount(result.freedBytes))"
                        : "暂无超过 90 天的非置顶会话"
                )
            }
            Button("取消", role: .cancel) {}
        }
    }

    // MARK: - Overview Card

    private var overviewCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .top) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("聊天存储占用")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)

                    Text(formatByteCount(breakdown.totalDiskBytes))
                        .font(EasyLibTypography.displayLarge.monospacedDigit())
                        .foregroundStyle(WeReadColors.ink)
                }

                Spacer()

                HStack(spacing: 4) {
                    Image(systemName: "bubble.left.and.bubble.right.fill")
                        .font(.caption2)
                        .foregroundStyle(WeReadColors.accent)
                    Text("\(breakdown.conversationCount) 会话 · \(breakdown.totalMessageCount) 条消息")
                        .font(.caption.weight(.semibold).monospacedDigit())
                        .foregroundStyle(WeReadColors.accent)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 5.5)
                .background(WeReadColors.accent.opacity(0.12), in: Capsule())
            }

            if breakdown.compressedSavingsBytes > 0 {
                HStack(spacing: 6) {
                    Image(systemName: "arrow.down.right.and.arrow.up.left")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(WeReadColors.freshGreen)
                    Text("LZFSE 压缩与外置去重已节省约 \(formatByteCount(breakdown.compressedSavingsBytes))（原文约 \(formatByteCount(breakdown.uncompressedTextBytes))）")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(WeReadColors.freshGreen)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(WeReadColors.freshGreen.opacity(0.10), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
            }

            Divider()

            VStack(spacing: 11) {
                breakdownRow(
                    icon: "doc.text.fill",
                    color: WeReadColors.accent,
                    title: "对话压缩正文与索引",
                    subtitle: "按会话独立 LZFSE 压缩，打开才按需加载",
                    sizeText: formatByteCount(breakdown.conversationsDiskBytes)
                )

                breakdownRow(
                    icon: "doc.zipper",
                    color: WeReadColors.accentTeal,
                    title: "超大产物去重外置块",
                    subtitle: breakdown.externalBlobCount > 0
                        ? "共 \(breakdown.externalBlobCount) 个 >32 KB 外置块（分叉会话共享）"
                        : "单条超 32 KB 的 HTML/回复自动外置压缩",
                    sizeText: formatByteCount(breakdown.externalBlobsDiskBytes)
                )

                breakdownRow(
                    icon: "brain.head.profile",
                    color: WeReadColors.warmAmber,
                    title: "AI 思考过程原文估算",
                    subtitle: breakdown.reasoningMessageCount > 0
                        ? "共 \(breakdown.reasoningMessageCount) 条含思考（压缩后计入上方正文/外置块）"
                        : "当前会话暂无思考过程内容",
                    sizeText: formatByteCount(breakdown.reasoningTextBytes)
                )

                breakdownRow(
                    icon: "paperclip",
                    color: WeReadColors.freshGreen,
                    title: "图片与文档提取附件",
                    subtitle: "随会话删除自动回收",
                    sizeText: formatByteCount(breakdown.attachmentsDiskBytes)
                )

                breakdownRow(
                    icon: "waveform",
                    color: WeReadColors.mutedText,
                    title: "语音朗读与导出临时缓存",
                    subtitle: "TTSCache 与 tmp 导出文件",
                    sizeText: formatByteCount(breakdown.cacheDiskBytes)
                )
            }
        }
        .weReadCard(cornerRadius: 18, padding: 16)
    }

    // MARK: - Retention Policy Section

    private var policySection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("自动瘦身策略")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                HStack(spacing: 12) {
                    WeReadIconBadge(systemName: "clock.badge.checkmark", color: WeReadColors.warmAmber)
                    Text("AI 思考内容保留期")
                        .font(.subheadline)
                        .foregroundStyle(.primary)
                    Spacer()
                    Menu {
                        ForEach(ChatReasoningRetentionPolicy.allCases) { policy in
                            Button {
                                store.reasoningRetentionPolicy = policy
                                refreshBreakdown()
                                if let days = policy.days {
                                    feedbackAndToast("已设为仅保留 \(days) 天内非置顶思考内容")
                                } else {
                                    feedbackAndToast("已设为永久保留思考内容")
                                }
                            } label: {
                                if store.reasoningRetentionPolicy == policy {
                                    Label(policy.displayName, systemImage: "checkmark")
                                } else {
                                    Text(policy.displayName)
                                }
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(store.reasoningRetentionPolicy.displayName)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                            Image(systemName: "chevron.up.chevron.down")
                                .font(.system(size: 9.5, weight: .semibold))
                                .foregroundStyle(.tertiary)
                        }
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
            }
            .weReadCard(cornerRadius: 16)

            Text("\(store.reasoningRetentionPolicy.shortDescription)；置顶会话（\(breakdown.pinnedConversationCount) 个）始终受保护。")
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
        }
    }

    // MARK: - Manual Cleanup Section

    private var cleanupActionsSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("手动清理与维护")
                .font(.footnote.weight(.semibold))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 4)

            VStack(spacing: 0) {
                Button {
                    let result = store.clearTransientCaches()
                    refreshBreakdown()
                    feedbackAndToast(
                        result.removedFiles > 0
                            ? "已清理 \(result.removedFiles) 个缓存文件，释放 \(formatByteCount(result.freedBytes))"
                            : "语音与导出缓存已是空的"
                    )
                } label: {
                    actionRow(
                        icon: "sparkles",
                        color: WeReadColors.accentTeal,
                        title: "清理语音与导出临时缓存",
                        subtitle: "立即清空朗读音频缓存与临时 PDF/HTML/MD 导出文件",
                        trailingText: formatByteCount(breakdown.cacheDiskBytes)
                    )
                }
                .buttonStyle(.plain)

                rowDivider

                Button {
                    showPruneReasoningDialog = true
                } label: {
                    actionRow(
                        icon: "brain",
                        color: WeReadColors.warmAmber,
                        title: "清理历史 AI 思考内容",
                        subtitle: "仅移除思考过程，完整保留回复正文、代码与 HTML",
                        trailingText: formatByteCount(breakdown.reasoningTextBytes)
                    )
                }
                .buttonStyle(.plain)

                rowDivider

                Button {
                    showPruneOldSessionsDialog = true
                } label: {
                    actionRow(
                        icon: "calendar.badge.minus",
                        color: WeReadColors.danger,
                        title: "清理早期非置顶会话",
                        subtitle: "按 30 / 90 天清理历史会话及全部关联附件产物"
                    )
                }
                .buttonStyle(.plain)

                rowDivider

                Button {
                    let result = store.cleanupOrphanedAttachments()
                    refreshBreakdown()
                    feedbackAndToast(
                        result.removedFiles > 0
                            ? "已回收 \(result.removedFiles) 个孤立文件，释放 \(formatByteCount(result.freedBytes))"
                            : "未发现孤立残留文件"
                    )
                } label: {
                    actionRow(
                        icon: "arrow.triangle.2.circlepath",
                        color: WeReadColors.freshGreen,
                        title: "扫描并回收孤立产物",
                        subtitle: "校验索引引用，清理未关联的附件与外置块"
                    )
                }
                .buttonStyle(.plain)
            }
            .weReadCard(cornerRadius: 16)
        }
    }

    // MARK: - Subviews & Helpers

    private var rowDivider: some View {
        Divider()
            .padding(.leading, 56)
    }

    private func breakdownRow(
        icon: String,
        color: Color,
        title: String,
        subtitle: String,
        sizeText: String
    ) -> some View {
        HStack(spacing: 12) {
            WeReadIconBadge(systemName: icon, color: color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            Spacer(minLength: 8)
            Text(sizeText)
                .font(.subheadline.weight(.medium).monospacedDigit())
                .foregroundStyle(.secondary)
        }
    }

    private func actionRow(
        icon: String,
        color: Color,
        title: String,
        subtitle: String,
        trailingText: String? = nil
    ) -> some View {
        HStack(spacing: 12) {
            WeReadIconBadge(systemName: icon, color: color)
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 8)
            if let trailingText {
                Text(trailingText)
                    .font(.subheadline.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Image(systemName: "chevron.right")
                .font(.caption2.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .contentShape(Rectangle())
    }

    private func refreshBreakdown() {
        breakdown = store.storageBreakdown()
    }

    private func feedbackAndToast(_ message: String) {
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        toastMessage = message
        Task {
            try? await Task.sleep(for: .seconds(2.4))
            if toastMessage == message {
                toastMessage = nil
            }
        }
    }

    private func formatByteCount(_ bytes: Int64) -> String {
        guard bytes > 0 else { return "0 KB" }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }
}
