import SwiftUI
import UIKit

struct ReaderSettingsSheet: View {
    let bookFormat: BookFormat
    var isArticleMode: Bool = false
    @Environment(ReaderSettings.self) private var settings
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass

    @State private var brightness: Double = Double(Self.currentScreen?.brightness ?? 0.5)

    private var showsWideScreenLayoutOption: Bool {
        horizontalSizeClass == .regular || UIDevice.current.userInterfaceIdiom == .pad
    }

    private static var currentScreen: UIScreen? {
        UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .first?.screen
    }

    private let themeColumns = [
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10),
        GridItem(.flexible(), spacing: 10)
    ]

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                // Brightness card
                HStack(spacing: 12) {
                    Image(systemName: "sun.min")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                    Slider(value: $brightness, in: 0.05...1.0)
                        .tint(WeReadColors.accent)
                        .onChange(of: brightness) { _, newValue in
                            Self.currentScreen?.brightness = CGFloat(newValue)
                        }
                    Image(systemName: "sun.max.fill")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .weReadCard(cornerRadius: 16, padding: 14)

                // Typography controls (EPUB & TXT)
                if bookFormat != .pdf {
                    VStack(spacing: 13) {
                        // Font size stepper pill
                        HStack(spacing: 10) {
                            Text("字号")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .frame(width: 44, alignment: .leading)

                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                settings.fontSize = max(13, settings.fontSize - 1)
                            } label: {
                                Text("A-")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8.5)
                                    .background(WeReadColors.secondaryCardBackground, in: Capsule())
                            }
                            .buttonStyle(.plain)

                            Text("\(Int(settings.fontSize))")
                                .font(.subheadline.monospacedDigit().weight(.bold))
                                .foregroundStyle(.primary)
                                .frame(width: 38)

                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                settings.fontSize = min(30, settings.fontSize + 1)
                            } label: {
                                Text("A+")
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(.primary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8.5)
                                    .background(WeReadColors.secondaryCardBackground, in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }

                        Divider()

                        // Line spacing
                        HStack(spacing: 10) {
                            Text("行距")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .frame(width: 44, alignment: .leading)

                            HStack(spacing: 8) {
                                spacingButton(label: "紧凑", value: 1.45)
                                spacingButton(label: "适中", value: 1.75)
                                spacingButton(label: "宽松", value: 2.10)
                            }
                        }

                        Divider()

                        // Margins
                        HStack(spacing: 10) {
                            Text("边距")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .frame(width: 44, alignment: .leading)

                            HStack(spacing: 8) {
                                marginButton(label: "窄", value: 16)
                                marginButton(label: "适中", value: 22)
                                marginButton(label: "宽", value: 30)
                            }
                        }

                        Divider()

                        // Font family with actual font preview styling
                        HStack(spacing: 10) {
                            Text("字体")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .frame(width: 44, alignment: .leading)

                            HStack(spacing: 8) {
                                ForEach(ReaderFontFamily.allCases) { family in
                                    let selected = settings.fontFamily == family
                                    Button {
                                        UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                        settings.fontFamily = family
                                    } label: {
                                        Text(family.displayName)
                                            .font(previewFont(for: family, selected: selected))
                                            .foregroundStyle(selected ? WeReadColors.accent : .primary)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 8.5)
                                            .background(
                                                selected
                                                    ? WeReadColors.accent.opacity(0.13)
                                                    : WeReadColors.secondaryCardBackground,
                                                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            )
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                                    .strokeBorder(
                                                        selected ? WeReadColors.accent.opacity(0.45) : .clear,
                                                        lineWidth: 1
                                                    )
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .weReadCard(cornerRadius: 16, padding: 14)
                }

                // 7 Eye-Care Reading Themes
                VStack(alignment: .leading, spacing: 12) {
                    Text("阅读主题")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    LazyVGrid(columns: themeColumns, spacing: 12) {
                        ForEach(ReaderTheme.allCases) { theme in
                            let selected = settings.theme == theme
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                withAnimation(.easeInOut(duration: 0.18)) {
                                    settings.theme = theme
                                }
                            } label: {
                                VStack(spacing: 6) {
                                    ZStack(alignment: .topTrailing) {
                                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                                            .fill(theme.backgroundColor)
                                            .frame(height: 44)
                                            .overlay(
                                                Text("Aa")
                                                    .font(.subheadline.weight(.semibold))
                                                    .foregroundStyle(theme.textColor)
                                            )
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                    .strokeBorder(
                                                        selected ? WeReadColors.accent : Color.primary.opacity(0.12),
                                                        lineWidth: selected ? 2.2 : 0.7
                                                    )
                                            )

                                        if selected {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.system(size: 13))
                                                .foregroundStyle(WeReadColors.accent)
                                                .background(Color.white, in: Circle())
                                                .offset(x: 4, y: -4)
                                        }
                                    }

                                    Text(theme.displayName)
                                        .font(.caption2.weight(selected ? .semibold : .regular))
                                        .foregroundStyle(selected ? WeReadColors.accent : .secondary)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .weReadCard(cornerRadius: 16, padding: 14)

                // Page Turn Mode
                HStack(spacing: 10) {
                    Text("翻页")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(width: 44, alignment: .leading)

                    HStack(spacing: 10) {
                        let currentMode = settings.pageTurnMode(for: bookFormat, isArticle: isArticleMode)
                        ForEach(PageTurnMode.allCases) { mode in
                            let selected = currentMode == mode
                            Button {
                                UIImpactFeedbackGenerator(style: .light).impactOccurred()
                                settings.setPageTurnMode(mode, for: bookFormat, isArticle: isArticleMode)
                            } label: {
                                Label(mode.displayName, systemImage: mode.systemImage)
                                    .font(.footnote.weight(selected ? .semibold : .regular))
                                    .foregroundStyle(selected ? WeReadColors.accent : .primary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(
                                        selected
                                            ? WeReadColors.accent.opacity(0.13)
                                            : WeReadColors.secondaryCardBackground,
                                        in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    )
                                    .overlay(
                                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                                            .strokeBorder(
                                                selected ? WeReadColors.accent.opacity(0.45) : .clear,
                                                lineWidth: 1
                                            )
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .weReadCard(cornerRadius: 16, padding: 14)

                // iPad / Wide-screen Two-Column Spread Mode
                if showsWideScreenLayoutOption {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text("横屏双页排版")
                                .font(.subheadline.weight(.medium))
                                .foregroundStyle(.primary)
                            Text("iPad 横屏自动双栏对开阅读，竖屏保持单栏居中")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }

                        Spacer(minLength: 8)

                        Toggle(
                            "",
                            isOn: Binding(
                                get: { settings.wideScreenTwoColumn },
                                set: { settings.wideScreenTwoColumn = $0 }
                            )
                        )
                        .labelsHidden()
                        .tint(WeReadColors.accent)
                    }
                    .weReadCard(cornerRadius: 16, padding: 14)
                }
            }
            .padding(16)
        }
        .background(WeReadColors.pageBackground)
    }

    private func previewFont(for family: ReaderFontFamily, selected: Bool) -> Font {
        let weight: Font.Weight = selected ? .semibold : .regular
        switch family {
        case .system:
            return .footnote.weight(weight)
        case .songti:
            return .system(size: 13, weight: weight, design: .serif)
        case .kaiti:
            return .custom("Kaiti SC", size: 13.5).weight(weight)
        }
    }

    private func spacingButton(label: String, value: Double) -> some View {
        let selected = abs(settings.lineHeight - value) < 0.1
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            settings.lineHeight = value
        } label: {
            Text(label)
                .font(.footnote.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? WeReadColors.accent : .primary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8.5)
                .background(
                    selected ? WeReadColors.accent.opacity(0.13) : WeReadColors.secondaryCardBackground,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(selected ? WeReadColors.accent.opacity(0.45) : .clear, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }

    private func marginButton(label: String, value: Double) -> some View {
        let selected = abs(settings.horizontalMargin - value) < 2
        return Button {
            UIImpactFeedbackGenerator(style: .light).impactOccurred()
            settings.horizontalMargin = value
        } label: {
            Text(label)
                .font(.footnote.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? WeReadColors.accent : .primary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8.5)
                .background(
                    selected ? WeReadColors.accent.opacity(0.13) : WeReadColors.secondaryCardBackground,
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                        .strokeBorder(selected ? WeReadColors.accent.opacity(0.45) : .clear, lineWidth: 1)
                )
        }
        .buttonStyle(.plain)
    }
}
