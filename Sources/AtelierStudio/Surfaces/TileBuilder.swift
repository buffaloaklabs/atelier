import AtelierCore
import Foundation

/// The straight unit stored for a tiled surface, built from one repeat (decisions 1183 and 1187): drawn as plain copies
/// side by side, it lays the repeats out as their match does.
public enum TileBuilder {
    /// The straight unit from one repeat: straight as is; halfDrop twice as wide, the right half shifted down cyclically
    /// by half the repeat's height; offset(n) n times as tall, row k shifted right cyclically by k × width / n.
    /// Half a height and a row's shift are whole pixels, rounded down.
    public static func unit(from repeatImage: SwatchImage, match: SurfaceTile.Match) -> SwatchImage {
        let width = repeatImage.width
        let height = repeatImage.height
        guard width > 0, height > 0 else { return repeatImage }
        switch match {
        case .straight:
            return repeatImage
        case .halfDrop:
            let unitWidth = 2 * width
            var bytes = [UInt8](repeating: 0, count: unitWidth * height * 4)
            let drop = height / 2
            for y in 0..<height {
                let sourceRow = ((y - drop) % height + height) % height
                for x in 0..<width {
                    copy(repeatImage, x, y, into: &bytes, unitWidth, x, y)
                    copy(repeatImage, x, sourceRow, into: &bytes, unitWidth, width + x, y)
                }
            }
            return SwatchImage(width: unitWidth, height: height, rgba: bytes)
        case .offset(let denominator):
            let rows = max(denominator, 1)
            var bytes = [UInt8](repeating: 0, count: width * height * rows * 4)
            for row in 0..<rows {
                let shift = row * width / rows
                for y in 0..<height {
                    for x in 0..<width {
                        copy(repeatImage, x, y, into: &bytes, width, (x + shift) % width, row * height + y)
                    }
                }
            }
            return SwatchImage(width: width, height: height * rows, rgba: bytes)
        }
    }

    private static func copy(
        _ source: SwatchImage, _ x: Int, _ y: Int, into bytes: inout [UInt8], _ unitWidth: Int, _ toX: Int, _ toY: Int
    ) {
        let from = (y * source.width + x) * 4
        let to = (toY * unitWidth + toX) * 4
        for channel in 0..<4 {
            bytes[to + channel] = source.rgba[from + channel]
        }
    }
}

extension TileBuilder {
    /// The least distance, as a fraction of the length, between neighboring strips' shifts, the last strip's and the
    /// first's included since the unit repeats down the floor, so their end joints do not line up (decision 1188).
    /// Changeable.
    static let minimumStagger = 0.2
    /// How many seeded draws a strip's shift may take to stand clear of its neighbors' and differ from every earlier
    /// strip's, before the explicit fallback picks it. Changeable.
    static let maximumShiftDraws = 32

    /// The plank unit: `crop` (turned a quarter when `grainVertical`, so the grain runs along s), each plank strip
    /// shifted cyclically along the grain by a fraction from `SeededGenerator(seed:)` (Core), seeded with the first 8
    /// bytes of `seedDigest` read as hex, so one swatch always gives the same bytes.
    ///
    /// Before cutting, each column of the (turned) swatch is sheared across the grain by its rounded offset from the
    /// middle column, `finding.slope`, so a swatch a few degrees off the axis gives seams that run straight and a unit
    /// that wraps without a step. Strip k runs from seam k to seam k + 1, each bound snapped to the edge between the
    /// darkest pair of neighboring rows within the analysis factor's rows of the seam, and moves right by
    /// `plankShifts(count:length:seedDigest:)`'s k-th shift (decision 1188).
    public static func plankUnit(from original: SwatchImage, finding: PlankFinding, seedDigest: String) -> SwatchImage {
        let (straight, bounds) = plankStrips(from: original, finding: finding)
        let length = straight.width
        guard length > 0, straight.height > 0, bounds.count == finding.count + 1 else { return straight }
        let shifts = plankShifts(count: finding.count, length: length, seedDigest: seedDigest)
        var bytes = [UInt8](repeating: 0, count: straight.rgba.count)
        for strip in 0..<finding.count {
            let shift = shifts[strip]
            for y in bounds[strip]..<bounds[strip + 1] {
                let row = y * length * 4
                for x in 0..<length {
                    let from = row + x * 4
                    let to = row + ((x + shift) % length) * 4
                    for channel in 0..<4 {
                        bytes[to + channel] = straight.rgba[from + channel]
                    }
                }
            }
        }
        return SwatchImage(width: length, height: straight.height, rgba: bytes)
    }

    /// The plank unit rebuilt from what a tile stores (decision 1188): the original, the tile's `crop` and its
    /// `plank`, whose `slope`, absent for a swatch read straight, sheared the crop's frame. It equals the unit
    /// `plankUnit(from:finding:seedDigest:)` built from the finding the tile was made from.
    public static func plankUnit(
        from original: SwatchImage, plank: SurfaceTile.Plank, crop: SurfaceTile.PixelRect, seedDigest: String
    ) -> SwatchImage {
        let first = plank.seams.first ?? 0
        let last = plank.seams.last ?? first
        let finding = PlankFinding(
            grainVertical: plank.grainVertical, spacing: (last - first) / Double(max(plank.count, 1)),
            seams: plank.seams, count: plank.count, crop: crop, score: 0, slope: plank.slope ?? 0)
        return plankUnit(from: original, finding: finding, seedDigest: seedDigest)
    }

    /// The straightened crop, the grain along x, and its strips' row bounds, `count + 1` of them from 0 to its height.
    static func plankStrips(from original: SwatchImage, finding: PlankFinding) -> (SwatchImage, [Int]) {
        let image = finding.grainVertical ? original.turnedQuarter() : original
        let start = finding.grainVertical ? finding.crop.x : finding.crop.y
        let extent = finding.grainVertical ? finding.crop.width : finding.crop.height
        let straight = straightened(image, slope: finding.slope, rows: start..<(start + max(extent, 0)))
        let height = straight.height
        guard straight.width > 0, height > 0, finding.count > 0, finding.seams.count > finding.count else {
            return (straight, [])
        }
        let factor = max(
            1, (max(original.width, original.height) + PlankFinder.analysisSide - 1) / PlankFinder.analysisSide)
        let luma = straight.luminance()
        func rowMean(_ row: Int) -> Double {
            var sum = 0.0
            for x in 0..<straight.width {
                sum += luma[row * straight.width + x]
            }
            return sum / Double(straight.width)
        }
        var bounds = [0]
        for index in 1..<finding.count {
            let seam = Int(finding.seams[index].rounded()) - start
            // A seam is two dark rows, one on each plank's edge, so the bound is the edge between the darkest pair
            // of neighboring rows: row r − 1 ends the strip before and row r starts this one.
            let low = max(seam - factor, bounds[bounds.count - 1] + 1, 1)
            let high = min(seam + factor, height - 1)
            var best = min(max(seam, bounds[bounds.count - 1]), height)
            if low <= high {
                best = (low...high).min { rowMean($0 - 1) + rowMean($0) < rowMean($1 - 1) + rowMean($1) } ?? best
            }
            bounds.append(best)
        }
        bounds.append(height)
        return (straight, bounds)
    }

    /// The rows the straightening shear fills with the swatch, in the (turned) swatch's rows: column x reads row
    /// y + `shearOffset(x)`, so a row is filled at every column only between the largest upward offset and the
    /// largest downward one.
    static func straightBand(length: Int, across: Int, slope: Double) -> ClosedRange<Int> {
        guard length > 0 else { return 0...max(across, 0) }
        let ends = [
            shearOffset(0, length: length, slope: slope), shearOffset(length - 1, length: length, slope: slope),
        ]
        let lower = max(0, -(ends.min() ?? 0))
        let upper = max(lower, across - max(0, ends.max() ?? 0))
        return lower...upper
    }

    /// Column x's shear: its offset across the grain from the middle column, rounded to a whole row.
    static func shearOffset(_ x: Int, length: Int, slope: Double) -> Int {
        Int(((Double(x) + 0.5 - Double(length) / 2) * slope).rounded())
    }

    /// `rows` of `image` sheared straight: row y of column x is the image's row y + `shearOffset(x)`, clamped to the
    /// image, so a seam sloping by `slope` runs along one row.
    static func straightened(_ image: SwatchImage, slope: Double, rows: Range<Int>) -> SwatchImage {
        let width = image.width
        let height = rows.count
        guard width > 0, height > 0, image.height > 0 else { return SwatchImage(width: 0, height: 0, rgba: []) }
        var bytes = [UInt8](repeating: 0, count: width * height * 4)
        for x in 0..<width {
            let offset = shearOffset(x, length: width, slope: slope)
            for y in 0..<height {
                let source = min(max(rows.lowerBound + y + offset, 0), image.height - 1)
                let from = (source * width + x) * 4
                let to = (y * width + x) * 4
                for channel in 0..<4 {
                    bytes[to + channel] = image.rgba[from + channel]
                }
            }
        }
        return SwatchImage(width: width, height: height, rgba: bytes)
    }

    /// Each plank strip's shift along the grain, in pixels in 0 ..< `length`. Each is a seeded draw, redrawn up to
    /// `maximumShiftDraws` times until it differs from every earlier strip's and lies at least `minimumStagger` of the
    /// length, circularly, from its neighbors': the strip before, and for the last strip the first too, which it meets
    /// when the unit repeats down the floor. When the draws run out, the fallback is explicit: of the shifts no earlier
    /// strip has, the one farthest from its neighbors, the lowest on a tie. A length shorter than the count cannot
    /// give every strip its own shift.
    static func plankShifts(count: Int, length: Int, seedDigest: String) -> [Int] {
        guard count > 0, length > 0 else { return [] }
        var generator = SeededGenerator(seed: seed(from: seedDigest))
        let clearance = Int((minimumStagger * Double(length)).rounded(.down))
        func apart(_ a: Int, _ b: Int) -> Int {
            let distance = abs(a - b)
            return min(distance, length - distance)
        }
        var shifts = [Int]()
        for strip in 0..<count {
            var neighbors = shifts.last.map { [$0] } ?? []
            if strip == count - 1 && count > 2 {
                neighbors.append(shifts[0])
            }
            func nearest(_ candidate: Int) -> Int {
                neighbors.map { apart(candidate, $0) }.min() ?? length
            }
            var chosen: Int?
            for _ in 0..<maximumShiftDraws {
                let candidate = min(Int(generator.unit() * Double(length)), length - 1)
                if !shifts.contains(candidate) && nearest(candidate) >= clearance {
                    chosen = candidate
                    break
                }
            }
            if chosen == nil {
                let free = (0..<length).filter { !shifts.contains($0) }
                chosen = free.max { (nearest($0), -$0) < (nearest($1), -$1) } ?? 0
            }
            shifts.append(chosen ?? 0)
        }
        return shifts
    }

    /// The first 8 bytes of a hexadecimal digest, its first 16 characters, as a number; a string that does not start
    /// with 16 hexadecimal characters seeds from its UTF-8 bytes by FNV-1a instead, so any string gives a fixed seed.
    static func seed(from digest: String) -> UInt64 {
        if digest.count >= 16, let value = UInt64(String(digest.prefix(16)), radix: 16) {
            return value
        }
        var hash: UInt64 = 0xcbf2_9ce4_8422_2325
        for byte in digest.utf8 {
            hash = (hash ^ UInt64(byte)) &* 0x0000_0100_0000_01b3
        }
        return hash
    }
}
