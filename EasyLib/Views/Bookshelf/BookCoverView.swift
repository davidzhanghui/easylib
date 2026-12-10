import SwiftUI
import UIKit

struct BookCoverView: View {
    let book: Book
    var cornerRadius: CGFloat = 4
    var showFormatBadge: Bool = false
    var showFinishedBadge: Bool = true

    @Environment(\.colorScheme) private var colorScheme

    private var hasCoverImage: Bool {
        guard let url = book.coverURL else { return false }
        return CoverImageCache.shared.image(for: url) != nil
    }

    var body: some View {
        Color.clear
            .aspectRatio(0.71, contentMode: .fit)
            .overlay {
                GeometryReader { geo in
                    ZStack(alignment: .topTrailing) {
                        if let url = book.coverURL, let image = CoverImageCache.shared.image(for: url) {
                            Image(uiImage: image)
                                .resizable()
                                .scaledToFill()
                                .frame(width: geo.size.width, height: geo.size.height)
                                .clipped()
                        } else {
                            generatedCover(size: geo.size)
                                .frame(width: geo.size.width, height: geo.size.height)
                        }

                        // Physical hardcover spine crease: highlight + groove shadow + subtle fade
                        HStack(spacing: 0) {
                            Rectangle()
                                .fill(Color.white.opacity(0.18))
                                .frame(width: 1.5)
                            Rectangle()
                                .fill(Color.black.opacity(0.16))
                                .frame(width: 2.5)
                            LinearGradient(
                                colors: [.black.opacity(0.14), .clear],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                            .frame(width: 6)
                            Spacer()
                        }

                        // Subtle format badge in bottom-right corner for imported covers; generated covers embed it cleanly
                        if showFormatBadge && hasCoverImage && geo.size.width >= 48 {
                            VStack {
                                Spacer()
                                HStack {
                                    Spacer()
                                    Text(book.format.displayName)
                                        .font(.system(size: 8.5, weight: .bold))
                                        .foregroundStyle(.white.opacity(0.95))
                                        .padding(.horizontal, 4.5)
                                        .padding(.vertical, 1.5)
                                        .background(.black.opacity(0.45), in: RoundedRectangle(cornerRadius: 3.5, style: .continuous))
                                        .padding(5)
                                }
                            }
                        }

                        // WeRead-style amber "读完" ribbon badge flush at top-right
                        if showFinishedBadge && book.progress >= 0.999 && geo.size.width >= 60 {
                            Text("读完")
                                .font(.system(size: 10, weight: .semibold))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2.5)
                                .background(
                                    WeReadColors.warmAmber,
                                    in: UnevenRoundedRectangle(
                                        topLeadingRadius: 0,
                                        bottomLeadingRadius: 5,
                                        bottomTrailingRadius: 0,
                                        topTrailingRadius: cornerRadius,
                                        style: .continuous
                                    )
                                )
                        }

                        // Pin badge on top-left
                        if book.isPinned {
                            VStack {
                                HStack {
                                    Image(systemName: "pin.fill")
                                        .font(.system(size: 8.5, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .padding(4)
                                        .background(WeReadColors.accent.opacity(0.88), in: Circle())
                                        .padding(5)
                                    Spacer()
                                }
                                Spacer()
                            }
                        }
                    }
                    .frame(width: geo.size.width, height: geo.size.height)
                    .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                            .strokeBorder(
                                colorScheme == .dark ? Color.white.opacity(0.10) : Color.black.opacity(0.06),
                                lineWidth: 0.5
                            )
                    )
                    .shadow(
                        color: Color.black.opacity(colorScheme == .dark ? 0.34 : 0.09),
                        radius: 5,
                        x: 0,
                        y: 2
                    )
                }
            }
    }

    private func generatedCover(size: CGSize) -> some View {
        let palette = coverPalette(for: book.title)
        let compact = size.width < 60
        return ZStack {
            LinearGradient(
                colors: [palette.top, palette.bottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            // Subtle inner paper frame accent
            RoundedRectangle(cornerRadius: max(2, cornerRadius - 2), style: .continuous)
                .strokeBorder(Color.white.opacity(0.14), lineWidth: 0.6)
                .padding(compact ? 4 : 6)

            VStack(alignment: .leading, spacing: compact ? 3 : 6) {
                if !compact {
                    Rectangle()
                        .fill(Color.white.opacity(0.48))
                        .frame(width: 18, height: 1.8)
                }

                Spacer(minLength: 0)

                Text(book.title)
                    .font(.system(size: max(9, min(15.5, size.width * 0.125)), weight: .semibold, design: .serif))
                    .foregroundStyle(.white.opacity(0.95))
                    .lineLimit(compact ? 2 : 3)
                    .multilineTextAlignment(.leading)

                if !compact {
                    HStack(alignment: .bottom, spacing: 4) {
                        Text(book.author)
                            .font(.system(size: max(8.5, min(10.5, size.width * 0.088))))
                            .foregroundStyle(.white.opacity(0.72))
                            .lineLimit(1)

                        Spacer(minLength: 2)

                        if showFormatBadge {
                            Text(book.format.displayName)
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.85))
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1.5)
                                .background(Color.white.opacity(0.16), in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                        }
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(compact ? 7 : 12)
        }
    }

    private func coverPalette(for title: String) -> (top: Color, bottom: Color) {
        // Warm editorial Morandi palettes: terracotta ochre, pine ink, burnt umber, dusty slate, warm charcoal, muted teal
        let palettes: [(Color, Color)] = [
            (Color(red: 0.49, green: 0.31, blue: 0.25), Color(red: 0.32, green: 0.19, blue: 0.15)),
            (Color(red: 0.24, green: 0.39, blue: 0.35), Color(red: 0.14, green: 0.25, blue: 0.22)),
            (Color(red: 0.44, green: 0.34, blue: 0.25), Color(red: 0.28, green: 0.21, blue: 0.15)),
            (Color(red: 0.32, green: 0.36, blue: 0.44), Color(red: 0.20, green: 0.23, blue: 0.29)),
            (Color(red: 0.25, green: 0.24, blue: 0.22), Color(red: 0.15, green: 0.14, blue: 0.13)),
            (Color(red: 0.34, green: 0.42, blue: 0.38), Color(red: 0.21, green: 0.27, blue: 0.24))
        ]
        let hash = title.unicodeScalars.reduce(UInt64(0)) { ($0 &* 31) &+ UInt64($1.value) }
        return palettes[Int(hash % UInt64(palettes.count))]
    }
}
