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
                    // Quoted original passage (WeRead style vertical accent bar)
                    HStack(alignment: .top, spacing: 12) {
                        RoundedRectangle(cornerRadius: 2)
                            .fill(selectedColor.swiftUIColor)
                            .frame(width: 4)

                        VStack(alignment: .leading, spacing: 6) {
                            Text(quotedText)
                                .font(.subheadline)
                                .foregroundStyle(.primary)
                                .lineSpacing(4)

                            if !chapterTitle.isEmpty {
                                Text(chapterTitle)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))

                    // Color & Style Picker
                    VStack(alignment: .leading, spacing: 12) {
                        Text("划线样式")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

                        HStack(spacing: 14) {
                            ForEach(HighlightColor.allCases) { color in
                                Button {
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
                            }

                            Spacer()

                            Picker("样式", selection: $selectedStyle) {
                                ForEach(HighlightStyle.allCases) { style in
                                    Text(style.displayName).tag(style)
                                }
                            }
                            .pickerStyle(.segmented)
                            .frame(width: 148)
                        }
                    }
                    .padding(14)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))

                    // Thought / Comment Input
                    VStack(alignment: .leading, spacing: 8) {
                        Text("我的想法")
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(.secondary)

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
                                .frame(minHeight: 140)
                                .scrollContentBackground(.hidden)
                        }
                        .padding(10)
                        .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 12))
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
            .background(Color(.systemGroupedBackground))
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
