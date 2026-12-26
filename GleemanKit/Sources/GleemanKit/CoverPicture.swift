import CoreGraphics
import Foundation
import ImageIO

/// A book's cover, read from its file at a size it can be drawn at. A small file can hold a picture that takes gigabytes to draw.
public enum CoverPicture {
    /// As large as any screen here shows it.
    public static let side = 1_500
    /// 40 million dots, more than any real cover: the file is not opened further than to ask how large it is.
    static let most = 40_000_000

    /// The picture, no larger than `side`. Nil for no picture, or for one no cover is as large as.
    public static func read(_ url: URL, side: Int = side) -> CGImage? {
        guard let file = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              let about = CGImageSourceCopyPropertiesAtIndex(file, 0, nil) as? [CFString: Any],
              let width = (about[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue, let height = (about[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue,
              width > 0, height > 0, width <= most / height else { return nil }
        return CGImageSourceCreateThumbnailAtIndex(file, 0, [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true,
                                                             kCGImageSourceThumbnailMaxPixelSize: min(side, max(width, height)), kCGImageSourceShouldCacheImmediately: true] as CFDictionary)
    }
}
