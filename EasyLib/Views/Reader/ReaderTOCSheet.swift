import SwiftUI

enum ReaderPanelTab: String, CaseIterable, Identifiable {
    case toc = "目录"
    case notes = "笔记"
    case bookmarks = "书签"

    var id: String { rawValue }
}

struct ReaderTOCSheet: View {
    let book: Book
    let tocItems: [TOCItem]
    let currentChapterIndex: Int
    @State var selectedTab: ReaderPanelTab

    let onSelectTOC: (TOCItem) -> Void
    let onSelectHighlight: (Highlight) -> Void
    let onDeleteHighlight: (Highlight) -> Void
    let onSelectBookmark: (Bookmark) -> Void
    let onDeleteBookmark: (Bookmark) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var tocSearchText = ""
    @State private var isReversedOrder = false

    private var displayedTOCItems: [TOCItem] {
        let base = tocSearchText.isEmpty
            ? tocItems
            : tocItems.filter { $0.title.localizedCaseInsensitiveContains(tocSearchText) }
        return isReversedOrder ? base.reversed() : base
    }

    private var sortedHighlights: [Highlight] {
        book.highlights.sorted { lhs, rhs in
            if lhs.chapterIndex != rhs.chapterIndex {
                return lhs.chapterIndex < rhs.chapterIndex
            }
            return lhs.createdAt > rhs.createdAt
        }
    }

    private var sortedBookmarks: [Bookmark] {
        book.bookmarks.sorted { $0.createdAt > $1.createdAt }
    }

    var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("面板", selection: $selectedTab) {
                    ForEach(ReaderPanelTab.allCases) { tab in
                        Text(tabTitle(tab)).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal, 16)
                .padding(.vertical, 10)

                Divider()

                switch selectedTab {
                case .toc:
                    tocListView
                case .notes:
                    notesListView
                case .bookmarks:
                    bookmarksListView
                }
            }
            .navigationTitle(book.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("关闭") { dismiss() }
                }
            }
        }
    }

    private func tabTitle(_ tab: ReaderPanelTab) -> String {
        switch tab {
        case .toc:
            return "目录 (\(tocItems.count))"
        case .notes:
            return "笔记 (\(book.highlights.count))"
        case .bookmarks:
            return "书签 (\(book.bookmarks.count))"
        }
    }

    private var tocListView: some View {
        ScrollViewReader { proxy in
            VStack(spacing: 0) {
                // Search & order bar for long novels
                HStack(spacing: 10) {
                    HStack(spacing: 6) {
                        Image(systemName: "magnifyingglass")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        TextField("搜索章节标题...", text: $tocSearchText)
                            .font(.subheadline)
                            .textInputAutocapitalization(.never)
                        if !tocSearchText.isEmpty {
                            Button {
                                tocSearchText = ""
                            } label: {
                                Image(systemName: "xmark.circle.fill")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 7)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))

                    Button {
                        withAnimation(.easeInOut(duration: 0.2)) {
                            isReversedOrder.toggle()
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                            .font(.subheadline)
                            .foregroundStyle(isReversedOrder ? Color("AccentColor") : .secondary)
                            .frame(width: 34, height: 34)
                            .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
                    }
                    .accessibilityLabel("切换目录正序或倒序")

                    Button {
                        withAnimation {
                            proxy.scrollTo(currentChapterIndex, anchor: .center)
                        }
                    } label: {
                        Image(systemName: "location.fill")
                            .font(.caption)
                            .foregroundStyle(Color("AccentColor"))
                            .frame(width: 34, height: 34)
                            .background(Color("AccentColor").opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
                    }
                    .accessibilityLabel("定位到当前章节")
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 8)

                Divider()

                List(displayedTOCItems) { item in
                    let isCurrent = item.chapterIndex == currentChapterIndex
                    Button {
                        onSelectTOC(item)
                        dismiss()
                    } label: {
                        HStack {
                            Text(item.title)
                                .font(.subheadline.weight(isCurrent ? .semibold : .regular))
                                .foregroundStyle(isCurrent ? Color("AccentColor") : .primary)
                                .padding(.leading, CGFloat(min(item.level, 3)) * 16)
                                .lineLimit(2)
                            Spacer()
                            if isCurrent {
                                Text("当前")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(Color("AccentColor"))
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Color("AccentColor").opacity(0.12), in: Capsule())
                            }
                        }
                        .padding(.vertical, 2)
                    }
                    .id(item.chapterIndex)
                }
                .listStyle(.plain)
                .onAppear {
                    proxy.scrollTo(currentChapterIndex, anchor: .center)
                }
            }
        }
    }

    private var notesListView: some View {
        Group {
            if sortedHighlights.isEmpty {
                ContentUnavailableView(
                    "还没有划线与想法",
                    systemImage: "highlighter",
                    description: Text("在阅读页长按选中文字，即可划线或写下你的想法")
                )
            } else {
                List {
                    ForEach(sortedHighlights) { highlight in
                        Button {
                            onSelectHighlight(highlight)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                HStack(alignment: .top, spacing: 10) {
                                    RoundedRectangle(cornerRadius: 2)
                                        .fill(highlight.color.swiftUIColor)
                                        .frame(width: 3.5)

                                    Text(highlight.selectedText)
                                        .font(.subheadline)
                                        .foregroundStyle(.primary)
                                        .lineLimit(4)
                                }

                                if highlight.hasNote {
                                    HStack(alignment: .top, spacing: 6) {
                                        Image(systemName: "quote.bubble.fill")
                                            .font(.caption)
                                            .foregroundStyle(Color("AccentColor"))
                                            .padding(.top, 2)
                                        Text(highlight.note)
                                            .font(.footnote)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(3)
                                    }
                                    .padding(8)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 8))
                                }

                                HStack {
                                    Text(highlight.chapterTitle)
                                    Spacer()
                                    Text(highlight.createdAt, format: .dateTime.month().day().hour().minute())
                                }
                                .font(.caption2)
                                .foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                onDeleteHighlight(highlight)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
    }

    private var bookmarksListView: some View {
        Group {
            if sortedBookmarks.isEmpty {
                ContentUnavailableView(
                    "还没有添加书签",
                    systemImage: "bookmark",
                    description: Text("在阅读页向下拉动即可快速添加或删除书签，也可以点右上角书签按钮")
                )
            } else {
                List {
                    ForEach(sortedBookmarks) { bookmark in
                        Button {
                            onSelectBookmark(bookmark)
                            dismiss()
                        } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack {
                                    Text(bookmark.chapterTitle)
                                        .font(.subheadline.weight(.medium))
                                        .foregroundStyle(.primary)
                                        .lineLimit(1)
                                    Spacer()
                                    Text(bookmark.progressText)
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(Color("AccentColor"))
                                }

                                if !bookmark.excerpt.isEmpty {
                                    Text(bookmark.excerpt)
                                        .font(.footnote)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }

                                Text(bookmark.createdAt, format: .dateTime.year().month().day().hour().minute())
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                            }
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(.plain)
                        .swipeActions(edge: .trailing) {
                            Button(role: .destructive) {
                                onDeleteBookmark(bookmark)
                            } label: {
                                Label("删除", systemImage: "trash")
                            }
                        }
                    }
                }
                .listStyle(.plain)
            }
        }
    }
}
