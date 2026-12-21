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
    }
#endif
