import SwiftUI

struct HighlightActionBar: View {
    let selectedText: String
    @Binding var selectedStyle: HighlightStyle

    let onHighlight: (HighlightColor, HighlightStyle) -> Void
    let onWriteNote: () -> Void
    let onCopy: () -> Void
    let onCancel: () -> Void

    private let barBackground = Color(red: 0.145, green: 0.153, blue: 0.173) // #25272C

    var body: some View {
        VStack(spacing: 10) {
            // Top action row
            HStack(spacing: 0) {
                actionButton(
                    icon: "scribble.variable",
                    label: "波浪线",
                    isActive: selectedStyle == .underline
                ) {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    selectedStyle = .underline
                }

                actionButton(
                    icon: "highlighter",
                    label: "马克笔",
                    isActive: selectedStyle == .marker
                ) {
                    UIImpactFeedbackGenerator(style: .light).impactOccurred()
                    selectedStyle = .marker
                }

                actionButton(
                    icon: "square.and.pencil",
                    label: "写想法",
                    isActive: false,
                    accentOverride: WeReadColors.accent
                ) {
                    onWriteNote()
                }

                actionButton(
                    icon: "doc.on.doc",
                    label: "复制",
                    isActive: false
                ) {
                    onCopy()
                }

                Button(action: onCancel) {
                    VStack(spacing: 3) {
                        Image(systemName: "xmark")
                            .font(.system(size: 14, weight: .semibold))
                            .frame(height: 18)
                        Text("取消")
                            .font(.system(size: 10, weight: .medium))
                    }
                    .foregroundStyle(Color.white.opacity(0.65))
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }

            Rectangle()
                .fill(Color.white.opacity(0.08))
                .frame(height: 0.5)

            // Bottom highlight color dots row
            HStack(spacing: 14) {
                Text("点击配色立即\(selectedStyle.displayName)")
                    .font(.system(size: 11))
                    .foregroundStyle(Color.white.opacity(0.58))

                Spacer(minLength: 4)

                HStack(spacing: 12) {
                    ForEach(HighlightColor.allCases) { color in
                        Button {
                            UIImpactFeedbackGenerator(style: .light).impactOccurred()
                            onHighlight(color, selectedStyle)
                        } label: {
                            Circle()
                                .fill(color.swiftUIColor)
                                .frame(width: 24, height: 24)
                                .overlay(
                                    Circle()
                                        .strokeBorder(Color.white.opacity(0.85), lineWidth: 1.5)
                                )
                                .shadow(color: color.swiftUIColor.opacity(0.35), radius: 3)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("使用\(color.displayName)\(selectedStyle.displayName)")
                    }
                }
            }
            .padding(.horizontal, 4)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 11)
        .background(barBackground, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.7)
        )
        .shadow(color: .black.opacity(0.28), radius: 16, x: 0, y: 6)
    }

    private func actionButton(
        icon: String,
        label: String,
        isActive: Bool,
        accentOverride: Color? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            VStack(spacing: 3) {
                Image(systemName: icon)
                    .font(.system(size: 15, weight: .semibold))
                    .frame(height: 18)
                Text(label)
                    .font(.system(size: 10, weight: isActive ? .semibold : .medium))
            }
            .foregroundStyle(
                accentOverride ?? (isActive ? WeReadColors.accent : Color.white.opacity(0.92))
            )
            .frame(maxWidth: .infinity)
            .padding(.vertical, 4)
            .background(
                isActive ? WeReadColors.accent.opacity(0.18) : Color.clear,
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
