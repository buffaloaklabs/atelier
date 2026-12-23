import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// An image's mean color (decision 1270).
struct SwatchImageTests {
    /// `width × height` pixels, each what `pixel` gives for its column and row.
    private func image(
        _ width: Int, _ height: Int, pixel: (Int, Int) -> (UInt8, UInt8, UInt8, UInt8)
    ) -> SwatchImage {
        var rgba: [UInt8] = []
        for y in 0..<height {
            for x in 0..<width {
                let (red, green, blue, alpha) = pixel(x, y)
                rgba += [red, green, blue, alpha]
            }
        }
        return SwatchImage(width: width, height: height, rgba: rgba)
    }

    /// Within the 64 pixels, past them, and long and thin.
    @Test(arguments: [(1, 1), (40, 30), (300, 200), (500, 3)])
    func meanColorOfAFlatImageIsItsColor(width: Int, height: Int) throws {
        let mean = try #require(image(width, height) { _, _ in (0x4F, 0x6B, 0x57, 255) }.meanColor())
        #expect(mean.deltaE2000(try #require(LabColor(srgbHex: "#4F6B57"))) < 0.5)
    }

    @Test func theMeanIsTakenInLab() throws {
        let mean = try #require(image(2, 1) { x, _ in x == 0 ? (0, 0, 0, 255) : (255, 255, 255, 255) }.meanColor())
        #expect(abs(mean.l - 50) < 0.1)
        #expect(abs(mean.a) < 0.1 && abs(mean.b) < 0.1)
    }

    @Test func transparentPixelsAreSkipped() throws {
        let green = try #require(LabColor(srgbHex: "#4F6B57"))
        let mean = try #require(
            image(10, 10) { x, _ in x < 5 ? (0x4F, 0x6B, 0x57, 255) : (0, 0, 0, 127) }.meanColor())
        #expect(mean.deltaE2000(green) < 0.5)
        #expect(image(10, 10) { _, _ in (0, 0, 0, 0) }.meanColor() == nil)
        #expect(SwatchImage(width: 0, height: 0, rgba: []).meanColor() == nil)
    }

    /// The coders hand over premultiplied pixels, so a pixel half see-through holds half its color, and scaling down
    /// mixes a clear edge into its neighbors: neither may darken the mean.
    @Test func aTranslucentPixelKeepsItsColor() throws {
        let green = try #require(LabColor(srgbHex: "#50A058"))
        let half = try #require(image(4, 4) { _, _ in (0x28, 0x50, 0x2C, 128) }.meanColor())
        #expect(half.deltaE2000(green) < 1)
        let edged = try #require(
            image(200, 200) { x, _ in x < 101 ? (0x50, 0xA0, 0x58, 255) : (0, 0, 0, 0) }.meanColor())
        #expect(edged.deltaE2000(green) < 1)
    }
}
