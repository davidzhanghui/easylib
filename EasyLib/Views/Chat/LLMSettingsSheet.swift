import SwiftUI

struct LLMSettingsSheet: View {
    @Environment(\.dismiss) private var dismiss
    private let store = ChatStore.shared

    @State private var expandedProviderID: UUID?
    @State private var revealedKeyIDs: Set<UUID> = []
    @State private var testingIDs: Set<UUID> = []
    @State private var testResults: [UUID: LLMConnectionTestResult] = [:]
    @State private var pendingDeleteID: UUID?
    @State private var showAdvancedToolsEndpoint = false
    @State private var revealSearchKey = false
    @State private var ttsCacheClearedHint = false

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 12) {
                    if store.providers.isEmpty {
                        emptyView
                    } else {
                        ForEach(Array(store.providers.enumerated()), id: \.element.id) { index, provider in
                            providerCard(
                                provider: provider,
                                isFirst: index == 0,
                                isLast: index == store.providers.count - 1
                            )
                        }
                    }

                    Button {
                        addNewProvider()
                    } label: {
                        Label("添加模型配置", systemImage: "plus.circle.fill")
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 13)
                            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(Color("AccentColor"))

                    deepSeekToolsSection
                        .padding(.top, 8)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
            }
            .background(Color(.systemGroupedBackground))
            .navigationTitle("模型配置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button {
                        addNewProvider()
                    } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("添加模型配置")
                }
            }
            .confirmationDialog(
                "确定要删除该模型配置吗？",
                isPresented: Binding(
                    get: { pendingDeleteID != nil },
                    set: { if !$0 { pendingDeleteID = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("删除配置", role: .destructive) {
                    if let id = pendingDeleteID {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            if expandedProviderID == id {
                                expandedProviderID = nil
                            }
                            testResults.removeValue(forKey: id)
                            store.deleteProvider(id: id)
                        }
                    }
                    pendingDeleteID = nil
                }
                Button("取消", role: .cancel) {
                    pendingDeleteID = nil
                }
            }
        }
    }

    // MARK: - DeepSeek Enhanced Tools Section (Clean Grouped iOS Settings Layout)

    private var deepSeekToolsSection: some View {
        let cfg = store.deepSeekToolsConfig
        let hasDedicatedKey = !cfg.apiKey.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let canReuseOfficial = !hasDedicatedKey && (store.resolvedDeepSeekToolsAPIKey(for: store.activeProvider) != nil)

        return VStack(alignment: .leading, spacing: 12) {
            // Section header with live credential status pill
            HStack {
                Text("DeepSeek 增强工具")
                    .font(.footnote.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .textCase(.uppercase)
                Spacer()
                HStack(spacing: 4) {
                    Circle()
                        .fill(hasDedicatedKey ? Color.green : (canReuseOfficial ? Color.blue : Color.orange))
                        .frame(width: 6, height: 6)
                    Text(hasDedicatedKey ? "已配置专用 Key" : (canReuseOfficial ? "自动复用官方 Key" : "未配置 Key"))
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 4)

            // Group 1: Shared Credentials (API Key + collapsible Base URL)
            VStack(spacing: 0) {
                HStack(spacing: 11) {
                    settingsRowIcon("key.fill", color: .orange)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Tools API Key")
                            .font(.subheadline.weight(.medium))
                        Group {
                            if revealSearchKey {
                                TextField("留空自动复用 DeepSeek 官方模型 Key", text: Binding(
                                    get: { store.deepSeekToolsConfig.apiKey },
                                    set: { val in
                                        var copy = store.deepSeekToolsConfig
                                        copy.apiKey = val
                                        store.updateDeepSeekToolsConfig(copy)
                                    }
                                ))
                            } else {
                                SecureField("留空自动复用 DeepSeek 官方模型 Key", text: Binding(
                                    get: { store.deepSeekToolsConfig.apiKey },
                                    set: { val in
                                        var copy = store.deepSeekToolsConfig
                                        copy.apiKey = val
                                        store.updateDeepSeekToolsConfig(copy)
                                    }
                                ))
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                    }
                    Button {
                        revealSearchKey.toggle()
                    } label: {
                        Image(systemName: revealSearchKey ? "eye" : "eye.slash")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .frame(width: 30, height: 30)
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                Divider()
                    .padding(.leading, 54)

                Button {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showAdvancedToolsEndpoint.toggle()
                    }
                } label: {
                    HStack(spacing: 11) {
                        settingsRowIcon("link", color: .gray)
                        Text("接口地址")
                            .font(.subheadline)
                            .foregroundStyle(.primary)
                        Spacer()
                        Text(cfg.baseURL.replacingOccurrences(of: "https://", with: ""))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Image(systemName: showAdvancedToolsEndpoint ? "chevron.up" : "chevron.down")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.tertiary)
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 11)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)

                if showAdvancedToolsEndpoint {
                    TextField("https://api.deepseek.com", text: Binding(
                        get: { store.deepSeekToolsConfig.baseURL },
                        set: { val in
                            var copy = store.deepSeekToolsConfig
                            copy.baseURL = val
                            store.updateDeepSeekToolsConfig(copy)
                        }
                    ))
                    .font(.caption)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8))
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
                }
            }
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            // Group 2: Web Search Settings
            VStack(spacing: 0) {
                HStack(spacing: 11) {
                    settingsRowIcon("globe", color: .blue)
                    Text("联网搜索模式")
                        .font(.subheadline)
                        .layoutPriority(1)
                    settingsDropdownMenu(
                        selectedTitle: cfg.searchMode.displayName,
                        items: ChatWebSearchMode.allCases,
                        selectedItem: cfg.searchMode,
                        titleForItem: \.displayName
                    ) { newMode in
                        var copy = store.deepSeekToolsConfig
                        copy.searchMode = newMode
                        store.updateDeepSeekToolsConfig(copy)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                if cfg.searchMode != .deepseekNative {
                    Divider()
                        .padding(.leading, 54)

                    HStack(spacing: 11) {
                        settingsRowIcon("list.number", color: .cyan)
                        Text("单次检索条数")
                            .font(.subheadline)
                        Spacer()
                        HStack(spacing: 10) {
                            Button {
                                var copy = store.deepSeekToolsConfig
                                copy.searchResultCount = max(3, copy.searchResultCount - 1)
                                store.updateDeepSeekToolsConfig(copy)
                            } label: {
                                Image(systemName: "minus")
                                    .font(.caption.weight(.bold))
                                    .frame(width: 26, height: 26)
                                    .background(Color(.tertiarySystemFill), in: Circle())
                            }
                            .buttonStyle(.plain)
                            .disabled(cfg.searchResultCount <= 3)

                            Text("\(cfg.searchResultCount)")
                                .font(.subheadline.monospacedDigit().weight(.semibold))
                                .frame(minWidth: 20)

                            Button {
                                var copy = store.deepSeekToolsConfig
                                copy.searchResultCount = min(10, copy.searchResultCount + 1)
                                store.updateDeepSeekToolsConfig(copy)
                            } label: {
                                Image(systemName: "plus")
                                    .font(.caption.weight(.bold))
                                    .frame(width: 26, height: 26)
                                    .background(Color(.tertiarySystemFill), in: Circle())
                            }
                            .buttonStyle(.plain)
                            .disabled(cfg.searchResultCount >= 10)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                }
            }
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))

            Text(searchModeFootnote(for: cfg.searchMode))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.top, -6)

            // Group 3: Voice (ASR & Streaming TTS + 30-Min Cache)
            VStack(spacing: 0) {
                HStack(spacing: 11) {
                    settingsRowIcon("mic.fill", color: .purple)
                    Text("语音输入引擎")
                        .font(.subheadline)
                        .layoutPriority(1)
                    settingsDropdownMenu(
                        selectedTitle: cfg.voiceInputEngine.displayName,
                        items: ChatVoiceInputEngine.allCases,
                        selectedItem: cfg.voiceInputEngine,
                        titleForItem: \.displayName
                    ) { newEngine in
                        var copy = store.deepSeekToolsConfig
                        copy.voiceInputEngine = newEngine
                        store.updateDeepSeekToolsConfig(copy)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                Divider()
                    .padding(.leading, 54)

                HStack(spacing: 11) {
                    settingsRowIcon("speaker.wave.2.fill", color: .pink)
                    Text("朗读音色")
                        .font(.subheadline)
                        .layoutPriority(1)
                    settingsDropdownMenu(
                        selectedTitle: cfg.ttsVoice.displayName,
                        items: DeepSeekTTSVoice.allCases,
                        selectedItem: cfg.ttsVoice,
                        titleForItem: \.displayName
                    ) { newVoice in
                        var copy = store.deepSeekToolsConfig
                        copy.ttsVoice = newVoice
                        store.updateDeepSeekToolsConfig(copy)
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)

                Divider()
                    .padding(.leading, 54)

                HStack(spacing: 11) {
                    settingsRowIcon("waveform.badge.magnifyingglass", color: .teal)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("流式朗读缓存")
                            .font(.subheadline)
                        Text("边下边播，本地缓存 30 分钟后自动清理")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(ttsCacheClearedHint ? "已清理" : "清理") {
                        _ = DeepSeekAudioService.clearAllTTSCache(in: store.ttsCacheDirectoryURL)
                        ttsCacheClearedHint = true
                        DispatchQueue.main.asyncAfter(deadline: .now() + 1.5) {
                            ttsCacheClearedHint = false
                        }
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(ttsCacheClearedHint ? .green : .secondary)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color(.tertiarySystemFill), in: Capsule())
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
    }

    private func settingsDropdownMenu<Item: Identifiable & Equatable>(
        selectedTitle: String,
        items: [Item],
        selectedItem: Item,
        titleForItem: @escaping (Item) -> String,
        onSelect: @escaping (Item) -> Void
    ) -> some View {
        Menu {
            ForEach(items) { item in
                Button {
                    onSelect(item)
                } label: {
                    if item == selectedItem {
                        Label(titleForItem(item), systemImage: "checkmark")
                    } else {
                        Text(titleForItem(item))
                    }
                }
                .foregroundStyle(Color.primary)
            }
        } label: {
            HStack(spacing: 4) {
                Spacer(minLength: 8)
                Text(selectedTitle)
                    .font(.subheadline)
                    .foregroundStyle(Color.primary)
                    .lineLimit(1)
                    .transaction { $0.animation = nil }
                Image(systemName: "chevron.up.chevron.down")
                    .font(.system(size: 9.5, weight: .semibold))
                    .foregroundStyle(.secondary)
            }
            .frame(maxWidth: .infinity, alignment: .trailing)
            .padding(.vertical, 3)
            .contentShape(Rectangle())
        }
    }

    private func settingsRowIcon(_ systemName: String, color: Color) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(color.opacity(0.14))
                .frame(width: 30, height: 30)
            Image(systemName: systemName)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(color)
        }
    }

    private func searchModeFootnote(for mode: ChatWebSearchMode) -> String {
        switch mode {
        case .auto:
            return "官方 deepseek-flash 自动走原生联网工具；其余模型或中转自动走 ReAct 通用检索（≤10 搜 / ≤4 抓）。"
        case .genericAPI:
            return "所有模型统一通过 ReAct Function Calling 调用 DeepSeek Search / Fetch（单轮上限 10 搜 + 4 抓）。"
        case .deepseekNative:
            return "强制使用 DeepSeek 服务端原生联网工具（需配置 deepseek-flash 官方端点）。"
        }
    }

    private var emptyView: some View {
        VStack(spacing: 12) {
            Image(systemName: "cpu")
                .font(.system(size: 38))
                .foregroundStyle(.orange)
            Text("还没有配置大模型")
                .font(.headline)
            Text("支持 OpenAI Chat Completions、OpenAI Responses 与 Anthropic Messages 三种协议，可添加多个配置并随时切换。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .padding(.horizontal, 20)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
    }

    private func providerCard(provider: LLMProviderConfig, isFirst: Bool, isLast: Bool) -> some View {
        let isExpanded = expandedProviderID == provider.id
        let isTesting = testingIDs.contains(provider.id)
        let testResult = testResults[provider.id]

        return VStack(spacing: 0) {
            // Header row (matching reference design: orange toggle + title/subtitle + up/down/edit)
            HStack(spacing: 12) {
                Toggle("", isOn: Binding(
                    get: { provider.isEnabled },
                    set: { newVal in
                        var copy = provider
                        copy.isEnabled = newVal
                        store.updateProvider(copy)
                    }
                ))
                .labelsHidden()
                .tint(Color(red: 0.88, green: 0.36, blue: 0.12))

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(provider.name.isEmpty ? "未命名模型" : provider.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(provider.apiProtocol.displayName)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(Color(.tertiarySystemFill), in: Capsule())
                    }
                    Text(provider.summaryLine)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                .contentShape(Rectangle())
                .onTapGesture {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        expandedProviderID = isExpanded ? nil : provider.id
                    }
                }

                Spacer(minLength: 4)

                HStack(spacing: 4) {
                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            store.moveProviderUp(id: provider.id)
                        }
                    } label: {
                        Image(systemName: "chevron.up")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(isFirst ? Color.secondary.opacity(0.3) : Color.secondary)
                            .frame(width: 26, height: 28)
                    }
                    .disabled(isFirst)
                    .buttonStyle(.plain)

                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            store.moveProviderDown(id: provider.id)
                        }
                    } label: {
                        Image(systemName: "chevron.down")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(isLast ? Color.secondary.opacity(0.3) : Color.secondary)
                            .frame(width: 26, height: 28)
                    }
                    .disabled(isLast)
                    .buttonStyle(.plain)

                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            expandedProviderID = isExpanded ? nil : provider.id
                        }
                    } label: {
                        Image(systemName: isExpanded ? "chevron.down.circle.fill" : "pencil")
                            .font(.subheadline)
                            .foregroundStyle(isExpanded ? Color("AccentColor") : .secondary)
                            .frame(width: 28, height: 28)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)

            if isExpanded {
                Divider()
                    .padding(.horizontal, 14)

                VStack(alignment: .leading, spacing: 12) {
                    // API Protocol Picker
                    labeledRow("协议") {
                        Picker("API 协议", selection: Binding(
                            get: { provider.apiProtocol },
                            set: { newProto in
                                var copy = provider
                                let oldDefault = copy.apiProtocol.defaultBaseURL
                                copy.apiProtocol = newProto
                                if copy.baseURL.isEmpty || copy.baseURL == oldDefault {
                                    copy.baseURL = newProto.defaultBaseURL
                                }
                                store.updateProvider(copy)
                            }
                        )) {
                            ForEach(LLMAPIProtocol.allCases) { proto in
                                Text(proto.displayName).tag(proto)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    // Name
                    labeledRow("名称") {
                        ScrollableTextField(
                            text: binding(for: provider, keyPath: \.name),
                            placeholder: "例如：OpenAI / DeepSeek / Claude"
                        )
                        .frame(height: 20)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 9)
                        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
                    }

                    // Base URL
                    labeledRow("Base URL") {
                        ScrollableTextField(
                            text: binding(for: provider, keyPath: \.baseURL),
                            placeholder: provider.apiProtocol.defaultBaseURL,
                            font: .monospacedSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .subheadline).pointSize, weight: .regular),
                            keyboardType: .URL
                        )
                        .frame(height: 20)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 9)
                        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
                    }

                    // Model
                    labeledRow("模型") {
                        ScrollableTextField(
                            text: binding(for: provider, keyPath: \.model),
                            placeholder: provider.apiProtocol.defaultModelPlaceholder,
                            font: .monospacedSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .subheadline).pointSize, weight: .regular)
                        )
                        .frame(height: 20)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 9)
                        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
                    }

                    // API Key with show/hide eye toggle
                    labeledRow("API Key") {
                        let isRevealed = revealedKeyIDs.contains(provider.id)
                        HStack(spacing: 8) {
                            ScrollableTextField(
                                text: binding(for: provider, keyPath: \.apiKey),
                                placeholder: "sk-...",
                                font: .monospacedSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .subheadline).pointSize, weight: .regular),
                                isSecure: !isRevealed
                            )
                            .frame(height: 20)

                            Button {
                                if isRevealed {
                                    revealedKeyIDs.remove(provider.id)
                                } else {
                                    revealedKeyIDs.insert(provider.id)
                                }
                            } label: {
                                Image(systemName: isRevealed ? "eye" : "eye.slash")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                        }
                        .padding(.horizontal, 11)
                        .padding(.vertical, 9)
                        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
                    }

                    // Deep Thinking Segmented Control (默认 / 开启 / 关闭)
                    labeledRow("深度思考") {
                        Picker("深度思考", selection: Binding(
                            get: { provider.thinkingMode },
                            set: { newMode in
                                var copy = provider
                                copy.thinkingMode = newMode
                                store.updateProvider(copy)
                            }
                        )) {
                            ForEach(LLMThinkingMode.allCases) { mode in
                                Text(mode.displayName).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                    }

                    // System Prompt
                    VStack(alignment: .leading, spacing: 6) {
                        Text("系统提示词")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        TextField(
                            "留空使用默认助手行为；可设定角色、语言风格或输出格式",
                            text: binding(for: provider, keyPath: \.systemPrompt),
                            axis: .vertical
                        )
                        .lineLimit(3...6)
                        .font(.subheadline)
                        .padding(10)
                        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
                    }

                    // User Prompt Template
                    VStack(alignment: .leading, spacing: 6) {
                        Text("用户消息模板")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        TextField(
                            "留空直接发送原文；可用 {$input} 引用输入内容",
                            text: binding(for: provider, keyPath: \.userPromptTemplate),
                            axis: .vertical
                        )
                        .lineLimit(2...4)
                        .font(.subheadline)
                        .padding(10)
                        .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
                    }

                    // Connection test feedback banner
                    if let testResult {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: testResult.succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(testResult.succeeded ? .green : .red)
                                .font(.subheadline)
                            Text(testResult.message)
                                .font(.caption)
                                .foregroundStyle(testResult.succeeded ? .green : .red)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(10)
                        .background(
                            (testResult.succeeded ? Color.green : Color.red).opacity(0.10),
                            in: RoundedRectangle(cornerRadius: 10)
                        )
                    }

                    // Bottom Action Bar: ⚡ 测试连接  |  🗑 删除
                    HStack {
                        Button {
                            runConnectionTest(for: provider)
                        } label: {
                            HStack(spacing: 6) {
                                if isTesting {
                                    ProgressView()
                                        .controlSize(.small)
                                } else {
                                    Image(systemName: "bolt")
                                }
                                Text(isTesting ? "测试中..." : "测试连接")
                            }
                            .font(.subheadline.weight(.medium))
                            .foregroundStyle(.primary)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(Color(.systemBackground), in: RoundedRectangle(cornerRadius: 10))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .stroke(Color.primary.opacity(0.14), lineWidth: 0.8)
                            )
                        }
                        .disabled(isTesting)
                        .buttonStyle(.plain)

                        Spacer()

                        Button {
                            pendingDeleteID = provider.id
                        } label: {
                            Label("删除", systemImage: "trash")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.red)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(Color.red.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 4)
                }
                .padding(14)
                .background(Color(.secondarySystemGroupedBackground).opacity(0.6))
            }
        }
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.primary.opacity(0.06), lineWidth: 0.6)
        )
    }

    private func labeledRow<Content: View>(_ label: String, @ViewBuilder content: () -> Content) -> some View {
        HStack(alignment: .center, spacing: 10) {
            Text(label)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .frame(width: 66, alignment: .trailing)
            content()
        }
    }

    private func binding(for provider: LLMProviderConfig, keyPath: WritableKeyPath<LLMProviderConfig, String>) -> Binding<String> {
        Binding(
            get: { provider[keyPath: keyPath] },
            set: { newVal in
                var copy = provider
                copy[keyPath: keyPath] = newVal
                store.updateProvider(copy)
            }
        )
    }

    private func addNewProvider() {
        let count = store.providers.count + 1
        let created = store.addProvider(
            LLMProviderConfig(
                isEnabled: true,
                name: "模型配置 \(count)",
                apiProtocol: .openAIChatCompletions,
                baseURL: LLMAPIProtocol.openAIChatCompletions.defaultBaseURL,
                model: "",
                apiKey: "",
                thinkingMode: .default
            )
        )
        withAnimation(.easeInOut(duration: 0.2)) {
            expandedProviderID = created.id
        }
    }

    private func runConnectionTest(for provider: LLMProviderConfig) {
        guard !testingIDs.contains(provider.id) else { return }
        testingIDs.insert(provider.id)
        testResults.removeValue(forKey: provider.id)
        Task {
            let result = await LLMChatService.testConnection(provider: provider)
            testingIDs.remove(provider.id)
            testResults[provider.id] = result
        }
    }
}
