import SwiftUI
import UIKit

// MARK: - EasyLib Claude Warm Editorial Design Tokens

typealias EasyLibColors = WeReadColors

enum WeReadColors {
    private static func dynamic(light: UIColor, dark: UIColor) -> Color {
        Color(uiColor: UIColor { traits in
            traits.userInterfaceStyle == .dark ? dark : light
        })
    }

    static let pageBackground = dynamic(
        light: UIColor(red: 0.980, green: 0.976, blue: 0.961, alpha: 1), // #FAF9F5
        dark: UIColor(red: 0.078, green: 0.075, blue: 0.067, alpha: 1)   // #141311
    )

    static let shelfBackground = pageBackground

    // 本地文档的封面使用固定纸张和油墨色，避免随阅读主题反相。
    static let coverInks: [(top: Color, bottom: Color)] = [
        (Color(red: 0.65, green: 0.35, blue: 0.25), Color(red: 0.36, green: 0.18, blue: 0.13)),
        (Color(red: 0.24, green: 0.39, blue: 0.35), Color(red: 0.14, green: 0.25, blue: 0.22)),
        (Color(red: 0.56, green: 0.42, blue: 0.25), Color(red: 0.30, green: 0.21, blue: 0.15)),
        (Color(red: 0.32, green: 0.36, blue: 0.44), Color(red: 0.20, green: 0.23, blue: 0.29)),
        (Color(red: 0.41, green: 0.28, blue: 0.30), Color(red: 0.22, green: 0.14, blue: 0.16)),
        (Color(red: 0.34, green: 0.42, blue: 0.38), Color(red: 0.21, green: 0.27, blue: 0.24))
    ]

    static let surfaceSoft = dynamic(
        light: UIColor(red: 0.961, green: 0.941, blue: 0.910, alpha: 1), // #F5F0E8
        dark: UIColor(red: 0.118, green: 0.114, blue: 0.102, alpha: 1)   // #1E1D1A
    )

    static let searchPillBackground = surfaceSoft

    static let cardBackground = dynamic(
        light: UIColor(red: 0.992, green: 0.988, blue: 0.976, alpha: 1), // #FDFCF9
        dark: UIColor(red: 0.129, green: 0.122, blue: 0.110, alpha: 1)   // #211F1C
    )

    static let secondaryCardBackground = dynamic(
        light: UIColor(red: 0.937, green: 0.914, blue: 0.871, alpha: 1), // #EFE9DE
        dark: UIColor(red: 0.165, green: 0.153, blue: 0.137, alpha: 1)   // #2A2723
    )

    static let surfaceCreamStrong = dynamic(
        light: UIColor(red: 0.910, green: 0.878, blue: 0.824, alpha: 1), // #E8E0D2
        dark: UIColor(red: 0.200, green: 0.184, blue: 0.165, alpha: 1)   // #332F2A
    )

    static let surfaceDark = dynamic(
        light: UIColor(red: 0.094, green: 0.090, blue: 0.082, alpha: 1), // #181715
        dark: UIColor(red: 0.063, green: 0.059, blue: 0.055, alpha: 1)   // #100F0E
    )

    static let surfaceDarkSoft = dynamic(
        light: UIColor(red: 0.122, green: 0.118, blue: 0.106, alpha: 1), // #1F1E1B
        dark: UIColor(red: 0.094, green: 0.090, blue: 0.082, alpha: 1)   // #181715
    )

    static let surfaceDarkElevated = dynamic(
        light: UIColor(red: 0.145, green: 0.137, blue: 0.125, alpha: 1), // #252320
        dark: UIColor(red: 0.149, green: 0.141, blue: 0.125, alpha: 1)   // #262420
    )

    static let onDark = Color(red: 0.980, green: 0.976, blue: 0.961)      // #FAF9F5
    static let onDarkSoft = Color(red: 0.627, green: 0.616, blue: 0.588)  // #A09D96

    static let tabBarBackground = dynamic(
        light: UIColor(red: 0.980, green: 0.976, blue: 0.961, alpha: 0.95), // #FAF9F5
        dark: UIColor(red: 0.094, green: 0.090, blue: 0.082, alpha: 0.95)   // #181715
    )

    static let ink = dynamic(
        light: UIColor(red: 0.078, green: 0.078, blue: 0.075, alpha: 1), // #141413
        dark: UIColor(red: 0.980, green: 0.976, blue: 0.961, alpha: 1)   // #FAF9F5
    )

    static let bodyText = dynamic(
        light: UIColor(red: 0.239, green: 0.239, blue: 0.227, alpha: 1), // #3D3D3A
        dark: UIColor(red: 0.847, green: 0.831, blue: 0.792, alpha: 1)   // #D8D4CA
    )

    static let mutedText = dynamic(
        light: UIColor(red: 0.424, green: 0.416, blue: 0.392, alpha: 1), // #6C6A64
        dark: UIColor(red: 0.620, green: 0.604, blue: 0.573, alpha: 1)   // #9E9A92
    )

    static let mutedSoftText = dynamic(
        light: UIColor(red: 0.557, green: 0.545, blue: 0.510, alpha: 1), // #8E8B82
        dark: UIColor(red: 0.463, green: 0.447, blue: 0.420, alpha: 1)   // #76726B
    )

    static let hairline = dynamic(
        light: UIColor(red: 0.902, green: 0.875, blue: 0.847, alpha: 1), // #E6DFD8
        dark: UIColor(red: 0.980, green: 0.976, blue: 0.961, alpha: 0.11)
    )

    static let accent = Color("AccentColor")

    static let accentActive = dynamic(
        light: UIColor(red: 0.663, green: 0.345, blue: 0.243, alpha: 1), // #A9583E
        dark: UIColor(red: 0.769, green: 0.447, blue: 0.329, alpha: 1)   // #C47254
    )

    static let accentTeal = dynamic(
        light: UIColor(red: 0.290, green: 0.643, blue: 0.573, alpha: 1), // #4AA492
        dark: UIColor(red: 0.365, green: 0.722, blue: 0.651, alpha: 1)   // #5DB8A6
    )

    static let warmAmber = dynamic(
        light: UIColor(red: 0.831, green: 0.541, blue: 0.231, alpha: 1), // #D48A3B
        dark: UIColor(red: 0.910, green: 0.647, blue: 0.353, alpha: 1)   // #E8A55A
    )

    static let bookmarkGold = warmAmber
    static let warmOrange = warmAmber

    static let freshGreen = dynamic(
        light: UIColor(red: 0.298, green: 0.639, blue: 0.376, alpha: 1), // #4CA360
        dark: UIColor(red: 0.365, green: 0.722, blue: 0.447, alpha: 1)   // #5DB872
    )

    static let warning = Color(red: 0.831, green: 0.627, blue: 0.090)     // #D4A017

    static let danger = dynamic(
        light: UIColor(red: 0.776, green: 0.271, blue: 0.271, alpha: 1), // #C64545
        dark: UIColor(red: 0.878, green: 0.384, blue: 0.384, alpha: 1)   // #E06262
    )

    static func cardBorder(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color(red: 0.980, green: 0.976, blue: 0.961).opacity(0.10)
            : Color(red: 0.902, green: 0.875, blue: 0.847) // #E6DFD8
    }

    static func cardShadow(for scheme: ColorScheme) -> Color {
        scheme == .dark
            ? Color.clear
            : Color(red: 0.078, green: 0.078, blue: 0.075).opacity(0.025)
    }

    static var pageBackgroundUIColor: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.078, green: 0.075, blue: 0.067, alpha: 1)
                : UIColor(red: 0.980, green: 0.976, blue: 0.961, alpha: 1)
        }
    }

    static var inkUIColor: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.980, green: 0.976, blue: 0.961, alpha: 1)
                : UIColor(red: 0.078, green: 0.078, blue: 0.075, alpha: 1)
        }
    }

    static var hairlineUIColor: UIColor {
        UIColor { traits in
            traits.userInterfaceStyle == .dark
                ? UIColor(red: 0.980, green: 0.976, blue: 0.961, alpha: 0.11)
                : UIColor(red: 0.902, green: 0.875, blue: 0.847, alpha: 1)
        }
    }
}

// MARK: - Editorial Typography

enum EasyLibTypography {
    static let displayLarge = Font.system(size: 28, weight: .medium, design: .serif)
    static let displayMedium = Font.system(size: 22, weight: .medium, design: .serif)
    static let displaySmall = Font.system(size: 18, weight: .medium, design: .serif)

    static func editorialHeading(size: CGFloat, weight: Font.Weight = .medium) -> Font {
        Font.system(size: size, weight: weight, design: .serif)
    }
}

// MARK: - Global UIKit Appearance

enum EasyLibThemeAppearance {
    static func configureUIKit() {
        let baseDescriptor = UIFontDescriptor.preferredFontDescriptor(withTextStyle: .largeTitle)
        let serifDescriptor = baseDescriptor.withDesign(.serif)
        let largeTitleFont: UIFont
        if let serifDescriptor {
            largeTitleFont = UIFont(descriptor: serifDescriptor, size: 32)
        } else {
            largeTitleFont = UIFont.systemFont(ofSize: 32, weight: .regular)
        }

        let largeTitleAttributes: [NSAttributedString.Key: Any] = [
            .font: largeTitleFont,
            .foregroundColor: WeReadColors.inkUIColor,
            .kern: -0.4
        ]
        let inlineTitleAttributes: [NSAttributedString.Key: Any] = [
            .font: UIFont.systemFont(ofSize: 17, weight: .semibold),
            .foregroundColor: WeReadColors.inkUIColor
        ]

        let standardAppearance = UINavigationBarAppearance()
        if #available(iOS 26.0, *) {
            standardAppearance.configureWithDefaultBackground()
        } else {
            standardAppearance.configureWithOpaqueBackground()
            standardAppearance.backgroundColor = WeReadColors.pageBackgroundUIColor
            standardAppearance.shadowColor = WeReadColors.hairlineUIColor
        }
        standardAppearance.largeTitleTextAttributes = largeTitleAttributes
        standardAppearance.titleTextAttributes = inlineTitleAttributes

        let scrollEdgeAppearance = UINavigationBarAppearance()
        scrollEdgeAppearance.configureWithTransparentBackground()
        scrollEdgeAppearance.shadowColor = .clear
        scrollEdgeAppearance.largeTitleTextAttributes = largeTitleAttributes
        scrollEdgeAppearance.titleTextAttributes = inlineTitleAttributes

        let navBarProxy = UINavigationBar.appearance()
        navBarProxy.standardAppearance = standardAppearance
        navBarProxy.compactAppearance = standardAppearance
        navBarProxy.scrollEdgeAppearance = scrollEdgeAppearance
        navBarProxy.compactScrollEdgeAppearance = scrollEdgeAppearance
    }
}

// MARK: - Unified Claude Warm Card Container

struct WeReadCardModifier: ViewModifier {
    var cornerRadius: CGFloat = 14
    var padding: CGFloat? = nil
    var shadowOpacity: Double = 0.025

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
                .strokeBorder(WeReadColors.cardBorder(for: colorScheme), lineWidth: 0.75)
        )
        .shadow(
            color: colorScheme == .dark ? .clear : Color(red: 0.078, green: 0.078, blue: 0.075).opacity(shadowOpacity),
            radius: 4,
            x: 0,
            y: 1.5
        )
    }
}

extension View {
    func weReadCard(
        cornerRadius: CGFloat = 14,
        padding: CGFloat? = nil,
        shadowOpacity: Double = 0.025
    ) -> some View {
        modifier(WeReadCardModifier(cornerRadius: cornerRadius, padding: padding, shadowOpacity: shadowOpacity))
    }
}

// MARK: - Underline Tab Strip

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
                                .foregroundStyle(isSelected ? WeReadColors.ink : WeReadColors.mutedText)

                            if let badgeText = badge?(tab), !badgeText.isEmpty {
                                Text(badgeText)
                                    .font(.system(size: 11, weight: isSelected ? .semibold : .regular).monospacedDigit())
                                    .foregroundStyle(isSelected ? WeReadColors.accent : WeReadColors.mutedSoftText)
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
                    .frame(minWidth: 44, minHeight: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }
}

// MARK: - Filter Chip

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
            .foregroundStyle(isSelected ? tint : WeReadColors.mutedText)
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

// MARK: - Toast Banner (Warm Charcoal Pill)

struct WeReadToastBanner: View {
    let message: String

    private var iconInfo: (name: String, color: Color) {
        if message.contains("失败") || message.contains("异常") || message.contains("错误") || message.contains("无法") {
            return ("exclamationmark.circle.fill", WeReadColors.warmAmber)
        }
        if message.contains("已") || message.contains("完成") || message.contains("成功") || message.contains("恢复") {
            return ("checkmark.circle.fill", WeReadColors.freshGreen)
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
                .foregroundStyle(WeReadColors.onDark)
                .lineLimit(2)
                .multilineTextAlignment(.center)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(WeReadColors.surfaceDark, in: Capsule())
        .overlay(
            Capsule()
                .strokeBorder(Color.white.opacity(0.10), lineWidth: 0.75)
        )
        .shadow(color: Color.black.opacity(0.18), radius: 10, x: 0, y: 4)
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

struct WeReadEmptyGuide: View {
    let symbol: String
    let title: String
    let detail: String

    var body: some View {
        VStack(spacing: 12) {
            Image(systemName: symbol)
                .font(.system(size: 46, weight: .light))
                .foregroundStyle(WeReadColors.accent)
                .accessibilityHidden(true)
            Text(title)
                .font(EasyLibTypography.displayMedium)
                .foregroundStyle(WeReadColors.ink)
            Text(detail)
                .font(.subheadline)
                .foregroundStyle(WeReadColors.mutedText)
                .lineSpacing(3)
        }
        .multilineTextAlignment(.center)
        .fixedSize(horizontal: false, vertical: true)
        .padding(.horizontal, 24)
    }
}
