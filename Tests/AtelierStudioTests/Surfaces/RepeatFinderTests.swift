import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Finding a drawn swatch's repeating lattice: straight, half drop and offset, lit, refused and at extreme sizes
/// (decision 1187).
struct RepeatFinderTests {
    private func finding(_ image: SwatchImage) throws -> RepeatFinding {
        try RepeatFinder.find(in: image).get()
    }

    private func expectInside(_ crop: SurfaceTile.PixelRect, _ image: SwatchImage) {
        #expect(crop.x >= 0 && crop.y >= 0)
        #expect(crop.width >= 1 && crop.height >= 1)
        #expect(crop.x + crop.width <= image.width)
        #expect(crop.y + crop.height <= image.height)
    }

    @Test func findsAStraightLattice() throws {
        let image = MadeUpSwatches.lattice(cell: (40, 56), shear: 1, across: 6, down: 5)
        let found = try finding(image)
        #expect(abs(found.periodX - 40) <= 1)
        #expect(abs(found.periodY - 56) <= 1)
        #expect(found.shear == 1)
        #expect(found.score >= RepeatFinder.minimumScore)
        #expect(abs(found.repeatsAcross - 6) < 0.2)
        #expect(abs(found.repeatsDown - 5) < 0.2)
    }

    @Test func findsAHalfDrop() throws {
        let image = MadeUpSwatches.lattice(cell: (40, 56), shear: 2, across: 6, down: 5)
        let found = try finding(image)
        #expect(found.shear == 2)
        let size = RepeatFinder.repeatSize(of: found, as: .halfDrop)
        #expect(abs(size.width - 40) <= 1)
        #expect(abs(size.height - 56) <= 1)
        #expect(abs(Double(found.crop.width) - 40) <= 1)
        #expect(abs(Double(found.crop.height) - 56) <= 1)
    }

    @Test func findsAnOffsetOfThree() throws {
        let image = MadeUpSwatches.lattice(cell: (48, 40), shear: 3, across: 5, down: 8)
        let found = try finding(image)
        #expect(found.shear == 3)
        let size = RepeatFinder.repeatSize(of: found, as: .offset(denominator: 3))
        #expect(abs(size.width - 48) <= 1)
        #expect(abs(size.height - 40) <= 1)
        #expect(abs(found.periodY - 120) <= 1.5)
    }

    @Test func findsAnOffsetOfFour() throws {
        let image = MadeUpSwatches.lattice(cell: (48, 40), shear: 4, across: 5, down: 10)
        let found = try finding(image)
        #expect(found.shear == 4)
        let size = RepeatFinder.repeatSize(of: found, as: .offset(denominator: 4))
        #expect(abs(size.width - 48) <= 1)
        #expect(abs(size.height - 40) <= 1)
    }

    @Test func fewerThanTwoRepeatsIsRefused() {
        let drawn = MadeUpSwatches.lattice(cell: (40, 56), shear: 1, across: 3, down: 3)
        let image = drawn.cropped(SurfaceTile.PixelRect(x: 0, y: 0, width: 60, height: 168))
        guard case .failure(.tooFewRepeats(let across, let down)) = RepeatFinder.find(in: image) else {
            Issue.record("expected too few repeats, got \(RepeatFinder.find(in: image))")
            return
        }
        #expect(abs(across - 1.5) < 0.1)
        #expect(abs(down - 3) < 0.1)
    }

    @Test func aGradientLitLatticeIsStillFound() throws {
        let image = MadeUpSwatches.lattice(
            cell: (40, 56), shear: 1, across: 6, down: 5, gradient: 0.6, noise: 0.08, seed: 3)
        let found = try finding(image)
        #expect(abs(found.periodX - 40) <= 1)
        #expect(abs(found.periodY - 56) <= 1)
        #expect(found.shear == 1)
    }

    @Test(arguments: [(240, 280, 0.0), (240, 280, 0.08), (512, 512, 0.0), (512, 512, 0.08)])
    func aGradientAloneHasNoLattice(size: (width: Int, height: Int, noise: Double)) {
        let image = Self.gradient(width: size.width, height: size.height, strength: 0.6, noise: size.noise)
        #expect(RepeatFinder.find(in: image) == .failure(.noLattice))
    }

    @Test func aRepeatFinerThanTheOriginRadiusIsRefusedNotReadAsItsMultiple() {
        let image = MadeUpSwatches.lattice(cell: (4, 10), shear: 1, across: 16, down: 6)
        #expect(RepeatFinder.find(in: image) == .failure(.noLattice))
    }

    @Test func aFlatImageHasNoLattice() {
        let image = SwatchImage(width: 64, height: 64, rgba: [UInt8](repeating: 128, count: 64 * 64 * 4))
        #expect(RepeatFinder.find(in: image) == .failure(.noLattice))
    }

    @Test(arguments: [(40, 40), (2000, 60), (4096, 4096)])
    func extremeSwatchSizesNeverCrashOrCropOutside(size: (width: Int, height: Int)) {
        let cell = (width: max(size.width / 16, 4), height: max(size.height / 4, 4))
        let drawn = MadeUpSwatches.lattice(
            cell: cell, shear: 1, across: (size.width + cell.width - 1) / cell.width,
            down: (size.height + cell.height - 1) / cell.height)
        let image = drawn.cropped(SurfaceTile.PixelRect(x: 0, y: 0, width: size.width, height: size.height))
        #expect(image.width == size.width && image.height == size.height)
        switch RepeatFinder.find(in: image) {
        case .success(let found):
            expectInside(found.crop, image)
            #expect(found.periodX < Double(image.width))
            #expect(found.periodY < Double(image.height))
        case .failure(let refusal):
            if size.width == 2000 {
                // Analyzed at 500 × 15, under `minimumAnalysisSide`.
                #expect(refusal == .tooSmall)
            }
        }
        if size.width == 2000 {
            #expect(RepeatFinder.find(in: image) == .failure(.tooSmall))
        }
    }

    @Test(arguments: [1, 2, 3])
    func theCropIsInsideTheInput(shear: Int) throws {
        let image = MadeUpSwatches.lattice(cell: (48, 40), shear: shear, across: 5, down: 9)
        let odd = image.cropped(SurfaceTile.PixelRect(x: 0, y: 0, width: 237, height: 353))
        let found = try finding(odd)
        expectInside(found.crop, odd)
        #expect(found.periodX < Double(odd.width) / 2 && found.periodY < Double(odd.height) / 2)
    }

    @Test func aHalfBrickCropAgreesWithItsRepeatSize() throws {
        // A half drop turned a quarter is a half brick: rows of 56 × 40 cells, each shifted by half a cell.
        let image = MadeUpSwatches.lattice(cell: (40, 56), shear: 2, across: 6, down: 5).turnedQuarter()
        let found = try finding(image)
        #expect(found.shear == 2)
        let brick = RepeatFinder.crop(of: found, as: .offset(denominator: 2))
        let size = RepeatFinder.repeatSize(of: found, as: .offset(denominator: 2))
        #expect(brick.width == Int(size.width.rounded()) && brick.height == Int(size.height.rounded()))
        #expect(brick.width == 56 && brick.height == 40)
        expectInside(brick, image)
        #expect(RepeatFinder.crop(of: found, as: .halfDrop) == found.crop)
    }

    @Test func aRepeatsSizeFollowsTheMatch() {
        let found = RepeatFinding(
            periodX: 80, periodY: 120, shear: 2, crop: SurfaceTile.PixelRect(x: 0, y: 0, width: 40, height: 120),
            repeatsAcross: 3, repeatsDown: 2, score: 9)
        #expect(RepeatFinder.repeatSize(of: found, as: .straight) == (80, 120))
        #expect(RepeatFinder.repeatSize(of: found, as: .halfDrop) == (40, 120))
        #expect(RepeatFinder.repeatSize(of: found, as: .offset(denominator: 3)) == (80, 40))
    }

    /// A plain color lit by a diagonal gradient, with optional noise: no pattern at all.
    static func gradient(width: Int, height: Int, strength: Double, noise: Double) -> SwatchImage {
        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        var state: UInt64 = 11
        for y in 0..<height {
            for x in 0..<width {
                let light = 1 - strength * (Double(x) / Double(width) + Double(y) / Double(height)) / 2
                state = state &* 6_364_136_223_846_793_005 &+ 1_442_695_040_888_963_407
                let jitter = (Double(state >> 11) / Double(1 << 53) * 2 - 1) * noise
                let base = [0.8, 0.7, 0.6]
                for channel in 0..<3 {
                    let value = min(max(base[channel] * light + jitter, 0), 1)
                    rgba[(y * width + x) * 4 + channel] = UInt8((value * 255).rounded())
                }
            }
        }
        return SwatchImage(width: width, height: height, rgba: rgba)
    }
}
