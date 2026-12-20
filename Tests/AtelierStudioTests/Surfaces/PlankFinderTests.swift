import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Counting a drawn plank floor's planks: even planks, butt joints, strong streaks over faint seams, too few planks, an
/// irregular swatch and grain near and off the axes (decision 1188).
struct PlankFinderTests {
    private func finding(_ image: SwatchImage) throws -> PlankFinding {
        try PlankFinder.find(in: image).get()
    }

    private func refusal(_ image: SwatchImage) -> PlankRefusal? {
        if case .failure(let refusal) = PlankFinder.find(in: image) { return refusal }
        return nil
    }

    @Test func findsSixEvenPlanks() throws {
        let image = MadeUpSwatches.planks(
            widths: Array(repeating: 40, count: 6), length: 600, buttJoints: false, seamStrength: 0.6,
            streakStrength: 0.3)
        let found = try finding(image)
        #expect(!found.grainVertical)
        #expect(abs(found.spacing - 40) <= 1.5)
        #expect(found.count == 6)
        #expect(found.seams.count == 7)
        #expect(found.seams == found.seams.sorted())
        #expect(found.crop.x == 0 && found.crop.width == 600)
        #expect(abs(Double(found.crop.height) - 6 * found.spacing) <= 1)
    }

    @Test func findsPlanksWithButtJoints() throws {
        let image = MadeUpSwatches.planks(
            widths: Array(repeating: 40, count: 6), length: 600, buttJoints: true, seamStrength: 0.6,
            streakStrength: 0.3, seed: 7)
        let found = try finding(image)
        #expect(!found.grainVertical)
        #expect(abs(found.spacing - 40) <= 1.5)
        #expect(found.count == 6)
    }

    @Test(arguments: [UInt64(1), 2, 3, 4, 5])
    func strongStreaksAndFaintSeamsNeverGiveAHarmonic(seed: UInt64) {
        let image = MadeUpSwatches.planks(
            widths: Array(repeating: 40, count: 6), length: 600, buttJoints: false, seamStrength: 0.15,
            streakStrength: 0.8, seed: seed)
        switch PlankFinder.find(in: image) {
        case .failure(let refusal):
            #expect(refusal == .noConsistentSpacing)
        case .success(let found):
            #expect(abs(found.spacing - 40) <= 1.5)
        }
    }

    @Test func onePlankIsRefused() {
        let image = MadeUpSwatches.planks(
            widths: [40], length: 600, buttJoints: false, seamStrength: 0.6, streakStrength: 0.3)
        #expect(refusal(image) == .tooFewPlanks(1))
    }

    @Test func twoPlanksAreRefused() {
        let image = MadeUpSwatches.planks(
            widths: [40, 40], length: 600, buttJoints: false, seamStrength: 0.6, streakStrength: 0.3)
        #expect(refusal(image) == .tooFewPlanks(2))
    }

    @Test func aDoubledSpacingIsRefusedWhenOneInteriorSeamIsFaint() {
        // Six 40-pixel planks with the seam at rows 119 and 120 painted over by the rows beside it: the 80-pixel
        // spacing that skips it still leaves the seams at 40 and 200 unexplained, so it must not be read.
        var image = MadeUpSwatches.planks(
            widths: Array(repeating: 40, count: 6), length: 600, buttJoints: false, seamStrength: 0.6,
            streakStrength: 0.3)
        let rowBytes = image.width * 4
        for (target, source) in [(119, 118), (120, 121)] {
            for index in 0..<rowBytes {
                image.rgba[target * rowBytes + index] = image.rgba[source * rowBytes + index]
            }
        }
        switch PlankFinder.find(in: image) {
        case .failure(let refusal):
            #expect(refusal == .noConsistentSpacing)
        case .success(let found):
            #expect(abs(found.spacing - 40) <= 1.5)
        }
    }

    @Test func anIrregularSwatchIsRefused() {
        let image = MadeUpSwatches.planks(
            widths: [30, 52, 38, 61, 44], length: 600, buttJoints: false, seamStrength: 0.6, streakStrength: 0.3)
        #expect(refusal(image) == .noConsistentSpacing)
    }

    @Test func nearAxisGrainIsSnapped() throws {
        let nearHorizontal = MadeUpSwatches.planks(
            widths: Array(repeating: 40, count: 6), length: 600, buttJoints: false, seamStrength: 0.6,
            streakStrength: 0.3, angleDegrees: 3)
        let horizontal = try finding(nearHorizontal)
        #expect(!horizontal.grainVertical)
        #expect(abs(horizontal.spacing - 40) <= 1.5)
        // The shear leaves about 16 rows empty at each side, so the edge seams fall outside the band: four planks.
        #expect(horizontal.count == 4)
        #expect(abs(atan(horizontal.slope) * 180 / .pi + 3) <= 0.25)

        let nearVertical = MadeUpSwatches.planks(
            widths: Array(repeating: 40, count: 6), length: 600, buttJoints: false, seamStrength: 0.6,
            streakStrength: 0.3, angleDegrees: 87)
        let vertical = try finding(nearVertical)
        #expect(vertical.grainVertical)
        #expect(abs(vertical.spacing - 40) <= 1.5)
        #expect(vertical.count == 14)
        #expect(abs(atan(vertical.slope) * 180 / .pi - 3) <= 0.25)
        // The crop runs whole planks across x and the image's full height along the grain.
        #expect(vertical.crop.y == 0 && vertical.crop.height == nearVertical.height)
        #expect(abs(Double(vertical.crop.width) - Double(vertical.count) * vertical.spacing) <= 1)
    }

    @Test func offAxisGrainIsRefused() {
        let image = MadeUpSwatches.planks(
            widths: Array(repeating: 40, count: 6), length: 600, buttJoints: false, seamStrength: 0.6,
            streakStrength: 0.3, angleDegrees: 20)
        guard case .grainOffAxis(let degrees) = refusal(image) else {
            Issue.record("expected grainOffAxis, got \(PlankFinder.find(in: image))")
            return
        }
        #expect(abs(degrees - 20) <= 3)
    }

    @Test func aFlatSwatchIsRefused() {
        let image = SwatchImage(width: 200, height: 200, rgba: [UInt8](repeating: 128, count: 200 * 200 * 4))
        #expect(refusal(image) == .noConsistentSpacing)
    }
}
