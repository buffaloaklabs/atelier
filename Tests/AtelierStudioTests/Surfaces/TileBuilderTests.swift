import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The straight unit built from one repeat (decision 1187).
struct TileBuilderTests {
    /// A repeat whose every pixel differs from its neighbors, so any misplaced pixel shows.
    private static let repeatImage: SwatchImage = {
        let width = 12
        let height = 10
        var rgba = [UInt8](repeating: 255, count: width * height * 4)
        for y in 0..<height {
            for x in 0..<width {
                let offset = (y * width + x) * 4
                rgba[offset] = UInt8(x * 20)
                rgba[offset + 1] = UInt8(y * 25)
                rgba[offset + 2] = UInt8((x * 7 + y * 13) % 256)
            }
        }
        return SwatchImage(width: width, height: height, rgba: rgba)
    }()

    private func pixel(_ image: SwatchImage, _ x: Int, _ y: Int) -> [UInt8] {
        let offset = (y * image.width + x) * 4
        return Array(image.rgba[offset..<offset + 4])
    }

    @Test func aStraightUnitIsTheRepeat() {
        #expect(TileBuilder.unit(from: Self.repeatImage, match: .straight) == Self.repeatImage)
    }

    @Test func aHalfDropUnitIsTwiceAsWideWithTheRightHalfDropped() {
        let source = Self.repeatImage
        let unit = TileBuilder.unit(from: source, match: .halfDrop)
        let width = source.width
        let height = source.height
        #expect(unit.width == 2 * width && unit.height == height)
        for y in 0..<height {
            for x in 0..<width {
                #expect(pixel(unit, x, y) == pixel(source, x, y))
                let dropped = ((y - height / 2) % height + height) % height
                #expect(pixel(unit, width + x, y) == pixel(source, x, dropped))
            }
        }
    }

    @Test(arguments: [2, 3, 4])
    func anOffsetUnitShiftsEachRow(denominator: Int) {
        let source = Self.repeatImage
        let unit = TileBuilder.unit(from: source, match: .offset(denominator: denominator))
        let width = source.width
        let height = source.height
        #expect(unit.width == width && unit.height == denominator * height)
        for row in 0..<denominator {
            let shift = row * width / denominator
            for y in 0..<height {
                for x in 0..<width {
                    #expect(pixel(unit, (x + shift) % width, row * height + y) == pixel(source, x, y))
                }
            }
        }
    }

    @Test func theUnitTilesSeamlesslyAgainstTheDrawnLattice() throws {
        let drawn = MadeUpSwatches.lattice(cell: (40, 56), shear: 2, across: 6, down: 5)
        let found = try RepeatFinder.find(in: drawn).get()
        #expect(found.shear == 2)
        #expect(found.crop.width == 40 && found.crop.height == 56)
        let unit = TileBuilder.unit(from: drawn.cropped(found.crop), match: .halfDrop)
        // The unit starts at the crop's own phase in the drawn lattice, so it must equal the drawn image there.
        let expected = drawn.cropped(
            SurfaceTile.PixelRect(x: found.crop.x, y: found.crop.y, width: unit.width, height: unit.height))
        #expect(expected.width == unit.width && expected.height == unit.height)
        var worst = 0
        for index in unit.rgba.indices {
            worst = max(worst, abs(Int(unit.rgba[index]) - Int(expected.rgba[index])))
        }
        #expect(worst <= 2)
    }

    @Test func aHalfBrickAndAHalfDropBuildTheSameStraightUnit() throws {
        // A half drop turned a quarter is a half brick, `offset(denominator: 2)`, of 56 × 40 cells.
        let drawn = MadeUpSwatches.lattice(cell: (40, 56), shear: 2, across: 6, down: 5).turnedQuarter()
        let found = try RepeatFinder.find(in: drawn).get()
        #expect(found.shear == 2)
        let brickCrop = RepeatFinder.crop(of: found, as: .offset(denominator: 2))
        let dropCrop = RepeatFinder.crop(of: found, as: .halfDrop)
        let brick = TileBuilder.unit(from: drawn.cropped(brickCrop), match: .offset(denominator: 2))
        let drop = TileBuilder.unit(from: drawn.cropped(dropCrop), match: .halfDrop)
        #expect(brick.width == 56 && brick.height == 80)
        #expect(drop.width == brick.width && drop.height == brick.height)
        // Each unit starts at its own crop's phase, so the two agree once shifted by the crops' offset.
        let shiftX = brickCrop.x - dropCrop.x
        let shiftY = brickCrop.y - dropCrop.y
        var worst = 0
        for y in 0..<brick.height {
            for x in 0..<brick.width {
                let fromX = ((x + shiftX) % drop.width + drop.width) % drop.width
                let fromY = ((y + shiftY) % drop.height + drop.height) % drop.height
                for channel in 0..<4 {
                    let a = Int(brick.rgba[(y * brick.width + x) * 4 + channel])
                    let b = Int(drop.rgba[(fromY * drop.width + fromX) * 4 + channel])
                    worst = max(worst, abs(a - b))
                }
            }
        }
        #expect(worst <= 2)
    }

    private static let digest = "3f9a0c4e1b7d2a65" + String(repeating: "0", count: 48)

    @Test(arguments: [0.0, 87.0])
    func aPlankUnitIsWholePlanksAcrossWithTheGrainAlongS(angle: Double) throws {
        let drawn = MadeUpSwatches.planks(
            widths: Array(repeating: 40, count: 6), length: 600, buttJoints: true, seamStrength: 0.6,
            streakStrength: 0.3, angleDegrees: angle)
        let found = try PlankFinder.find(in: drawn).get()
        let unit = TileBuilder.plankUnit(from: drawn, finding: found, seedDigest: Self.digest)
        #expect(abs(Double(unit.height) - Double(found.count) * found.spacing) <= 1)
        let alongGrain = found.grainVertical ? found.crop.height : found.crop.width
        #expect(unit.width == alongGrain)
    }

    @Test func thePlankShiftIsStaggeredAndRepeatable() throws {
        let drawn = MadeUpSwatches.planks(
            widths: Array(repeating: 40, count: 6), length: 600, buttJoints: false, seamStrength: 0.6,
            streakStrength: 0.3)
        let found = try PlankFinder.find(in: drawn).get()
        let shifts = TileBuilder.plankShifts(count: found.count, length: found.crop.width, seedDigest: Self.digest)
        #expect(shifts.count == found.count)
        #expect(Set(shifts).count == shifts.count)
        #expect(shifts.allSatisfy { $0 >= 0 && $0 < found.crop.width })
        // Neighbors stand apart, the last and the first too, since the unit repeats down the floor.
        let clearance = Int(TileBuilder.minimumStagger * Double(found.crop.width))
        for (index, shift) in shifts.enumerated() {
            let next = shifts[(index + 1) % shifts.count]
            let apart = abs(shift - next)
            #expect(min(apart, found.crop.width - apart) >= clearance)
        }
        let unit = TileBuilder.plankUnit(from: drawn, finding: found, seedDigest: Self.digest)
        #expect(unit == TileBuilder.plankUnit(from: drawn, finding: found, seedDigest: Self.digest))
        // Each strip of the unit, its first and last rows included, is the straightened crop's strip shifted
        // cyclically by its own amount.
        let (straight, bounds) = TileBuilder.plankStrips(from: drawn, finding: found)
        #expect(bounds.count == found.count + 1 && bounds.first == 0 && bounds.last == unit.height)
        for (strip, shift) in shifts.enumerated() {
            for y in [bounds[strip], bounds[strip] + 4, bounds[strip + 1] - 1] {
                for x in stride(from: 0, to: unit.width, by: 37) {
                    #expect(pixel(unit, (x + shift) % unit.width, y) == pixel(straight, x, y))
                }
            }
        }
        let other = TileBuilder.plankUnit(
            from: drawn, finding: found, seedDigest: "77" + String(repeating: "1", count: 62))
        #expect(other != unit)
    }

    @Test func eachBoundIsTheEdgeBetweenASeamsTwoDarkRows() throws {
        // The drawn seams lie between rows 40k − 1 and 40k, and the crop starts at the first seam's row, 1, so the
        // bounds must be exactly 39, 79, 119, 159 and 199; a bound one row off fails.
        let drawn = MadeUpSwatches.planks(
            widths: Array(repeating: 40, count: 6), length: 600, buttJoints: true, seamStrength: 0.6,
            streakStrength: 0.3)
        let found = try PlankFinder.find(in: drawn).get()
        #expect(found.crop.y == 1 && found.count == 6)
        let (_, bounds) = TileBuilder.plankStrips(from: drawn, finding: found)
        #expect(bounds == [0, 39, 79, 119, 159, 199, found.crop.height])
    }

    @Test(arguments: [0.0, 3.0, 87.0])
    func aUnitRebuiltFromTheStoredPlankEqualsTheOneBuiltFromTheFinding(angle: Double) throws {
        let drawn = MadeUpSwatches.planks(
            widths: Array(repeating: 40, count: 6), length: 600, buttJoints: true, seamStrength: 0.6,
            streakStrength: 0.3, angleDegrees: angle)
        let found = try PlankFinder.find(in: drawn).get()
        let stored = found.plank(faceWidth: 0.127)
        #expect((stored.slope == nil) == (found.slope == 0))
        // Through the contract's coding, as the tile is saved and read again.
        let data = try ContractCoding.encoder.encode(stored)
        let read = try ContractCoding.decoder.decode(SurfaceTile.Plank.self, from: data)
        let rebuilt = TileBuilder.plankUnit(from: drawn, plank: read, crop: found.crop, seedDigest: Self.digest)
        #expect(rebuilt == TileBuilder.plankUnit(from: drawn, finding: found, seedDigest: Self.digest))
    }

    @Test func theFinderNeverStoresASlopeTheTileRefuses() {
        #expect(
            abs(
                tan((PlankFinder.axisTolerance + PlankFinder.slopeRefinementDegrees) * .pi / 180)
                    - SurfaceTile.Plank.maximumSlope) < 1e-12)
    }

    @Test func theFallbackShiftIsExplicitWhenTheDrawsRunOut() {
        // Five strips three pixels long cannot all stand apart; every strip still gets a shift in range, and the
        // same digest gives the same shifts.
        let shifts = TileBuilder.plankShifts(count: 5, length: 3, seedDigest: Self.digest)
        #expect(shifts.count == 5 && shifts.allSatisfy { (0..<3).contains($0) })
        #expect(shifts == TileBuilder.plankShifts(count: 5, length: 3, seedDigest: Self.digest))
    }

    /// The mean luma of three columns around `x`, clamped, at row `y`.
    private func columnLuma(_ luma: [Double], width: Int, _ x: Int, _ y: Int) -> Double {
        (-1...1).map { luma[y * width + min(max(x + $0, 0), width - 1)] }.reduce(0, +) / 3
    }

    @Test(arguments: [3.0, 87.0])
    func aSlantedSwatchIsStraightenedSoTheUnitWrapsWithoutAStep(angle: Double) throws {
        let drawn = MadeUpSwatches.planks(
            widths: Array(repeating: 40, count: 6), length: 600, buttJoints: false, seamStrength: 0.6,
            streakStrength: 0.3, angleDegrees: angle)
        let found = try PlankFinder.find(in: drawn).get()
        let (straight, bounds) = TileBuilder.plankStrips(from: drawn, finding: found)
        let luma = straight.luminance()
        let width = straight.width
        // Each inner bound is exactly the edge between its seam's two dark rows across the whole length, and stays on
        // the seam at both ends of it. An end column may read one row off, since the shear moves whole rows and
        // leaves up to half a row of the drawn slope, but the bound never may.
        func rowMean(_ row: Int) -> Double {
            (0..<width).map { luma[row * width + $0] }.reduce(0, +) / Double(width)
        }
        for bound in bounds.dropFirst().dropLast() {
            let rows = max(bound - 3, 1)...min(bound + 3, straight.height - 1)
            #expect(rows.min { rowMean($0 - 1) + rowMean($0) < rowMean($1 - 1) + rowMean($1) } == bound)
            for x in [0, width - 1] {
                func pair(_ row: Int) -> Double {
                    columnLuma(luma, width: width, x, row - 1) + columnLuma(luma, width: width, x, row)
                }
                #expect(abs((rows.min { pair($0) < pair($1) } ?? -10) - bound) <= 1)
            }
        }
        // Each strip's first and last columns match: no step at the wrap. The swatch cut without the shear does not.
        func wrapDifference(_ image: SwatchImage) -> Double {
            let values = image.luminance()
            var worst = 0.0
            for strip in 0..<found.count {
                var sum = 0.0
                for y in bounds[strip]..<bounds[strip + 1] {
                    sum += abs(
                        columnLuma(values, width: image.width, 1, y)
                            - columnLuma(values, width: image.width, image.width - 2, y))
                }
                worst = max(worst, sum / Double(bounds[strip + 1] - bounds[strip]))
            }
            return worst
        }
        #expect(wrapDifference(straight) <= 0.05)
        var unsheared = found
        unsheared.slope = 0
        #expect(
            wrapDifference(TileBuilder.plankStrips(from: drawn, finding: unsheared).0) > 2 * wrapDifference(straight))
    }

    @Test func aQuarterTurnMovesTheTopRowToTheRightColumn() {
        let source = Self.repeatImage
        let turned = source.turnedQuarter()
        #expect(turned.width == source.height && turned.height == source.width)
        for y in 0..<source.height {
            for x in 0..<source.width {
                #expect(pixel(turned, source.height - 1 - y, x) == pixel(source, x, y))
            }
        }
        #expect(turned.turnedQuarter().turnedQuarter().turnedQuarter().turnedQuarter() == turned)
    }

    @Test func aCropIsCutToTheImage() {
        let source = Self.repeatImage
        let inside = source.cropped(SurfaceTile.PixelRect(x: 2, y: 3, width: 4, height: 5))
        #expect(inside.width == 4 && inside.height == 5)
        #expect(pixel(inside, 1, 2) == pixel(source, 3, 5))
        let reaching = source.cropped(SurfaceTile.PixelRect(x: 10, y: -2, width: 8, height: 4))
        #expect(reaching.width == 2 && reaching.height == 2)
        let outside = source.cropped(SurfaceTile.PixelRect(x: 40, y: 40, width: 8, height: 4))
        #expect(outside.width == 0 && outside.height == 0 && outside.rgba.isEmpty)
    }

    @Test func lumaUsesRecSevenOhNineWeights() {
        let image = SwatchImage(width: 2, height: 1, rgba: [255, 0, 0, 255, 0, 0, 255, 255])
        let luma = image.luminance()
        #expect(abs(luma[0] - 0.2126) < 1e-12)
        #expect(abs(luma[1] - 0.0722) < 1e-12)
    }
}
