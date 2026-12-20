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
    /// input's pixels.
    public var crop: SurfaceTile.PixelRect
    /// The seams' mean height in the seam profile, above the profile's median, in median absolute deviations: the
    /// higher, the clearer the seams.
    public var score: Double

    public init(
        grainVertical: Bool, spacing: Double, seams: [Double], count: Int, crop: SurfaceTile.PixelRect, score: Double
    ) {
        self.grainVertical = grainVertical
        self.spacing = spacing
        self.seams = seams
        self.count = count
        self.crop = crop
        self.score = score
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

    public static func find(in image: SwatchImage) -> Result<PlankFinding, PlankRefusal> {
        guard image.width > 0, image.height > 0 else { return .failure(.noConsistentSpacing) }
        let factor = max(1, (max(image.width, image.height) + analysisSide - 1) / analysisSide)
        let width = image.width / factor
        let height = image.height / factor
        guard min(width, height) >= minimumAnalysisSide else { return .failure(.noConsistentSpacing) }
        let luma = RepeatFinder.downsampledLuma(image, factor: factor, width: width, height: height)
        let gradients = Gradients(luma, width: width, height: height)

        // The grain in the image's own frame (+y down); `seen` is counterclockwise from +x as seen (+y up).
        let blurred = Gradients(Self.blurred(luma, width: width, height: height), width: width, height: height)
        let grain = (blurred.dominantAngle() ?? -.pi / 2) + .pi / 2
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

        let profile = SeamProfile(gradients, grain: grain, vertical: vertical)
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

        let scale = Double(factor)
        let seams = chosen.seams.map { (profile.origin + $0) * scale }
        let first = seams[0]
        let last = seams[seams.count - 1]
        let across = vertical ? image.width : image.height
        let start = min(max(Int(first.rounded()), 0), across)
        let end = min(max(Int(last.rounded()), start), across)
        let crop =
            vertical
            ? SurfaceTile.PixelRect(x: start, y: 0, width: end - start, height: image.height)
            : SurfaceTile.PixelRect(x: 0, y: start, width: image.width, height: end - start)
        return .success(
            PlankFinding(
                grainVertical: vertical, spacing: (last - first) / Double(chosen.count), seams: seams,
                count: chosen.count, crop: crop, score: chosen.score / profile.spread))
    }

    /// The luma blurred by [1, 2, 1] / 4 across and down, twice, edges clamped: the structure tensor reads a thin seam
    /// or streak's angle from it, since Sobel alone leans a fine line's gradient toward the axes.
    static func blurred(_ luma: [Double], width: Int, height: Int) -> [Double] {
        var values = luma
        var scratch = luma
        for _ in 0..<2 {
            for row in 0..<height {
                let base = row * width
                for column in 0..<width {
                    let left = values[base + max(column - 1, 0)]
                    let right = values[base + min(column + 1, width - 1)]
                    scratch[base + column] = (left + 2 * values[base + column] + right) / 4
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
        for anchor in peaks.sorted(by: { $0.height > $1.height }).prefix(phaseAnchors) {
            let phase = anchor.position.truncatingRemainder(dividingBy: spacing)
            var seams = [(peak: Peak, atEnd: Bool)]()
            var missing = 0
            var total = 0.0
            var predicted = phase - spacing * ((phase + tolerance) / spacing).rounded(.down)
            while predicted <= length + tolerance {
                let atEnd = predicted < tolerance || predicted > length - tolerance
                let near = peaks.filter { abs($0.position - predicted) <= tolerance }
                if let peak = near.max(by: { $0.height < $1.height }) {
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
            for index in x.indices {
                xx += x[index] * x[index]
                yy += y[index] * y[index]
                xy += x[index] * y[index]
            }
            guard xx + yy > 1e-12 * Double(max(x.count, 1)) else { return nil }
            return 0.5 * atan2(2 * xy, xx - yy)
        }
    }

    /// The mean gradient across the grain, in one-pixel bins across it.
    struct SeamProfile {
        /// The smoothed profile, one value per analyzed pixel across the grain.
        let values: [Double]
        /// Bin 0's lower edge across the grain, in analyzed pixels of the snapped axis at the swatch's middle: a
        /// profile coordinate plus this is an analyzed coordinate.
        let origin: Double
        let median: Double
        /// The profile's median absolute deviation, at least a tiny positive number.
        let spread: Double

        init(_ gradients: Gradients, grain: Double, vertical: Bool) {
            let width = gradients.width
            let height = gradients.height
            // The unit normal to the grain, pointing along +y when the grain is horizontal and +x when vertical.
            var normalX = -sin(grain)
            var normalY = cos(grain)
            if vertical ? normalX < 0 : normalY < 0 {
                normalX = -normalX
                normalY = -normalY
            }
            let centerX = Double(width) / 2
            let centerY = Double(height) / 2
            let middle = vertical ? centerX : centerY
            func across(_ column: Int, _ row: Int) -> Double {
                (Double(column) + 0.5 - centerX) * normalX + (Double(row) + 0.5 - centerY) * normalY + middle
            }
            let corners = [across(0, 0), across(width - 1, 0), across(0, height - 1), across(width - 1, height - 1)]
            let start = (corners.min() ?? 0).rounded(.down)
            let binCount = Int((corners.max() ?? 0) - start) + 2
            var sums = [Double](repeating: 0, count: binCount)
            var weights = [Double](repeating: 0, count: binCount)
            for row in 0..<height {
                for column in 0..<width {
                    let index = row * width + column
                    let magnitude = abs(gradients.x[index] * normalX + gradients.y[index] * normalY)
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
