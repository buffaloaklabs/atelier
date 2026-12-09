#if os(macOS)
    import AtelierStudio
    import CoreGraphics
    import Foundation
    import ImageIO

    /// A photo's statistics read with ImageIO and CoreGraphics on a 64 by 64 sRGB reduction (decision 445).
    public struct PhotoSampler: PhotoSampling {
        public static let side = 64
        public static let borderFraction = 0.04
        public static let whiteLevel: UInt8 = 235

        public init() {}

        public func stats(of url: URL) async -> PhotoStats? {
            try? Self.stats(of: url)
        }

        public static func stats(of url: URL) throws(PhotoSamplingError) -> PhotoStats {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
                let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                let width = (properties[kCGImagePropertyPixelWidth] as? NSNumber)?.intValue,
                let height = (properties[kCGImagePropertyPixelHeight] as? NSNumber)?.intValue
            else { throw .unreadable }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceThumbnailMaxPixelSize: side * 4,
                kCGImageSourceCreateThumbnailWithTransform: true,
            ]
            guard let thumbnail = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary),
                let space = CGColorSpace(name: CGColorSpace.sRGB),
                let context = CGContext(
                    data: nil, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
            else { throw .unreadable }
            // Transparent pixels count as white, as a product on a transparent background is shown on white.
            context.setFillColor(CGColor(srgbRed: 1, green: 1, blue: 1, alpha: 1))
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            context.interpolationQuality = .medium
            context.draw(thumbnail, in: CGRect(x: 0, y: 0, width: side, height: side))
            guard let data = context.data else { throw .unreadable }
            let pixels = data.bindMemory(to: UInt8.self, capacity: side * side * 4)
            let border = max(1, Int((Double(side) * borderFraction).rounded(.up)))
            var borderWhite = 0
            var borderCount = 0
            var covered = 0
            for y in 0..<side {
                for x in 0..<side {
                    let offset = (y * side + x) * 4
                    let white =
                        pixels[offset] >= whiteLevel && pixels[offset + 1] >= whiteLevel
                        && pixels[offset + 2] >= whiteLevel
                    if !white { covered += 1 }
                    if x < border || y < border || x >= side - border || y >= side - border {
                        borderCount += 1
                        if white { borderWhite += 1 }
                    }
                }
            }
            return PhotoStats(
                pixelWidth: width, pixelHeight: height, borderWhiteness: Double(borderWhite) / Double(borderCount),
                coverage: Double(covered) / Double(side * side))
        }
    }

    public enum PhotoSamplingError: Error, Sendable, Equatable {
        case unreadable
    }
#endif
