import SwiftUI
import UIKit

struct BookCoverView: View {
    let book: Book
    var cornerRadius: CGFloat = 8

    var body: some View {
        Color.clear
            .aspectRatio(0.72, contentMode: .fit)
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

                        // Subtle book spine crease on left edge
                        HStack(spacing: 0) {
                            LinearGradient(
                                colors: [.black.opacity(0.22), .clear],
                                startPoint: .leading,
                                endPoint: .trailing
                            )
                            .frame(width: 7)
                            Spacer()
                        }

                        // Format badge
                        Text(book.format.displayName)
                            .font(.system(size: 9, weight: .bold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 2)
                            .background(book.format.badgeColor.opacity(0.92), in: RoundedRectangle(cornerRadius: 4))
                            .padding(6)

                        if book.isPinned {
                            VStack {
                                HStack {
                                    Image(systemName: "pin.fill")
                                        .font(.system(size: 10))
                                        .foregroundStyle(.white)
                                        .padding(4)
                                        .background(Color.black.opacity(0.45), in: Circle())
                                        .padding(6)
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
                            .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.6)
                    )
                    .shadow(color: .black.opacity(0.10), radius: 4, x: 0, y: 2)
                }
            }
    }

    private func generatedCover(size: CGSize) -> some View {
        let palette = coverPalette(for: book.title)
        return ZStack {
            LinearGradient(
                colors: [palette.top, palette.bottom],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )

            VStack(alignment: .leading, spacing: 6) {
                Spacer()
                Rectangle()
                    .fill(Color.white.opacity(0.55))
                    .frame(width: 22, height: 2)

                Text(book.title)
                    .font(.system(size: max(12, min(16, size.width * 0.13)), weight: .semibold, design: .serif))
                    .foregroundStyle(.white)
                    .lineLimit(3)
                    .multilineTextAlignment(.leading)

                Text(book.author)
                    .font(.system(size: max(9, min(11, size.width * 0.095))))
                    .foregroundStyle(.white.opacity(0.78))
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(12)
        }
    }

    private func coverPalette(for title: String) -> (top: Color, bottom: Color) {
        let palettes: [(Color, Color)] = [
            (Color(red: 0.21, green: 0.34, blue: 0.50), Color(red: 0.12, green: 0.20, blue: 0.32)),
            (Color(red: 0.38, green: 0.31, blue: 0.25), Color(red: 0.24, green: 0.19, blue: 0.15)),
            (Color(red: 0.20, green: 0.42, blue: 0.36), Color(red: 0.12, green: 0.26, blue: 0.23)),
            (Color(red: 0.48, green: 0.25, blue: 0.28), Color(red: 0.30, green: 0.15, blue: 0.18)),
            (Color(red: 0.28, green: 0.30, blue: 0.46), Color(red: 0.17, green: 0.18, blue: 0.31)),
            (Color(red: 0.45, green: 0.38, blue: 0.22), Color(red: 0.29, green: 0.24, blue: 0.13))
        ]
        let hash = title.unicodeScalars.reduce(UInt64(0)) { ($0 &* 31) &+ UInt64($1.value) }
        return palettes[Int(hash % UInt64(palettes.count))]
    }
}
