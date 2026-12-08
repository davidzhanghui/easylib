import SwiftUI

struct NoteEditorSheet: View {
    let quotedText: String
    let chapterTitle: String
    let isEditingExisting: Bool

    @State var selectedColor: HighlightColor
    @State var selectedStyle: HighlightStyle
    @State var noteText: String

    let onSave: (_ color: HighlightColor, _ style: HighlightStyle, _ note: String) -> Void
    let onDelete: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @FocusState private var isNoteFocused: Bool

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    // Quoted original passage (WeRead style vertical accent bar + serif quote)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(alignment: .top, spacing: 12) {
                            RoundedRectangle(cornerRadius: 2, style: .continuous)
                                .fill(selectedColor.swiftUIColor)
                                .frame(width: 4)

                            VStack(alignment: .leading, spacing: 6) {
                                Text("“")
                                    .font(.system(size: 22, weight: .bold, design: .serif))
                                    .foregroundStyle(selectedColor.swiftUIColor.opacity(0.85))
                                    .frame(height: 14)

                                Text(quotedText)
                                    .font(.system(size: 15, design: .serif))
                                    .foregroundStyle(.primary)
                                    .lineSpacing(5)

                                if !chapterTitle.isEmpty {
                                    Text("—— \(chapterTitle)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .padding(.top, 2)
                                }
                            }
                        }
                    }
                    .weReadCard(cornerRadius: 14, padding: 14)

                    // Color & Style Picker
                    VStack(alignment: .leading, spacing: 12) {
                        Text("划线样式")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        HStack(spacing: 14) {
                            ForEach(HighlightColor.allCases) { color in
                                Button {
                                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                    selectedColor = color
                                } label: {
                                    ZStack {
                                        Circle()
                                            .fill(color.swiftUIColor)
                                            .frame(width: 30, height: 30)
                                        if selectedColor == color {
                                            Image(systemName: "checkmark")
                                                .font(.caption.weight(.bold))
                                                .foregroundStyle(.white)
                                        }
                                    }
                                }
                                .buttonStyle(.plain)
                            }

                            Spacer()

                            HStack(spacing: 6) {
                                ForEach(HighlightStyle.allCases) { style in
                                    let active = selectedStyle == style
                                    Button {
                                        selectedStyle = style
                                    } label: {
                                        Text(style.displayName)
                                            .font(.caption.weight(active ? .semibold : .regular))
                                            .foregroundStyle(active ? WeReadColors.accent : .secondary)
                                            .padding(.horizontal, 10)
                                            .padding(.vertical, 6)
                                            .background(
                                                active ? WeReadColors.accent.opacity(0.13) : WeReadColors.secondaryCardBackground,
                                                in: Capsule()
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .weReadCard(cornerRadius: 14, padding: 14)

                    // Thought / Comment Input
                    VStack(alignment: .leading, spacing: 8) {
                        HStack {
                            Text("我的想法")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            Spacer()
                            if !noteText.isEmpty {
                                Text("\(noteText.count) 字")
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.tertiary)
                            }
                        }

                        ZStack(alignment: .topLeading) {
                            if noteText.isEmpty {
                                Text("记录此刻的思考、感悟或评论...")
                                    .font(.body)
                                    .foregroundStyle(.tertiary)
                                    .padding(.top, 8)
                                    .padding(.leading, 5)
                            }
                            TextEditor(text: $noteText)
                                .font(.body)
                                .focused($isNoteFocused)
                                .frame(minHeight: 150)
                                .scrollContentBackground(.hidden)
                        }
                        .weReadCard(cornerRadius: 14, padding: 10)
                    }

                    if isEditingExisting, let onDelete {
                        Button(role: .destructive) {
                            onDelete()
                            dismiss()
                        } label: {
                            Label("删除这条划线与想法", systemImage: "trash")
                                .frame(maxWidth: .infinity)
                                .padding(.vertical, 12)
                        }
                        .buttonStyle(.bordered)
                    }
                }
                .padding(16)
            }
            .background(WeReadColors.pageBackground)
            .navigationTitle(isEditingExisting ? "划线与想法" : "写想法")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消") { dismiss() }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        onSave(selectedColor, selectedStyle, noteText.trimmingCharacters(in: .whitespacesAndNewlines))
                        dismiss()
                    }
                    .fontWeight(.semibold)
                }
            }
            .onAppear {
                if !isEditingExisting {
                    isNoteFocused = true
                }
            }
        }
    }
}
