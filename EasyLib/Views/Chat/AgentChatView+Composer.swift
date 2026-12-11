import SwiftUI
import UIKit
import UniformTypeIdentifiers

extension AgentChatView {
    // MARK: - Elevated Multimodal Composer Bar

    var composerBar: some View {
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
                    WeReadColors.cardBackground,
                    in: RoundedRectangle(cornerRadius: 16, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(WeReadColors.cardBorder(for: colorScheme), lineWidth: 0.75)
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
                        openLLMSettings(tab: .tools)
                    } label: {
                        HStack(spacing: 5) {
                            Image(systemName: "globe")
                                .font(.system(size: 11, weight: .semibold))
                            Text("联网搜索已开启 · \(effectiveModeLabel)")
                                .font(.system(size: 11.5, weight: .medium))
                        }
                        .foregroundStyle(WeReadColors.accentTeal)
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
                            .foregroundStyle(WeReadColors.accentTeal.opacity(0.78))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(WeReadColors.accentTeal.opacity(colorScheme == .dark ? 0.16 : 0.10), in: Capsule())
                .padding(.horizontal, 14)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
            // Voice recording live banner (Apple System live dictation OR DeepSeek ASR recording/transcribing)
            if speechService.isRecording {
                HStack(spacing: 10) {
                    VoiceWaveformView()

                    Text("系统实时语音 · \(speechService.elapsedSeconds)s")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(WeReadColors.danger)

                    Spacer()

                    Button(speechService.language.shortLabel) {
                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                        speechService.language = speechService.language == .zhCN ? .enUS : .zhCN
                    }
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(WeReadColors.surfaceSoft, in: Capsule())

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
                    .background(WeReadColors.accent, in: Capsule())
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    WeReadColors.danger.opacity(colorScheme == .dark ? 0.16 : 0.08),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(WeReadColors.danger.opacity(0.22), lineWidth: 0.75)
                )
                .padding(.horizontal, 12)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if audioService.isRecordingASR {
                HStack(spacing: 10) {
                    VoiceWaveformView()

                    Text("DeepSeek 录音中 · \(audioService.asrElapsedSeconds)s")
                        .font(.system(size: 12, weight: .semibold, design: .monospaced))
                        .foregroundStyle(WeReadColors.danger)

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
                    .background(WeReadColors.accent, in: Capsule())
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(
                    WeReadColors.danger.opacity(colorScheme == .dark ? 0.16 : 0.08),
                    in: RoundedRectangle(cornerRadius: 14, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 14, style: .continuous)
                        .stroke(WeReadColors.danger.opacity(0.22), lineWidth: 0.75)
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
                .background(WeReadColors.surfaceSoft, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                .padding(.horizontal, 12)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if let speechErr = speechService.errorMessage ?? audioService.asrErrorMessage {
                HStack(spacing: 6) {
                    Image(systemName: "mic.slash")
                        .font(.caption)
                        .foregroundStyle(WeReadColors.warmAmber)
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
                                        .background(WeReadColors.surfaceSoft, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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

                // Model switcher chip & explicit keyboard-dismiss button row
                if !store.selectableProviders.isEmpty || isAnyKeyboardActive {
                    HStack(spacing: 6) {
                        if !store.selectableProviders.isEmpty {
                            modelChipMenu
                        }
                        Spacer(minLength: 0)
                        if isAnyKeyboardActive {
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                dismissKeyboard()
                            } label: {
                                Image(systemName: "keyboard.chevron.compact.down")
                                    .font(.system(size: 13.5, weight: .medium))
                                    .foregroundStyle(WeReadColors.mutedText)
                                    .frame(width: 30, height: 26)
                                    .background(WeReadColors.surfaceSoft, in: Capsule())
                            }
                            .buttonStyle(.plain)
                            .transition(.scale(scale: 0.85).combined(with: .opacity))
                            .accessibilityLabel("收起键盘")
                        }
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
                            .foregroundStyle(WeReadColors.ink.opacity(0.75))
                            .frame(width: 34, height: 34)
                            .background(WeReadColors.surfaceSoft, in: Circle())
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
                            .foregroundStyle(isWebSearchEnabled ? WeReadColors.accentTeal : WeReadColors.mutedText)
                            .frame(width: 32, height: 34)
                            .background(
                                isWebSearchEnabled ? WeReadColors.accentTeal.opacity(0.14) : Color.clear,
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
                            .foregroundStyle(isVoiceRecordingActive ? WeReadColors.danger : WeReadColors.mutedText)
                            .frame(width: 32, height: 34)
                            .background(
                                isVoiceRecordingActive ? WeReadColors.danger.opacity(0.12) : Color.clear,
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
                                    .fill(WeReadColors.danger)
                                    .frame(width: 34, height: 34)
                                RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                    .fill(.white)
                                    .frame(width: 11, height: 11)
                            }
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
                                    .fill(canSend ? WeReadColors.accent : WeReadColors.surfaceCreamStrong)
                                    .frame(width: 34, height: 34)

                                Image(systemName: "arrow.up")
                                    .font(.system(size: 15, weight: .bold))
                                    .foregroundStyle(canSend ? .white : WeReadColors.mutedText.opacity(0.7))
                            }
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
                WeReadColors.cardBackground,
                in: RoundedRectangle(cornerRadius: 24, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 24, style: .continuous)
                    .stroke(
                        isInputFocused
                            ? WeReadColors.accent.opacity(0.45)
                            : WeReadColors.cardBorder(for: colorScheme),
                        lineWidth: isInputFocused ? 1.2 : 0.75
                    )
            )
            .shadow(
                color: Color.black.opacity(colorScheme == .dark ? 0.28 : 0.05),
                radius: 10,
                y: 3
            )
            .padding(.horizontal, 12)
            .padding(.bottom, 8)
            .animation(.spring(response: 0.28, dampingFraction: 0.86), value: isInputFocused)
            .animation(.spring(response: 0.26, dampingFraction: 0.86), value: isAnyKeyboardActive)
            .animation(.spring(response: 0.28, dampingFraction: 0.86), value: speechService.isRecording)
            .animation(.spring(response: 0.28, dampingFraction: 0.86), value: pendingImages.count + pendingFiles.count)
        }
        .padding(.top, 6)
        .background(
            LinearGradient(
                colors: [
                    WeReadColors.pageBackground.opacity(0.0),
                    WeReadColors.pageBackground.opacity(0.92),
                    WeReadColors.pageBackground
                ],
                startPoint: .top,
                endPoint: .bottom
            )
        )
    }
}
