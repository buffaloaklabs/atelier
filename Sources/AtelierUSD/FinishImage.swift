#if os(macOS)
    import CoreGraphics
    import Foundation
    import ImageIO
    import UniformTypeIdentifiers

    /// A texture's pixels read and written as 8-bit RGBA, rows from the top, in sRGB, through ImageIO.
    public enum FinishImage {
        public static func read(_ url: URL) -> (width: Int, height: Int, rgba: [UInt8])? {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            return read(source)
        }

        /// The pixels of an image's bytes, as a paste hands them over (decision 859).
        public static func read(data: Data) -> (width: Int, height: Int, rgba: [UInt8])? {
            guard let source = CGImageSourceCreateWithData(data as CFData, nil) else { return nil }
            return read(source)
        }

        private static func read(_ source: CGImageSource) -> (width: Int, height: Int, rgba: [UInt8])? {
            guard let image = CGImageSourceCreateImageAtIndex(source, 0, nil), image.width > 0, image.height > 0,
                let space = CGColorSpace(name: CGColorSpace.sRGB)
            else { return nil }
            var pixels = [UInt8](repeating: 0, count: image.width * image.height * 4)
            let drawn = pixels.withUnsafeMutableBytes { raw -> Bool in
                guard
                    let context = CGContext(
                        data: raw.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                        bytesPerRow: image.width * 4, space: space,
                        bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)
                else { return false }
                context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
                return true
            }
            return drawn ? (image.width, image.height, pixels) : nil
        }

        @discardableResult
        public static func writePNG(_ rgba: [UInt8], width: Int, height: Int, to url: URL) -> Bool {
            var pixels = rgba
            guard let space = CGColorSpace(name: CGColorSpace.sRGB) else { return false }
            let image = pixels.withUnsafeMutableBytes { raw -> CGImage? in
                CGContext(
                    data: raw.baseAddress, width: width, height: height, bitsPerComponent: 8, bytesPerRow: width * 4,
                    space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?.makeImage()
            }
            guard let image,
                let destination = CGImageDestinationCreateWithURL(
                    url as CFURL, UTType.png.identifier as CFString, 1, nil)
            else { return false }
            CGImageDestinationAddImage(destination, image, nil)
            return CGImageDestinationFinalize(destination)
        }
    }
#endif
