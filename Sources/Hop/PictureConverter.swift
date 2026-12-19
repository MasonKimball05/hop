import CoreGraphics
import Foundation
import HopCore
import ImageIO
import UniformTypeIdentifiers

/// Converts pictures with macOS's own image code, so it works without ffmpeg.
enum PictureConverter {
    struct Failure: LocalizedError {
        let errorDescription: String?
    }

    /// Drawn afresh the right way up, so nothing the camera noted (like where it was
    /// taken) comes along.
    static func convert(_ file: URL, as choice: FileConversion.Choice, to output: URL) throws {
        guard let source = CGImageSourceCreateWithURL(file as CFURL, nil), CGImageSourceGetCount(source) > 0 else {
            throw Failure(errorDescription: "It\u{2019}s damaged, isn\u{2019}t really a picture, or Hop isn\u{2019}t allowed to read it")
        }
        let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        let longest = max(properties?[kCGImagePropertyPixelWidth] as? Int ?? 0, properties?[kCGImagePropertyPixelHeight] as? Int ?? 0)
        guard longest > 0 else { throw Failure(errorDescription: "macOS can\u{2019}t read that picture") }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(longest, choice.longestSide ?? longest),
        ]
        guard var image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw Failure(errorDescription: "macOS can\u{2019}t read that picture")
        }
        let type: UTType = switch choice {
        case .png: .png
        case .heic: .heic
        default: .jpeg
        }
        // JPEG has no see-through parts, and would make them black.
        if type == .jpeg, ![.none, .noneSkipFirst, .noneSkipLast].contains(image.alphaInfo) { image = onWhite(image) ?? image }
        guard let destination = CGImageDestinationCreateWithURL(output as CFURL, type.identifier as CFString, 1, nil) else {
            throw Failure(errorDescription: "This Mac can\u{2019}t make a \(choice.fileExtension.uppercased())")
        }
        CGImageDestinationAddImage(destination, image, [kCGImageDestinationLossyCompressionQuality: choice == .smallerPicture ? 0.75 : 0.9] as CFDictionary)
        guard CGImageDestinationFinalize(destination) else { throw Failure(errorDescription: "The new picture couldn\u{2019}t be written") }
    }

    private static func onWhite(_ image: CGImage) -> CGImage? {
        let space = image.colorSpace.flatMap { $0.model == .rgb && $0.supportsOutput ? $0 : nil } ?? CGColorSpace(name: CGColorSpace.sRGB)!
        guard let context = CGContext(data: nil, width: image.width, height: image.height, bitsPerComponent: 8, bytesPerRow: 0,
                                      space: space, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue) else { return nil }
        let all = CGRect(x: 0, y: 0, width: image.width, height: image.height)
        context.setFillColor(CGColor(gray: 1, alpha: 1))
        context.fill(all)
        context.draw(image, in: all)
        return context.makeImage()
    }
}
