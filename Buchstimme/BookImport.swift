import CoreGraphics
import Foundation
import ImageIO
import UniformTypeIdentifiers

enum BookImport {
    static func read(_ url: URL, progress: @Sendable (Double) -> Void) throws -> Book {
        let access = url.startAccessingSecurityScopedResource()
        defer { if access { url.stopAccessingSecurityScopedResource() } }

        switch url.pathExtension.lowercased() {
        case "epub":
            return try EPUBImport.read(url, progress: progress)
        case "pdf":
            return try PDFImport.read(url, progress: progress)
        default:
            throw StudioError.message("Wähle eine EPUB- oder PDF-Datei.")
        }
    }
}

enum CoverImage {
    static func jpeg(from data: Data) -> Data? {
        guard let source = CGImageSourceCreateWithData(data as CFData, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
                  kCGImageSourceCreateThumbnailFromImageAlways: true,
                  kCGImageSourceCreateThumbnailWithTransform: true,
                  kCGImageSourceThumbnailMaxPixelSize: 1_400
              ] as CFDictionary) else { return nil }
        return jpeg(from: image)
    }

    static func jpeg(from image: CGImage) -> Data? {
        let data = NSMutableData()
        guard let destination = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
        else { return nil }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: 0.9] as CFDictionary)
        return CGImageDestinationFinalize(destination) ? data as Data : nil
    }
}
