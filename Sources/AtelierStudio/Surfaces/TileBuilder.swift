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
    /// The least distance, as a fraction of the length, between neighboring strips' shifts, so their end joints do not
    /// line up (decision 1188). Changeable.
    static let minimumStagger = 0.2
    /// How many draws a strip's shift may take to stand clear of its neighbor's and differ from every earlier strip's.
    /// Changeable.
    static let maximumShiftDraws = 32

    /// The plank unit: `crop` (turned a quarter when `grainVertical`, so the grain runs along s), each plank strip
    /// shifted cyclically along the grain by a fraction from `SeededGenerator(seed:)` (Core), seeded with the first 8
    /// bytes of `seedDigest` read as hex, so one swatch always gives the same bytes.
    ///
    /// Strip k runs from seam k to seam k + 1, each rounded to a row of the unit, and moves right by
    /// `plankShifts(count:length:seedDigest:)`'s k-th shift (decision 1188).
    public static func plankUnit(from original: SwatchImage, finding: PlankFinding, seedDigest: String) -> SwatchImage {
        var crop = original.cropped(finding.crop)
        if finding.grainVertical {
            crop = crop.turnedQuarter()
        }
        let length = crop.width
        let height = crop.height
        guard length > 0, height > 0, finding.count > 0, finding.seams.count > finding.count else { return crop }
        let origin = finding.grainVertical ? finding.crop.x : finding.crop.y
        var bounds = [0]
        for index in 1..<finding.count {
            bounds.append(min(max(Int(finding.seams[index].rounded()) - origin, bounds[bounds.count - 1]), height))
        }
        bounds.append(height)
        let shifts = plankShifts(count: finding.count, length: length, seedDigest: seedDigest)
        var bytes = [UInt8](repeating: 0, count: crop.rgba.count)
        for strip in 0..<finding.count {
            let shift = shifts[strip]
            for y in bounds[strip]..<bounds[strip + 1] {
                let row = y * length * 4
                for x in 0..<length {
                    let from = row + x * 4
                    let to = row + ((x + shift) % length) * 4
                    for channel in 0..<4 {
                        bytes[to + channel] = crop.rgba[from + channel]
                    }
                }
            }
        }
        return SwatchImage(width: length, height: height, rgba: bytes)
    }

    /// Each plank strip's shift along the grain, in pixels in 0 ..< `length`: seeded draws, each redrawn up to
    /// `maximumShiftDraws` times until it lies at least `minimumStagger` of the length from the strip before's,
    /// circularly, and differs from every earlier strip's. A length shorter than the count cannot give every strip
    /// its own shift.
    static func plankShifts(count: Int, length: Int, seedDigest: String) -> [Int] {
        guard count > 0, length > 0 else { return [] }
        var generator = SeededGenerator(seed: seed(from: seedDigest))
        let clearance = Int((minimumStagger * Double(length)).rounded(.down))
        var shifts = [Int]()
        for _ in 0..<count {
            var candidate = 0
            for _ in 0..<maximumShiftDraws {
                candidate = min(Int(generator.unit() * Double(length)), length - 1)
                let distinct = !shifts.contains(candidate)
                let clear =
                    shifts.last.map { previous in
                        let apart = abs(candidate - previous)
                        return min(apart, length - apart) >= clearance
                    } ?? true
                if distinct && clear { break }
            }
            shifts.append(candidate)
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
