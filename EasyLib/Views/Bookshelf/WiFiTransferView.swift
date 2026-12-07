import SwiftData
import SwiftUI
import UIKit

struct WiFiTransferView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.modelContext) private var modelContext

    @State private var server = WiFiTransferServer()
    @State private var copied = false

    var body: some View {
        NavigationStack {
            VStack(spacing: 16) {
                VStack(spacing: 14) {
                    Image(systemName: server.isRunning ? "wifi.circle.fill" : "wifi.slash")
                        .font(.system(size: 50))
                        .foregroundStyle(server.isRunning ? Color("AccentColor") : .secondary)

                    Text(server.isRunning ? "Wi-Fi 传书服务已开启" : "正在启动局域网服务...")
                        .font(.headline)

                    if !server.serverURLString.isEmpty {
                        VStack(spacing: 8) {
                            HStack(spacing: 10) {
                                Text(server.serverURLString)
                                    .font(.system(.subheadline, design: .monospaced).weight(.semibold))
                                    .foregroundStyle(Color("AccentColor"))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.65)

                                Button {
                                    UIPasteboard.general.string = server.serverURLString
                                    copied = true
                                    Task {
                                        try? await Task.sleep(for: .seconds(1.5))
                                        copied = false
                                    }
                                } label: {
                                    Image(systemName: copied ? "checkmark.circle.fill" : "doc.on.doc")
                                        .foregroundStyle(copied ? .green : Color("AccentColor"))
                                }
                            }
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))

                            if !server.authToken.isEmpty {
                                HStack(spacing: 6) {
                                    Image(systemName: "lock.shield.fill")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Text("一次性访问码：")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    Text(server.authToken)
                                        .font(.system(.subheadline, design: .monospaced).weight(.bold))
                                        .foregroundStyle(.primary)
                                }
                            }
                        }
                    }

                    if let error = server.statusError {
                        Text(error)
                            .font(.footnote)
                            .foregroundStyle(.red)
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
                                        .foregroundStyle(Color("AccentColor"))
                                }
                                if transfer.uploadId != nil {
                                    Button("取消") {
                                        server.cancelActiveTransfer()
                                    }
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(.red)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.red.opacity(0.12), in: Capsule())
                                    .buttonStyle(.plain)
                                }
                            }
                            ProgressView(value: transfer.fraction)
                                .tint(Color("AccentColor"))
                            Text(transfer.summaryText)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .padding(12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color("AccentColor").opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                    }

                    Text("请确保手机与电脑连接在同一个 Wi-Fi 下（电脑如有代理需绕过局域网），打开上方地址即可高速分片上传 EPUB / PDF / TXT（支持断点续传），或一键备份/恢复 JSON 数据。")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .multilineTextAlignment(.center)
                        .fixedSize(horizontal: false, vertical: true)
                        .padding(.horizontal, 8)
                }
                .padding(18)
                .frame(maxWidth: .infinity)
                .background(Color(.systemGroupedBackground), in: RoundedRectangle(cornerRadius: 18))
                .padding(.horizontal, 16)

                List {
                    Section("本次传输记录") {
                        if server.uploadedLogs.isEmpty {
                            Text("等待电脑上传电子书...")
                                .foregroundStyle(.secondary)
                        } else {
                            ForEach(server.uploadedLogs) { log in
                                HStack(alignment: .top, spacing: 10) {
                                    Image(systemName: log.succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                        .foregroundStyle(log.succeeded ? .green : .red)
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
                                            .foregroundStyle(log.succeeded ? Color.secondary : Color.red)
                                    }
                                }
                                .padding(.vertical, 2)
                            }
                        }
                    }
                }
                .listStyle(.insetGrouped)
            }
            .padding(.top, 10)
            .background(Color(.systemGroupedBackground))
            .navigationTitle("Wi-Fi 传书")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") {
                        dismiss()
                    }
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
