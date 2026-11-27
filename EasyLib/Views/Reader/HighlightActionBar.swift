import SwiftUI

struct HighlightActionBar: View {
    let selectedText: String
    @Binding var selectedStyle: HighlightStyle

    let onHighlight: (HighlightColor, HighlightStyle) -> Void
    let onWriteNote: () -> Void
    let onCopy: () -> Void
    let onCancel: () -> Void

    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 12) {
                // 4 WeRead-inspired highlight color buttons
                HStack(spacing: 10) {
                    ForEach(HighlightColor.allCases) { color in
                        Button {
                            onHighlight(color, selectedStyle)
                        } label: {
                            Circle()
                                .fill(color.swiftUIColor)
                                .frame(width: 26, height: 26)
                                .overlay(
                                    Circle()
                                        .strokeBorder(Color.white.opacity(0.75), lineWidth: 1.5)
                                )
                        }
                        .accessibilityLabel("使用\(color.displayName)划线")
                    }
                }

                Divider()
                    .frame(height: 20)

                // Toggle between wavy underline & marker highlight
                Button {
                    selectedStyle = (selectedStyle == .underline) ? .marker : .underline
                } label: {
                    VStack(spacing: 2) {
                        Image(systemName: selectedStyle.systemImage)
                            .font(.system(size: 14, weight: .semibold))
                        Text(selectedStyle.displayName)
                            .font(.system(size: 10))
                    }
                    .foregroundStyle(.primary)
                }

                Divider()
                    .frame(height: 20)

                Button(action: onWriteNote) {
                    VStack(spacing: 2) {
                        Image(systemName: "square.and.pencil")
                            .font(.system(size: 14, weight: .semibold))
                        Text("写想法")
                            .font(.system(size: 10))
                    }
                    .foregroundStyle(Color("AccentColor"))
                }

                Button(action: onCopy) {
                    VStack(spacing: 2) {
                        Image(systemName: "doc.on.doc")
                            .font(.system(size: 14, weight: .semibold))
                        Text("复制")
                            .font(.system(size: 10))
                    }
                    .foregroundStyle(.primary)
                }

                Button(action: onCancel) {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(.secondary)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.6)
            )
            .shadow(color: .black.opacity(0.16), radius: 12, x: 0, y: 4)
        }
    }
}
