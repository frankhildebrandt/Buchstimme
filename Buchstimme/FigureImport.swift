import Foundation
import ImageIO
import UniformTypeIdentifiers

/// A fresh instance belongs to one document. Captions remain available after the pixel budget is spent.
final class FigureImport {
    static let inputLimit = 32 * 1_024 * 1_024
    private var bytesLeft = 48 * 1_024 * 1_024
    private var attemptsLeft = 256
    private var nextNumber = 1
    private var reachedLimit = false
    private static let rasterTypes: Set<String> = [
        UTType.jpeg.identifier, UTType.png.identifier, UTType.gif.identifier, UTType.tiff.identifier,
        UTType.bmp.identifier, UTType.webP.identifier, UTType.heic.identifier, UTType.heif.identifier,
        "public.avif", "public.jpeg-2000"
    ]

    var notes: [String] {
        reachedLimit ? ["Einige Abbildungen wurden wegen des Bildlimits nur mit vorhandener Beschreibung importiert."] : []
    }

    func figure(caption: String, image: () -> Data?) -> BookFigure? {
        guard !Task.isCancelled else { return nil }
        var jpeg: Data?
        if attemptsLeft > 0 && bytesLeft > 0 {
            if let data = image() {
                attemptsLeft -= 1
                if let encoded = Self.rasterJPEG(data) {
                    if encoded.count <= bytesLeft {
                        jpeg = encoded
                        bytesLeft -= encoded.count
                    } else {
                        reachedLimit = true
                    }
                }
            }
        } else {
            reachedLimit = true
        }
        let caption = caption.narrationText
        guard jpeg != nil || !caption.isEmpty else { return nil }
        defer { nextNumber += 1 }
        return BookFigure(number: nextNumber, caption: caption, jpeg: jpeg)
    }

    private static func rasterJPEG(_ data: Data) -> Data? {
        guard data.count <= inputLimit else { return nil }
        guard let source = CGImageSourceCreateWithData(data as CFData, nil), let identifier = CGImageSourceGetType(source),
              rasterTypes.contains(identifier as String) else {
            guard data.count <= StaticSVG.inputLimit,
                  data.first(where: { ![9, 10, 13, 32].contains($0) }) == 60
                    || data.starts(with: [0xEF, 0xBB, 0xBF]) || data.starts(with: [0xFF, 0xFE]) || data.starts(with: [0xFE, 0xFF]) else { return nil }
            return StaticSVG.jpeg(from: data)
        }
        guard let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int,
              let height = properties[kCGImagePropertyPixelHeight] as? Int,
              width > 0, height > 0, width <= 100_000_000 / height else { return nil }
        return CoverImage.jpeg(from: data)
    }
}
