import Foundation
import ImageIO
import UIKit

/// Thread-safe, memory-bounded downsampling cache for book cover thumbnails.
/// Avoids repeated synchronous disk reads and full-resolution image decoding on every SwiftUI bookshelf redraw.
final class CoverImageCache {
    static let shared = CoverImageCache()

    private let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>()
        c.countLimit = 120
        c.totalCostLimit = 32 * 1024 * 1024 // 32 MB
        return c
    }()

    /// Loads (or returns cached) a downsampled cover image for the given file URL.
    func image(for url: URL, maxPixelSize: CGFloat = 420) -> UIImage? {
        let key = cacheKey(for: url, maxPixelSize: maxPixelSize)
        if let cached = cache.object(forKey: key) {
            return cached
        }

        guard let decoded = Self.downsampleImage(at: url, maxPixelSize: maxPixelSize)
            ?? UIImage(contentsOfFile: url.path) else {
            return nil
        }

        let cost = Int(decoded.size.width * decoded.scale * decoded.size.height * decoded.scale * 4)
        cache.setObject(decoded, forKey: key, cost: max(cost, 1))
        return decoded
    }

    func invalidate(url: URL, maxPixelSize: CGFloat = 420) {
        cache.removeObject(forKey: cacheKey(for: url, maxPixelSize: maxPixelSize))
    }

    func removeAll() {
        cache.removeAllObjects()
    }

    private func cacheKey(for url: URL, maxPixelSize: CGFloat) -> NSString {
        "\(url.standardizedFileURL.path)#\(Int(maxPixelSize))" as NSString
    }

    private static func downsampleImage(at url: URL, maxPixelSize: CGFloat) -> UIImage? {
        let sourceOptions: [CFString: Any] = [kCGImageSourceShouldCache: false]
        guard let source = CGImageSourceCreateWithURL(url as CFURL, sourceOptions as CFDictionary) else {
            return nil
        }
        let downsampleOptions: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: max(maxPixelSize, 64)
        ]
        guard let cgImage = CGImageSourceCreateThumbnailAtIndex(source, 0, downsampleOptions as CFDictionary) else {
            return nil
        }
        return UIImage(cgImage: cgImage)
    }
}
