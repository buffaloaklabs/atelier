#if os(macOS)
    import AtelierStudio
    import Foundation
    import Testing

    @testable import AtelierStudioUI

    /// The app's swatch coder (decision 1189): a swatch decoded and a unit encoded through ImageIO, in memory.
    struct SwatchImageCoderTests {
        /// A made-up 8 × 4 swatch of opaque pixels, each a different color.
        private static let swatch: SwatchImage = {
            var rgba: [UInt8] = []
            for index in 0..<32 {
                let red = UInt8((index * 7) % 256)
                let green = UInt8(255 - index * 5)
                let blue = UInt8((index * 13) % 256)
                rgba += [red, green, blue, 255]
            }
            return SwatchImage(width: 8, height: 4, rgba: rgba)
        }()

        @Test func pngRoundTripsPixels() throws {
            let coder = SwatchImageCoder()
            let data = try #require(coder.png(Self.swatch))
            #expect(data.starts(with: [0x89, 0x50, 0x4E, 0x47]))
            #expect(coder.decode(data) == Self.swatch)
        }

        @Test func notAnImageDecodesAsNil() {
            let coder = SwatchImageCoder()
            #expect(coder.decode(Data("<html><body>Not found</body></html>".utf8)) == nil)
            #expect(coder.decode(Data()) == nil)
        }

        /// An image over the cap is refused from its header: the 8 × 4 swatch decodes under a cap of 32 pixels and not
        /// under 31.
        @Test func anImageOverThePixelCapIsRefused() throws {
            let data = try #require(SwatchImageCoder().png(Self.swatch))
            #expect(SwatchImageCoder(maximumPixels: 32).decode(data) == Self.swatch)
            #expect(SwatchImageCoder(maximumPixels: 31).decode(data) == nil)
        }

        /// A crop of a JPEG photo is stored as JPEG at quality 0.9 (decision 1196): a drawn 64 × 48 image of smooth
        /// gradients decodes to the same size, each channel within 8 levels of the original.
        @Test func jpegDecodesToTheSameSizeAndNearlyTheSamePixels() throws {
            var rgba: [UInt8] = []
            for y in 0..<48 {
                for x in 0..<64 {
                    rgba += [UInt8(40 + x * 3), UInt8(60 + y * 3), UInt8(200 - (x + y)), 255]
                }
            }
            let image = SwatchImage(width: 64, height: 48, rgba: rgba)
            let coder = SwatchImageCoder()
            let data = try #require(coder.jpeg(image))
            #expect(data.starts(with: [0xFF, 0xD8, 0xFF]))
            let decoded = try #require(coder.decode(data))
            #expect(decoded.width == 64 && decoded.height == 48)
            let largest = zip(decoded.rgba, image.rgba).map { abs(Int($0) - Int($1)) }.max() ?? 0
            #expect(largest <= 8, "largest difference \(largest)")
        }
    }
#endif
