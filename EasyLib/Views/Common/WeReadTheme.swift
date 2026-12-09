import SwiftUI
import UIKit

// MARK: - WeRead Design Tokens

enum WeReadColors {
    static let pageBackground = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.067, green: 0.071, blue: 0.078, alpha: 1) // #111214
            : UIColor(red: 0.965, green: 0.969, blue: 0.976, alpha: 1) // #F6F7F9
    })

    static let shelfBackground = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.067, green: 0.071, blue: 0.078, alpha: 1) // #111214
            : UIColor(red: 1.000, green: 1.000, blue: 1.000, alpha: 1) // #FFFFFF (WeRead clean white)
    })

    static let searchPillBackground = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.135, green: 0.141, blue: 0.160, alpha: 1)
            : UIColor(red: 0.949, green: 0.953, blue: 0.961, alpha: 1) // #F2F3F5
    })

    static let cardBackground = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.106, green: 0.110, blue: 0.125, alpha: 1) // #1B1C20
            : UIColor(red: 1.000, green: 1.000, blue: 1.000, alpha: 1) // #FFFFFF
    })

    static let secondaryCardBackground = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.141, green: 0.149, blue: 0.173, alpha: 1) // #24262C
            : UIColor(red: 0.945, green: 0.953, blue: 0.965, alpha: 1) // #F1F3F6
    })

    static let tabBarBackground = Color(uiColor: UIColor { traits in
        traits.userInterfaceStyle == .dark
            ? UIColor(red: 0.090, green: 0.095, blue: 0.110, alpha: 0.94)
            : UIColor(white: 1.0, alpha: 0.94)
    })

    static let accent = Color("AccentColor")
    static let bookmarkGold = Color(red: 0.78, green: 0.53, blue: 0.20)
    static let warmOrange = Color(red: 0.94, green: 0.54, blue: 0.16)
    static let freshGreen = Color(red: 0.19, green: 0.68, blue: 0.44)

    static func cardBorder(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.white.opacity(0.07) : Color.black.opacity(0.045)
    }

    static func cardShadow(for scheme: ColorScheme) -> Color {
        scheme == .dark ? Color.clear : Color.black.opacity(0.035)
    }
}

// MARK: - Unified WeRead Card Container

struct WeReadCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 16
    var padding: CGFloat? = nil
    var shadowOpacity: Double = 0.035

    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        Group {
            if let padding {
                content.padding(padding)
            } else {
                content
            }
        }
        .background(
            WeReadColors.cardBackground,
            in: RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .strokeBorder(WeReadColors.cardBorder(for: colorScheme), lineWidth: 0.6)
        )
        .shadow(
            color: colorScheme == .dark ? .clear : Color.black.opacity(shadowOpacity),
            radius: 10,
            x: 0,
            y: 3
        )
    }
}

extension View {
    func weReadCard(
        cornerRadius: CGFloat = 16,
        padding: CGFloat? = nil,
        shadowOpacity: Double = 0.035
    ) -> some View {
        modifier(WeReadCardModifier(cornerRadius: cornerRadius, padding: padding, shadowOpacity: shadowOpacity))
    }
}

// MARK: - WeRead Underline Tab Strip

struct WeReadUnderlineTabs<Tab: Identifiable & Equatable>: View where Tab.ID: Hashable {
    let tabs: [Tab]
    @Binding var selection: Tab
    let title: (Tab) -> String
    var badge: ((Tab) -> String?)? = nil
    var spacing: CGFloat = 20

    @Namespace private var indicatorNamespace

    var body: some View {
        HStack(spacing: spacing) {
            ForEach(tabs) { tab in
                let isSelected = tab == selection
                Button {
                    guard selection != tab else { return }
                    UISelectionFeedbackGenerator().selectionChanged()
                    withAnimation(.spring(response: 0.28, dampingFraction: 0.84)) {
                        selection = tab
                    }
                } label: {
                    VStack(spacing: 6) {
                        HStack(alignment: .firstTextBaseline, spacing: 3) {
                            Text(title(tab))
                                .font(.system(size: 15.5, weight: isSelected ? .semibold : .medium))
                                .foregroundStyle(isSelected ? .primary : .secondary)

                            if let badgeText = badge?(tab), !badgeText.isEmpty {
                                Text(badgeText)
                                    .font(.system(size: 11, weight: isSelected ? .semibold : .regular).monospacedDigit())
                                    .foregroundStyle(isSelected ? WeReadColors.accent : .secondary.opacity(0.8))
                            }
                        }
                        .fixedSize()

                        ZStack {
                            Color.clear
                                .frame(width: 20, height: 2.5)
                            if isSelected {
                                Capsule()
                                    .fill(WeReadColors.accent)
                                    .frame(width: 20, height: 2.5)
                                    .matchedGeometryEffect(id: "WeReadUnderlineIndicator", in: indicatorNamespace)
                            }
                        }
                    }
                    .padding(.vertical, 2)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }
}

// MARK: - WeRead Filter Chip

struct WeReadFilterChip: View {
    let title: String
    var systemImage: String? = nil
    var tint: Color = WeReadColors.accent
    let isSelected: Bool
    let action: () -> Void

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            action()
        } label: {
            HStack(spacing: 4) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 10, weight: .semibold))
                }
                Text(title)
                    .font(.caption.weight(isSelected ? .semibold : .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(isSelected ? tint : .secondary)
            .padding(.horizontal, 12)
            .padding(.vertical, 6.5)
            .background(
                isSelected ? tint.opacity(colorScheme == .dark ? 0.22 : 0.12) : WeReadColors.cardBackground,
                in: Capsule()
            )
            .overlay(
                Capsule()
                    .strokeBorder(
                        isSelected ? tint.opacity(0.32) : WeReadColors.cardBorder(for: colorScheme),
                        lineWidth: 0.75
                    )
            )
        }
        .buttonStyle(.plain)
    }
}

// MARK: - WeRead Toast Banner

struct WeReadToastBanner: View {
    let message: String

    @Environment(\.colorScheme) private var colorScheme

    private var iconInfo: (name: String, color: Color) {
        if message.contains("失败") || message.contains("异常") || message.contains("错误") || message.contains("无法") {
            return ("exclamationmark.circle.fill", .orange)
        }
        if message.contains("已") || message.contains("完成") || message.contains("成功") || message.contains("恢复") {
            return ("checkmark.circle.fill", WeReadColors.accent)
        }
        return ("sparkles", WeReadColors.accent)
    }

    var body: some View {
        HStack(spacing: 7) {
            Image(systemName: iconInfo.name)
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(iconInfo.color)
            Text(message)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
                .lineLimit(2)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.ultraThinMaterial, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(
                    colorScheme == .dark ? Color.white.opacity(0.14) : Color.black.opacity(0.08),
                    lineWidth: 0.7
                )
        )
        .shadow(color: Color.black.opacity(colorScheme == .dark ? 0.35 : 0.12), radius: 12, x: 0, y: 4)
    }
}

// MARK: - Adaptive iPad / Regular-Width Layout

enum WeReadAdaptiveLayout {
    static let regularContentMaxWidth: CGFloat = 940
    static let compactReadingFormMaxWidth: CGFloat = 780
    static let chatContentMaxWidth: CGFloat = 800
    static let chatSplitMinWidth: CGFloat = 780
    static let sidebarExpandedWidth: CGFloat = 204
    static let sidebarCollapsedWidth: CGFloat = 74
    static let readerChromeMaxWidth: CGFloat = 760
    static let readerFloatingBarMaxWidth: CGFloat = 520

    static func horizontalPadding(isRegular: Bool) -> CGFloat {
        isRegular ? 24 : 16
    }

    static func bookshelfGridColumns(isRegular: Bool) -> [GridItem] {
        if isRegular {
            return [GridItem(.adaptive(minimum: 120, maximum: 152), spacing: 24, alignment: .top)]
        }
        return [
            GridItem(.flexible(), spacing: 18, alignment: .top),
            GridItem(.flexible(), spacing: 18, alignment: .top),
            GridItem(.flexible(), spacing: 18, alignment: .top)
        ]
    }

    static func cardGridColumns(minWidth: CGFloat = 330, spacing: CGFloat = 14) -> [GridItem] {
        [GridItem(.adaptive(minimum: minWidth), spacing: spacing, alignment: .top)]
    }

    static func shouldUsePersistentChatSidebar(isRegular: Bool, availableWidth: CGFloat) -> Bool {
        isRegular && availableWidth >= chatSplitMinWidth
    }

    static func shouldUseMultiColumnCards(isRegular: Bool, availableWidth: CGFloat? = nil) -> Bool {
        guard isRegular else { return false }
        if let availableWidth {
            return availableWidth >= 680
        }
        return true
    }
}

struct WeReadReadableWidthModifier: ViewModifier {
    let maxWidth: CGFloat
    let alignment: Alignment
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    func body(content: Content) -> some View {
        if horizontalSizeClass == .regular {
            content
                .frame(maxWidth: maxWidth, alignment: alignment)
                .frame(maxWidth: .infinity, alignment: .center)
        } else {
            content
        }
    }
}

extension View {
    func weReadReadableWidth(
        maxWidth: CGFloat = WeReadAdaptiveLayout.regularContentMaxWidth,
        alignment: Alignment = .center
    ) -> some View {
        modifier(WeReadReadableWidthModifier(maxWidth: maxWidth, alignment: alignment))
    }
}

// MARK: - WeRead Icon Badge

struct WeReadIconBadge: View {
    let systemName: String
    var color: Color = WeReadColors.accent
    var size: CGFloat = 30
    var cornerRadius: CGFloat = 8

    var body: some View {
        ZStack {
            RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                .fill(color.opacity(0.13))
                .frame(width: size, height: size)
            Image(systemName: systemName)
                .font(.system(size: size * 0.45, weight: .semibold))
                .foregroundStyle(color)
        }
    }
}
