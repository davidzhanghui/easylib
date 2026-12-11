import SwiftUI
import UIKit

enum LLMSettingsTab: String, CaseIterable, Identifiable {
    case models = "模型配置"
    case tools = "增强工具"

    var id: String { rawValue }
}

struct LLMSettingsSheet: View {
    private enum ModelFilterTab: String, CaseIterable, Identifiable {
        case all = "全部"
        case selectedOnly = "仅已选"
        case latestPerFamily = "每系最新"

        var id: String { rawValue }
    }

    private struct ModelDetailTarget: Identifiable {
        let id = UUID()
        let providerID: UUID
        let modelID: String
    }

    @Environment(\.dismiss) private var dismiss
    private let store = ChatStore.shared

    @State private var selectedTab: LLMSettingsTab
    @State private var expandedProviderID: UUID?
    @State private var revealedKeyIDs: Set<UUID> = []
    @State private var testingIDs: Set<UUID> = []
    @State private var testResults: [UUID: LLMConnectionTestResult] = [:]
    @State private var fetchingModelIDs: Set<UUID> = []
    @State private var fetchModelErrors: [UUID: String] = [:]
    @State private var modelFilterTabs: [UUID: ModelFilterTab] = [:]
    @State private var modelSearchTexts: [UUID: String] = [:]
    @State private var manualModelInputs: [UUID: String] = [:]
    @State private var expandedModelLists: Set<UUID> = []
    @State private var expandedAdvancedIDs: Set<UUID> = []
    @State private var modelDetailTarget: ModelDetailTarget?
    @State private var pendingDeleteID: UUID?
    @State private var showAdvancedToolsEndpoint = false
    @State private var revealSearchKey = false
    @State private var ttsCacheClearedHint = false

    init(initialTab: LLMSettingsTab = .models) {
        _selectedTab = State(initialValue: initialTab)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                HStack {
                    WeReadUnderlineTabs(
                        tabs: LLMSettingsTab.allCases,
                        selection: $selectedTab,
                        title: { $0.rawValue },
                        badge: { tab in
                            switch tab {
                            case .models:
                                return store.providers.isEmpty ? nil : "\(store.providers.count)"
                            case .tools:
                                return nil
                            }
                        },
                        spacing: 28
                    )
                    Spacer()
                }
                .padding(.horizontal, 18)
                .padding(.top, 8)
                .padding(.bottom, 2)

                Divider()

                switch selectedTab {
                case .models:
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

                            addProviderMenu {
                                Label("添加供应商", systemImage: "plus.circle.fill")
                                    .font(.subheadline.weight(.semibold))
                                    .frame(maxWidth: .infinity)
                                    .weReadCard(cornerRadius: 14, padding: 13)
                            }
                            .foregroundStyle(WeReadColors.accent)
                        }
                        .padding(.horizontal, 16)
                        .padding(.vertical, 12)
                    }
                    .scrollDismissesKeyboard(.immediately)

                case .tools:
                    ScrollView {
                        deepSeekToolsSection
                            .padding(.horizontal, 16)
                            .padding(.vertical, 12)
                    }
                    .scrollDismissesKeyboard(.immediately)
                }
            }
            .background(WeReadColors.pageBackground)
            .navigationTitle("模型与工具")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button("完成") { dismiss() }
                }
                if selectedTab == .models {
                    ToolbarItem(placement: .topBarTrailing) {
                        addProviderMenu {
                            Image(systemName: "plus")
                        }
                        .accessibilityLabel("添加供应商")
                    }
                }
            }
            .onChange(of: selectedTab) { _, _ in
                UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
            }
            .sheet(item: $modelDetailTarget) { target in
                LLMModelDetailSheet(providerID: target.providerID, modelID: target.modelID)
            }
            .confirmationDialog(
                "确定要删除该供应商配置吗？",
                isPresented: Binding(
                    get: { pendingDeleteID != nil },
                    set: { if !$0 { pendingDeleteID = nil } }
                ),
                titleVisibility: .visible
            ) {
                Button("删除供应商", role: .destructive) {
                    if let id = pendingDeleteID {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            if expandedProviderID == id {
                                expandedProviderID = nil
                            }
                            testResults.removeValue(forKey: id)
                            fetchModelErrors.removeValue(forKey: id)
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

    private func addProviderMenu<LabelContent: View>(@ViewBuilder label: () -> LabelContent) -> some View {
        Menu {
            ForEach([LLMProviderPreset.deepSeek, .miniMax, .commandCode, .openCode]) { preset in
                Button {
                    addPresetProvider(preset)
                } label: {
                    Label(preset.displayName, systemImage: preset.iconName)
                }
            }
            Divider()
            Button {
                addPresetProvider(.custom)
            } label: {
                Label(LLMProviderPreset.custom.defaultName, systemImage: LLMProviderPreset.custom.iconName)
            }
        } label: {
            label()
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
                        .fill(hasDedicatedKey ? WeReadColors.freshGreen : (canReuseOfficial ? WeReadColors.accentTeal : WeReadColors.warmAmber))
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
                    settingsRowIcon("key.fill", color: WeReadColors.warmAmber)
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
                        settingsRowIcon("link", color: WeReadColors.mutedText)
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
                    .background(WeReadColors.surfaceSoft, in: RoundedRectangle(cornerRadius: 8))
                    .padding(.horizontal, 14)
                    .padding(.bottom, 12)
                }
            }
            .weReadCard(cornerRadius: 16)

            // Group 2: Web Search Settings
            VStack(spacing: 0) {
                HStack(spacing: 11) {
                    settingsRowIcon("globe", color: WeReadColors.accentTeal)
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
                        settingsRowIcon("list.number", color: WeReadColors.accentTeal)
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
                                    .background(WeReadColors.surfaceSoft, in: Circle())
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
                                    .background(WeReadColors.surfaceSoft, in: Circle())
                            }
                            .buttonStyle(.plain)
                            .disabled(cfg.searchResultCount >= 10)
                        }
                    }
                    .padding(.horizontal, 14)
                    .padding(.vertical, 9)
                }
            }
            .weReadCard(cornerRadius: 16)

            Text(searchModeFootnote(for: cfg.searchMode))
                .font(.caption2)
                .foregroundStyle(.secondary)
                .padding(.horizontal, 6)
                .padding(.top, -6)

            // Group 3: Voice (ASR & Streaming TTS + 30-Min Cache)
            VStack(spacing: 0) {
                HStack(spacing: 11) {
                    settingsRowIcon("mic.fill", color: WeReadColors.accent)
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
                    settingsRowIcon("speaker.wave.2.fill", color: WeReadColors.warmAmber)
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
                    settingsRowIcon("waveform.badge.magnifyingglass", color: WeReadColors.accentTeal)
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
                    .foregroundStyle(ttsCacheClearedHint ? WeReadColors.freshGreen : WeReadColors.mutedText)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(WeReadColors.surfaceSoft, in: Capsule())
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
            }
            .weReadCard(cornerRadius: 16)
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
                .foregroundStyle(WeReadColors.accent)
            Text("还没有配置供应商")
                .font(EasyLibTypography.displaySmall)
            Text("内置 DeepSeek、MiniMax、Command Code 与 OpenCode 预设，支持 OpenAI、Responses、Anthropic 与 Google Gemini 协议。配置 API Key 并拉取模型后，勾选的模型会自动出现在聊天切换胶囊中。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 32)
        .padding(.horizontal, 20)
        .weReadCard(cornerRadius: 16)
    }

    private func providerCard(provider: LLMProviderConfig, isFirst: Bool, isLast: Bool) -> some View {
        let isExpanded = expandedProviderID == provider.id
        let isTesting = testingIDs.contains(provider.id)
        let testResult = testResults[provider.id]
        let selectedCount = provider.selectedModels.count

        return VStack(spacing: 0) {
            // Header row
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
                .tint(WeReadColors.accent)

                VStack(alignment: .leading, spacing: 3) {
                    HStack(spacing: 6) {
                        Text(provider.name.isEmpty ? provider.preset.defaultName : provider.name)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                        Text(provider.preset.displayName)
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(WeReadColors.mutedText)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(WeReadColors.surfaceSoft, in: Capsule())
                        Text(selectedCount > 0 ? "已选 \(selectedCount)" : "未选模型")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(selectedCount > 0 ? WeReadColors.accent : WeReadColors.mutedSoftText)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                (selectedCount > 0 ? WeReadColors.accent : WeReadColors.mutedText).opacity(0.12),
                                in: Capsule()
                            )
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
                            .foregroundStyle(isExpanded ? WeReadColors.accent : .secondary)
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

                VStack(alignment: .leading, spacing: 14) {
                    // 1. Basic Credentials
                    VStack(alignment: .leading, spacing: 10) {
                        labeledRow("名称") {
                            ScrollableTextField(
                                text: binding(for: provider, keyPath: \.name),
                                placeholder: provider.preset.defaultName
                            )
                            .frame(height: 20)
                            .padding(.horizontal, 11)
                            .padding(.vertical, 9)
                            .background(WeReadColors.cardBackground, in: RoundedRectangle(cornerRadius: 10))
                        }

                        if provider.preset.supportsRegionSwitch {
                            labeledRow("区域") {
                                Picker("区域", selection: Binding(
                                    get: { provider.region },
                                    set: { newRegion in
                                        switchProviderRegion(provider: provider, to: newRegion)
                                    }
                                )) {
                                    ForEach(LLMProviderRegion.allCases) { region in
                                        Text(region.shortName).tag(region)
                                    }
                                }
                                .pickerStyle(.segmented)
                            }
                        }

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
                            .background(WeReadColors.cardBackground, in: RoundedRectangle(cornerRadius: 10))
                        }
                    }

                    // 2. Models Management Section
                    modelsSection(for: provider)

                    // 3. Collapsible Endpoints & Advanced Settings
                    advancedEndpointsSection(for: provider)

                    // Connection test feedback banner
                    if let testResult {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: testResult.succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                .foregroundStyle(testResult.succeeded ? WeReadColors.freshGreen : WeReadColors.danger)
                                .font(.subheadline)
                            Text(testResult.message)
                                .font(.caption)
                                .foregroundStyle(testResult.succeeded ? WeReadColors.freshGreen : WeReadColors.danger)
                                .fixedSize(horizontal: false, vertical: true)
                            Spacer(minLength: 0)
                        }
                        .padding(10)
                        .background(
                            (testResult.succeeded ? WeReadColors.freshGreen : WeReadColors.danger).opacity(0.10),
                            in: RoundedRectangle(cornerRadius: 10)
                        )
                    }

                    // Bottom Action Bar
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
                            .foregroundStyle(WeReadColors.ink)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 8)
                            .background(WeReadColors.cardBackground, in: RoundedRectangle(cornerRadius: 10))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10)
                                    .stroke(WeReadColors.hairline, lineWidth: 0.8)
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
                                .foregroundStyle(WeReadColors.danger)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(WeReadColors.danger.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.top, 2)
                }
                .padding(14)
                .background(WeReadColors.surfaceSoft)
            }
        }
        .weReadCard(cornerRadius: 16)
    }

    // MARK: - Models Management Section

    private func modelsSection(for provider: LLMProviderConfig) -> some View {
        let activeTab = modelFilterTabs[provider.id] ?? .all
        let searchQuery = (modelSearchTexts[provider.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        let isFetching = fetchingModelIDs.contains(provider.id)
        let fetchError = fetchModelErrors[provider.id]

        let tabFiltered: [LLMModelConfig] = {
            switch activeTab {
            case .all:
                return provider.models
            case .selectedOnly:
                return provider.selectedModels
            case .latestPerFamily:
                return LLMModelCatalogService.latestModelsPerFamily(from: provider.models)
            }
        }()

        let visibleModels: [LLMModelConfig] = searchQuery.isEmpty
            ? tabFiltered
            : tabFiltered.filter {
                $0.id.lowercased().contains(searchQuery)
                    || $0.effectiveDisplayName.lowercased().contains(searchQuery)
            }

        let isListExpanded = expandedModelLists.contains(provider.id) || !searchQuery.isEmpty
        let displayedModels = isListExpanded ? visibleModels : Array(visibleModels.prefix(12))
        let hiddenCount = max(0, visibleModels.count - displayedModels.count)

        return VStack(alignment: .leading, spacing: 10) {
            // Section header + fetch timestamp + Clear
            HStack(spacing: 6) {
                Text("模型")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                if !provider.models.isEmpty {
                    Text("已拉取 \(provider.models.count) 个 · 已选 \(provider.selectedModels.count) 个")
                        .font(.caption2)
                        .foregroundStyle(WeReadColors.mutedText)
                }
                Spacer()
                if !provider.models.isEmpty {
                    Button("清除") {
                        clearModels(for: provider)
                    }
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(WeReadColors.mutedText)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(WeReadColors.cardBackground, in: Capsule())
                    .buttonStyle(.plain)
                }
            }

            // Filter tabs: 全部 / 仅已选 / 每系最新
            Picker("模型筛选", selection: Binding(
                get: { modelFilterTabs[provider.id] ?? .all },
                set: { modelFilterTabs[provider.id] = $0 }
            )) {
                ForEach(ModelFilterTab.allCases) { tab in
                    Text(tab.rawValue).tag(tab)
                }
            }
            .pickerStyle(.segmented)

            // Search box when catalog has many models
            if provider.models.count > 8 {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass")
                        .font(.caption)
                        .foregroundStyle(WeReadColors.mutedText)
                    TextField("搜索模型名或 ID…", text: Binding(
                        get: { modelSearchTexts[provider.id] ?? "" },
                        set: { modelSearchTexts[provider.id] = $0 }
                    ))
                    .font(.caption)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    if !(modelSearchTexts[provider.id] ?? "").isEmpty {
                        Button {
                            modelSearchTexts[provider.id] = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.caption)
                                .foregroundStyle(WeReadColors.mutedText)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 7)
                .background(WeReadColors.cardBackground, in: RoundedRectangle(cornerRadius: 9))
            }

            // Action strip: 获取模型 / 全选 / 全不选 / MiniMax fallback
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    Button {
                        fetchModels(for: provider)
                    } label: {
                        HStack(spacing: 5) {
                            if isFetching {
                                ProgressView().controlSize(.mini)
                            } else {
                                Image(systemName: "arrow.triangle.2.circlepath")
                            }
                            Text(provider.models.isEmpty ? "获取模型" : "重新获取模型")
                        }
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 11)
                        .padding(.vertical, 6)
                        .background(WeReadColors.accent, in: Capsule())
                    }
                    .disabled(isFetching)
                    .buttonStyle(.plain)

                    if !visibleModels.isEmpty {
                        Button("全选") {
                            setSelection(for: provider, targetIDs: Set(visibleModels.map(\.id)), isSelected: true)
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(WeReadColors.ink)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(WeReadColors.cardBackground, in: Capsule())
                        .overlay(Capsule().stroke(WeReadColors.hairline, lineWidth: 0.7))
                        .buttonStyle(.plain)

                        Button("全不选") {
                            setSelection(for: provider, targetIDs: Set(provider.models.map(\.id)), isSelected: false)
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(WeReadColors.ink)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(WeReadColors.cardBackground, in: Capsule())
                        .overlay(Capsule().stroke(WeReadColors.hairline, lineWidth: 0.7))
                        .buttonStyle(.plain)
                    }

                    if provider.preset == .miniMax && (provider.models.isEmpty || fetchError != nil) {
                        Button("载入常用模型") {
                            loadFallbackModels(for: provider)
                        }
                        .font(.caption.weight(.medium))
                        .foregroundStyle(WeReadColors.accentTeal)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .background(WeReadColors.accentTeal.opacity(0.12), in: Capsule())
                        .buttonStyle(.plain)
                    }
                }
            }

            if let fetchError {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(WeReadColors.danger)
                    Text(fetchError)
                        .font(.caption2)
                        .foregroundStyle(WeReadColors.danger)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(9)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(WeReadColors.danger.opacity(0.08), in: RoundedRectangle(cornerRadius: 9))
            }

            // Models list
            if displayedModels.isEmpty {
                Text(emptyModelsHint(for: provider, tab: activeTab, hasSearch: !searchQuery.isEmpty))
                    .font(.caption)
                    .foregroundStyle(WeReadColors.mutedText)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(WeReadColors.cardBackground, in: RoundedRectangle(cornerRadius: 10))
            } else {
                VStack(spacing: 0) {
                    ForEach(Array(displayedModels.enumerated()), id: \.element.id) { idx, model in
                        modelRow(provider: provider, model: model)
                        if idx < displayedModels.count - 1 {
                            Divider().padding(.leading, 36)
                        }
                    }
                }
                .background(WeReadColors.cardBackground, in: RoundedRectangle(cornerRadius: 10))
                .overlay(
                    RoundedRectangle(cornerRadius: 10)
                        .stroke(WeReadColors.hairline, lineWidth: 0.7)
                )

                if hiddenCount > 0 {
                    Button {
                        expandedModelLists.insert(provider.id)
                    } label: {
                        Text("显示其余 \(hiddenCount) 个模型")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(WeReadColors.accent)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 7)
                            .background(WeReadColors.cardBackground, in: RoundedRectangle(cornerRadius: 9))
                    }
                    .buttonStyle(.plain)
                } else if expandedModelLists.contains(provider.id) && visibleModels.count > 12 {
                    Button {
                        expandedModelLists.remove(provider.id)
                    } label: {
                        Text("收起部分模型")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(WeReadColors.mutedText)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                    }
                    .buttonStyle(.plain)
                }
            }

            // Manual add model ID bar
            HStack(spacing: 8) {
                TextField("添加模型 ID…", text: Binding(
                    get: { manualModelInputs[provider.id] ?? "" },
                    set: { manualModelInputs[provider.id] = $0 }
                ))
                .font(.caption.monospaced())
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .padding(.horizontal, 10)
                .padding(.vertical, 8)
                .background(WeReadColors.cardBackground, in: RoundedRectangle(cornerRadius: 9))

                Button("添加模型") {
                    addManualModel(to: provider)
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(WeReadColors.ink)
                .padding(.horizontal, 11)
                .padding(.vertical, 8)
                .background(WeReadColors.cardBackground, in: RoundedRectangle(cornerRadius: 9))
                .overlay(
                    RoundedRectangle(cornerRadius: 9)
                        .stroke(WeReadColors.hairline, lineWidth: 0.8)
                )
                .disabled((manualModelInputs[provider.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .buttonStyle(.plain)
            }

            Text("仅已勾选的模型会出现在聊天框模型胶囊中；未勾选模型的供应商不会显示。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .padding(11)
        .background(WeReadColors.secondaryCardBackground.opacity(0.65), in: RoundedRectangle(cornerRadius: 12))
    }

    private func modelRow(provider: LLMProviderConfig, model: LLMModelConfig) -> some View {
        HStack(spacing: 10) {
            Button {
                toggleModelSelection(provider: provider, modelID: model.id)
            } label: {
                HStack(spacing: 9) {
                    Image(systemName: model.isSelected ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 16))
                        .foregroundStyle(model.isSelected ? WeReadColors.accent : WeReadColors.mutedSoftText)

                    VStack(alignment: .leading, spacing: 2) {
                        Text(model.effectiveDisplayName)
                            .font(.subheadline.weight(model.isSelected ? .semibold : .regular))
                            .foregroundStyle(WeReadColors.ink)
                            .lineLimit(1)
                        if model.effectiveDisplayName != model.id {
                            Text(model.id)
                                .font(.caption2.monospaced())
                                .foregroundStyle(WeReadColors.mutedText)
                                .lineLimit(1)
                        }
                    }

                    Spacer(minLength: 4)

                    if let ctx = model.formattedContextBadge {
                        Text(ctx)
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(WeReadColors.mutedText)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(WeReadColors.surfaceSoft, in: Capsule())
                    }

                    Text(model.apiProtocol.shortBadgeName)
                        .font(.system(size: 10, weight: .semibold))
                        .foregroundStyle(WeReadColors.accentTeal)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 2)
                        .background(WeReadColors.accentTeal.opacity(0.12), in: Capsule())
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button {
                modelDetailTarget = ModelDetailTarget(providerID: provider.id, modelID: model.id)
            } label: {
                Image(systemName: "slider.horizontal.3")
                    .font(.caption)
                    .foregroundStyle(WeReadColors.mutedText)
                    .frame(width: 28, height: 28)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("模型设置 \(model.effectiveDisplayName)")
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 8)
    }

    private func advancedEndpointsSection(for provider: LLMProviderConfig) -> some View {
        let isAdvancedExpanded = expandedAdvancedIDs.contains(provider.id)
        return VStack(alignment: .leading, spacing: 10) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) {
                    if isAdvancedExpanded {
                        expandedAdvancedIDs.remove(provider.id)
                    } else {
                        expandedAdvancedIDs.insert(provider.id)
                    }
                }
            } label: {
                HStack {
                    Text("端点与高级设置")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Image(systemName: isAdvancedExpanded ? "chevron.up" : "chevron.down")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .padding(.vertical, 4)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            if isAdvancedExpanded {
                VStack(alignment: .leading, spacing: 10) {
                    endpointRow(label: "OpenAI", text: endpointBinding(for: provider, keyPath: \.openAI), placeholder: "https://.../v1")
                    endpointRow(label: "Responses", text: endpointBinding(for: provider, keyPath: \.responses), placeholder: "https://.../v1")
                    endpointRow(label: "Anthropic", text: endpointBinding(for: provider, keyPath: \.anthropic), placeholder: "https://.../anthropic")
                    endpointRow(label: "Gemini", text: endpointBinding(for: provider, keyPath: \.gemini), placeholder: "https://.../v1beta")
                    endpointRow(label: "Models", text: endpointBinding(for: provider, keyPath: \.models), placeholder: "https://.../models")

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
                        .background(WeReadColors.cardBackground, in: RoundedRectangle(cornerRadius: 10))
                    }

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
                        .background(WeReadColors.cardBackground, in: RoundedRectangle(cornerRadius: 10))
                    }
                }
            }
        }
    }

    private func endpointRow(label: String, text: Binding<String>, placeholder: String) -> some View {
        labeledRow(label) {
            ScrollableTextField(
                text: text,
                placeholder: placeholder,
                font: .monospacedSystemFont(ofSize: UIFont.preferredFont(forTextStyle: .caption1).pointSize, weight: .regular),
                keyboardType: .URL
            )
            .frame(height: 18)
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .background(WeReadColors.cardBackground, in: RoundedRectangle(cornerRadius: 9))
        }
    }

    private func emptyModelsHint(for provider: LLMProviderConfig, tab: ModelFilterTab, hasSearch: Bool) -> String {
        if hasSearch {
            return "未找到匹配的模型。"
        }
        switch tab {
        case .all, .latestPerFamily:
            return "暂无模型，填写 API Key 后点击「获取模型」，或手动输入模型 ID 添加。"
        case .selectedOnly:
            return provider.models.isEmpty
                ? "尚未获取模型，点击上方「获取模型」拉取列表后再手动勾选。"
                : "尚未勾选任何模型，请切换到「全部」勾选需要使用的模型。"
        }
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

    private func endpointBinding(for provider: LLMProviderConfig, keyPath: WritableKeyPath<LLMProviderEndpoints, String>) -> Binding<String> {
        Binding(
            get: { provider.endpoints[keyPath: keyPath] },
            set: { newVal in
                var copy = provider
                copy.endpoints[keyPath: keyPath] = newVal
                if keyPath == \.openAI {
                    copy.baseURL = newVal
                }
                store.updateProvider(copy)
            }
        )
    }

    private func addPresetProvider(_ preset: LLMProviderPreset) {
        let created = store.addProvider(LLMProviderConfig.makePreset(preset))
        withAnimation(.easeInOut(duration: 0.2)) {
            expandedProviderID = created.id
        }
    }

    private func switchProviderRegion(provider: LLMProviderConfig, to newRegion: LLMProviderRegion) {
        guard provider.region != newRegion else { return }
        var copy = provider
        let oldDefaults = provider.preset.defaultEndpoints(region: provider.region)
        let newDefaults = provider.preset.defaultEndpoints(region: newRegion)
        copy.region = newRegion
        if copy.endpoints == oldDefaults {
            copy.endpoints = newDefaults
            copy.baseURL = newDefaults.openAI
        } else {
            if copy.endpoints.openAI == oldDefaults.openAI || copy.endpoints.openAI.isEmpty {
                copy.endpoints.openAI = newDefaults.openAI
                copy.baseURL = newDefaults.openAI
            }
            if copy.endpoints.responses == oldDefaults.responses || copy.endpoints.responses.isEmpty {
                copy.endpoints.responses = newDefaults.responses
            }
            if copy.endpoints.anthropic == oldDefaults.anthropic || copy.endpoints.anthropic.isEmpty {
                copy.endpoints.anthropic = newDefaults.anthropic
            }
            if copy.endpoints.models == oldDefaults.models || copy.endpoints.models.isEmpty {
                copy.endpoints.models = newDefaults.models
            }
        }
        store.updateProvider(copy)
    }

    private func fetchModels(for provider: LLMProviderConfig) {
        guard !fetchingModelIDs.contains(provider.id) else { return }
        fetchingModelIDs.insert(provider.id)
        fetchModelErrors.removeValue(forKey: provider.id)

        Task {
            do {
                let fetched = try await LLMModelCatalogService.fetchModels(for: provider)
                await MainActor.run {
                    fetchingModelIDs.remove(provider.id)
                    guard var latestProvider = store.providers.first(where: { $0.id == provider.id }) else { return }
                    latestProvider.models = LLMModelCatalogService.mergeFetchedModels(fetched, into: latestProvider.models)
                    latestProvider.modelsLastFetchedAt = Date()
                    store.updateProvider(latestProvider)
                }
            } catch {
                await MainActor.run {
                    fetchingModelIDs.remove(provider.id)
                    fetchModelErrors[provider.id] = error.localizedDescription
                }
            }
        }
    }

    private func loadFallbackModels(for provider: LLMProviderConfig) {
        var copy = provider
        let merged = LLMModelCatalogService.mergeFetchedModels(provider.preset.fallbackModels, into: copy.models)
        copy.models = merged
        fetchModelErrors.removeValue(forKey: provider.id)
        store.updateProvider(copy)
    }

    private func toggleModelSelection(provider: LLMProviderConfig, modelID: String) {
        var copy = provider
        guard let idx = copy.models.firstIndex(where: { $0.id == modelID }) else { return }
        copy.models[idx].isSelected.toggle()
        store.updateProvider(copy)
    }

    private func setSelection(for provider: LLMProviderConfig, targetIDs: Set<String>, isSelected: Bool) {
        var copy = provider
        for idx in copy.models.indices where targetIDs.contains(copy.models[idx].id) {
            copy.models[idx].isSelected = isSelected
        }
        store.updateProvider(copy)
    }

    private func clearModels(for provider: LLMProviderConfig) {
        var copy = provider
        copy.models = []
        copy.modelsLastFetchedAt = nil
        store.updateProvider(copy)
    }

    private func addManualModel(to provider: LLMProviderConfig) {
        let trimmed = (manualModelInputs[provider.id] ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }

        var copy = provider
        if let idx = copy.models.firstIndex(where: { $0.id == trimmed }) {
            copy.models[idx].isSelected = true
        } else {
            let lower = trimmed.lowercased()
            let inferredProto: LLMAPIProtocol
            let supported: [LLMAPIProtocol]
            switch provider.preset {
            case .commandCode:
                if lower.hasPrefix("claude") {
                    inferredProto = .anthropicMessages
                    supported = [.anthropicMessages]
                } else {
                    inferredProto = .openAIChatCompletions
                    supported = [.openAIChatCompletions, .openAIResponses]
                }
            case .openCode:
                if lower.hasPrefix("claude") {
                    inferredProto = .anthropicMessages
                    supported = [.anthropicMessages]
                } else if lower.hasPrefix("gemini") {
                    inferredProto = .googleGemini
                    supported = [.googleGemini]
                } else if lower.hasPrefix("gpt") {
                    inferredProto = .openAIResponses
                    supported = [.openAIResponses, .openAIChatCompletions]
                } else {
                    inferredProto = .openAIChatCompletions
                    supported = [.openAIChatCompletions, .openAIResponses]
                }
            case .deepSeek, .miniMax:
                inferredProto = .openAIChatCompletions
                supported = [.openAIChatCompletions, .openAIResponses, .anthropicMessages]
            case .custom:
                if lower.hasPrefix("claude") {
                    inferredProto = .anthropicMessages
                } else if lower.hasPrefix("gemini") {
                    inferredProto = .googleGemini
                } else {
                    inferredProto = provider.apiProtocol
                }
                supported = LLMAPIProtocol.allCases
            }
            copy.models.append(
                LLMModelConfig(
                    id: trimmed,
                    displayName: trimmed,
                    apiProtocol: inferredProto,
                    supportedProtocols: supported,
                    isSelected: true,
                    isManual: true
                )
            )
        }
        manualModelInputs[provider.id] = ""
        store.updateProvider(copy)
    }

    private func runConnectionTest(for provider: LLMProviderConfig) {
        guard !testingIDs.contains(provider.id) else { return }
        testingIDs.insert(provider.id)
        testResults.removeValue(forKey: provider.id)
        Task {
            let result = await LLMChatService.testProviderEndpoint(provider: provider)
            await MainActor.run {
                testingIDs.remove(provider.id)
                testResults[provider.id] = result
            }
        }
    }
}
