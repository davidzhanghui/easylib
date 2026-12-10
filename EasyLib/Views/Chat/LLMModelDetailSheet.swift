import SwiftUI

struct LLMModelDetailSheet: View {
    @Environment(\.dismiss) private var dismiss
    private let store = ChatStore.shared

    let providerID: UUID
    let modelID: String

    @State private var isTesting = false
    @State private var testResult: LLMConnectionTestResult?

    private var provider: LLMProviderConfig? {
        store.providers.first(where: { $0.id == providerID })
    }

    private var model: LLMModelConfig? {
        provider?.models.first(where: { $0.id == modelID })
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                if let provider, let model {
                    VStack(alignment: .leading, spacing: 14) {
                        headerCard(model: model)
                        protocolSection(provider: provider, model: model)
                        thinkingSection(provider: provider, model: model)
                        resolvedEndpointSection(provider: provider, model: model)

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
                            .padding(12)
                            .background(
                                (testResult.succeeded ? WeReadColors.freshGreen : WeReadColors.danger).opacity(0.10),
                                in: RoundedRectangle(cornerRadius: 12)
                            )
                        }

                        HStack(spacing: 12) {
                            Button {
                                runSingleModelTest(provider: provider, model: model)
                            } label: {
                                HStack(spacing: 6) {
                                    if isTesting {
                                        ProgressView().controlSize(.small)
                                    } else {
                                        Image(systemName: "bolt.fill")
                                    }
                                    Text(isTesting ? "测试中..." : "测试模型")
                                }
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.white)
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 11)
                                .background(WeReadColors.accent, in: RoundedRectangle(cornerRadius: 12))
                            }
                            .disabled(isTesting)
                            .buttonStyle(.plain)

                            Button {
                                removeModel(from: provider, modelID: model.id)
                            } label: {
                                Label("移除模型", systemImage: "trash")
                                    .font(.subheadline.weight(.medium))
                                    .foregroundStyle(WeReadColors.danger)
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 11)
                                    .background(WeReadColors.danger.opacity(0.10), in: RoundedRectangle(cornerRadius: 12))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(16)
                } else {
                    Text("未找到该模型配置")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .padding(32)
                }
            }
            .background(WeReadColors.pageBackground)
            .navigationTitle("模型设置")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                }
            }
        }
    }

    private func headerCard(model: LLMModelConfig) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 8) {
                Text(model.effectiveDisplayName)
                    .font(EasyLibTypography.displaySmall)
                    .foregroundStyle(WeReadColors.ink)
                Spacer()
                if let badge = model.formattedContextBadge {
                    Text(badge)
                        .font(.caption2.monospaced().weight(.semibold))
                        .foregroundStyle(WeReadColors.accent)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 3)
                        .background(WeReadColors.accent.opacity(0.12), in: Capsule())
                }
                Text(model.isManual ? "手动" : "目录")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(WeReadColors.mutedText)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3)
                    .background(WeReadColors.surfaceSoft, in: Capsule())
            }
            Text(model.id)
                .font(.caption.monospaced())
                .foregroundStyle(WeReadColors.mutedText)
                .textSelection(.enabled)
        }
        .weReadCard(cornerRadius: 14, padding: 14)
    }

    private func protocolSection(provider: LLMProviderConfig, model: LLMModelConfig) -> some View {
        let allowed = model.supportedProtocols.isEmpty ? LLMAPIProtocol.allCases : model.supportedProtocols
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("请求协议")
                    .font(.subheadline.weight(.medium))
                Spacer()
                Menu {
                    ForEach(allowed) { proto in
                        Button {
                            updateModel(in: provider) { m in
                                m.apiProtocol = proto
                            }
                        } label: {
                            if mEquals(proto, model.apiProtocol) {
                                Label(proto.fullTitle, systemImage: "checkmark")
                            } else {
                                Text(proto.fullTitle)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(model.apiProtocol.fullTitle)
                            .font(.subheadline)
                            .foregroundStyle(WeReadColors.accent)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(WeReadColors.mutedText)
                    }
                }
            }
            Text("支持协议：\(allowed.map(\.shortBadgeName).joined(separator: " / "))")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .weReadCard(cornerRadius: 14, padding: 14)
    }

    private func thinkingSection(provider: LLMProviderConfig, model: LLMModelConfig) -> some View {
        let currentLabel: String = {
            if let override = model.thinkingModeOverride {
                return override.displayName
            }
            return "跟随供应商（\(provider.thinkingMode.displayName)）"
        }()

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("深度思考")
                    .font(.subheadline.weight(.medium))
                Spacer()
                Menu {
                    Button {
                        updateModel(in: provider) { $0.thinkingModeOverride = nil }
                    } label: {
                        if model.thinkingModeOverride == nil {
                            Label("跟随供应商（\(provider.thinkingMode.displayName)）", systemImage: "checkmark")
                        } else {
                            Text("跟随供应商（\(provider.thinkingMode.displayName)）")
                        }
                    }
                    Divider()
                    ForEach(LLMThinkingMode.allCases) { mode in
                        Button {
                            updateModel(in: provider) { $0.thinkingModeOverride = mode }
                        } label: {
                            if model.thinkingModeOverride == mode {
                                Label(mode.displayName, systemImage: "checkmark")
                            } else {
                                Text(mode.displayName)
                            }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Text(currentLabel)
                            .font(.subheadline)
                            .foregroundStyle(WeReadColors.ink)
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(WeReadColors.mutedText)
                    }
                }
            }
            Text("可针对单个模型覆盖思考模式，留空则沿用供应商默认设置。")
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .weReadCard(cornerRadius: 14, padding: 14)
    }

    private func resolvedEndpointSection(provider: LLMProviderConfig, model: LLMModelConfig) -> some View {
        let resolvedConfig = provider.resolvedRequestConfig(for: model.id)
        let resolvedURL = (try? LLMChatService.endpointURL(for: resolvedConfig, stream: true).absoluteString)
            ?? resolvedConfig.baseURL
        return VStack(alignment: .leading, spacing: 6) {
            Text("实际请求地址")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            Text(resolvedURL)
                .font(.caption.monospaced())
                .foregroundStyle(WeReadColors.bodyText)
                .textSelection(.enabled)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .weReadCard(cornerRadius: 14, padding: 14)
    }

    private func mEquals(_ lhs: LLMAPIProtocol, _ rhs: LLMAPIProtocol) -> Bool {
        lhs == rhs
    }

    private func updateModel(in provider: LLMProviderConfig, mutate: (inout LLMModelConfig) -> Void) {
        var copy = provider
        guard let idx = copy.models.firstIndex(where: { $0.id == modelID }) else { return }
        mutate(&copy.models[idx])
        store.updateProvider(copy)
    }

    private func removeModel(from provider: LLMProviderConfig, modelID: String) {
        var copy = provider
        copy.models.removeAll { $0.id == modelID }
        store.updateProvider(copy)
        dismiss()
    }

    private func runSingleModelTest(provider: LLMProviderConfig, model: LLMModelConfig) {
        guard !isTesting else { return }
        isTesting = true
        testResult = nil
        let resolved = provider.resolvedRequestConfig(for: model.id)
        Task {
            let res = await LLMChatService.testConnection(provider: resolved)
            await MainActor.run {
                isTesting = false
                testResult = res
            }
        }
    }
}
