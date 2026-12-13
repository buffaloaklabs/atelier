import AtelierCore
import Foundation
import Testing

@testable import AtelierUSD

/// A fabric's color from a swatch or a photo (decision 547), over images drawn in the test.
struct FinishColorSamplerTests {
    private static func image(width: Int, height: Int, _ color: (Int, Int) -> (UInt8, UInt8, UInt8)) -> [UInt8] {
        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let (r, g, b) = color(x, y)
                let i = (y * width + x) * 4
                (rgba[i], rgba[i + 1], rgba[i + 2]) = (r, g, b)
            }
        }
        return rgba
    }

    private static func distance(_ a: LabColor, _ b: LabColor) -> Double {
        ((a.l - b.l) * (a.l - b.l) + (a.a - b.a) * (a.a - b.a) + (a.b - b.b) * (a.b - b.b)).squareRoot()
    }

    @Test func aSwatchsColorIsItsMiddle() throws {
        // A gray border a fifth of the side around a green center.
        let side = 100
        let rgba = Self.image(width: side, height: side) { x, y in
            let border = min(x, y, side - 1 - x, side - 1 - y) < 20
            return border ? (128, 128, 128) : (40, 140, 60)
        }
        let color = try #require(FinishColorSampler.swatchColor(rgba, width: side, height: side))
        #expect(Self.distance(color, LabColor(red: 40 / 255, green: 140 / 255, blue: 60 / 255)) < 1)
    }

    @Test func aPhotosFabricIsItsLargestColorOffTheWhiteGround() throws {
        // A white ground, a large blue body and a small dark base.
        let (width, height) = (200, 160)
        let rgba = Self.image(width: width, height: height) { x, y in
            if y >= 130, x >= 50, x < 150 { return (30, 25, 20) }
            if y >= 30, y < 130, x >= 30, x < 170 { return (60, 90, 160) }
            return (250, 250, 250)
        }
        let color = try #require(FinishColorSampler.fabricColor(inPhoto: rgba, width: width, height: height))
        #expect(Self.distance(color, LabColor(red: 60 / 255, green: 90 / 255, blue: 160 / 255)) < 2)
    }

    @Test func aPhotoOfOnlyGroundHasNoFabricColor() {
        let rgba = Self.image(width: 40, height: 40) { _, _ in (250, 250, 250) }
        #expect(FinishColorSampler.fabricColor(inPhoto: rgba, width: 40, height: 40) == nil)
    }

    /// A Nix reading's swatch is the median of its top left (decision 859): dark text at the lower left and a mark
    /// at the lower right are left out, and a few stray pixels inside the region do not move it.
    @Test func aNixSwatchIsTheMedianOfItsTopLeft() {
        let (width, height) = (200, 100)
        let rgba = Self.image(width: width, height: height) { x, y in
            if y > 70 { return (30, 30, 30) }  // the text and the mark
            if x < 5 && y < 5 { return (255, 0, 0) }  // a few stray pixels
            return (0xEC, 0xE9, 0xDF)
        }
        #expect(FinishColorSampler.nixSwatchHex(rgba, width: width, height: height) == "ECE9DF")
        #expect(FinishColorSampler.nixSwatchHex([], width: 0, height: 0) == nil)
    }
}
