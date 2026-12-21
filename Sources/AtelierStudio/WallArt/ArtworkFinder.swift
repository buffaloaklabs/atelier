import AtelierCore
import Foundation

/// What `ArtworkFinder` found in a photo (decision 1195): the artwork's rectangle, frame included, or the whole image
/// and why it was kept.
public struct ArtworkFinding: Sendable, Equatable {
    /// Why the whole image was kept.
    public enum Whole: Sendable, Equatable {
        /// The margin is plain and the art reaches all four borders: the image is already just the art.
        case alreadyTheArt
        /// The photo's border is not a plain wall, so nothing tells the art from its surroundings.
        case noPlainMargin
        /// A side of the art is too faint to stop the crop at; the art may run past it.
        case faintEdge
        /// The image is too small to read, or the object found covers too little of it to be the art.
        case tooSmall
    }

    /// In input pixels; the whole image when `whole != nil`.
    public var crop: SurfaceTile.PixelRect
    /// nil when a rectangle was found.
    public var whole: Whole?
    /// The crop's area over the image's.
    public var fill: Double

    public init(crop: SurfaceTile.PixelRect, whole: Whole?, fill: Double) {
        self.crop = crop
        self.whole = whole
        self.fill = fill
    }
}

/// Finds an artwork's rectangle, frame included, in a photo of it on a plain wall (decision 1195). The photo is taken
/// straight on, so the art is an upright rectangle and no perspective is corrected.
///
/// The image is scaled down to `analysisSide` by block means. Its outer band is the margin; the wall's color is a plane
/// fitted per channel to the band's pixels near its median, so a wall lit unevenly still reads as one wall. The margin
/// is plain when every edge of the band sits on that plane and nearly all its pixels do. The art is the largest
/// connected region off the plane that touches no border, so furniture standing on the floor is never taken; each
/// side of its box then moves inward past a soft drop shadow to the outermost line with a strong luminance step, which
/// is a frame's outer edge when there is one, and must hold that step along most of its length. Last, each side is set
/// on the input's own pixels. Every step that cannot tell keeps the whole image.
public enum ArtworkFinder {
    /// The long side, in pixels, the photo is scaled down to before reading. Changeable.
    public static let analysisSide = 512
    /// The margin's band, as a fraction of the short side, at least 2 pixels. Changeable.
    public static let borderBand = 0.03
    /// How far, in sRGB 0…1 Euclidean distance, a pixel may lie from the wall's color and still be wall. Changeable.
    public static let backgroundDistance = 0.08
    /// The least fraction of the band that must be wall for the margin to be plain. Changeable.
    public static let marginUniformity = 0.9
    /// The least luminance step, 0…1, across a line for it to be an edge. Changeable.
    public static let edgeStrength = 0.10
    /// The least fraction of a side's length that must hold the edge's step. Changeable.
    public static let minimumEdgeSupport = 0.85
    /// How far inward, as a fraction of the box's side, a side may move past a shadow. Changeable.
    public static let shadowSearch = 0.06
    /// The least fraction of the image the art must cover. Changeable.
    public static let minimumFill = 0.10

    /// The art's rectangle in `image`, or the whole image with the reason it was kept.
    public static func find(in image: SwatchImage) -> ArtworkFinding {
        let whole = SurfaceTile.PixelRect(x: 0, y: 0, width: image.width, height: image.height)
        func keepWhole(_ reason: ArtworkFinding.Whole) -> ArtworkFinding {
            ArtworkFinding(crop: whole, whole: reason, fill: 1)
        }
        guard min(image.width, image.height) >= 16 else { return keepWhole(.tooSmall) }
        let reduced = reduction(of: image)
        let small = Analysis(reduced.image.scaled(toFit: analysisSide))
        guard let wall = small.wallPlane() else { return keepWhole(.noPlainMargin) }
        let regions = small.regions(off: wall)
        guard let largest = regions.max(by: { $0.size < $1.size }) else { return keepWhole(.tooSmall) }
        let w = small.width
        let h = small.height
        func bordersTouched(_ box: Box) -> Int {
            [box.left <= 1, box.top <= 1, box.right >= w - 1, box.bottom >= h - 1].count { $0 }
        }
        func fill(_ box: Box) -> Double {
            Double((box.right - box.left) * (box.bottom - box.top)) / Double(w * h)
        }
        if bordersTouched(largest.box) == 4 { return keepWhole(.alreadyTheArt) }
        // A region reaching one to three borders, such as furniture standing on the floor below the art, is never the
        // art (review I1): the art is the largest region large enough that touches no border.
        let candidates = regions.filter { bordersTouched($0.box) == 0 && fill($0.box) >= minimumFill }
        guard let chosen = candidates.max(by: { $0.size < $1.size }) else {
            let reachesABorder = regions.contains { bordersTouched($0.box) > 0 && fill($0.box) >= minimumFill }
            return keepWhole(reachesABorder ? .faintEdge : .tooSmall)
        }
        guard let edges = small.edges(of: chosen.box) else { return keepWhole(.faintEdge) }
        guard fill(edges) >= minimumFill else { return keepWhole(.tooSmall) }
        let crop = refined(
            edges, analysis: small, covering: (reduced.coveredWidth, reduced.coveredHeight), in: image)
        let fill = Double(crop.width * crop.height) / Double(image.width * image.height)
        return ArtworkFinding(crop: crop, whole: nil, fill: fill)
    }

    /// An image reduced for reading, and the part of the input it covers, from the top-left corner.
    struct Reduction {
        var image: SwatchImage
        var coveredWidth: Int
        var coveredHeight: Int
    }

    /// The image reduced by a whole `stride`, each pixel the mean of its `stride × stride` block, the stride the
    /// largest that leaves the long side at least `analysisSide`, so `scaled(toFit:)` has little left to do; an image
    /// within that as it is. Averaging keeps a thin frame that a point sample could step over (review I3). The last
    /// `width % stride` columns and `height % stride` rows are left out, and the reduction says how much it covers, so
    /// the edges map back onto the input without drifting.
    static func reduction(of image: SwatchImage) -> Reduction {
        // At most 256, so a row of a block fits a 16-bit lane.
        let stride = min(max(image.width, image.height) / analysisSide, 256)
        guard stride >= 2 else {
            return Reduction(image: image, coveredWidth: image.width, coveredHeight: image.height)
        }
        let width = image.width / stride
        let height = image.height / stride
        let area = stride * stride
        var bytes = [UInt8](repeating: 255, count: width * height * 4)
        var sums = [Int](repeating: 0, count: width * 3)
        image.rgba.withUnsafeBufferPointer { bytesIn in
            // Whole pixels as 32-bit words, red in the low byte: two channels summed in each word's 16-bit lanes, so a
            // debug build makes fewer steps for each pixel. A lane holds one row of a block, at most `stride × 255`.
            bytesIn.withMemoryRebound(to: UInt32.self) { pixels in
                bytes.withUnsafeMutableBufferPointer { target in
                    sums.withUnsafeMutableBufferPointer { sum in
                        for y in 0..<height {
                            for index in 0..<(width * 3) { sum[index] = 0 }
                            for row in (y * stride)..<(y * stride + stride) {
                                var from = row * image.width
                                var to = 0
                                // `while`, not `for … in`: a range's iterator costs a debug build more than the sums do.
                                while to < width * 3 {
                                    var redBlue: UInt32 = 0
                                    var green: UInt32 = 0
                                    let end = from + stride
                                    while from < end {
                                        let pixel = pixels[from]
                                        redBlue &+= pixel & 0x00FF_00FF
                                        green &+= pixel & 0x0000_FF00
                                        from += 1
                                    }
                                    sum[to] += Int(redBlue & 0xFFFF)
                                    sum[to + 1] += Int(green >> 8)
                                    sum[to + 2] += Int(redBlue >> 16)
                                    to += 3
                                }
                            }
                            for x in 0..<width {
                                let out = (y * width + x) * 4
                                target[out] = UInt8((sum[x * 3] + area / 2) / area)
                                target[out + 1] = UInt8((sum[x * 3 + 1] + area / 2) / area)
                                target[out + 2] = UInt8((sum[x * 3 + 2] + area / 2) / area)
                            }
                        }
                    }
                }
            }
        }
        return Reduction(
            image: SwatchImage(width: width, height: height, rgba: bytes), coveredWidth: width * stride,
            coveredHeight: height * stride)
    }

    /// A box by its boundary lines: columns `left..<right`, rows `top..<bottom`.
    struct Box: Equatable {
        var left: Int
        var top: Int
        var right: Int
        var bottom: Int
    }

    /// The wall's color as a plane per channel over the image, x and y scaled to 0…1.
    struct Plane {
        var red: (Double, Double, Double)
        var green: (Double, Double, Double)
        var blue: (Double, Double, Double)

        func distance(_ r: Double, _ g: Double, _ b: Double, u: Double, v: Double) -> Double {
            let dr = r - (red.0 + red.1 * u + red.2 * v)
            let dg = g - (green.0 + green.1 * u + green.2 * v)
            let db = b - (blue.0 + blue.1 * u + blue.2 * v)
            return (dr * dr + dg * dg + db * db).squareRoot()
        }

        func residual(_ r: Double, _ g: Double, _ b: Double, u: Double, v: Double) -> (Double, Double, Double) {
            (
                r - (red.0 + red.1 * u + red.2 * v), g - (green.0 + green.1 * u + green.2 * v),
                b - (blue.0 + blue.1 * u + blue.2 * v)
            )
        }
    }

    /// The scaled-down image as 0…1 channels and luminance.
    struct Analysis {
        let width: Int
        let height: Int
        let red: [Double]
        let green: [Double]
        let blue: [Double]
        let luma: [Double]

        init(_ image: SwatchImage) {
            width = image.width
            height = image.height
            let count = width * height
            var red = [Double](repeating: 0, count: count)
            var green = red
            var blue = red
            for index in 0..<count {
                red[index] = Double(image.rgba[index * 4]) / 255
                green[index] = Double(image.rgba[index * 4 + 1]) / 255
                blue[index] = Double(image.rgba[index * 4 + 2]) / 255
            }
            self.red = red
            self.green = green
            self.blue = blue
            luma = image.luminance()
        }

        var bandWidth: Int {
            max(2, Int((ArtworkFinder.borderBand * Double(min(width, height))).rounded()))
        }

        func u(_ x: Int) -> Double { (Double(x) + 0.5) / Double(width) }
        func v(_ y: Int) -> Double { (Double(y) + 0.5) / Double(height) }

        /// The band's pixel indices, and each edge's: top, bottom, left, right.
        func band() -> (all: [Int], edges: [[Int]]) {
            let depth = min(bandWidth, width, height)
            var edges = [[Int]](repeating: [], count: 4)
            for y in 0..<depth {
                for x in 0..<width {
                    edges[0].append(y * width + x)
                    edges[1].append((height - 1 - y) * width + x)
                }
            }
            for y in 0..<height {
                for x in 0..<depth {
                    edges[2].append(y * width + x)
                    edges[3].append(y * width + width - 1 - x)
                }
            }
            var all = edges[0] + edges[1]
            for y in depth..<max(height - depth, depth) {
                for x in 0..<depth {
                    all.append(y * width + x)
                    all.append(y * width + width - 1 - x)
                }
            }
            return (all, edges)
        }

        /// The wall's plane when the margin is plain, else nil.
        func wallPlane() -> Plane? {
            let (band, edges) = band()
            let limit = ArtworkFinder.backgroundDistance
            let median = (
                Self.median(band.map { red[$0] }), Self.median(band.map { green[$0] }),
                Self.median(band.map { blue[$0] })
            )
            let flat = Plane(red: (median.0, 0, 0), green: (median.1, 0, 0), blue: (median.2, 0, 0))
            // Fit to the pixels near the median, then again to those near the first fit, so the art or a shadow
            // reaching into the band does not tilt the plane.
            var plane = flat
            for spread in [3.0, 2.0] {
                let inliers = band.filter {
                    plane.distance(red[$0], green[$0], blue[$0], u: u($0 % width), v: v($0 / width)) <= spread * limit
                }
                guard let fitted = fit(inliers) else { break }
                plane = fitted
            }
            for edge in edges {
                let residuals = edge.map {
                    plane.residual(red[$0], green[$0], blue[$0], u: u($0 % width), v: v($0 / width))
                }
                let r = Self.median(residuals.map(\.0))
                let g = Self.median(residuals.map(\.1))
                let b = Self.median(residuals.map(\.2))
                if (r * r + g * g + b * b).squareRoot() > limit { return nil }
            }
            let onWall = band.count {
                plane.distance(red[$0], green[$0], blue[$0], u: u($0 % width), v: v($0 / width)) <= limit
            }
            return Double(onWall) >= ArtworkFinder.marginUniformity * Double(band.count) ? plane : nil
        }

        /// A least-squares plane per channel through `indices`, or nil when they do not fix one.
        func fit(_ indices: [Int]) -> Plane? {
            guard indices.count >= 3 else { return nil }
            var s = (n: 0.0, u: 0.0, v: 0.0, uu: 0.0, uv: 0.0, vv: 0.0)
            var r = (0.0, 0.0, 0.0)
            var g = (0.0, 0.0, 0.0)
            var b = (0.0, 0.0, 0.0)
            for index in indices {
                let pu = u(index % width)
                let pv = v(index / width)
                s.n += 1
                s.u += pu
                s.v += pv
                s.uu += pu * pu
                s.uv += pu * pv
                s.vv += pv * pv
                r = (r.0 + red[index], r.1 + red[index] * pu, r.2 + red[index] * pv)
                g = (g.0 + green[index], g.1 + green[index] * pu, g.2 + green[index] * pv)
                b = (b.0 + blue[index], b.1 + blue[index] * pu, b.2 + blue[index] * pv)
            }
            // The normal equations [n u v; u uu uv; v uv vv] · (c, a, b) = sums, by Cramer's rule.
            let m = [[s.n, s.u, s.v], [s.u, s.uu, s.uv], [s.v, s.uv, s.vv]]
            func determinant(_ m: [[Double]]) -> Double {
                m[0][0] * (m[1][1] * m[2][2] - m[1][2] * m[2][1]) - m[0][1] * (m[1][0] * m[2][2] - m[1][2] * m[2][0])
                    + m[0][2] * (m[1][0] * m[2][1] - m[1][1] * m[2][0])
            }
            let whole = determinant(m)
            guard abs(whole) > 1e-9 * max(s.n * s.n * s.n, 1) else { return nil }
            func solve(_ sums: (Double, Double, Double)) -> (Double, Double, Double) {
                let column = [sums.0, sums.1, sums.2]
                var result = [0.0, 0.0, 0.0]
                for k in 0..<3 {
                    var replaced = m
                    for row in 0..<3 { replaced[row][k] = column[row] }
                    result[k] = determinant(replaced) / whole
                }
                return (result[0], result[1], result[2])
            }
            return Plane(red: solve(r), green: solve(g), blue: solve(b))
        }

        /// Each 4-connected region of pixels off the wall's plane or enclosed by them: its size and bounding box.
        func regions(off plane: Plane) -> [(size: Int, box: Box)] {
            let count = width * height
            let limit = ArtworkFinder.backgroundDistance
            var foreground = [Bool](repeating: false, count: count)
            for index in 0..<count {
                foreground[index] =
                    plane.distance(red[index], green[index], blue[index], u: u(index % width), v: v(index / width))
                    > limit
            }
            // Wall reached from the border is the margin; wall enclosed by the art, such as a mat inside a frame,
            // is part of the art.
            var stack = [Int]()
            var outside = [Bool](repeating: false, count: count)
            for index in 0..<count where !foreground[index] {
                let x = index % width
                let y = index / width
                if x == 0 || y == 0 || x == width - 1 || y == height - 1 {
                    outside[index] = true
                    stack.append(index)
                }
            }
            while let index = stack.popLast() {
                let x = index % width
                let y = index / width
                if x > 0 && !foreground[index - 1] && !outside[index - 1] {
                    outside[index - 1] = true
                    stack.append(index - 1)
                }
                if x < width - 1 && !foreground[index + 1] && !outside[index + 1] {
                    outside[index + 1] = true
                    stack.append(index + 1)
                }
                if y > 0 && !foreground[index - width] && !outside[index - width] {
                    outside[index - width] = true
                    stack.append(index - width)
                }
                if y < height - 1 && !foreground[index + width] && !outside[index + width] {
                    outside[index + width] = true
                    stack.append(index + width)
                }
            }
            for index in 0..<count where !outside[index] { foreground[index] = true }
            var seen = [Bool](repeating: false, count: count)
            var found = [(size: Int, box: Box)]()
            for start in 0..<count where foreground[start] && !seen[start] {
                seen[start] = true
                stack.append(start)
                var size = 0
                var box = Box(left: width, top: height, right: 0, bottom: 0)
                while let index = stack.popLast() {
                    size += 1
                    let x = index % width
                    let y = index / width
                    box.left = min(box.left, x)
                    box.right = max(box.right, x + 1)
                    box.top = min(box.top, y)
                    box.bottom = max(box.bottom, y + 1)
                    if x > 0 && foreground[index - 1] && !seen[index - 1] {
                        seen[index - 1] = true
                        stack.append(index - 1)
                    }
                    if x < width - 1 && foreground[index + 1] && !seen[index + 1] {
                        seen[index + 1] = true
                        stack.append(index + 1)
                    }
                    if y > 0 && foreground[index - width] && !seen[index - width] {
                        seen[index - width] = true
                        stack.append(index - width)
                    }
                    if y < height - 1 && foreground[index + width] && !seen[index + width] {
                        seen[index + width] = true
                        stack.append(index + width)
                    }
                }
                found.append((size, box))
            }
            return found
        }

        /// The luminance step across the vertical line before column `line`, at row `y`.
        func columnStep(_ line: Int, _ y: Int) -> Double {
            guard line >= 1 && line < width else { return 0 }
            return abs(luma[y * width + line] - luma[y * width + line - 1])
        }

        /// The luminance step across the horizontal line before row `line`, at column `x`.
        func rowStep(_ line: Int, _ x: Int) -> Double {
            guard line >= 1 && line < height else { return 0 }
            return abs(luma[line * width + x] - luma[(line - 1) * width + x])
        }

        /// The box with each side moved inward past any shadow to the outermost strong edge, or nil when a side's edge
        /// is faint.
        func edges(of box: Box) -> Box? {
            var current = box
            var supported = true
            for _ in 0..<2 {
                supported = true
                var next = box
                for side in Side.allCases {
                    guard let (line, support) = edge(side, of: box, extent: current) else {
                        supported = false
                        next.set(side, to: box.get(side))
                        continue
                    }
                    if support < ArtworkFinder.minimumEdgeSupport { supported = false }
                    next.set(side, to: line)
                }
                current = next
            }
            return supported ? current : nil
        }

        enum Side: CaseIterable { case left, right, top, bottom }

        /// One side's line and its support: searched from `box`'s side inward over `shadowSearch` of its length, along
        /// `extent`'s other two sides.
        func edge(_ side: Side, of box: Box, extent: Box) -> (line: Int, support: Double)? {
            let vertical = side == .left || side == .right
            let start = box.get(side)
            let length = vertical ? box.right - box.left : box.bottom - box.top
            let reach = max(1, Int((ArtworkFinder.shadowSearch * Double(length)).rounded(.up)))
            let inward = side == .left || side == .top ? 1 : -1
            let positions = vertical ? extent.top..<extent.bottom : extent.left..<extent.right
            guard !positions.isEmpty else { return nil }
            func step(_ line: Int, _ position: Int) -> Double {
                vertical ? columnStep(line, position) : rowStep(line, position)
            }
            for offset in 0...reach {
                let line = start + inward * offset
                let mean = positions.reduce(0.0) { $0 + step(line, $1) } / Double(positions.count)
                guard mean >= ArtworkFinder.edgeStrength else { continue }
                // A blurred edge may spread its step over the lines beside it.
                let held = positions.count { position in
                    max(step(line - 1, position), step(line, position), step(line + 1, position))
                        >= ArtworkFinder.edgeStrength
                }
                return (line, Double(held) / Double(positions.count))
            }
            return nil
        }
    }

    /// The analysis box set on the input's own pixels: each side moved to the outermost line within the scale factor
    /// plus 1 pixel whose mean step is at least `edgeStrength`, else the strongest, then clamped inside the image with
    /// each side at least `TileCropGeometry.minimumSide`. `covering` is the part of the input, from its top-left
    /// corner, the analysis was made from.
    static func refined(
        _ box: Box, analysis: Analysis, covering: (width: Int, height: Int), in image: SwatchImage
    ) -> SurfaceTile.PixelRect {
        let scaleX = Double(covering.width) / Double(analysis.width)
        let scaleY = Double(covering.height) / Double(analysis.height)
        var mapped = Box(
            left: Int((Double(box.left) * scaleX).rounded()), top: Int((Double(box.top) * scaleY).rounded()),
            right: Int((Double(box.right) * scaleX).rounded()), bottom: Int((Double(box.bottom) * scaleY).rounded()))
        let reachX = Int(scaleX.rounded(.up)) + 1
        let reachY = Int(scaleY.rounded(.up)) + 1
        let weights = SwatchImage.lumaWeights
        func luma(_ x: Int, _ y: Int) -> Double {
            let offset = (y * image.width + x) * 4
            return
                (weights.red * Double(image.rgba[offset]) + weights.green * Double(image.rgba[offset + 1])
                + weights.blue * Double(image.rgba[offset + 2])) / 255
        }
        let original = mapped
        for side in Analysis.Side.allCases {
            let vertical = side == .left || side == .right
            let start = original.get(side)
            let limit = vertical ? image.width : image.height
            if start <= 0 || start >= limit { continue }
            let reach = vertical ? reachX : reachY
            let trim = vertical ? reachY : reachX
            let (from, to) = vertical ? (original.top, original.bottom) : (original.left, original.right)
            let positions = (to - from > 2 * trim + 1) ? (from + trim)..<(to - trim) : from..<to
            guard !positions.isEmpty else { continue }
            func mean(_ line: Int) -> Double {
                guard line >= 1 && line < limit else { return 0 }
                var sum = 0.0
                for position in positions {
                    sum +=
                        vertical
                        ? abs(luma(line, position) - luma(line - 1, position))
                        : abs(luma(position, line) - luma(position, line - 1))
                }
                return sum / Double(positions.count)
            }
            let outward = side == .left || side == .top ? -1 : 1
            // From the outermost line inward.
            let lines = stride(from: start + outward * reach, through: start - outward * reach, by: -outward)
                .filter { $0 >= 1 && $0 < limit }
            let steps = lines.map { (line: $0, step: mean($0)) }
            if let outermost = steps.first(where: { $0.step >= edgeStrength }) {
                mapped.set(side, to: outermost.line)
            } else if let strongest = steps.max(by: { $0.step < $1.step }) {
                mapped.set(side, to: strongest.line)
            }
        }
        let side = TileCropGeometry.minimumSide
        let left = min(max(mapped.left, 0), max(image.width - side, 0))
        let right = min(max(mapped.right, left + side), image.width)
        let top = min(max(mapped.top, 0), max(image.height - side, 0))
        let bottom = min(max(mapped.bottom, top + side), image.height)
        return SurfaceTile.PixelRect(x: left, y: top, width: right - left, height: bottom - top)
    }
}

extension ArtworkFinder.Analysis {
    static func median(_ values: [Double]) -> Double {
        guard !values.isEmpty else { return 0 }
        let sorted = values.sorted()
        return sorted[sorted.count / 2]
    }
}

extension ArtworkFinder.Box {
    func get(_ side: ArtworkFinder.Analysis.Side) -> Int {
        switch side {
        case .left: left
        case .right: right
        case .top: top
        case .bottom: bottom
        }
    }

    mutating func set(_ side: ArtworkFinder.Analysis.Side, to value: Int) {
        switch side {
        case .left: left = value
        case .right: right = value
        case .top: top = value
        case .bottom: bottom = value
        }
    }
}
