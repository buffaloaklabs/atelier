import AtelierCore
import Foundation

/// A swatch's repeating lattice as `RepeatFinder` found it (decision 1187).
public struct RepeatFinding: Sendable, Equatable {
    /// The straight unit's width and height, in the input image's pixels: for a centered lattice (`shear` 2 to 4) the
    /// unit holds several repeats, as `TileBuilder` builds it.
    public var periodX: Double
    public var periodY: Double
    /// 1 for a straight lattice; n = 2…4 for a centered one, whose straight unit holds a lattice point at
    /// (k × periodX / n, periodY / n). n = 2 is a half drop or a half brick, which the swatch alone cannot tell apart.
    public var shear: Int
    /// The k of that nearest lattice point: 1 for a row stepping right by a `shear`-th of `periodX`, as `TileBuilder`
    /// lays an offset, and `shear` − 1 for one stepping left, which no match draws (decision 1680). 1 for a straight
    /// lattice and for n = 2, where the two are the same.
    public var step: Int
    /// One repeat, in the input image's pixels: `periodX / 2 × periodY` for n = 2 (the half drop's repeat), and
    /// `periodX × periodY / n` otherwise. It lies near the center of the input and always inside it. For another match
    /// label, as a half brick's `offset(denominator: 2)`, `RepeatFinder.crop(of:as:)` gives the repeat that label needs.
    public var crop: SurfaceTile.PixelRect
    /// How many straight units the swatch shows across and down.
    public var repeatsAcross: Double
    public var repeatsDown: Double
    /// The weaker axis peak's height against the autocorrelation's background, in median absolute deviations above
    /// its median: the higher, the clearer the lattice. Candidates from one page compare by it.
    public var score: Double

    public init(
        periodX: Double, periodY: Double, shear: Int, step: Int = 1, crop: SurfaceTile.PixelRect, repeatsAcross: Double,
        repeatsDown: Double, score: Double
    ) {
        self.periodX = periodX
        self.periodY = periodY
        self.shear = shear
        self.step = step
        self.crop = crop
        self.repeatsAcross = repeatsAcross
        self.repeatsDown = repeatsDown
        self.score = score
    }
}

/// Why no repeat was found.
public enum RepeatRefusal: Error, Sendable, Equatable {
    /// The swatch is flat, or shows no lattice clear enough to trust.
    case noLattice
    /// A lattice shows, but fewer than `RepeatFinder.minimumRepeats` straight units of it on one axis or both.
    case tooFewRepeats(across: Double, down: Double)
    /// The swatch is too small to analyze, or empty.
    case tooSmall
}

/// Finds the repeating lattice of a wallpaper or tile swatch from its 2D autocorrelation (decision 1187; the
/// tiled-surfaces spec's "Finding the tiling", step 3). Every threshold here is changeable, tuned against
/// `MadeUpSwatches`.
///
/// 1. The swatch's luma is box-downsampled by a whole factor so its long side is at most `analysisSide`; a quadratic
///    surface fitted by least squares is subtracted, so a lamp's falloff across the swatch is not read as pattern; the
///    rest is divided by its standard deviation. A swatch left with less than `flatDeviation` is flat: `noLattice`.
/// 2. The linear autocorrelation is taken through `FFT2D`, zero-padded to a power of two at least twice each side less
///    one, so no shift wraps, and normalized by the pixels overlapping at each shift. Shifts beyond half the image on
///    either axis are not searched for the lattice.
/// 3. Peaks are the local maxima beyond `originRadius`; each scores its height above the searched region's median in
///    median absolute deviations. A peak counts as strong at `minimumCorrelation` and `minimumScore`.
/// 4. `periodX` is the strongest strong peak on the x axis (|dy| ≤ 1), taken down to its shortest whole fraction that
///    is itself a peak reaching `harmonicFraction` of it; `periodY` likewise on the y axis. Neither found: `noLattice`.
///    Only one found: the other axis is looked for out to `extendedReach` of the side, and a peak there means the
///    swatch shows too few repeats; none, `noLattice`.
///    A repeat finer than `originRadius` on either axis, whose axis peak would be a multiple, is `noLattice` too.
/// 5. Of the peaks between the axes reaching `harmonicFraction` of the weaker axis peak, the one nearest the x axis
///    decides the shear: lying at (k × periodX / n, periodY / n) within `latticeTolerance` makes it n, else 1.
/// 6. The periods are scaled back to the input; fewer than `minimumRepeats` units on either axis is `tooFewRepeats`.
public enum RepeatFinder {
    /// The longest side analyzed, in pixels. Changeable.
    public static let analysisSide = 512
    /// The fewest straight units the swatch must show on each axis. Changeable.
    public static let minimumRepeats = 2.0
    /// The lowest score, in median absolute deviations above the background's median, a lattice's axis peak needs.
    /// Changeable; tuned so the drawn lattices pass with a wide margin.
    public static let minimumScore = 3.0
    /// The lowest normalized autocorrelation, from −1 to 1, a lattice peak needs: noise and texture stay far below it.
    /// Changeable.
    static let minimumCorrelation = 0.3
    /// The standard deviation of luma, from 0 to 1, below which a swatch with its lighting removed is flat. It sits
    /// above an 8-bit ramp's rounding, which is periodic and would otherwise read as a fine lattice. Changeable.
    static let flatDeviation = 0.01
    /// The radius around the zero shift, in analyzed pixels, where no peak is looked for. Changeable.
    static let originRadius = 4.0
    /// How far, in analyzed pixels, a peak may lie from a lattice position (a whole fraction of an axis period, or a
    /// centered lattice's point) and still count as on it. Changeable.
    static let latticeTolerance = 1.5
    /// The fraction of the strongest axis peak a shorter peak needs to stand for the period, and of the weaker axis
    /// peak a peak between the axes needs to count as a lattice point. Changeable.
    static let harmonicFraction = 0.6
    /// How far, as a fraction of a side, the missing axis is looked for when diagnosing too few repeats. Changeable.
    static let extendedReach = 0.8
    /// The shortest analyzed side, in pixels. Changeable.
    static let minimumAnalysisSide = 16
    /// The most values the background's median and deviation are taken over; the rest are skipped evenly.
    static let backgroundSampleLimit = 16_384

    public static func find(in image: SwatchImage) -> Result<RepeatFinding, RepeatRefusal> {
        guard image.width > 0, image.height > 0 else { return .failure(.tooSmall) }
        let factor = max(1, (max(image.width, image.height) + analysisSide - 1) / analysisSide)
        let width = image.width / factor
        let height = image.height / factor
        guard min(width, height) >= minimumAnalysisSide else { return .failure(.tooSmall) }
        var values = downsampledLuma(image, factor: factor, width: width, height: height)
        guard standardize(&values, width: width, height: height) else { return .failure(.noLattice) }
        let surface = Autocorrelation(values, width: width, height: height)
        let peaks = surface.peaks()
        let strong = peaks.filter { $0.value >= minimumCorrelation && $0.score >= minimumScore }

        let axisX = axisPeak(strong, peaks, along: .x)
        let axisY = axisPeak(strong, peaks, along: .y)
        let scale = Double(factor)
        guard let axisX, let axisY else {
            guard axisX != nil || axisY != nil else { return .failure(.noLattice) }
            let missing: Axis = axisX == nil ? .x : .y
            guard let reach = surface.extendedPeriod(along: missing) else { return .failure(.noLattice) }
            let periodX = (axisX.map { surface.refined($0, along: .x) } ?? reach) * scale
            let periodY = (axisY.map { surface.refined($0, along: .y) } ?? reach) * scale
            let across = Double(image.width) / periodX
            let down = Double(image.height) / periodY
            guard across < minimumRepeats || down < minimumRepeats else { return .failure(.noLattice) }
            return .failure(.tooFewRepeats(across: across, down: down))
        }

        guard !surface.repeatsWithinOrigin(along: .x, against: axisX.value),
            !surface.repeatsWithinOrigin(along: .y, against: axisY.value)
        else { return .failure(.noLattice) }
        let analyzedX = surface.refined(axisX, along: .x)
        let analyzedY = surface.refined(axisY, along: .y)
        let (shear, step) = self.shear(
            strong, periodX: analyzedX, periodY: analyzedY, floor: min(axisX.value, axisY.value))
        let periodX = analyzedX * scale
        let periodY = analyzedY * scale
        let across = Double(image.width) / periodX
        let down = Double(image.height) / periodY
        guard across >= minimumRepeats, down >= minimumRepeats else {
            return .failure(.tooFewRepeats(across: across, down: down))
        }
        let crop = centeredCrop(
            shear == 2 ? (periodX / 2, periodY) : (periodX, periodY / Double(shear)), imageWidth: image.width,
            imageHeight: image.height)
        return .success(
            RepeatFinding(
                periodX: periodX, periodY: periodY, shear: shear, step: step, crop: crop,
                repeatsAcross: across, repeatsDown: down, score: min(axisX.score, axisY.score)))
    }

    /// The repeat's crop and match for a match label: halfDrop → (periodX / 2) × periodY; offset(n) → periodX ×
    /// (periodY / n); straight → periodX × periodY.
    public static func repeatSize(of finding: RepeatFinding, as match: SurfaceTile.Match) -> (
        width: Double, height: Double
    ) {
        switch match {
        case .straight: (finding.periodX, finding.periodY)
        case .halfDrop: (finding.periodX / 2, finding.periodY)
        case .offset(let denominator): (finding.periodX, finding.periodY / Double(max(denominator, 1)))
        }
    }

    /// Whether `TileBuilder` lays one repeat back out as the swatch shows it under `match`: straight for a straight
    /// lattice, a half drop or a half offset for n = 2, and `offset(n)` for rows stepping right by an n-th.
    public static func shows(_ finding: RepeatFinding, _ match: SurfaceTile.Match) -> Bool {
        switch match {
        case .straight: finding.shear == 1
        case .halfDrop: finding.shear == 2
        case .offset(let denominator): finding.shear == denominator && finding.step == 1
        }
    }

    /// The match whose repeat to cut when the owner lays the swatch as `match` (decision 1683): `match` itself when the
    /// swatch shows it, or when it is straight, whose whole straight unit always lays as drawn; else one row of the
    /// swatch's lattice, so a straight grid's one tile can be laid as a brick.
    static func cut(of finding: RepeatFinding, toLay match: SurfaceTile.Match) -> SurfaceTile.Match {
        if match == .straight || shows(finding, match) { return match }
        return finding.shear == 1 ? .straight : .offset(denominator: finding.shear)
    }

    /// One repeat for a match label, sized as `repeatSize(of:as:)` gives it, centered in the input and clamped inside
    /// it. The finding's own `crop` is the half drop's for n = 2; a half brick, `offset(denominator: 2)`, needs this
    /// one, `periodX × periodY / 2`, for `TileBuilder` to build the right unit.
    public static func crop(of finding: RepeatFinding, as match: SurfaceTile.Match) -> SurfaceTile.PixelRect {
        // The input's size, which the repeat counts were taken against.
        let imageWidth = max(Int((finding.repeatsAcross * finding.periodX).rounded()), 1)
        let imageHeight = max(Int((finding.repeatsDown * finding.periodY).rounded()), 1)
        return centeredCrop(repeatSize(of: finding, as: match), imageWidth: imageWidth, imageHeight: imageHeight)
    }

    private static func centeredCrop(
        _ size: (width: Double, height: Double), imageWidth: Int, imageHeight: Int
    ) -> SurfaceTile.PixelRect {
        let cropWidth = min(max(Int(size.width.rounded()), 1), imageWidth)
        let cropHeight = min(max(Int(size.height.rounded()), 1), imageHeight)
        return SurfaceTile.PixelRect(
            x: min(max((imageWidth - cropWidth) / 2, 0), imageWidth - cropWidth),
            y: min(max((imageHeight - cropHeight) / 2, 0), imageHeight - cropHeight),
            width: cropWidth, height: cropHeight)
    }

    // MARK: - The analysis

    enum Axis {
        case x
        case y
    }

    struct Peak {
        var dx: Int
        var dy: Int
        var value: Double
        var score: Double
    }

    /// The swatch's luma, each analyzed pixel the mean of a `factor × factor` block; the right and bottom remainders
    /// are dropped, so an analyzed pixel is exactly `factor` input pixels.
    static func downsampledLuma(_ image: SwatchImage, factor: Int, width: Int, height: Int) -> [Double] {
        var sums = [Double](repeating: 0, count: width * height)
        let weights = SwatchImage.lumaWeights
        let red = weights.red / 255
        let green = weights.green / 255
        let blue = weights.blue / 255
        let inputWidth = image.width
        image.rgba.withUnsafeBufferPointer { bytes in
            sums.withUnsafeMutableBufferPointer { out in
                for y in 0..<(height * factor) {
                    let row = (y / factor) * width
                    var offset = y * inputWidth * 4
                    for x in 0..<(width * factor) {
                        out[row + x / factor] +=
                            red * Double(bytes[offset]) + green * Double(bytes[offset + 1]) + blue
                            * Double(bytes[offset + 2])
                        offset += 4
                    }
                }
                let area = 1 / Double(factor * factor)
                for index in 0..<out.count {
                    out[index] *= area
                }
            }
        }
        return sums
    }

    /// Subtracts the least-squares quadratic surface in x and y, then divides by the standard deviation left. Returns
    /// false for a flat swatch.
    static func standardize(_ values: inout [Double], width: Int, height: Int) -> Bool {
        let halfWidth = Double(width) / 2
        let halfHeight = Double(height) / 2
        let us = (0..<width).map { (Double($0) + 0.5 - halfWidth) / halfWidth }
        let vs = (0..<height).map { (Double($0) + 0.5 - halfHeight) / halfHeight }
        // The basis 1, u, v, u², uv, v² as powers of u and v. On a full grid each normal-equation entry is a product of
        // a sum over columns and a sum over rows, so only the right-hand side needs every pixel.
        let powers = [(0, 0), (1, 0), (0, 1), (2, 0), (1, 1), (0, 2)]
        let columnMoments = (0...4).map { power in us.reduce(0) { $0 + pow($1, Double(power)) } }
        let rowMoments = (0...4).map { power in vs.reduce(0) { $0 + pow($1, Double(power)) } }
        var normal = powers.map { first in
            powers.map { second in
                columnMoments[first.0 + second.0] * rowMoments[first.1 + second.1]
            } + [0]
        }
        var rowSums = (0.0, 0.0, 0.0)
        var rightSide = [Double](repeating: 0, count: 6)
        values.withUnsafeBufferPointer { grid in
            us.withUnsafeBufferPointer { columns in
                for y in 0..<height {
                    rowSums = (0, 0, 0)
                    for x in 0..<width {
                        let value = grid[y * width + x]
                        let u = columns[x]
                        rowSums.0 += value
                        rowSums.1 += value * u
                        rowSums.2 += value * u * u
                    }
                    let v = vs[y]
                    rightSide[0] += rowSums.0
                    rightSide[1] += rowSums.1
                    rightSide[2] += v * rowSums.0
                    rightSide[3] += rowSums.2
                    rightSide[4] += v * rowSums.1
                    rightSide[5] += v * v * rowSums.0
                }
            }
        }
        for row in 0..<6 {
            normal[row][6] = rightSide[row]
        }
        guard let c = solve(normal) else { return false }
        var squares = 0.0
        values.withUnsafeMutableBufferPointer { grid in
            for y in 0..<height {
                let v = vs[y]
                let rowBase = c[0] + c[2] * v + c[5] * v * v
                let rowSlope = c[1] + c[4] * v
                for x in 0..<width {
                    let u = us[x]
                    let fitted = rowBase + rowSlope * u + c[3] * u * u
                    let residual = grid[y * width + x] - fitted
                    grid[y * width + x] = residual
                    squares += residual * residual
                }
            }
        }
        let deviation = (squares / Double(width * height)).squareRoot()
        guard deviation >= flatDeviation else { return false }
        let scale = 1 / deviation
        values.withUnsafeMutableBufferPointer { grid in
            for index in 0..<grid.count {
                grid[index] *= scale
            }
        }
        return true
    }

    /// Gaussian elimination with partial pivoting on an augmented 6 × 7 system.
    private static func solve(_ system: [[Double]]) -> [Double]? {
        var matrix = system
        let count = matrix.count
        for column in 0..<count {
            var pivot = column
            for row in column + 1..<count where abs(matrix[row][column]) > abs(matrix[pivot][column]) {
                pivot = row
            }
            guard abs(matrix[pivot][column]) > 1e-12 else { return nil }
            matrix.swapAt(column, pivot)
            for row in 0..<count where row != column {
                let ratio = matrix[row][column] / matrix[column][column]
                for index in column...count {
                    matrix[row][index] -= ratio * matrix[column][index]
                }
            }
        }
        return (0..<count).map { matrix[$0][count] / matrix[$0][$0] }
    }

    /// The axis peak standing for the period on `axis`: the strongest strong peak there, taken down to its shortest
    /// whole fraction that is a peak reaching `harmonicFraction` of it.
    static func axisPeak(_ strong: [Peak], _ all: [Peak], along axis: Axis) -> Peak? {
        func onAxis(_ peak: Peak) -> Bool {
            switch axis {
            case .x: peak.dy <= 1 && abs(peak.dx) > 1
            case .y: abs(peak.dx) <= 1 && peak.dy > 1
            }
        }
        func length(_ peak: Peak) -> Double {
            axis == .x ? Double(abs(peak.dx)) : Double(peak.dy)
        }
        guard let strongest = strong.filter(onAxis).max(by: { $0.value < $1.value }) else { return nil }
        let full = length(strongest)
        let fractions = all.filter {
            onAxis($0) && $0.value >= harmonicFraction * strongest.value && $0.value >= minimumCorrelation
                && length($0) < full - latticeTolerance
        }
        .filter { peak in
            let multiple = (full / length(peak)).rounded()
            return multiple >= 2 && abs(full - multiple * length(peak)) <= latticeTolerance
        }
        return fractions.min(by: { length($0) < length($1) }) ?? strongest
    }

    /// The shear the peak between the axes nearest the x axis shows and that peak's step (`RepeatFinding.step`), or 1
    /// and 1.
    static func shear(_ strong: [Peak], periodX: Double, periodY: Double, floor: Double)
        -> (shear: Int, step: Int)
    {
        let between = strong.filter {
            $0.value >= harmonicFraction * floor && $0.dy > 1 && Double($0.dy) < periodY - latticeTolerance
                && abs($0.dx) > 1
        }
        guard let nearest = between.min(by: { ($0.dy, -$0.value) < ($1.dy, -$1.value) }) else { return (1, 1) }
        let along = (Double(nearest.dx).truncatingRemainder(dividingBy: periodX) + periodX)
            .truncatingRemainder(dividingBy: periodX)
        for denominator in 2...4 where abs(Double(nearest.dy) - periodY / Double(denominator)) <= latticeTolerance {
            for step in 1..<denominator where greatestCommonDivisor(step, denominator) == 1 {
                let target = Double(step) * periodX / Double(denominator)
                if abs(along - target) <= latticeTolerance {
                    return (denominator, step)
                }
            }
        }
        return (1, 1)
    }

    private static func greatestCommonDivisor(_ a: Int, _ b: Int) -> Int {
        b == 0 ? a : greatestCommonDivisor(b, a % b)
    }

    /// The normalized linear autocorrelation of a standardized grid.
    struct Autocorrelation {
        let width: Int
        let height: Int
        let paddedWidth: Int
        let paddedHeight: Int
        let raw: [Double]

        init(_ values: [Double], width: Int, height: Int) {
            self.width = width
            self.height = height
            paddedWidth = FFT2D.powerOfTwo(atLeast: 2 * width - 1)
            paddedHeight = FFT2D.powerOfTwo(atLeast: 2 * height - 1)
            var padded = [Double](repeating: 0, count: paddedWidth * paddedHeight)
            for y in 0..<height {
                for x in 0..<width {
                    padded[y * paddedWidth + x] = values[y * width + x]
                }
            }
            raw = FFT2D.autocorrelation(padded, width: paddedWidth, height: paddedHeight)
        }

        /// The mean product at shift (dx, dy) over the pixels overlapping there, |dx| < width and |dy| < height.
        func value(_ dx: Int, _ dy: Int) -> Double {
            let overlap = (width - abs(dx)) * (height - abs(dy))
            guard overlap > 0 else { return 0 }
            let index = ((dy + paddedHeight) % paddedHeight) * paddedWidth + (dx + paddedWidth) % paddedWidth
            return raw[index] / Double(overlap)
        }

        /// The local maxima in the searched half, 0 ≤ dy < height / 2 and |dx| < width / 2 (dx > 0 on dy = 0), beyond
        /// `originRadius`, each with its score against the region's median and median absolute deviation.
        func peaks() -> [Peak] {
            let reachX = width / 2
            let reachY = height / 2
            let columns = 2 * reachX + 1
            // The region's values, rows dy = -1 … reachY, columns dx = -reachX … reachX.
            var grid = [Double](repeating: 0, count: columns * (reachY + 2))
            for dy in -1...reachY {
                for dx in -reachX...reachX {
                    grid[(dy + 1) * columns + dx + reachX] = value(dx, dy)
                }
            }
            let radiusSquared = RepeatFinder.originRadius * RepeatFinder.originRadius
            func searched(_ dx: Int, _ dy: Int) -> Bool {
                guard dy > 0 || dx > 0 else { return false }
                return Double(dx * dx + dy * dy) > radiusSquared
            }
            var background = [Double]()
            let total = columns * (reachY + 1)
            let stride = max(1, total / RepeatFinder.backgroundSampleLimit)
            var counter = 0
            for dy in 0...reachY {
                for dx in -reachX...reachX where searched(dx, dy) {
                    if counter % stride == 0 {
                        background.append(grid[(dy + 1) * columns + dx + reachX])
                    }
                    counter += 1
                }
            }
            guard !background.isEmpty else { return [] }
            background.sort()
            let median = background[background.count / 2]
            var deviations = background.map { abs($0 - median) }
            deviations.sort()
            let spread = max(deviations[deviations.count / 2], 1e-9)

            var found = [Peak]()
            guard reachY >= 1, reachX >= 2 else { return [] }
            grid.withUnsafeBufferPointer { values in
                for dy in 0..<reachY {
                    for dx in (-reachX + 1)..<reachX where searched(dx, dy) {
                        let center = (dy + 1) * columns + dx + reachX
                        let here = values[center]
                        // Earlier neighbors in scan order may tie; later ones must be lower, so a plateau gives one.
                        guard here >= values[center - columns - 1], here >= values[center - columns],
                            here >= values[center - columns + 1], here >= values[center - 1],
                            here > values[center + 1], here > values[center + columns - 1],
                            here > values[center + columns], here > values[center + columns + 1]
                        else { continue }
                        found.append(Peak(dx: dx, dy: dy, value: here, score: (here - median) / spread))
                    }
                }
            }
            return found
        }

        /// The peak's length along `axis`, refined to a fraction of a pixel by a parabola through it and its two
        /// neighbors on that axis.
        func refined(_ peak: Peak, along axis: Axis) -> Double {
            let (before, here, after): (Double, Double, Double)
            switch axis {
            case .x: (before, here, after) = (value(peak.dx - 1, peak.dy), peak.value, value(peak.dx + 1, peak.dy))
            case .y: (before, here, after) = (value(peak.dx, peak.dy - 1), peak.value, value(peak.dx, peak.dy + 1))
            }
            let curvature = before - 2 * here + after
            var offset = curvature < 0 ? 0.5 * (before - after) / curvature : 0
            offset = min(max(offset, -0.5), 0.5)
            switch axis {
            case .x: return abs(Double(peak.dx) + offset)
            case .y: return Double(peak.dy) + offset
            }
        }

        /// Whether the swatch also repeats on `axis` at a shift inside `originRadius`, where no peak is looked for: a
        /// pattern finer than the analysis can measure, whose axis peak would be a multiple of its true period.
        func repeatsWithinOrigin(along axis: Axis, against strongest: Double) -> Bool {
            func at(_ shift: Int) -> Double {
                axis == .x ? value(shift, 0) : value(0, shift)
            }
            let last = Int(RepeatFinder.originRadius)
            guard last >= 2 else { return false }
            for shift in 2...last {
                let here = at(shift)
                if here > at(shift - 1), here >= at(shift + 1), here >= RepeatFinder.minimumCorrelation,
                    here >= RepeatFinder.harmonicFraction * strongest
                {
                    return true
                }
            }
            return false
        }

        /// The strongest peak on `axis` between half the side and `extendedReach` of it, reaching
        /// `minimumCorrelation`: a period the swatch shows fewer than two of.
        func extendedPeriod(along axis: Axis) -> Double? {
            let side = axis == .x ? width : height
            let start = max(side / 2, 2)
            let end = min(Int(Double(side) * RepeatFinder.extendedReach), side - 2)
            guard start <= end else { return nil }
            func at(_ shift: Int, _ across: Int = 0) -> Double {
                axis == .x ? value(shift, across) : value(across, shift)
            }
            var best: (shift: Int, value: Double)?
            for shift in start...end {
                let here = at(shift)
                guard here >= RepeatFinder.minimumCorrelation, here > at(shift - 1), here >= at(shift + 1),
                    here >= at(shift, -1), here >= at(shift, 1)
                else { continue }
                if best == nil || here > best!.value {
                    best = (shift, here)
                }
            }
            guard let best else { return nil }
            let peak =
                axis == .x
                ? Peak(dx: best.shift, dy: 0, value: best.value, score: 0)
                : Peak(dx: 0, dy: best.shift, value: best.value, score: 0)
            return refined(peak, along: axis)
        }
    }
}
