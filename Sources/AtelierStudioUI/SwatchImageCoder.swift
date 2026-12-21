#if os(macOS)
    import AtelierStudio
    import AtelierUSD
    import CoreGraphics
    import Foundation
    import ImageIO
    import UniformTypeIdentifiers

    /// The app's swatch coder (decision 1189), through ImageIO: a downloaded or stored swatch decoded into 8-bit sRGB
    /// RGBA, the top row first, by `FinishImage.read(data:)`, and a unit's pixels written as a PNG, or a JPEG (decision
    /// 1196), in memory.
    ///
    /// An image of more than `maximumPixels` pixels is refused from its header, read with
    /// `CGImageSourceCopyPropertiesAtIndex`, before any pixel is decoded, as `SwatchImageCoding` requires.
    struct SwatchImageCoder: SwatchImageCoding {
        /// The most pixels decoded; more is refused from the header.
        let maximumPixels: Int

        init(maximumPixels: Int = SurfaceTileReader.maximumDecodedPixels) {
            self.maximumPixels = maximumPixels
        }

        func decode(_ data: Data) -> SwatchImage? {
            guard !data.isEmpty, let source = CGImageSourceCreateWithData(data as CFData, nil),
                CGImageSourceGetCount(source) > 0,
                let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                let width = properties[kCGImagePropertyPixelWidth] as? Int,
                let height = properties[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0
            else { return nil }
            let (pixels, overflow) = width.multipliedReportingOverflow(by: height)
            guard !overflow, pixels <= maximumPixels else { return nil }
            guard let read = FinishImage.read(data: data), read.width * read.height <= maximumPixels else { return nil }
            return SwatchImage(width: read.width, height: read.height, rgba: read.rgba)
        }

        func png(_ image: SwatchImage) -> Data? {
            Self.encode(image, as: .png, properties: nil)
        }

        /// The pixels as a JPEG at quality 0.9 (decision 1196), for a crop of a JPEG photo.
        func jpeg(_ image: SwatchImage) -> Data? {
            Self.encode(
                image, as: .jpeg,
                properties: [kCGImageDestinationLossyCompressionQuality: Self.jpegQuality] as CFDictionary)
        }

        /// The quality a JPEG crop is written at (decision 1196).
        static let jpegQuality = 0.9

        private static func encode(_ image: SwatchImage, as type: UTType, properties: CFDictionary?) -> Data? {
            let drawn = cgImage(image)
            let output = NSMutableData()
            guard let drawn,
                let destination = CGImageDestinationCreateWithData(
                    output as CFMutableData, type.identifier as CFString, 1, nil)
            else { return nil }
            CGImageDestinationAddImage(destination, drawn, properties)
            guard CGImageDestinationFinalize(destination) else { return nil }
            return output as Data
        }

        /// The pixels as an image to draw (decision 1190), in sRGB, premultiplied; `nil` for an empty image. The finish
        /// sheet calls it off the main actor.
        static func cgImage(_ image: SwatchImage) -> CGImage? {
            guard image.width > 0, image.height > 0, let space = CGColorSpace(name: CGColorSpace.sRGB) else {
                return nil
            }
            var pixels = image.rgba
            return pixels.withUnsafeMutableBytes { raw -> CGImage? in
                CGContext(
                    data: raw.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                    bytesPerRow: image.width * 4, space: space,
                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
            }
        }
    }
#endif
