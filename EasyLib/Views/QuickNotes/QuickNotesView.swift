import SwiftData
import SwiftUI
import UIKit

struct QuickNotesView: View {
    @Binding var toastMessage: String?

    @Environment(\.modelContext) private var modelContext
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @Query(sort: \QuickNote.createdAt, order: .reverse) private var notes: [QuickNote]

    private var isRegularWidth: Bool {
        horizontalSizeClass == .regular
    }

    private var horizontalPadding: CGFloat {
        WeReadAdaptiveLayout.horizontalPadding(isRegular: isRegularWidth)
    }

    @State private var searchText = ""
    @FocusState private var isSearchFocused: Bool
    @State private var filterMode: QuickNoteFilter = .all
    @State private var selectedTagFilter: String?

    // Quick composer bar state
    @State private var draftText = ""
    @State private var draftKind: QuickNoteKind = .idea
    @State private var draftUsedVoice = false
    @FocusState private var isComposerFocused: Bool

    // Speech recognizer for bottom quick bar
    @State private var speech = SpeechRecognizerService()

    // Keyboard visibility state
    @State private var isKeyboardVisible = false

    private var isAnyKeyboardActive: Bool {
        isSearchFocused || isComposerFocused || isKeyboardVisible
    }

    // Editor sheet state
    @State private var editingNote: QuickNote?
    @State private var showNewNoteSheet = false

    enum QuickNoteFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case ideas = "灵感"
        case todo = "待办"
        case completed = "已完成"

        var id: String { rawValue }
    }

    private var ideasCount: Int {
        notes.filter { $0.kind == .idea }.count
    }

    private var pendingTasksCount: Int {
        notes.filter { $0.kind == .task && !$0.isCompleted }.count
    }

    private var completedTasksCount: Int {
        notes.filter { $0.kind == .task && $0.isCompleted }.count
    }

    private var allExistingTags: [String] {
        var seen = Set<String>()
        var tags: [String] = []
        for note in notes {
            for tag in note.allTags {
                let key = tag.lowercased()
                if seen.insert(key).inserted {
                    tags.append(tag)
                }
            }
        }
        return tags
    }

    private var filteredNotes: [QuickNote] {
        let matched = notes.filter { note in
            switch filterMode {
            case .all:
                break
            case .ideas:
                if note.kind != .idea { return false }
            case .todo:
                if !(note.kind == .task && !note.isCompleted) { return false }
            case .completed:
                if !(note.kind == .task && note.isCompleted) { return false }
            }

            if let tagFilter = selectedTagFilter {
                let hasTag = note.allTags.contains { $0.caseInsensitiveCompare(tagFilter) == .orderedSame }
                if !hasTag { return false }
            }

            if !searchText.isEmpty {
                let q = searchText.lowercased()
                let inContent = note.content.lowercased().contains(q)
                let inTags = note.allTags.contains { $0.lowercased().contains(q) }
                if !inContent && !inTags { return false }
            }
            return true
        }

        return matched.sorted { lhs, rhs in
            if lhs.isPinned != rhs.isPinned {
                return lhs.isPinned && !rhs.isPinned
            }
            return lhs.createdAt > rhs.createdAt
        }
    }

    private var pinnedNotes: [QuickNote] {
        filteredNotes.filter(\.isPinned)
    }

    private var regularNotes: [QuickNote] {
        filteredNotes.filter { !$0.isPinned }
    }

    private var markdownExportText: String {
        QuickNote.exportMarkdown(from: filteredNotes)
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                quickNotesHeader
                    .weReadReadableWidth(maxWidth: 1080)

                if notes.isEmpty {
                    emptyStateView
                } else {
                    filterBar
                        .weReadReadableWidth(maxWidth: 1080)
                    activeTagBar
                        .weReadReadableWidth(maxWidth: 1080)

                    if filteredNotes.isEmpty {
                        ContentUnavailableView.search(text: searchText.isEmpty ? (selectedTagFilter ?? filterMode.rawValue) : searchText)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .contentShape(Rectangle())
                            .onTapGesture {
                                if isAnyKeyboardActive {
                                    dismissKeyboard()
                                }
                            }
                    } else if isRegularWidth {
                        notesGrid
                    } else {
                        notesList
                    }
                }
            }
            .background(WeReadColors.pageBackground)
            .toolbar(.hidden, for: .navigationBar)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                quickComposerBar
                    .weReadReadableWidth(maxWidth: 860)
                    .background(WeReadColors.pageBackground.opacity(0.001))
            }
            .sheet(isPresented: $showNewNoteSheet) {
                QuickNoteEditorSheet(
                    existingNote: nil,
                    initialKind: draftKind,
                    suggestedTags: allExistingTags,
                    onSave: { content, kind, isCompleted, isPinned, tags, inputMethod in
                        let newNote = QuickNote(
                            content: content,
                            kind: kind,
                            isCompleted: isCompleted,
                            isPinned: isPinned,
                            tags: tags,
                            inputMethod: inputMethod
                        )
                        modelContext.insert(newNote)
                        try? modelContext.save()
                        showToast(kind == .task ? "已添加任务" : "已保存灵感")
                    },
                    onDelete: nil
                )
            }
            .sheet(item: $editingNote) { note in
                QuickNoteEditorSheet(
                    existingNote: note,
                    initialKind: note.kind,
                    suggestedTags: allExistingTags,
                    onSave: { content, kind, isCompleted, isPinned, tags, inputMethod in
                        note.content = content
                        note.kind = kind
                        if kind == .task {
                            note.isCompleted = isCompleted
                            note.completedAt = isCompleted ? (note.completedAt ?? Date()) : nil
                        }
                        note.isPinned = isPinned
                        note.manualTags = tags
                        if inputMethod == .voice {
                            note.inputMethod = .voice
                        }
                        note.updatedAt = Date()
                        try? modelContext.save()
                    },
                    onDelete: {
                        modelContext.delete(note)
                        try? modelContext.save()
                        showToast("已删除速记")
                    }
                )
            }
            .onDisappear {
                speech.stopRecording()
                dismissKeyboard()
            }
            .onChange(of: scenePhase) { _, newPhase in
                if newPhase != .active {
                    speech.stopRecording()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { _ in
                isKeyboardVisible = true
            }
            .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillHideNotification)) { _ in
                isKeyboardVisible = false
            }
            .onChange(of: isSearchFocused) { _, focused in
                if focused {
                    isComposerFocused = false
                }
            }
            .onChange(of: isComposerFocused) { _, focused in
                if focused {
                    isSearchFocused = false
                }
            }
        }
    }

    // MARK: - Top Search & Editorial Header

    private var quickNotesHeader: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass")
                        .font(.system(size: 14.5, weight: .medium))
                        .foregroundStyle(.secondary.opacity(0.85))

                    TextField("搜索灵感、任务或 #标签", text: $searchText)
                        .font(.system(size: 15))
                        .focused($isSearchFocused)
                        .submitLabel(.search)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .onSubmit {
                            dismissKeyboard()
                        }

                    if !searchText.isEmpty {
                        Button {
                            searchText = ""
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 15))
                                .foregroundStyle(.tertiary)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("清空搜索")
                    }
                }
                .padding(.horizontal, 14)
                .frame(height: 40)
                .background(WeReadColors.searchPillBackground, in: Capsule())
                .overlay(
                    Capsule()
                        .strokeBorder(WeReadColors.cardBorder(for: colorScheme), lineWidth: 0.75)
                )

                if isSearchFocused || !searchText.isEmpty {
                    Button("取消") {
                        searchText = ""
                        dismissKeyboard()
                    }
                    .buttonStyle(.plain)
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(WeReadColors.accent)
                    .transition(.move(edge: .trailing).combined(with: .opacity))
                }
            }
            .animation(.easeOut(duration: 0.18), value: isSearchFocused || !searchText.isEmpty)
            .padding(.horizontal, horizontalPadding)
            .padding(.top, 8)
            .padding(.bottom, 12)

            HStack(alignment: .center, spacing: 14) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("速记")
                        .font(EasyLibTypography.editorialHeading(size: 23, weight: .medium))
                        .foregroundStyle(WeReadColors.ink)

                    if !notes.isEmpty {
                        Text("\(notes.count) 条")
                            .font(.system(size: 12, weight: .medium).monospacedDigit())
                            .foregroundStyle(WeReadColors.mutedSoftText)
                    }
                }

                Spacer(minLength: 8)

                if !filteredNotes.isEmpty {
                    ShareLink(item: markdownExportText, subject: Text("轻阅速记导出")) {
                        HStack(spacing: 4) {
                            Image(systemName: "square.and.arrow.up")
                                .font(.system(size: 14, weight: .regular))
                            Text("导出")
                                .font(.system(size: 14.5, weight: .regular))
                        }
                        .foregroundStyle(WeReadColors.ink.opacity(0.82))
                        .padding(.vertical, 4)
                        .contentShape(Rectangle())
                    }
                    .accessibilityLabel("导出 Markdown")
                }

                Button {
                    if speech.isRecording {
                        speech.stopRecording()
                    }
                    dismissKeyboard()
                    showNewNoteSheet = true
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "plus.circle")
                            .font(.system(size: 15, weight: .regular))
                        Text("新建")
                            .font(.system(size: 14.5, weight: .regular))
                    }
                    .foregroundStyle(WeReadColors.accent)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("新建速记")
            }
            .padding(.horizontal, horizontalPadding)
            .padding(.bottom, notes.isEmpty ? 6 : 4)
        }
    }

    // MARK: - Subviews

    private var emptyStateView: some View {
        VStack(spacing: 18) {
            Spacer()

            ZStack {
                Circle()
                    .fill(WeReadColors.accent.opacity(0.12))
                    .frame(width: 78, height: 78)
                Image(systemName: "waveform.and.mic")
                    .font(.system(size: 32, weight: .medium))
                    .foregroundStyle(WeReadColors.accent)
            }

            VStack(spacing: 6) {
                Text("随时记下灵感与任务")
                    .font(EasyLibTypography.displayMedium)
                    .foregroundStyle(WeReadColors.ink)

                Text("在下方输入栏打字，或轻点麦克风直接语音速记。\n支持用 #标签 归类，纯本地保存。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 36)
            }

            HStack(spacing: 12) {
                Button {
                    draftKind = .idea
                    isComposerFocused = true
                } label: {
                    Label("记一条灵感", systemImage: "lightbulb.fill")
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                }
                .buttonStyle(.bordered)
                .tint(WeReadColors.warmAmber)

                Button {
                    draftKind = .task
                    Task {
                        await toggleVoiceRecording()
                    }
                } label: {
                    Label("语音记任务", systemImage: "mic.fill")
                        .font(.subheadline.weight(.medium))
                        .padding(.horizontal, 14)
                        .padding(.vertical, 9)
                }
                .buttonStyle(.borderedProminent)
            }
            .padding(.top, 4)

            Spacer()
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .contentShape(Rectangle())
        .onTapGesture {
            if isAnyKeyboardActive {
                dismissKeyboard()
            }
        }
    }

    private func count(for mode: QuickNoteFilter) -> Int {
        switch mode {
        case .all: return notes.count
        case .ideas: return ideasCount
        case .todo: return pendingTasksCount
        case .completed: return completedTasksCount
        }
    }

    private func chipTint(for mode: QuickNoteFilter) -> Color {
        switch mode {
        case .all: return WeReadColors.accent
        case .ideas: return QuickNoteKind.idea.tintColor
        case .todo: return QuickNoteKind.task.tintColor
        case .completed: return WeReadColors.freshGreen
        }
    }

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(QuickNoteFilter.allCases) { mode in
                    WeReadFilterChip(
                        title: "\(mode.rawValue) \(count(for: mode))",
                        tint: chipTint(for: mode),
                        isSelected: filterMode == mode
                    ) {
                        if isAnyKeyboardActive {
                            dismissKeyboard()
                        }
                        withAnimation(.easeInOut(duration: 0.16)) {
                            filterMode = mode
                        }
                    }
                }
            }
            .padding(.horizontal, WeReadAdaptiveLayout.horizontalPadding(isRegular: isRegularWidth))
            .padding(.vertical, 8)
        }
    }

    @ViewBuilder
    private var activeTagBar: some View {
        if let activeTag = selectedTagFilter {
            HStack(spacing: 8) {
                Label("标签筛选：#\(activeTag)", systemImage: "tag.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(WeReadColors.accent)
                Spacer()
                Button("清除") {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        selectedTagFilter = nil
                    }
                }
                .font(.caption.weight(.semibold))
            }
            .padding(.horizontal, WeReadAdaptiveLayout.horizontalPadding(isRegular: isRegularWidth))
            .padding(.bottom, 6)
        }
    }

    private var notesGrid: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 18) {
                if !pinnedNotes.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        Label("置顶", systemImage: "pin.fill")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        LazyVGrid(
                            columns: WeReadAdaptiveLayout.cardGridColumns(minWidth: 330, spacing: 12),
                            spacing: 12
                        ) {
                            ForEach(pinnedNotes) { note in
                                quickNoteGridCard(note)
                            }
                        }
                    }
                }

                if !regularNotes.isEmpty {
                    VStack(alignment: .leading, spacing: 10) {
                        if !pinnedNotes.isEmpty {
                            Text("最近记录")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                        }

                        LazyVGrid(
                            columns: WeReadAdaptiveLayout.cardGridColumns(minWidth: 330, spacing: 12),
                            spacing: 12
                        ) {
                            ForEach(regularNotes) { note in
                                quickNoteGridCard(note)
                            }
                        }
                    }
                }
            }
            .padding(.horizontal, WeReadAdaptiveLayout.horizontalPadding(isRegular: true))
            .padding(.top, 8)
            .padding(.bottom, 24)
            .weReadReadableWidth(maxWidth: 1080)
        }
        .scrollDismissesKeyboard(.immediately)
        .simultaneousGesture(
            TapGesture().onEnded {
                if isAnyKeyboardActive {
                    dismissKeyboard()
                }
            }
        )
    }

    private func quickNoteGridCard(_ note: QuickNote) -> some View {
        noteRow(note)
            .weReadCard(cornerRadius: 15, padding: 13)
            .contextMenu {
                Button {
                    note.isPinned.toggle()
                    note.updatedAt = Date()
                    try? modelContext.save()
                } label: {
                    Label(note.isPinned ? "取消置顶" : "置顶", systemImage: note.isPinned ? "pin.slash" : "pin")
                }

                Button {
                    note.kind = (note.kind == .idea) ? .task : .idea
                    note.updatedAt = Date()
                    try? modelContext.save()
                    showToast(note.kind == .task ? "已转为个人任务" : "已转为日常灵感")
                } label: {
                    Label(
                        note.kind == .idea ? "转任务" : "转灵感",
                        systemImage: note.kind == .idea ? "checklist" : "lightbulb"
                    )
                }

                Divider()

                Button(role: .destructive) {
                    modelContext.delete(note)
                    try? modelContext.save()
                } label: {
                    Label("删除", systemImage: "trash")
                }
            }
    }

    private var notesList: some View {
        List {
            if !pinnedNotes.isEmpty {
                Section {
                    ForEach(pinnedNotes) { note in
                        noteRow(note)
                            .weReadCard(cornerRadius: 15, padding: 13)
                            .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                } header: {
                    Label("置顶", systemImage: "pin.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                        .textCase(nil)
                }
            }

            if !regularNotes.isEmpty {
                Section {
                    ForEach(regularNotes) { note in
                        noteRow(note)
                            .weReadCard(cornerRadius: 15, padding: 13)
                            .listRowInsets(EdgeInsets(top: 5, leading: 16, bottom: 5, trailing: 16))
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    }
                } header: {
                    if !pinnedNotes.isEmpty {
                        Text("最近记录")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .textCase(nil)
                    }
                }
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .contentMargins(.top, 0, for: .scrollContent)
        .scrollDismissesKeyboard(.immediately)
        .simultaneousGesture(
            TapGesture().onEnded {
                if isAnyKeyboardActive {
                    dismissKeyboard()
                }
            }
        )
    }

    private func noteRow(_ note: QuickNote) -> some View {
        HStack(alignment: .top, spacing: 12) {
            if note.kind == .task {
                Button {
                    toggleComplete(note)
                } label: {
                    Image(systemName: note.isCompleted ? "checkmark.circle.fill" : "circle")
                        .font(.system(size: 21, weight: .medium))
                        .foregroundStyle(note.isCompleted ? WeReadColors.freshGreen : WeReadColors.accent)
                        .padding(.top, 1)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(note.isCompleted ? "标记为未完成" : "标记为已完成")
            } else {
                RoundedRectangle(cornerRadius: 2)
                    .fill(QuickNoteKind.idea.tintColor)
                    .frame(width: 3.5)
                    .padding(.vertical, 2)
            }

            VStack(alignment: .leading, spacing: 7) {
                if QuickNoteRichContentHelper.containsRichMarkdown(note.content) {
                    ChatMarkdownView(
                        text: note.content,
                        isStreaming: false,
                        baseFontSize: 13.5
                    )
                    .opacity(note.isCompleted ? 0.6 : 1.0)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .frame(maxHeight: 220, alignment: .top)
                    .clipped()
                    .allowsHitTesting(false)
                } else {
                    Text(note.content)
                        .font(.subheadline)
                        .foregroundStyle(note.isCompleted ? .secondary : .primary)
                        .strikethrough(note.isCompleted, color: .secondary)
                        .lineSpacing(3)
                        .lineLimit(6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                }

                if !note.allTags.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(note.allTags, id: \.self) { tag in
                                Button {
                                    withAnimation(.easeInOut(duration: 0.2)) {
                                        selectedTagFilter = (selectedTagFilter == tag) ? nil : tag
                                    }
                                } label: {
                                    Text("#\(tag)")
                                        .font(.caption2.weight(.medium))
                                        .foregroundStyle(
                                            selectedTagFilter == tag ? .white : WeReadColors.accent
                                        )
                                        .padding(.horizontal, 8)
                                        .padding(.vertical, 3)
                                        .background(
                                            selectedTagFilter == tag
                                                ? WeReadColors.accent
                                                : WeReadColors.accent.opacity(0.10),
                                            in: Capsule()
                                        )
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }

                HStack(spacing: 8) {
                    Label(note.kind.displayName, systemImage: note.kind.systemImage)
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(note.kind.tintColor.opacity(note.isCompleted ? 0.6 : 0.9))

                    if note.inputMethod == .voice {
                        Label("语音", systemImage: "waveform")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }

                    if note.isPinned {
                        Image(systemName: "pin.fill")
                            .font(.caption2)
                            .foregroundStyle(WeReadColors.warmAmber)
                    }

                    Spacer()

                    Text(note.createdAt, format: .dateTime.month().day().hour().minute())
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                }
            }
        }
        .padding(.vertical, 4)
        .contentShape(Rectangle())
        .onTapGesture {
            if speech.isRecording {
                speech.stopRecording()
            }
            dismissKeyboard()
            editingNote = note
        }
        .swipeActions(edge: .leading, allowsFullSwipe: false) {
            Button {
                note.isPinned.toggle()
                note.updatedAt = Date()
                try? modelContext.save()
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
            } label: {
                Label(note.isPinned ? "取消置顶" : "置顶", systemImage: note.isPinned ? "pin.slash" : "pin")
            }
            .tint(WeReadColors.warmAmber)

            Button {
                note.kind = (note.kind == .idea) ? .task : .idea
                note.updatedAt = Date()
                try? modelContext.save()
                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                showToast(note.kind == .task ? "已转为个人任务" : "已转为日常灵感")
            } label: {
                Label(
                    note.kind == .idea ? "转任务" : "转灵感",
                    systemImage: note.kind == .idea ? "checklist" : "lightbulb"
                )
            }
            .tint(WeReadColors.accent)
        }
        .swipeActions(edge: .trailing) {
            Button(role: .destructive) {
                modelContext.delete(note)
                try? modelContext.save()
            } label: {
                Label("删除", systemImage: "trash")
            }
        }
    }

    // MARK: - Bottom Quick Composer Bar (Text + Live Voice)

    private var quickComposerBar: some View {
        VStack(spacing: 8) {
            if let errorMsg = speech.errorMessage {
                HStack(spacing: 8) {
                    Image(systemName: "exclamationmark.triangle.fill")
                        .font(.caption)
                        .foregroundStyle(WeReadColors.warmAmber)
                    Text(errorMsg)
                        .font(.caption)
                        .foregroundStyle(.primary)
                        .lineLimit(2)
                    Spacer()
                    if speech.permissionDenied, let settingsURL = URL(string: UIApplication.openSettingsURLString) {
                        Button("去设置") {
                            UIApplication.shared.open(settingsURL)
                        }
                        .font(.caption.weight(.semibold))
                    }
                    Button {
                        speech.clearError()
                    } label: {
                        Image(systemName: "xmark")
                            .font(.caption2.weight(.bold))
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(WeReadColors.warmAmber.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                .padding(.horizontal, 12)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if speech.isRecording {
                liveVoiceBanner
                    .padding(.horizontal, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            HStack(alignment: .bottom, spacing: 8) {
                // Quick kind toggle button (Idea <-> Task)
                Button {
                    withAnimation(.spring(duration: 0.2)) {
                        draftKind = (draftKind == .idea) ? .task : .idea
                    }
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: draftKind.systemImage)
                            .font(.caption.weight(.semibold))
                        Text(draftKind.displayName)
                            .font(.caption.weight(.semibold))
                    }
                    .foregroundStyle(draftKind.tintColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 8)
                    .background(draftKind.tintColor.opacity(0.14), in: Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("切换灵感或任务类型")

                // Multi-line text input field
                TextField(
                    draftKind == .idea ? "快速记下灵感，支持 #标签..." : "快速添加个人任务...",
                    text: $draftText,
                    axis: .vertical
                )
                .font(.subheadline)
                .lineLimit(1...4)
                .focused($isComposerFocused)
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
                .background(WeReadColors.cardBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.6)
                )

                // Voice button
                Button {
                    Task {
                        await toggleVoiceRecording()
                    }
                } label: {
                    Image(systemName: speech.isRecording ? "stop.fill" : "mic.fill")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(speech.isRecording ? .white : WeReadColors.accent)
                        .frame(width: 36, height: 36)
                        .background(
                            speech.isRecording ? WeReadColors.danger : WeReadColors.accent.opacity(0.14),
                            in: Circle()
                        )
                }
                .buttonStyle(.plain)
                .accessibilityLabel(speech.isRecording ? "停止语音输入" : "开始语音输入")

                // Quick save button
                if !trimmedDraft.isEmpty {
                    Button {
                        saveQuickDraft()
                    } label: {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 16, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 36, height: 36)
                            .background(WeReadColors.accent, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .transition(.scale.combined(with: .opacity))
                    .accessibilityLabel("保存速记")
                }

                // Explicit dismiss-keyboard button when keyboard is visible
                if isAnyKeyboardActive {
                    Button {
                        dismissKeyboard()
                    } label: {
                        Image(systemName: "keyboard.chevron.compact.down")
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(WeReadColors.mutedText)
                            .frame(width: 36, height: 36)
                            .background(WeReadColors.secondaryCardBackground, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .transition(.scale.combined(with: .opacity))
                    .accessibilityLabel("收起键盘")
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
        .padding(.top, 4)
        .background(.ultraThinMaterial)
        .overlay(alignment: .top) {
            Divider()
        }
        .animation(.easeInOut(duration: 0.2), value: speech.isRecording)
        .animation(.easeInOut(duration: 0.2), value: trimmedDraft.isEmpty)
        .animation(.easeInOut(duration: 0.2), value: speech.errorMessage)
        .animation(.easeInOut(duration: 0.18), value: isAnyKeyboardActive)
    }

    private var liveVoiceBanner: some View {
        HStack(spacing: 10) {
            Circle()
                .fill(WeReadColors.danger)
                .frame(width: 8, height: 8)

            VoiceWaveformBars(level: speech.audioLevel, barColor: WeReadColors.danger)
                .frame(width: 44, height: 18)

            Text("正在聆听 · \(SpeechRecognizerService.formatDuration(speech.elapsedSeconds))")
                .font(.caption.weight(.medium).monospacedDigit())
                .foregroundStyle(.primary)

            Spacer()

            Button {
                Task {
                    let next: SpeechLanguage = (speech.language == .zhCN) ? .enUS : .zhCN
                    speech.stopRecording()
                    speech.language = next
                    await startVoiceRecording()
                }
            } label: {
                Text(speech.language.shortLabel)
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(WeReadColors.accent)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 4)
                    .background(WeReadColors.accent.opacity(0.12), in: Capsule())
            }
            .buttonStyle(.plain)

            Button("取消") {
                speech.cancelRecording()
            }
            .font(.caption.weight(.medium))
            .foregroundStyle(.secondary)

            if !trimmedDraft.isEmpty {
                Button("完成保存") {
                    speech.stopRecording()
                    saveQuickDraft()
                }
                .font(.caption.weight(.semibold))
                .foregroundStyle(.white)
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(WeReadColors.accent, in: Capsule())
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(WeReadColors.surfaceSoft, in: RoundedRectangle(cornerRadius: 12))
    }

    // MARK: - Actions

    private var trimmedDraft: String {
        draftText.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func toggleVoiceRecording() async {
        if speech.isRecording {
            speech.stopRecording()
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
        } else {
            await startVoiceRecording()
        }
    }

    private func startVoiceRecording() async {
        isSearchFocused = false
        isComposerFocused = false
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        await speech.startRecording(existingText: draftText) { updatedText in
            draftText = updatedText
            draftUsedVoice = true
        }
    }

    private func saveQuickDraft() {
        if speech.isRecording {
            speech.stopRecording()
        }
        let text = trimmedDraft
        guard !text.isEmpty else { return }

        let note = QuickNote(
            content: text,
            kind: draftKind,
            inputMethod: draftUsedVoice ? .voice : .text
        )
        modelContext.insert(note)
        try? modelContext.save()

        draftText = ""
        draftUsedVoice = false
        isComposerFocused = false
        UINotificationFeedbackGenerator().notificationOccurred(.success)
        showToast(draftKind == .task ? "已添加任务" : "已保存灵感")
    }

    private func toggleComplete(_ note: QuickNote) {
        withAnimation(.easeInOut(duration: 0.2)) {
            note.toggleCompleted()
            try? modelContext.save()
        }
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
    }

    private func dismissKeyboard() {
        isSearchFocused = false
        isComposerFocused = false
        UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil)
    }

    private func showToast(_ text: String) {
        toastMessage = text
        Task {
            try? await Task.sleep(for: .seconds(2.2))
            if toastMessage == text {
                toastMessage = nil
            }
        }
    }
}

struct VoiceWaveformBars: View {
    let level: Float
    var barColor: Color = WeReadColors.danger

    private let weights: [CGFloat] = [0.45, 0.85, 1.0, 0.72, 0.92, 0.55, 0.78]

    var body: some View {
        HStack(spacing: 3) {
            ForEach(Array(weights.enumerated()), id: \.offset) { index, weight in
                let boosted = max(0.18, min(1.0, CGFloat(level) * weight + (index % 2 == 0 ? 0.14 : 0.08)))
                Capsule()
                    .fill(barColor)
                    .frame(width: 3, height: max(4, 18 * boosted))
            }
        }
        .animation(.easeOut(duration: 0.1), value: level)
    }
}
