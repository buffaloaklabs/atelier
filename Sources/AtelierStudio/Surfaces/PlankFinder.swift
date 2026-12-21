import AtelierCore
import Foundation

/// A plank floor's planks as `PlankFinder` counted them in a swatch (decision 1188).
public struct PlankFinding: Sendable, Equatable {
    /// The input's grain ran vertically: the swatch is read turned a quarter, so its planks run along x. Seams and
    /// spacing are measured across the grain, which is the input's x when this is true and its y otherwise; turning
    /// clockwise maps the input's x to the turned image's y, so the numbers are the same in both.
    public var grainVertical: Bool
    /// One plank's face width, in the input's pixels: the first seam used to the last, over `count`.
    public var spacing: Double
    /// The seams used, across the grain, in the input's pixels, ascending, `count + 1` of them. A position is a
    /// continuous coordinate, pixel edges at whole numbers, measured where the seam crosses the swatch's middle.
    public var seams: [Double]
    /// The whole planks between the first seam used and the last.
    public var count: Int
    /// Whole planks across, from the first seam to the last, and the swatch's full length along the grain, in the
    /// input's pixels after the straightening shear, which leaves the middle column in place (`slope`). Only seams
    /// inside the band the shear fills with the swatch are used.
    public var crop: SurfaceTile.PixelRect
    /// The seams' mean height in the seam profile, above the profile's median, in median absolute deviations: the
    /// higher, the clearer the seams.
    public var score: Double
    /// How far a seam moves across the grain per pixel along it, in the (turned) swatch with the grain along x: a seam
    /// at row r in the middle column lies at r + (x − length / 2) × slope in column x. `TileBuilder.plankUnit` shears
    /// each column back by its rounded offset before cutting, so the seams run straight.
    public var slope: Double

    public init(
        grainVertical: Bool, spacing: Double, seams: [Double], count: Int, crop: SurfaceTile.PixelRect, score: Double,
        slope: Double = 0
    ) {
        self.grainVertical = grainVertical
        self.spacing = spacing
        self.seams = seams
        self.count = count
        self.crop = crop
        self.score = score
        self.slope = slope
    }
}

extension PlankFinding {
    /// The reading a tile stores (decision 1188): `faceWidth` from the page, the count, the seams, the grain's axis and
    /// the slope, absent when it is 0, so `TileBuilder.plankUnit(from:plank:crop:seedDigest:)` rebuilds the same unit
    /// from the stored original and `crop`.
    public func plank(faceWidth: Double) -> SurfaceTile.Plank {
        SurfaceTile.Plank(
            faceWidth: faceWidth, count: count, seams: seams, grainVertical: grainVertical,
            slope: slope == 0 ? nil : slope)
    }
}

/// Why no planks were counted.
public enum PlankRefusal: Error, Sendable, Equatable {
    /// The grain runs more than `PlankFinder.axisTolerance` from both axes, at this many degrees counterclockwise from
    /// +x as seen, in [0, 180).
    case grainOffAxis(degrees: Double)
    /// No spacing holds across the swatch, or two that are not multiples of each other hold about equally well.
    case noConsistentSpacing
    /// A spacing holds, but the swatch shows only this many whole planks of it, fewer than
    /// `PlankFinder.minimumPlanks`.
    case tooFewPlanks(Int)
}

/// Counts a wood floor's planks in a swatch from the long seams between them (decision 1188; the tiled-surfaces spec's
/// "Finding the tiling", step 4). Every threshold here is changeable, tuned against `MadeUpSwatches.planks`.
///
/// 1. The grain. The luma is box-downsampled by a whole factor so the long side is at most `analysisSide`. The
///    structure tensor summed over the Sobel gradients of that luma, blurred twice by [1, 2, 1] / 4 so a thin line's
///    gradient does not lean toward the axes, gives the dominant gradient angle, ½·atan2(2Jxy, Jxx − Jyy), and the
///    grain runs perpendicular to it. Within `axisTolerance` of horizontal the swatch is read as it is; within it of
///    vertical it is read turned a quarter (`grainVertical`); otherwise it is refused, `grainOffAxis`.
/// 2. The seam profile. Each pixel's unblurred Sobel gradient across the measured grain, its magnitude, is averaged
///    along the grain into one-pixel bins across it, so a grain a few degrees off the axis does not smear the seams;
///    bins the swatch covers less than half as well as its best are dropped. The profile is smoothed by [1, 2, 1] / 4,
///    and its peaks are its local maxima, each with its height above the profile's median.
/// 3. Candidate spacings. The `candidateLimit` highest peaks of the profile's autocorrelation, normalized by the
///    overlap at each lag, from `minimumSpacing` on, and the distance between the profile's two highest peaks, which a
///    swatch of one plank shows at a lag the autocorrelation cannot reach; each adds its half and its double. A
///    candidate s tries the phases of the profile's `phaseAnchors` highest peaks and takes the one that leaves the
///    fewest predicted seams φ + k·s unmatched, then the highest matched peaks, each predicted seam matched to the
///    highest peak within `seamTolerance` × s of it. The seams' reference height is the lower median of the matched
///    peaks away from the profile's ends; a seam predicted within the tolerance of an end may be missing, and is left
///    out when its peak falls below `minimumPeakFraction` of the reference, as a swatch's edge does. s holds when:
///    - every predicted seam away from the ends has its peak;
///    - the gaps between the matched peaks vary by no more than `spacingVariation` × s, largest less smallest;
///    - every matched peak is at least `minimumPeakFraction` of the reference, which refuses the half spacing grain
///      streaks make;
///    - no peak farther than the tolerance from every matched seam reaches `unexplainedPeakFraction` of the
///      reference, which refuses a multiple of the spacing, and any strong streak the spacing does not explain;
///    - at least `minimumPlanks` whole planks lie between the first matched seam and the last.
/// 4. The smallest spacing that holds is taken, unless another that holds is not a multiple of it (within
///    `multipleTolerance`) and scores at least `1 − ambiguousScoreMargin` of it: then `noConsistentSpacing`, since the
///    spec allows a refusal and never a harmonic. When none holds, `tooFewPlanks` comes only from a spacing that held
///    but for the count in a swatch too short to show `minimumPlanks` of it, and whose strongest unmatched peak stays
///    under `minimumPeakFraction` of the reference, since two or three seams are little evidence; anything else is
///    `noConsistentSpacing`.
public enum PlankFinder {
    /// How far, in degrees, the grain may run from an axis and still be snapped to it. Changeable.
    public static let axisTolerance = 5.0
    /// The fewest whole planks between the first seam and the last. Changeable.
    public static let minimumPlanks = 3
    /// How much the gaps between matched seams may vary, largest less smallest, as a fraction of the spacing.
    /// Changeable.
    public static let spacingVariation = 0.15
    /// The longest side analyzed, in pixels: finer than the repeat finder's, since a seam is a pixel or two wide.
    /// Changeable.
    public static let analysisSide = 1024
    /// How far from a predicted seam, as a fraction of the spacing, its peak may lie. Changeable.
    static let seamTolerance = 0.10
    /// The least a matched seam's peak may be, as a fraction of the seams' reference height (the lower median of the
    /// matched peaks away from the profile's ends); also the most an unmatched peak may reach for a short swatch to
    /// read as too few planks. Changeable.
    static let minimumPeakFraction = 0.5
    /// The height, as a fraction of the seams' reference height, at which a peak the spacing leaves unmatched makes the
    /// spacing fail. Changeable.
    static let unexplainedPeakFraction = 0.75
    /// How close, as a fraction of the chosen spacing's score, another spacing that is not its multiple may score
    /// before the swatch is refused as ambiguous. Changeable.
    static let ambiguousScoreMargin = 0.10
    /// How near a whole number, as a fraction of it, the ratio of two spacings must be to count as a multiple.
    /// Changeable.
    static let multipleTolerance = 0.05
    /// The shortest spacing looked for, in analyzed pixels. Changeable.
    static let minimumSpacing = 4.0
    /// How many autocorrelation peaks become candidate spacings, each with its half and double. Changeable.
    static let candidateLimit = 8
    /// How many of the profile's highest peaks are tried as a spacing's phase. Changeable.
    static let phaseAnchors = 32
    /// The shortest analyzed side, in pixels. Changeable.
    static let minimumAnalysisSide = 16
    /// How far, in degrees, the halves' seam profiles may correct the tensor's slope. Changeable.
    static let slopeRefinementDegrees = 2.0
    /// The least normalized correlation, from −1 to 1, the halves' seam profiles need for their offset to refine the
    /// slope. Changeable.
    static let halfProfileAgreement = 0.5

    public static func find(in image: SwatchImage) -> Result<PlankFinding, PlankRefusal> {
        guard image.width > 0, image.height > 0 else { return .failure(.noConsistentSpacing) }
        let factor = max(1, (max(image.width, image.height) + analysisSide - 1) / analysisSide)
        let width = image.width / factor
        let height = image.height / factor
        guard min(width, height) >= minimumAnalysisSide else { return .failure(.noConsistentSpacing) }
        let raw = RepeatFinder.downsampledLuma(image, factor: factor, width: width, height: height)
        // The tensor reads the luma halved again and blurred: the angle needs no finer grid, and the halves' seam
        // profiles refine the slope later.
        let halfWidth = width / 2
        let halfHeight = height / 2
        let half = halved(raw, width: width, height: height)
        let rawBlurred = Self.blurred(half, width: halfWidth, height: halfHeight)

        // The grain in the image's own frame (+y down); `seen` is counterclockwise from +x as seen (+y up).
        let rawAngle = Gradients(rawBlurred, width: halfWidth, height: halfHeight).dominantAngle()
        let grain = (rawAngle ?? -.pi / 2) + .pi / 2
        var seen = (-grain * 180 / .pi).truncatingRemainder(dividingBy: 180)
        if seen < 0 { seen += 180 }
        let vertical: Bool
        if min(seen, 180 - seen) <= axisTolerance {
            vertical = false
        } else if abs(seen - 90) <= axisTolerance {
            vertical = true
        } else {
            return .failure(.grainOffAxis(degrees: seen))
        }

        // From here on the swatch is read turned when its grain ran vertically, so the grain runs along x.
        let along = vertical ? height : width
        let acrossCount = vertical ? width : height
        let luma = vertical ? turned(raw, width: width, height: height) : raw
        let gradients = Gradients(luma, width: along, height: acrossCount)
        // Turning a quarter clockwise turns every direction by +90° in the image's frame.
        // A flat swatch has no angle, and reads as level.
        var turnedGrain = rawAngle.map { (vertical ? $0 + .pi / 2 : $0) + .pi / 2 } ?? 0
        while turnedGrain > .pi / 2 { turnedGrain -= .pi }
        while turnedGrain <= -.pi / 2 { turnedGrain += .pi }
        // The grain is within `axisTolerance` of the axis here; the slope never leaves that and the refinement's reach.
        let steepest = min(tan((axisTolerance + slopeRefinementDegrees) * .pi / 180), SurfaceTile.Plank.maximumSlope)
        let slope = min(max(refinedSlope(gradients, from: tan(turnedGrain)), -steepest), steepest)

        let profile = SeamProfile(gradients, slope: slope)
        guard profile.values.count >= minimumAnalysisSide else { return .failure(.noConsistentSpacing) }
        let peaks = profile.peaks()
        guard !peaks.isEmpty else { return .failure(.noConsistentSpacing) }

        var held = [Reading]()
        var heldButCount = [Reading]()
        for spacing in profile.candidateSpacings() {
            guard let reading = evaluate(spacing: spacing, peaks: peaks, length: Double(profile.values.count)) else {
                continue
            }
            if reading.count >= minimumPlanks {
                held.append(reading)
            } else if Int(Double(profile.values.count) / reading.spacing) < minimumPlanks,
                reading.strongestUnmatched < minimumPeakFraction * reading.median
            {
                // Too few planks is said only of a swatch too short to show the minimum at this spacing, whose seams
                // stand clear of everything else, since two or three seams are little evidence; any other reading
                // that holds but for the count is no consistent spacing.
                heldButCount.append(reading)
            }
        }
        guard let chosen = held.min(by: { $0.spacing < $1.spacing }) else {
            if let most = heldButCount.max(by: { $0.count < $1.count }) {
                return .failure(.tooFewPlanks(most.count))
            }
            return .failure(.noConsistentSpacing)
        }
        for other in held where !isMultiple(other.spacing, of: chosen.spacing) {
            if other.score >= (1 - ambiguousScoreMargin) * chosen.score {
                return .failure(.noConsistentSpacing)
            }
        }

        // Only the seams inside the band the straightening shear fills with the swatch are used.
        let scale = Double(factor)
        let length = vertical ? image.height : image.width
        let across = vertical ? image.width : image.height
        let band = TileBuilder.straightBand(length: length, across: across, slope: slope)
        let seams = chosen.seams.map { (profile.origin + $0) * scale }.filter { band.contains(Int($0.rounded())) }
        guard seams.count - 1 >= minimumPlanks else { return .failure(.tooFewPlanks(max(seams.count - 1, 0))) }
        let first = seams[0]
        let last = seams[seams.count - 1]
        let start = Int(first.rounded())
        let end = Int(last.rounded())
        let crop =
            vertical
            ? SurfaceTile.PixelRect(x: start, y: 0, width: end - start, height: length)
            : SurfaceTile.PixelRect(x: 0, y: start, width: length, height: end - start)
        return .success(
            PlankFinding(
                grainVertical: vertical, spacing: (last - first) / Double(seams.count - 1), seams: seams,
                count: seams.count - 1, crop: crop, score: chosen.score / profile.spread, slope: slope))
    }

    /// A row-major grid box-downsampled by 2, the odd last row and column dropped.
    static func halved(_ values: [Double], width: Int, height: Int) -> [Double] {
        let halfWidth = width / 2
        let halfHeight = height / 2
        var result = [Double](repeating: 0, count: halfWidth * halfHeight)
        values.withUnsafeBufferPointer { source in
            result.withUnsafeMutableBufferPointer { target in
                for y in 0..<halfHeight {
                    let top = 2 * y * width
                    let bottom = top + width
                    for x in 0..<halfWidth {
                        target[y * halfWidth + x] =
                            (source[top + 2 * x] + source[top + 2 * x + 1] + source[bottom + 2 * x]
                                + source[bottom + 2 * x + 1]) * 0.25
                    }
                }
            }
        }
        return result
    }

    /// A row-major grid turned a quarter clockwise, as `SwatchImage.turnedQuarter` turns pixels: the result is `height`
    /// wide and `width` tall.
    static func turned(_ values: [Double], width: Int, height: Int) -> [Double] {
        var result = [Double](repeating: 0, count: values.count)
        values.withUnsafeBufferPointer { source in
            result.withUnsafeMutableBufferPointer { target in
                for y in 0..<height {
                    for x in 0..<width {
                        target[x * height + (height - 1 - y)] = source[y * width + x]
                    }
                }
            }
        }
        return result
    }

    /// The seams' slope refined from the offset between the left half's seam profile and the right half's, each
    /// sheared by the tensor's slope: the halves' centers lie half the length apart, so an offset d corrects the slope
    /// by d over that. The tensor's slope stands when the halves agree less than `halfProfileAgreement` or the best
    /// offset lies at the edge of the `slopeRefinementDegrees` searched.
    static func refinedSlope(_ gradients: Gradients, from tensorSlope: Double) -> Double {
        let width = gradients.width
        guard width >= 2 * minimumAnalysisSide else { return tensorSlope }
        let left = SeamProfile(gradients, slope: tensorSlope, columns: 0..<(width / 2))
        let right = SeamProfile(gradients, slope: tensorSlope, columns: (width / 2)..<width)
        guard left.values.count >= minimumAnalysisSide, right.values.count >= minimumAnalysisSide else {
            return tensorSlope
        }
        let reach = Int((Double(width) / 2 * tan(slopeRefinementDegrees * .pi / 180)).rounded(.up)) + 1
        let leftMean = left.values.reduce(0, +) / Double(left.values.count)
        let rightMean = right.values.reduce(0, +) / Double(right.values.count)
        // The normalized correlation of the right half's profile, shifted by `offset` bins, against the left's.
        func agreement(_ offset: Int) -> Double {
            var product = 0.0
            var leftSquares = 0.0
            var rightSquares = 0.0
            let shift = Int((left.origin - right.origin).rounded())
            for index in left.values.indices {
                let other = index + shift + offset
                guard other >= 0 && other < right.values.count else { continue }
                let a = left.values[index] - leftMean
                let b = right.values[other] - rightMean
                product += a * b
                leftSquares += a * a
                rightSquares += b * b
            }
            return product / max((leftSquares * rightSquares).squareRoot(), 1e-12)
        }
        let scores = (-reach...reach).map { agreement($0) }
        guard let bestIndex = scores.indices.max(by: { scores[$0] < scores[$1] }), bestIndex > 0,
            bestIndex < scores.count - 1, scores[bestIndex] >= halfProfileAgreement
        else { return tensorSlope }
        let before = scores[bestIndex - 1]
        let here = scores[bestIndex]
        let after = scores[bestIndex + 1]
        let curvature = before - 2 * here + after
        let fraction = curvature < 0 ? min(max(0.5 * (before - after) / curvature, -0.5), 0.5) : 0
        let offset = Double(bestIndex - reach) + fraction
        return tensorSlope + offset / (Double(width) / 2)
    }

    /// The luma blurred by [1, 2, 1] / 4 across and down, twice, edges clamped: the structure tensor reads a thin seam
    /// or streak's angle from it, since Sobel alone leans a fine line's gradient toward the axes.
    static func blurred(_ luma: [Double], width: Int, height: Int) -> [Double] {
        var values = luma
        var scratch = luma
        values.withUnsafeMutableBufferPointer { values in
            scratch.withUnsafeMutableBufferPointer { scratch in
                for _ in 0..<2 {
                    for row in 0..<height {
                        let base = row * width
                        let last = base + width - 1
                        scratch[base] = (3 * values[base] + values[min(base + 1, last)]) / 4
                        scratch[last] = (3 * values[last] + values[max(last - 1, base)]) / 4
                        guard width > 2 else { continue }
                        for index in (base + 1)..<last {
                            scratch[index] = (values[index - 1] + 2 * values[index] + values[index + 1]) * 0.25
                        }
                    }
                    for row in 0..<height {
                        let up = max(row - 1, 0) * width
                        let down = min(row + 1, height - 1) * width
                        let base = row * width
                        for column in 0..<width {
                            values[base + column] =
                                (scratch[up + column] + 2 * scratch[base + column] + scratch[down + column]) / 4
                        }
                    }
                }
            }
        }
        return values
    }

    /// Whether `value` is a whole multiple of `base`, or `base` of it, within `multipleTolerance`.
    static func isMultiple(_ value: Double, of base: Double) -> Bool {
        let ratio = max(value, base) / max(min(value, base), 1e-9)
        let whole = ratio.rounded()
        return whole >= 1 && abs(ratio - whole) <= multipleTolerance * whole
    }

    // MARK: - The analysis

    struct Peak {
        /// In profile coordinates: bin i's center is i + 0.5.
        var position: Double
        /// Above the profile's median.
        var height: Double
    }

    /// A spacing that held, in profile coordinates.
    struct Reading {
        var spacing: Double
        var seams: [Double]
        var count: Int
        /// The matched peaks' mean height.
        var score: Double
        /// The lower median of the matched peaks' heights away from the profile's ends.
        var median: Double
        /// The highest peak lying farther than the tolerance from every matched seam, or 0.
        var strongestUnmatched: Double
    }

    /// The seams a spacing predicts, matched to the profile's peaks, or nil when the spacing does not hold, the plank
    /// count apart, which the caller checks.
    static func evaluate(spacing: Double, peaks: [Peak], length: Double) -> Reading? {
        let tolerance = seamTolerance * spacing
        // Each match notes whether its predicted seam lay within the tolerance of the profile's ends, where a seam may
        // fall outside the swatch or show only as a weak edge.
        var best: (seams: [(peak: Peak, atEnd: Bool)], missing: Int, total: Double)?
        let ordered = peaks.sorted { $0.position < $1.position }
        for anchor in peaks.sorted(by: { $0.height > $1.height }).prefix(phaseAnchors) {
            let phase = anchor.position.truncatingRemainder(dividingBy: spacing)
            var seams = [(peak: Peak, atEnd: Bool)]()
            var missing = 0
            var total = 0.0
            var predicted = phase - spacing * ((phase + tolerance) / spacing).rounded(.down)
            while predicted <= length + tolerance {
                let atEnd = predicted < tolerance || predicted > length - tolerance
                if let peak = highestPeak(in: ordered, near: predicted, within: tolerance) {
                    seams.append((peak, atEnd))
                    total += peak.height
                } else if !atEnd {
                    missing += 1
                }
                predicted += spacing
            }
            if let current = best, (missing, -total) >= (current.missing, -current.total) { continue }
            best = (seams, missing, total)
        }
        guard let best, best.missing == 0 else { return nil }
        // The lower median of the seams away from the ends; a seam at an end below `minimumPeakFraction` of it is the
        // swatch's edge, not a seam, and is left out.
        let inner = best.seams.filter { !$0.atEnd }.map(\.peak.height).sorted()
        let reference = inner.isEmpty ? best.seams.map(\.peak.height).sorted() : inner
        guard !reference.isEmpty else { return nil }
        let median = reference[(reference.count - 1) / 2]
        let seams = best.seams.filter { !$0.atEnd || $0.peak.height >= minimumPeakFraction * median }.map(\.peak)
        guard seams.count >= 2 else { return nil }
        let gaps = zip(seams.dropFirst(), seams).map { $0.position - $1.position }
        guard let widest = gaps.max(), let narrowest = gaps.min(), widest - narrowest <= spacingVariation * spacing
        else { return nil }
        guard seams.allSatisfy({ $0.height >= minimumPeakFraction * median }) else { return nil }
        let unmatched = peaks.filter { peak in !seams.contains { abs($0.position - peak.position) <= tolerance } }
        let strongestUnmatched = unmatched.map(\.height).max() ?? 0
        guard strongestUnmatched < unexplainedPeakFraction * median else { return nil }
        return Reading(
            spacing: spacing, seams: seams.map(\.position), count: seams.count - 1,
            score: seams.map(\.height).reduce(0, +) / Double(seams.count), median: median,
            strongestUnmatched: strongestUnmatched)
    }

    /// The highest of `ordered` (sorted by position) within `tolerance` of `position`, found by binary search.
    static func highestPeak(in ordered: [Peak], near position: Double, within tolerance: Double) -> Peak? {
        var low = 0
        var high = ordered.count
        while low < high {
            let middle = (low + high) / 2
            if ordered[middle].position < position - tolerance {
                low = middle + 1
            } else {
                high = middle
            }
        }
        var best: Peak?
        var index = low
        while index < ordered.count && ordered[index].position <= position + tolerance {
            if best == nil || ordered[index].height > best!.height {
                best = ordered[index]
            }
            index += 1
        }
        return best
    }

    /// The luma's Sobel gradients, edges clamped, each divided by 8.
    struct Gradients {
        let width: Int
        let height: Int
        let x: [Double]
        let y: [Double]

        init(_ luma: [Double], width: Int, height: Int) {
            self.width = width
            self.height = height
            var gx = [Double](repeating: 0, count: width * height)
            var gy = gx
            luma.withUnsafeBufferPointer { values in
                for row in 0..<height {
                    let up = max(row - 1, 0) * width
                    let here = row * width
                    let down = min(row + 1, height - 1) * width
                    for column in 0..<width {
                        let left = max(column - 1, 0)
                        let right = min(column + 1, width - 1)
                        let horizontal =
                            (values[up + right] + 2 * values[here + right] + values[down + right])
                            - (values[up + left] + 2 * values[here + left] + values[down + left])
                        let vertical =
                            (values[down + left] + 2 * values[down + column] + values[down + right])
                            - (values[up + left] + 2 * values[up + column] + values[up + right])
                        gx[here + column] = horizontal / 8
                        gy[here + column] = vertical / 8
                    }
                }
            }
            x = gx
            y = gy
        }

        /// The dominant gradient angle in the image's frame (+y down), ½·atan2(2Jxy, Jxx − Jyy), or nil for a flat
        /// swatch.
        func dominantAngle() -> Double? {
            var xx = 0.0
            var yy = 0.0
            var xy = 0.0
            x.withUnsafeBufferPointer { gx in
                y.withUnsafeBufferPointer { gy in
                    for index in 0..<gx.count {
                        xx += gx[index] * gx[index]
                        yy += gy[index] * gy[index]
                        xy += gx[index] * gy[index]
                    }
                }
            }
            guard xx + yy > 1e-12 * Double(max(x.count, 1)) else { return nil }
            return 0.5 * atan2(2 * xy, xx - yy)
        }
    }

    /// The mean gradient across the grain, in one-pixel bins across it.
    struct SeamProfile {
        /// The smoothed profile, one value per analyzed pixel across the grain.
        let values: [Double]
        /// Bin 0's lower edge across the grain, in analyzed rows of the (turned) swatch where a seam crosses its
        /// middle: a profile coordinate plus this is an analyzed coordinate.
        let origin: Double
        let median: Double
        /// The profile's median absolute deviation, at least a tiny positive number.
        let spread: Double

        /// The profile of `columns`, each pixel binned at its row less (x − center) × `slope`, so a seam sloping by
        /// `slope` falls in one bin, its row where it crosses the swatch's middle.
        init(_ gradients: Gradients, slope: Double, columns: Range<Int>? = nil) {
            let width = gradients.width
            let height = gradients.height
            let columns = columns ?? 0..<width
            let angle = atan(slope)
            let normalX = -sin(angle)
            let normalY = cos(angle)
            let centerX = Double(width) / 2
            func across(_ column: Int, _ row: Int) -> Double {
                Double(row) + 0.5 - (Double(column) + 0.5 - centerX) * slope
            }
            let firstColumn = columns.lowerBound
            let lastColumn = max(columns.upperBound - 1, firstColumn)
            let corners = [
                across(firstColumn, 0), across(lastColumn, 0), across(firstColumn, height - 1),
                across(lastColumn, height - 1),
            ]
            let start = (corners.min() ?? 0).rounded(.down)
            let binCount = Int((corners.max() ?? 0) - start) + 2
            var sums = [Double](repeating: 0, count: binCount)
            var weights = [Double](repeating: 0, count: binCount)
            gradients.x.withUnsafeBufferPointer { gx in
                gradients.y.withUnsafeBufferPointer { gy in
                    sums.withUnsafeMutableBufferPointer { sums in
                        weights.withUnsafeMutableBufferPointer { weights in
                            for row in 0..<height {
                                for column in columns {
                                    let index = row * width + column
                                    let magnitude = abs(gx[index] * normalX + gy[index] * normalY)
                                    let position = across(column, row) - start - 0.5
                                    let lower = Int(position.rounded(.down))
                                    let fraction = position - Double(lower)
                                    if lower >= 0 && lower < binCount {
                                        sums[lower] += (1 - fraction) * magnitude
                                        weights[lower] += 1 - fraction
                                    }
                                    if lower + 1 >= 0 && lower + 1 < binCount {
                                        sums[lower + 1] += fraction * magnitude
                                        weights[lower + 1] += fraction
                                    }
                                }
                            }
                        }
                    }
                }
            }
            let fullest = weights.max() ?? 0
            let kept = weights.indices.filter { fullest > 0 && weights[$0] >= 0.5 * fullest }
            guard let first = kept.first, let last = kept.last else {
                values = []
                origin = start
                median = 0
                spread = 1e-9
                return
            }
            let raw = (first...last).map { sums[$0] / max(weights[$0], 1e-9) }
            var smoothed = raw
            for index in raw.indices {
                let before = raw[max(index - 1, 0)]
                let after = raw[min(index + 1, raw.count - 1)]
                smoothed[index] = (before + 2 * raw[index] + after) / 4
            }
            values = smoothed
            origin = start + Double(first)
            let sorted = smoothed.sorted()
            let median = sorted[sorted.count / 2]
            self.median = median
            let deviations = smoothed.map { abs($0 - median) }.sorted()
            spread = max(deviations[deviations.count / 2], 1e-9)
        }

        /// The local maxima above the median, refined by a parabola; an end bin compares with its one neighbor.
        func peaks() -> [Peak] {
            var found = [Peak]()
            let count = values.count
            for index in 0..<count {
                let here = values[index]
                let before = index > 0 ? values[index - 1] : -Double.infinity
                let after = index < count - 1 ? values[index + 1] : -Double.infinity
                guard here >= before, here > after, here > median else { continue }
                var offset = 0.0
                if index > 0 && index < count - 1 {
                    let curvature = before - 2 * here + after
                    if curvature < 0 {
                        offset = min(max(0.5 * (before - after) / curvature, -0.5), 0.5)
                    }
                }
                found.append(Peak(position: Double(index) + 0.5 + offset, height: here - median))
            }
            return found
        }

        /// The candidate spacings, in analyzed pixels: the highest peaks of the profile's autocorrelation, normalized
        /// by the overlap at each lag, and the distance between the profile's two highest peaks, each with its half
        /// and double.
        func candidateSpacings() -> [Double] {
            let count = values.count
            guard count >= 5 else { return [] }
            let mean = values.reduce(0, +) / Double(count)
            let centered = values.map { $0 - mean }
            var correlation = [Double](repeating: 0, count: count)
            for lag in 1..<(count - 1) {
                var sum = 0.0
                for index in 0..<(count - lag) {
                    sum += centered[index] * centered[index + lag]
                }
                correlation[lag] = sum / Double(count - lag)
            }
            var peaks = [(lag: Double, value: Double)]()
            for lag in 2..<(count - 2) where Double(lag) >= PlankFinder.minimumSpacing {
                let here = correlation[lag]
                guard here > 0, here >= correlation[lag - 1], here > correlation[lag + 1] else { continue }
                let curvature = correlation[lag - 1] - 2 * here + correlation[lag + 1]
                let offset =
                    curvature < 0
                    ? min(max(0.5 * (correlation[lag - 1] - correlation[lag + 1]) / curvature, -0.5), 0.5) : 0
                peaks.append((Double(lag) + offset, here))
            }
            peaks.sort { $0.value > $1.value }
            var lags = peaks.prefix(PlankFinder.candidateLimit).map(\.lag)
            // A swatch of a plank or two shows its spacing at a lag too long for the autocorrelation to find.
            let highest = self.peaks().sorted { $0.height > $1.height }
            if highest.count >= 2 {
                lags.append(abs(highest[0].position - highest[1].position))
            }
            var spacings = [Double]()
            for lag in lags {
                for spacing in [lag, lag / 2, lag * 2]
                where spacing >= PlankFinder.minimumSpacing && spacing <= Double(count)
                    && !spacings.contains(where: { abs($0 - spacing) < 0.5 })
                {
                    spacings.append(spacing)
                }
            }
            return spacings
        }
    }
}
