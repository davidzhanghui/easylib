import SwiftData
import SwiftUI
import UIKit

private enum AppMainTab: Int, CaseIterable, Identifiable {
    case bookshelf = 0
    case library = 1
    case chat = 2
    case quickNotes = 3
    case notes = 4
    case metaphysics = 6
    case profile = 5

    var id: Int { rawValue }

    var title: String {
        switch self {
        case .bookshelf: return "书架"
        case .library: return "文库"
        case .chat: return "聊天"
        case .quickNotes: return "速记"
        case .notes: return "笔记"
        case .metaphysics: return "命理"
        case .profile: return "我的"
        }
    }

    func symbolName(selected: Bool) -> String {
        switch self {
        case .bookshelf: return selected ? "books.vertical.fill" : "books.vertical"
        case .library: return selected ? "magazine.fill" : "magazine"
        case .chat: return "sparkles"
        case .quickNotes: return selected ? "lightbulb.fill" : "lightbulb"
        case .notes: return selected ? "quote.bubble.fill" : "quote.bubble"
        case .metaphysics: return selected ? "circle.hexagongrid.fill" : "circle.hexagongrid"
        case .profile: return selected ? "person.fill" : "person"
        }
    }
}

struct MainTabView: View {
    @Binding var incomingURL: URL?
    @Environment(\.modelContext) private var modelContext
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Environment(\.colorScheme) private var colorScheme
    @Environment(ReaderSettings.self) private var settings

    @AppStorage("easylib.ipad.sidebarCollapsed") private var isSidebarCollapsed = false
    @AppStorage("easylib.metaphysics.pinnedTab") private var isMetaphysicsTabPinned = false
    @State private var selectedTab: Int = AppMainTab.bookshelf.rawValue
    @State private var visitedTabs: Set<Int> = [AppMainTab.bookshelf.rawValue]
    @State private var isKeyboardVisible = false
    @State private var toastMessage: String?

    private var visibleTabs: [AppMainTab] {
        isMetaphysicsTabPinned
            ? AppMainTab.allCases
            : AppMainTab.allCases.filter { $0 != .metaphysics }
    }

    private var usesSidebarNavigation: Bool {
        horizontalSizeClass == .regular
    }

    var body: some View {
        ZStack(alignment: .top) {
            Group {
                if usesSidebarNavigation {
                    HStack(spacing: 0) {
                        WeReadSidebarRail(
                            tabs: visibleTabs,
                            selectedTab: $selectedTab,
                            isCollapsed: $isSidebarCollapsed
                        )

                        Rectangle()
                            .fill(WeReadColors.hairline)
                            .frame(width: 0.5)
                            .ignoresSafeArea()

                        tabContentHost
                    }
                } else {
                    VStack(spacing: 0) {
                        tabContentHost

                        if !isKeyboardVisible {
                            WeReadBottomTabBar(tabs: visibleTabs, selectedTab: $selectedTab)
                                .transition(.move(edge: .bottom).combined(with: .opacity))
                        }
                    }
                }
            }
            .tint(WeReadColors.accent)
            .background(WeReadColors.pageBackground)

            if let message = toastMessage {
                WeReadToastBanner(message: message)
                    .frame(maxWidth: usesSidebarNavigation ? 460 : .infinity)
                    .padding(.horizontal, 20)
                    .padding(.top, usesSidebarNavigation ? 18 : 58)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .zIndex(99)
                    .allowsHitTesting(false)
            }
        }
        .animation(.spring(response: 0.30, dampingFraction: 0.86), value: toastMessage)
        .onChange(of: selectedTab) { _, newValue in
            visitedTabs.insert(newValue)
            dismissKeyboard()
        }
        .onChange(of: isMetaphysicsTabPinned) { _, pinned in
            if !pinned && selectedTab == AppMainTab.metaphysics.rawValue {
                selectedTab = AppMainTab.profile.rawValue
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
            withAnimation(.easeOut(duration: 0.18)) {
                isKeyboardVisible = true
            }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
            withAnimation(.easeOut(duration: 0.22)) {
                isKeyboardVisible = false
            }
        }
        .onChange(of: incomingURL) { _, newURL in
            guard let url = newURL else { return }
            incomingURL = nil
            Task {
                await handleExternalFile(url)
            }
        }
        .task {
            let count = await BookImportService.scanSharedFolders(modelContext: modelContext)
            if count > 0 {
                showToast("已从共享目录自动导入 \(count) 本电子书")
            }
        }
    }

    private var tabContentHost: some View {
        ZStack {
            if visitedTabs.contains(AppMainTab.bookshelf.rawValue) {
                tabSlot(tag: AppMainTab.bookshelf.rawValue) {
                    BookshelfView(toastMessage: $toastMessage)
                }
            }
            if visitedTabs.contains(AppMainTab.library.rawValue) {
                tabSlot(tag: AppMainTab.library.rawValue) {
                    OnlineLibraryView(
                        toastMessage: $toastMessage,
                        isActiveTab: selectedTab == AppMainTab.library.rawValue
                    )
                }
            }
            if visitedTabs.contains(AppMainTab.chat.rawValue) {
                tabSlot(tag: AppMainTab.chat.rawValue) {
                    AgentChatView(
                        toastMessage: $toastMessage,
                        isActiveTab: selectedTab == AppMainTab.chat.rawValue
                    )
                }
            }
            if visitedTabs.contains(AppMainTab.quickNotes.rawValue) {
                tabSlot(tag: AppMainTab.quickNotes.rawValue) {
                    QuickNotesView(toastMessage: $toastMessage)
                }
            }
            if visitedTabs.contains(AppMainTab.notes.rawValue) {
                tabSlot(tag: AppMainTab.notes.rawValue) {
                    AllNotesView()
                }
            }
            if visitedTabs.contains(AppMainTab.metaphysics.rawValue) {
                tabSlot(tag: AppMainTab.metaphysics.rawValue) {
                    MetaphysicsHomeView(toastMessage: $toastMessage, showsNavigationStack: true)
                }
            }
            if visitedTabs.contains(AppMainTab.profile.rawValue) {
                tabSlot(tag: AppMainTab.profile.rawValue) {
                    ProfileSettingsView(toastMessage: $toastMessage)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func tabSlot<Content: View>(tag: Int, @ViewBuilder content: () -> Content) -> some View {
        let isActive = selectedTab == tag
        return content()
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .opacity(isActive ? 1 : 0)
            .allowsHitTesting(isActive)
            .accessibilityHidden(!isActive)
            .zIndex(isActive ? 1 : 0)
    }

    private func dismissKeyboard() {
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    @MainActor
    private func handleExternalFile(_ url: URL) async {
        if url.pathExtension.lowercased() == "json" {
            do {
                let summary = try BackupService.restoreBackup(from: url, modelContext: modelContext)
                selectedTab = AppMainTab.profile.rawValue
                showToast(summary.summaryText)
            } catch {
                showToast("恢复备份失败：\(error.localizedDescription)")
            }
            return
        }

        do {
            let result = try await BookImportService.importBook(from: url, modelContext: modelContext)
            selectedTab = AppMainTab.bookshelf.rawValue
            switch result {
            case .imported(let book, let restoredNote):
                if let restoredNote {
                    showToast("已导入《\(book.title)》（\(restoredNote)）")
                } else {
                    showToast("已导入《\(book.title)》")
                }
            case .duplicate(let book):
                showToast("《\(book.title)》已在书架中")
            }
        } catch {
            showToast("导入失败：\(error.localizedDescription)")
        }
    }

    private func showToast(_ text: String) {
        toastMessage = text
        Task {
            try? await Task.sleep(for: .seconds(3.0))
            if toastMessage == text {
                toastMessage = nil
            }
        }
    }
}

private struct WeReadBottomTabBar: View {
    let tabs: [AppMainTab]
    @Binding var selectedTab: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var selectedIcon

    var body: some View {
        HStack(spacing: 0) {
            ForEach(tabs) { tab in
                let isSelected = selectedTab == tab.rawValue
                Button {
                    if selectedTab != tab.rawValue {
                        UISelectionFeedbackGenerator().selectionChanged()
                        selectedTab = tab.rawValue
                    }
                } label: {
                    VStack(spacing: 3) {
                        Image(systemName: tab.symbolName(selected: isSelected))
                            .font(.system(size: 18, weight: isSelected ? .semibold : .regular))
                            .symbolVariant(isSelected ? .fill : .none)
                            .frame(width: 42, height: 28)
                            .background {
                                if isSelected {
                                    Capsule().fill(WeReadColors.accent.opacity(0.16))
                                        .matchedGeometryEffect(id: "activeTab", in: selectedIcon)
                                }
                            }

                        Text(tab.title)
                            .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                            .lineLimit(1)
                    }
                    .foregroundStyle(isSelected ? WeReadColors.accent : WeReadColors.mutedText)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 7)
                    .padding(.bottom, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(tab.title)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
        .animation(reduceMotion ? nil : .snappy(duration: 0.24), value: selectedTab)
        .padding(.horizontal, 4)
        .background(
            WeReadColors.tabBarBackground
                .ignoresSafeArea(edges: .bottom)
        )
        .overlay(alignment: .top) {
            Rectangle()
                .fill(WeReadColors.hairline)
                .frame(height: 0.5)
        }
    }
}

private struct WeReadSidebarRail: View {
    let tabs: [AppMainTab]
    @Binding var selectedTab: Int
    @Binding var isCollapsed: Bool
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: isCollapsed ? .center : .leading, spacing: 14) {
            // Brand header + collapse toggle
            HStack(spacing: 10) {
                if !isCollapsed {
                    ZStack {
                        RoundedRectangle(cornerRadius: 9, style: .continuous)
                            .fill(WeReadColors.accent.opacity(0.14))
                            .frame(width: 30, height: 30)
                        Image(systemName: "book.pages.fill")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(WeReadColors.accent)
                    }

                    VStack(alignment: .leading, spacing: 1) {
                        Text("轻阅")
                            .font(EasyLibTypography.displaySmall)
                            .foregroundStyle(WeReadColors.ink)
                        Text("EasyLib")
                            .font(.system(size: 10.5, weight: .medium))
                            .foregroundStyle(WeReadColors.mutedText)
                    }

                    Spacer(minLength: 4)
                }

                Button {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.86)) {
                        isCollapsed.toggle()
                    }
                } label: {
                    Image(systemName: isCollapsed ? "sidebar.leading" : "sidebar.left")
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 44)
                        .background(
                            WeReadColors.surfaceSoft,
                            in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isCollapsed ? "展开侧边栏" : "收起侧边栏")
            }
            .padding(.horizontal, isCollapsed ? 0 : 12)
            .padding(.top, 12)

            // Navigation items
            ScrollView {
                VStack(spacing: 6) {
                    ForEach(tabs) { tab in
                        let isSelected = selectedTab == tab.rawValue
                        Button {
                            if selectedTab != tab.rawValue {
                                UISelectionFeedbackGenerator().selectionChanged()
                                selectedTab = tab.rawValue
                            }
                        } label: {
                            Group {
                                if isCollapsed {
                                    VStack(spacing: 4) {
                                        Image(systemName: tab.symbolName(selected: isSelected))
                                            .font(.system(size: 18, weight: isSelected ? .semibold : .regular))
                                            .symbolVariant(isSelected ? .fill : .none)
                                            .frame(height: 22)
                                        Text(tab.title)
                                            .font(.system(size: 10.5, weight: isSelected ? .semibold : .medium))
                                            .lineLimit(1)
                                    }
                                    .frame(width: 54, height: 50)
                                } else {
                                    HStack(spacing: 12) {
                                        Image(systemName: tab.symbolName(selected: isSelected))
                                            .font(.system(size: 16.5, weight: isSelected ? .semibold : .regular))
                                            .symbolVariant(isSelected ? .fill : .none)
                                            .frame(width: 24)
                                        Text(tab.title)
                                            .font(.system(size: 15, weight: isSelected ? .semibold : .medium))
                                            .lineLimit(1)
                                        Spacer(minLength: 0)
                                    }
                                    .padding(.horizontal, 12)
                                    .padding(.vertical, 10)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                }
                            }
                            .foregroundStyle(isSelected ? WeReadColors.accent : WeReadColors.mutedText)
                            .background(
                                isSelected
                                    ? WeReadColors.secondaryCardBackground
                                    : Color.clear,
                                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
                            )
                            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(tab.title)
                        .accessibilityAddTraits(isSelected ? .isSelected : [])
                    }
                }
                .padding(.horizontal, isCollapsed ? 0 : 10)
            }
            .scrollBounceBehavior(.basedOnSize)

            Spacer(minLength: 0)
        }
        .frame(
            width: isCollapsed
                ? WeReadAdaptiveLayout.sidebarCollapsedWidth
                : WeReadAdaptiveLayout.sidebarExpandedWidth
        )
        .frame(maxHeight: .infinity)
        .background(
            WeReadColors.tabBarBackground
                .ignoresSafeArea()
        )
    }
}
