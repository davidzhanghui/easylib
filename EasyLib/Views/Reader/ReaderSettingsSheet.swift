import SwiftUI
import UIKit

struct ReaderSettingsSheet: View {
    let bookFormat: BookFormat
    @Environment(ReaderSettings.self) private var settings

    @State private var brightness: Double = Double(Self.currentScreen?.brightness ?? 0.5)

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
            VStack(spacing: 16) {
                // Brightness
                HStack(spacing: 12) {
                    Image(systemName: "sun.min")
                        .foregroundStyle(.secondary)
                    Slider(value: $brightness, in: 0.05...1.0)
                        .tint(Color("AccentColor"))
                        .onChange(of: brightness) { _, newValue in
                            Self.currentScreen?.brightness = CGFloat(newValue)
                        }
                    Image(systemName: "sun.max.fill")
                        .foregroundStyle(.secondary)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))

                // Typography controls (EPUB & TXT)
                if bookFormat != .pdf {
                    VStack(spacing: 14) {
                        // Font size
                        HStack {
                            Text("字号")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .frame(width: 48, alignment: .leading)

                            Button {
                                settings.fontSize = max(13, settings.fontSize - 1)
                            } label: {
                                Text("A-")
                                    .font(.headline)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
                            }
                            .buttonStyle(.plain)

                            Text("\(Int(settings.fontSize))")
                                .font(.subheadline.monospacedDigit().weight(.semibold))
                                .frame(width: 40)

                            Button {
                                settings.fontSize = min(30, settings.fontSize + 1)
                            } label: {
                                Text("A+")
                                    .font(.headline)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 8)
                                    .background(Color(.tertiarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 10))
                            }
                            .buttonStyle(.plain)
                        }

                        Divider()

                        // Line spacing
                        HStack {
                            Text("行距")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .frame(width: 48, alignment: .leading)

                            HStack(spacing: 8) {
                                spacingButton(label: "紧凑", value: 1.45)
                                spacingButton(label: "适中", value: 1.75)
                                spacingButton(label: "宽松", value: 2.10)
                            }
                        }

                        Divider()

                        // Margins
                        HStack {
                            Text("边距")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .frame(width: 48, alignment: .leading)

                            HStack(spacing: 8) {
                                marginButton(label: "窄", value: 16)
                                marginButton(label: "适中", value: 22)
                                marginButton(label: "宽", value: 30)
                            }
                        }

                        Divider()

                        // Font family
                        HStack {
                            Text("字体")
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                                .frame(width: 48, alignment: .leading)

                            HStack(spacing: 8) {
                                ForEach(ReaderFontFamily.allCases) { family in
                                    let selected = settings.fontFamily == family
                                    Button {
                                        settings.fontFamily = family
                                    } label: {
                                        Text(family.displayName)
                                            .font(.footnote.weight(selected ? .semibold : .regular))
                                            .foregroundStyle(selected ? Color("AccentColor") : .primary)
                                            .frame(maxWidth: .infinity)
                                            .padding(.vertical, 8)
                                            .background(
                                                selected
                                                    ? Color("AccentColor").opacity(0.14)
                                                    : Color(.tertiarySystemGroupedBackground),
                                                in: RoundedRectangle(cornerRadius: 10)
                                            )
                                    }
                                    .buttonStyle(.plain)
                                }
                            }
                        }
                    }
                    .padding(14)
                    .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
                }

                // 7 Eye-Care Reading Themes
                VStack(alignment: .leading, spacing: 12) {
                    Text("护眼阅读底色")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)

                    LazyVGrid(columns: themeColumns, spacing: 12) {
                        ForEach(ReaderTheme.allCases) { theme in
                            let selected = settings.theme == theme
                            Button {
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
                                                        selected ? Color("AccentColor") : Color.primary.opacity(0.12),
                                                        lineWidth: selected ? 2.2 : 0.8
                                                    )
                                            )

                                        if selected {
                                            Image(systemName: "checkmark.circle.fill")
                                                .font(.system(size: 13))
                                                .foregroundStyle(Color("AccentColor"))
                                                .background(Color.white, in: Circle())
                                                .offset(x: 4, y: -4)
                                        }
                                    }

                                    Text(theme.displayName)
                                        .font(.caption2.weight(selected ? .semibold : .regular))
                                        .foregroundStyle(selected ? Color("AccentColor") : .secondary)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(14)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))

                // Page Turn Mode
                HStack {
                    Text("翻页")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .frame(width: 48, alignment: .leading)

                    HStack(spacing: 10) {
                        ForEach(PageTurnMode.allCases) { mode in
                            let selected = settings.pageTurnMode == mode
                            Button {
                                settings.pageTurnMode = mode
                            } label: {
                                Label(mode.displayName, systemImage: mode.systemImage)
                                    .font(.footnote.weight(selected ? .semibold : .regular))
                                    .foregroundStyle(selected ? Color("AccentColor") : .primary)
                                    .frame(maxWidth: .infinity)
                                    .padding(.vertical, 10)
                                    .background(
                                        selected
                                            ? Color("AccentColor").opacity(0.14)
                                            : Color(.tertiarySystemGroupedBackground),
                                        in: RoundedRectangle(cornerRadius: 10)
                                    )
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                .padding(14)
                .background(Color(.secondarySystemGroupedBackground), in: RoundedRectangle(cornerRadius: 14))
            }
            .padding(16)
        }
        .background(Color(.systemGroupedBackground))
    }

    private func spacingButton(label: String, value: Double) -> some View {
        let selected = abs(settings.lineHeight - value) < 0.1
        return Button {
            settings.lineHeight = value
        } label: {
            Text(label)
                .font(.footnote.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color("AccentColor") : .primary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(
                    selected ? Color("AccentColor").opacity(0.14) : Color(.tertiarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 10)
                )
        }
        .buttonStyle(.plain)
    }

    private func marginButton(label: String, value: Double) -> some View {
        let selected = abs(settings.horizontalMargin - value) < 2
        return Button {
            settings.horizontalMargin = value
        } label: {
            Text(label)
                .font(.footnote.weight(selected ? .semibold : .regular))
                .foregroundStyle(selected ? Color("AccentColor") : .primary)
                .frame(maxWidth: .infinity)
                .padding(.vertical, 8)
                .background(
                    selected ? Color("AccentColor").opacity(0.14) : Color(.tertiarySystemGroupedBackground),
                    in: RoundedRectangle(cornerRadius: 10)
                )
        }
        .buttonStyle(.plain)
    }
}
