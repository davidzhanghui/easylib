import SwiftData
import SwiftUI
import UIKit

struct WiFiTransferView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @State private var server = WiFiTransferServer()
    @State private var copiedURL = false
    @State private var copiedPIN = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 16) {
                    // Main connection card
                    VStack(spacing: 16) {
                        ZStack {
                            Circle()
                                .fill((server.isRunning ? WeReadColors.accent : Color.secondary).opacity(0.11))
                                .frame(width: 72, height: 72)
                            Image(systemName: server.isRunning ? "wifi" : "wifi.slash")
                                .font(.system(size: 30, weight: .semibold))
                                .foregroundStyle(server.isRunning ? WeReadColors.accent : .secondary)
                        }

                        VStack(spacing: 4) {
                            Text(server.isRunning ? "Wi-Fi 传书服务已开启" : "正在启动局域网服务…")
                                .font(EasyLibTypography.displaySmall)
                                .foregroundStyle(WeReadColors.ink)
                            Text("确保手机与电脑处于同一 Wi-Fi（如有代理需绕过局域网）")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .multilineTextAlignment(.center)
                        }

                        if !server.serverURLString.isEmpty {
                            VStack(spacing: 12) {
                                // Server URL row
                                HStack(spacing: 10) {
                                    Text(server.serverURLString)
                                        .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                                        .foregroundStyle(WeReadColors.accent)
                                        .lineLimit(1)
                                        .minimumScaleFactor(0.6)

                                    Spacer(minLength: 4)

                                    Button {
                                        UIPasteboard.general.string = server.serverURLString
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        copiedURL = true
                                        Task {
                                            try? await Task.sleep(for: .seconds(1.5))
                                            copiedURL = false
                                        }
                                    } label: {
                                        Label(copiedURL ? "已复制" : "复制地址", systemImage: copiedURL ? "checkmark" : "doc.on.doc")
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(copiedURL ? WeReadColors.freshGreen : WeReadColors.accent)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .background(
                                                (copiedURL ? WeReadColors.freshGreen : WeReadColors.accent).opacity(0.12),
                                                in: Capsule()
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                                .padding(.horizontal, 14)
                                .padding(.vertical, 11)
                                .background(WeReadColors.surfaceSoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(
                                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                                        .strokeBorder(WeReadColors.hairline, lineWidth: 0.6)
                                )

                                // 6-digit PIN keycaps
                                if !server.authToken.isEmpty {
                                    VStack(spacing: 8) {
                                        HStack(spacing: 6) {
                                            Image(systemName: "lock.shield.fill")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                            Text("一次性访问码")
                                                .font(.caption.weight(.medium))
                                                .foregroundStyle(.secondary)
                                            Spacer()
                                            Button {
                                                UIPasteboard.general.string = server.authToken
                                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                                copiedPIN = true
                                                Task {
                                                    try? await Task.sleep(for: .seconds(1.5))
                                                    copiedPIN = false
                                                }
                                            } label: {
                                                Text(copiedPIN ? "已复制" : "复制访问码")
                                                    .font(.caption2.weight(.semibold))
                                                    .foregroundStyle(copiedPIN ? WeReadColors.freshGreen : WeReadColors.accent)
                                            }
                                            .buttonStyle(.plain)
                                        }

                                        HStack(spacing: 8) {
                                            ForEach(Array(server.authToken.enumerated()), id: \.offset) { _, ch in
                                                Text(String(ch))
                                                    .font(.system(size: 20, weight: .bold, design: .monospaced))
                                                    .foregroundStyle(.primary)
                                                    .frame(maxWidth: .infinity)
                                                    .frame(height: 44)
                                                    .background(WeReadColors.surfaceSoft, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                                                    .overlay(
                                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                            .strokeBorder(WeReadColors.hairline, lineWidth: 0.6)
                                                    )
                                            }
                                        }
                                    }
                                }
                            }
                        }

                        if let error = server.statusError {
                            Text(error)
                                .font(.footnote)
                                .foregroundStyle(WeReadColors.danger)
                        }

                        if let transfer = server.activeTransfer {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(spacing: 8) {
                                    Text(transfer.fileName)
                                        .font(.caption.weight(.semibold))
                                        .lineLimit(1)
                                    Spacer()
                                    if !transfer.formattedSpeed.isEmpty {
                                        Text(transfer.formattedSpeed)
                                            .font(.caption2.monospacedDigit().weight(.semibold))
                                            .foregroundStyle(WeReadColors.accent)
                                    }
                                    if transfer.uploadId != nil {
                                        Button("取消") {
                                            server.cancelActiveTransfer()
                                        }
                                        .font(.caption2.weight(.semibold))
                                        .foregroundStyle(WeReadColors.danger)
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(WeReadColors.danger.opacity(0.12), in: Capsule())
                                        .buttonStyle(.plain)
                                    }
                                }
                                ProgressView(value: transfer.fraction)
                                    .tint(WeReadColors.accent)
                                Text(transfer.summaryText)
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.secondary)
                            }
                            .padding(12)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(WeReadColors.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }

                        Text("支持电脑浏览器高速分片上传 EPUB / PDF / TXT（含断点续传），也可一键下载或拖入 .json 备份恢复。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .multilineTextAlignment(.center)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    .weReadCard(cornerRadius: 18, padding: 18)

                    // Transfer logs card
                    VStack(alignment: .leading, spacing: 10) {
                        Text("本次传输记录")
                            .font(.footnote.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 4)

                        if server.uploadedLogs.isEmpty {
                            HStack(spacing: 10) {
                                Image(systemName: "arrow.up.doc")
                                    .foregroundStyle(.tertiary)
                                Text("等待电脑上传电子书或备份文件…")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .weReadCard(cornerRadius: 16, padding: 16)
                        } else {
                            VStack(spacing: 0) {
                                ForEach(Array(server.uploadedLogs.enumerated()), id: \.element.id) { index, log in
                                    HStack(alignment: .top, spacing: 10) {
                                        Image(systemName: log.succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                            .foregroundStyle(log.succeeded ? WeReadColors.freshGreen : WeReadColors.danger)
                                            .padding(.top, 2)

                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(log.fileName)
                                                .font(.subheadline.weight(.medium))
                                                .lineLimit(2)
                                            Text(log.formattedFileSize)
                                                .font(.caption2)
                                                .foregroundStyle(.tertiary)
                                            Text(log.statusMessage)
                                                .font(.caption)
                                                .foregroundStyle(log.succeeded ? WeReadColors.mutedText : WeReadColors.danger)
                                        }
                                        Spacer()
                                    }
                                    .padding(14)

                                    if index < server.uploadedLogs.count - 1 {
                                        Divider().padding(.leading, 40)
                                    }
                                }
                            }
                            .weReadCard(cornerRadius: 16)
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.top, 10)
                .padding(.bottom, 28)
            }
            .background(WeReadColors.pageBackground)
            .navigationTitle("Wi-Fi 传书")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                UIApplication.shared.isIdleTimerDisabled = true
                server.start(
                    onFileReceived: { tempURL, fileName in
                        await importUploadedFile(tempURL: tempURL, fileName: fileName)
                    },
                    onBackupRequested: {
                        try await exportBackupForWiFi()
                    }
                )
            }
            .onDisappear {
                UIApplication.shared.isIdleTimerDisabled = false
                server.stop()
            }
        }
    }

    @MainActor
    private func exportBackupForWiFi() throws -> (fileName: String, data: Data) {
        let data = try BackupService.exportBackupData(modelContext: modelContext)
        return (BackupService.defaultBackupFileName(), data)
    }

    @MainActor
    private func importUploadedFile(tempURL: URL, fileName: String) async -> (Bool, String) {
        if fileName.lowercased().hasSuffix(".json") {
            do {
                let summary = try BackupService.restoreBackup(from: tempURL, modelContext: modelContext)
                return (true, summary.summaryText)
            } catch {
                return (false, error.localizedDescription)
            }
        }

        do {
            let outcome = try await BookImportService.importBook(
                from: tempURL,
                suggestedFileName: fileName,
                modelContext: modelContext
            )
            switch outcome {
            case .imported(let book, let restoredNote):
                if let restoredNote {
                    return (true, "已导入《\(book.title)》（\(restoredNote)）")
                }
                return (true, "已导入《\(book.title)》")
            case .duplicate(let book):
                return (true, "《\(book.title)》已在书架中")
            }
        } catch {
            return (false, error.localizedDescription)
        }
    }
}
