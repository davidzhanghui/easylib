import SwiftData
import SwiftUI

struct AllNotesView: View {
    @Environment(\.modelContext) private var modelContext
    @Query(sort: \Highlight.createdAt, order: .reverse) private var highlights: [Highlight]

    @State private var searchText = ""
    @State private var filterMode: NoteFilter = .all
    @State private var editingHighlight: Highlight?

    enum NoteFilter: String, CaseIterable, Identifiable {
        case all = "全部"
        case withThoughts = "有想法"
        case highlightsOnly = "纯划线"

        var id: String { rawValue }
    }

    private var filteredHighlights: [Highlight] {
        highlights.filter { hl in
            switch filterMode {
            case .all: break
            case .withThoughts:
                if !hl.hasNote { return false }
            case .highlightsOnly:
                if hl.hasNote { return false }
            }

            if !searchText.isEmpty {
                let q = searchText.lowercased()
                let bookTitle = hl.book?.title.lowercased() ?? ""
                return hl.selectedText.lowercased().contains(q)
                    || hl.note.lowercased().contains(q)
                    || bookTitle.contains(q)
            }
            return true
        }
    }

    private var groupedByBook: [(bookTitle: String, items: [Highlight])] {
        let grouped = Dictionary(grouping: filteredHighlights) { $0.book?.title ?? "未知书籍" }
        return grouped
            .map { (bookTitle: $0.key, items: $0.value) }
            .sorted {
                ($0.items.first?.createdAt ?? .distantPast) > ($1.items.first?.createdAt ?? .distantPast)
            }
    }

    private var markdownExportText: String {
        var lines: [String] = ["# 轻阅 EasyLib 读书笔记", ""]
        for group in groupedByBook {
            lines.append("## 《\(group.bookTitle)》")
            lines.append("")
            for hl in group.items {
                lines.append("> \(hl.selectedText)")
                if hl.hasNote {
                    lines.append("")
                    lines.append("**想法**：\(hl.note)")
                }
                lines.append("")
                lines.append("— *\(hl.chapterTitle)*")
                lines.append("")
                lines.append("---")
                lines.append("")
            }
        }
        return lines.joined(separator: "\n")
    }

    var body: some View {
        NavigationStack {
            Group {
                if highlights.isEmpty {
                    ContentUnavailableView(
                        "暂无划线与读书笔记",
                        systemImage: "quote.bubble",
                        description: Text("在阅读电子书时选中文字即可划线、写想法，所有笔记都会自动汇集在这里")
                    )
                } else {
                    VStack(spacing: 0) {
                        HStack(spacing: 12) {
                            summaryPill(value: "\(highlights.count)", label: "划线")
                            summaryPill(value: "\(highlights.filter(\.hasNote).count)", label: "想法")
                            summaryPill(value: "\(Set(highlights.compactMap { $0.book?.id }).count)", label: "涉及书籍")
                        }
                        .padding(.horizontal, 16)
                        .padding(.top, 8)
                        .padding(.bottom, 4)

                        Picker("筛选", selection: $filterMode) {
                            ForEach(NoteFilter.allCases) { mode in
                                Text(mode.rawValue).tag(mode)
                            }
                        }
                        .pickerStyle(.segmented)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 8)

                        if filteredHighlights.isEmpty {
                            ContentUnavailableView.search(text: searchText)
                        } else {
                            List {
                                ForEach(groupedByBook, id: \.bookTitle) { group in
                                    Section {
                                        ForEach(group.items) { hl in
                                            noteCard(hl)
                                                .contentShape(Rectangle())
                                                .onTapGesture {
                                                    editingHighlight = hl
                                                }
                                                .swipeActions(edge: .trailing) {
                                                    Button(role: .destructive) {
                                                        modelContext.delete(hl)
                                                        try? modelContext.save()
                                                    } label: {
                                                        Label("删除", systemImage: "trash")
                                                    }
                                                }
                                        }
                                    } header: {
                                        HStack {
                                            Text("《\(group.bookTitle)》")
                                                .font(.subheadline.weight(.semibold))
                                                .foregroundStyle(.primary)
                                            Spacer()
                                            Text("\(group.items.count) 条")
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                        }
                                    }
                                }
                            }
                            .listStyle(.insetGrouped)
                        }
                    }
                }
            }
            .navigationTitle("笔记")
            .searchable(text: $searchText, prompt: "搜索划线原文、想法或书名")
            .toolbar {
                if !filteredHighlights.isEmpty {
                    ToolbarItem(placement: .topBarTrailing) {
                        ShareLink(item: markdownExportText, subject: Text("轻阅读书笔记")) {
                            Label("导出笔记", systemImage: "square.and.arrow.up")
                        }
                    }
                }
            }
            .sheet(item: $editingHighlight) { hl in
                NoteEditorSheet(
                    quotedText: hl.selectedText,
                    chapterTitle: hl.chapterTitle,
                    isEditingExisting: true,
                    selectedColor: hl.color,
                    selectedStyle: hl.style,
                    noteText: hl.note,
                    onSave: { color, style, note in
                        hl.color = color
                        hl.style = style
                        hl.note = note
                        hl.updatedAt = Date()
                        try? modelContext.save()
                    },
                    onDelete: {
                        modelContext.delete(hl)
                        try? modelContext.save()
                    }
                )
                .presentationDetents([.medium, .large])
            }
        }
    }

    private func summaryPill(value: String, label: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.headline.monospacedDigit())
                .foregroundStyle(.primary)
            Text(label)
                .font(.caption2)
                .foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 10)
        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
    }

    private func noteCard(_ hl: Highlight) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .top, spacing: 10) {
                RoundedRectangle(cornerRadius: 2)
                    .fill(hl.color.swiftUIColor)
                    .frame(width: 3.5)

                Text(hl.selectedText)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .lineSpacing(3)
            }

            if hl.hasNote {
                HStack(alignment: .top, spacing: 6) {
                    Image(systemName: "lightbulb.fill")
                        .font(.caption)
                        .foregroundStyle(Color("AccentColor"))
                        .padding(.top, 2)
                    Text(hl.note)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
            }

            HStack {
                Text(hl.chapterTitle)
                    .lineLimit(1)
                Spacer()
                Text(hl.createdAt, format: .dateTime.month().day().hour().minute())
            }
            .font(.caption2)
            .foregroundStyle(.tertiary)
        }
        .padding(.vertical, 4)
    }
}
