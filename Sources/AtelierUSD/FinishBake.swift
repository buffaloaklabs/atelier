import AtelierCore
import Foundation
import simd

/// Bakes finishes into a model's base color texture (decision 546): the fabric's swatch onto the upholstery, tiled in
/// triplanar projection at its real width and shaded by the original's folds, and the wood's tone moved to the legs'
/// color while its grain and shading stay. Fields are smoothed over the mesh, never the atlas, so the atlas's charts
/// never show; the texels no triangle covers are filled by pull-push, so mipmaps never reach the old colors.
public enum FinishBake {
    /// The averaging steps of the shading field (each `0.5 × self + 0.5 × neighbors' mean`).
    public static let shadeIterations = 40
    /// The averaging steps of the local mean the wood's grain is measured from.
    public static let grainIterations = 2
    /// The upholstery's shading, its smoothed luminance over its mean, is clamped to this range and raised to
    /// `shadeExponent`.
    public static let shadeRange: ClosedRange<Float> = 0.2...1.8
    public static let shadeExponent: Float = 0.6
    /// The wood: `L = target + woodShadeGain × (shade − mean) + woodGrainGain × (L − local mean)`, clamped to
    /// `woodLightness`, and `a, b = target + woodChromaGain × (texel − local mean)`.
    public static let woodShadeGain: Float = 0.8
    public static let woodGrainGain: Float = 1.2
    public static let woodChromaGain: Float = 0.5
    public static let woodLightness: ClosedRange<Float> = 3...95

    /// `texture` with `upholstery` baked onto the triangles `parts` marks upholstery and the wood moved to `legs`,
    /// each when given and when the split found its part; returns the new RGBA (alpha kept) and the parts finished,
    /// those of which at least one texel was written (decision 549).
    /// With `parallel`, the per-texel passes run in row bands on at most half the cores.
    public static func bake(
        _ texture: FinishTexture, mesh: FinishMesh, parts: [AppliedFinish.Part?], upholstery: FabricSwatch?,
        legs: LabColor?, parallel: Bool = false, cancellation: FinishCancellation? = nil, placement: Placement? = nil
    ) -> (rgba: [UInt8], applied: Set<AppliedFinish.Part>) {
        let canceled = { cancellation?.isCanceled ?? false }
        let (width, height) = (texture.width, texture.height)
        var applied: Set<AppliedFinish.Part> = []
        if upholstery != nil, parts.contains(.upholstery) { applied.insert(.upholstery) }
        if legs != nil, parts.contains(.legs) { applied.insert(.legs) }
        guard !applied.isEmpty else { return (texture.rgba, []) }

        // Each triangle's corners in texels, and the triangle that owns each texel. On a repeating texture a triangle
        // is moved by whole images to lie over the first, and drawn wrapped across its edges.
        let corners = (0..<mesh.triangles.count).map { k in
            var (a, b, c) = (
                texture.texel(mesh.cornerUVs[k * 3]), texture.texel(mesh.cornerUVs[k * 3 + 1]),
                texture.texel(mesh.cornerUVs[k * 3 + 2])
            )
            if texture.repeats {
                let center = (a + b + c) / 3
                guard center.x.isFinite, center.y.isFinite else { return (a, b, c) }
                let shift = SIMD2(
                    floor(center.x / Float(width)) * Float(width), floor(center.y / Float(height)) * Float(height))
                (a, b, c) = (a - shift, b - shift, c - shift)
            }
            return (a, b, c)
        }
        // Two passes, so a triangle's margin never takes a texel another triangle covers: first the texels whose
        // centers lie inside a triangle, then those within `rasterMargin` texels of one that none covers.
        var owner = [Int32](repeating: -1, count: width * height)
        for k in mesh.triangles.indices {
            raster(corners[k], width: width, height: height, margin: 0, wrap: texture.repeats) { x, y in
                owner[y * width + x] = Int32(k)
            }
        }
        for k in mesh.triangles.indices {
            raster(corners[k], width: width, height: height, margin: rasterMargin, wrap: texture.repeats) { x, y in
                if owner[y * width + x] < 0 { owner[y * width + x] = Int32(k) }
            }
        }

        // The image in linear sRGB, packed in half floats (decision 550); each texel is read before it is written, so
        // the one array is the source and the output.
        var output = texture.linearPacked()
        func sampleAt(_ k: Int, corner: Int) -> SIMD3<Float> {
            unpack(output[texture.index(mesh.cornerUVs[k * 3 + corner])])
        }
        let upholsteryShade =
            applied.contains(.upholstery)
            ? smoothField(
                mesh, parts: parts, part: .upholstery, iterations: shadeIterations, parallel: parallel,
                canceled: canceled
            ) {
                SIMD3(repeating: FinishColor.luminance(sampleAt($0, corner: $1)))
            } : nil
        let woodShade =
            applied.contains(.legs)
            ? smoothField(
                mesh, parts: parts, part: .legs, iterations: shadeIterations, parallel: parallel,
                canceled: canceled
            ) {
                FinishColor.lab(sampleAt($0, corner: $1))
            } : nil
        let woodLocal =
            applied.contains(.legs)
            ? smoothField(
                mesh, parts: parts, part: .legs, iterations: grainIterations, parallel: parallel,
                canceled: canceled
            ) {
                FinishColor.lab(sampleAt($0, corner: $1))
            } : nil
        let upholsteryMean = upholsteryShade.map { meanOver(mesh, parts: parts, part: .upholstery, field: $0).x } ?? 1
        let woodMean = woodShade.map { meanOver(mesh, parts: parts, part: .legs, field: $0).x } ?? 0
        let target = legs.map(FinishColor.lab) ?? .zero

        // The texels each row wrote of each part, so a part none of whose texels was written is not reported baked.
        var written = [Int](repeating: 0, count: height * 2)
        let rows = {
            (range: Range<Int>, out: UnsafeMutableBufferPointer<Packed>, counts: UnsafeMutableBufferPointer<Int>)
            in
            for y in range {
                for x in 0..<width {
                    let i = y * width + x
                    let k = Int(owner[i])
                    guard k >= 0, let part = parts[k], applied.contains(part) else { continue }
                    let (a, b, c) = corners[k]
                    var center = SIMD2(Float(x) + 0.5, Float(y) + 0.5)
                    if texture.repeats {
                        // The copy of the texel nearest the triangle, which may have been drawn across an edge.
                        let middle = (a + b + c) / 3
                        center.x += (((middle.x - center.x) / Float(width)).rounded()) * Float(width)
                        center.y += (((middle.y - center.y) / Float(height)).rounded()) * Float(height)
                    }
                    let w = barycentric(center, a, b, c)
                    let t = mesh.triangles[k]
                    let v = [Int(mesh.welded[Int(t.x)]), Int(mesh.welded[Int(t.y)]), Int(mesh.welded[Int(t.z)])]
                    switch part {
                    case .upholstery:
                        guard let swatch = upholstery, let shade = upholsteryShade else { continue }
                        var p = mesh.points[Int(t.x)] * w.x + mesh.points[Int(t.y)] * w.y + mesh.points[Int(t.z)] * w.z
                        var n =
                            mesh.smoothNormals[v[0]] * w.x + mesh.smoothNormals[v[1]] * w.y
                            + mesh.smoothNormals[v[2]] * w.z
                        // At the piece's real size: turned and stretched as its house copy will be (decision 552).
                        if let placement {
                            p = placement.apply(p)
                            n = placement.applyToNormal(n)
                        }
                        n = simd_length(n) > 0 ? simd_normalize(n) : SIMD3(0, 1, 0)
                        var blend = simd_abs(n)
                        blend = blend * blend * blend * blend
                        blend /= max(1e-6, blend.x + blend.y + blend.z)
                        let fabric =
                            swatch.sample(p.z, p.y) * blend.x + swatch.sample(p.x, p.z) * blend.y
                            + swatch.sample(p.x, p.y) * blend.z
                        let local = shade[v[0]].x * w.x + shade[v[1]].x * w.y + shade[v[2]].x * w.z
                        let ratio = min(
                            shadeRange.upperBound, max(shadeRange.lowerBound, local / max(1e-4, upholsteryMean)))
                        out[i] = pack(fabric * pow(ratio, shadeExponent), alpha: out[i])
                        counts[y * 2] += 1
                    case .legs:
                        guard let shade = woodShade, let near = woodLocal else { continue }
                        let lab = FinishColor.lab(unpack(out[i]))
                        let mean = near[v[0]] * w.x + near[v[1]] * w.y + near[v[2]] * w.z
                        let offset = shade[v[0]].x * w.x + shade[v[1]].x * w.y + shade[v[2]].x * w.z - woodMean
                        let l = min(
                            woodLightness.upperBound,
                            max(
                                woodLightness.lowerBound,
                                target.x + offset * woodShadeGain + (lab.x - mean.x) * woodGrainGain))
                        let ab =
                            SIMD2(target.y, target.z) + (SIMD2(lab.y, lab.z) - SIMD2(mean.y, mean.z)) * woodChromaGain
                        out[i] = pack(simd_max(FinishColor.linear(lab: SIMD3(l, ab.x, ab.y)), .zero), alpha: out[i])
                        counts[y * 2 + 1] += 1
                    }
                }
            }
        }
        output.withUnsafeMutableBufferPointer { out in
            written.withUnsafeMutableBufferPointer { counts in
                inBands(height, parallel: parallel, canceled: canceled) { rows($0, out, counts) }
            }
        }
        // A canceled bake writes nothing; the finisher throws on seeing it.
        if canceled() { return (texture.rgba, []) }
        var upholsteryTexels = 0
        var legTexels = 0
        for y in 0..<height {
            upholsteryTexels += written[y * 2]
            legTexels += written[y * 2 + 1]
        }
        if upholsteryTexels == 0 { applied.remove(.upholstery) }
        if legTexels == 0 { applied.remove(.legs) }
        guard !applied.isEmpty else { return (texture.rgba, []) }
        // The owners are dropped before the fill, which holds the pyramid.
        var covered = owner.map { $0 >= 0 }
        owner = []
        pullPush(&output, covered: &covered, width: width, height: height)
        covered = []

        var rgba = texture.rgba
        for i in 0..<(width * height) {
            let color = unpack(output[i])
            rgba[i * 4] = UInt8((FinishColor.toSRGB(color.x) * 255).rounded())
            rgba[i * 4 + 1] = UInt8((FinishColor.toSRGB(color.y) * 255).rounded())
            rgba[i * 4 + 2] = UInt8((FinishColor.toSRGB(color.z) * 255).rounded())
        }
        return (rgba, applied)
    }

    /// The turn about +y and the scale along each axis that take the model to the piece's real size, as
    /// `PieceModelNormalizer` will (decision 552): the swatch is sampled at the point turned and scaled, so it tiles
    /// at its width on the piece, not on the model as made.
    public struct Placement: Sendable, Equatable {
        public var yawDegrees: Float
        public var scale: SIMD3<Float>

        public init(yawDegrees: Float, scale: SIMD3<Float>) {
            self.yawDegrees = yawDegrees
            self.scale = scale
        }

        func turned(_ v: SIMD3<Float>) -> SIMD3<Float> {
            let r = yawDegrees * .pi / 180
            // Counterclockwise from above, as `Vec2.rotated(byDegrees:)`: +z turns toward +x.
            return SIMD3(v.x * cos(r) + v.z * sin(r), v.y, -v.x * sin(r) + v.z * cos(r))
        }

        func apply(_ p: SIMD3<Float>) -> SIMD3<Float> { turned(p) * scale }

        /// A normal under the same map: turned, then divided by the scale.
        func applyToNormal(_ n: SIMD3<Float>) -> SIMD3<Float> {
            turned(n) / simd_max(scale, SIMD3(repeating: 1e-6))
        }
    }

    // MARK: Rasterizing

    /// How far outside a triangle, in texels, a texel's center may lie and still be drawn by it when no triangle
    /// covers it, so edges are covered under filtering.
    public static let rasterMargin: Float = 0.75

    /// Calls `body` for each texel whose center lies inside the triangle or within `margin` texels of it, measured as
    /// the signed distance to each edge's line.
    static func raster(
        _ corners: (SIMD2<Float>, SIMD2<Float>, SIMD2<Float>), width: Int, height: Int, margin: Float,
        wrap: Bool = false, _ body: (Int, Int) -> Void
    ) {
        let (a, b, c) = corners
        let area = (b.x - a.x) * (c.y - a.y) - (c.x - a.x) * (b.y - a.y)
        guard abs(area) > 1e-8, area.isFinite else { return }
        let sign: Float = area > 0 ? 1 : -1
        let edges = [(a, b), (b, c), (c, a)].map { (p, q) -> (SIMD2<Float>, SIMD2<Float>, Float) in
            (p, q - p, max(1e-12, simd_length(q - p)))
        }
        let low = simd_min(a, simd_min(b, c)) - margin
        let high = simd_max(a, simd_max(b, c)) + margin
        guard low.x.isFinite, low.y.isFinite, high.x.isFinite, high.y.isFinite else { return }
        // Wrapped, a triangle is drawn over at most one whole image; else it is clipped to the image.
        let minX = wrap ? Int(floor(low.x)) : max(0, Int(floor(low.x)))
        let maxX = wrap ? min(minX + width - 1, Int(ceil(high.x))) : min(width - 1, Int(ceil(high.x)))
        let minY = wrap ? Int(floor(low.y)) : max(0, Int(floor(low.y)))
        let maxY = wrap ? min(minY + height - 1, Int(ceil(high.y))) : min(height - 1, Int(ceil(high.y)))
        guard minX <= maxX, minY <= maxY else { return }
        for y in minY...maxY {
            for x in minX...maxX {
                let p = SIMD2(Float(x) + 0.5, Float(y) + 0.5)
                var inside = true
                for (origin, direction, length) in edges {
                    let offset = p - origin
                    let distance = sign * (direction.x * offset.y - direction.y * offset.x) / length
                    if distance < -margin {
                        inside = false
                        break
                    }
                }
                if inside { wrap ? body(wrapped(x, width), wrapped(y, height)) : body(x, y) }
            }
        }
    }

    static func barycentric(_ p: SIMD2<Float>, _ a: SIMD2<Float>, _ b: SIMD2<Float>, _ c: SIMD2<Float>) -> SIMD3<Float>
    {
        let area = (b.x - a.x) * (c.y - a.y) - (c.x - a.x) * (b.y - a.y)
        guard abs(area) > 1e-12 else { return SIMD3(1, 0, 0) }
        let w0 = ((b.x - p.x) * (c.y - p.y) - (c.x - p.x) * (b.y - p.y)) / area
        let w1 = ((c.x - p.x) * (a.y - p.y) - (a.x - p.x) * (c.y - p.y)) / area
        return SIMD3(w0, w1, 1 - w0 - w1)
    }

    // MARK: Fields over the mesh

    /// Each welded vertex of `part`'s triangles: the mean of `sample(triangle, corner)` over its corners, then
    /// `iterations` of `0.5 × self + 0.5 × the mean of its neighbors in the part`.
    static func smoothField(
        _ mesh: FinishMesh, parts: [AppliedFinish.Part?], part: AppliedFinish.Part, iterations: Int, parallel: Bool,
        canceled: () -> Bool = { false }, sample: (Int, Int) -> SIMD3<Float>
    ) -> [SIMD3<Float>] {
        var sum = [SIMD3<Float>](repeating: .zero, count: mesh.weldedCount)
        var count = [Float](repeating: 0, count: mesh.weldedCount)
        var member = [Bool](repeating: false, count: mesh.weldedCount)
        for (k, t) in mesh.triangles.enumerated() where parts[k] == part {
            for (corner, point) in [t.x, t.y, t.z].enumerated() {
                let v = Int(mesh.welded[Int(point)])
                sum[v] += sample(k, corner)
                count[v] += 1
                member[v] = true
            }
        }
        var field = sum.indices.map { count[$0] > 0 ? sum[$0] / count[$0] : .zero }
        for _ in 0..<iterations where !canceled() {
            var next = field
            next.withUnsafeMutableBufferPointer { out in
                inBands(mesh.weldedCount, parallel: parallel, canceled: canceled) { range in
                    for v in range where member[v] {
                        var s = SIMD3<Float>.zero
                        var n: Float = 0
                        for m in mesh.vertexNeighbors[v].map(Int.init) where member[m] {
                            s += field[m]
                            n += 1
                        }
                        if n > 0 { out[v] = field[v] * 0.5 + s / n * 0.5 }
                    }
                }
            }
            field = next
        }
        return field
    }

    /// The field's mean over the welded vertices of `part`'s triangles.
    static func meanOver(
        _ mesh: FinishMesh, parts: [AppliedFinish.Part?], part: AppliedFinish.Part, field: [SIMD3<Float>]
    )
        -> SIMD3<Float>
    {
        // Summed in vertex order, not a set's, so two bakes of one model agree to the bit.
        var member = [Bool](repeating: false, count: mesh.weldedCount)
        for (k, t) in mesh.triangles.enumerated() where parts[k] == part {
            for point in [t.x, t.y, t.z] { member[Int(mesh.welded[Int(point)])] = true }
        }
        var sum = SIMD3<Float>.zero
        var count = 0
        for v in member.indices where member[v] {
            sum += field[v]
            count += 1
        }
        return count == 0 ? .zero : sum / Float(count)
    }

    // MARK: Gutters

    /// Fills every texel not `covered`: the covered texels averaged down a pyramid, then each uncovered texel takes
    /// the coarser level's value, level by level back up. The levels are filled in place, the finest being `image`
    /// itself, so the fill holds a third more than the image (decision 550).
    static func pullPush(_ image: inout [Packed], covered: inout [Bool], width: Int, height: Int) {
        guard covered.contains(true), covered.contains(false) else { return }
        var colors: [[Packed]] = [[]]
        var weights: [[Bool]] = [[]]
        var sizes = [(width, height)]
        swap(&colors[0], &image)
        swap(&weights[0], &covered)
        defer {
            swap(&image, &colors[0])
            swap(&covered, &weights[0])
        }
        while let (lw, lh) = sizes.last, lw > 1 || lh > 1 {
            let level = sizes.count - 1
            let (w, h) = (max(1, (lw + 1) / 2), max(1, (lh + 1) / 2))
            var color = [Packed](repeating: Packed(repeating: 0), count: w * h)
            var weight = [Bool](repeating: false, count: w * h)
            for y in 0..<h {
                for x in 0..<w {
                    var sum = SIMD4<Float>.zero
                    var total: Float = 0
                    for (dx, dy) in [(0, 0), (1, 0), (0, 1), (1, 1)] {
                        let (sx, sy) = (x * 2 + dx, y * 2 + dy)
                        guard sx < lw, sy < lh else { continue }
                        let i = sy * lw + sx
                        guard weights[level][i] else { continue }
                        sum += SIMD4<Float>(colors[level][i])
                        total += 1
                    }
                    if total > 0 {
                        color[y * w + x] = Packed(sum / total)
                        weight[y * w + x] = true
                    }
                }
            }
            colors.append(color)
            weights.append(weight)
            sizes.append((w, h))
        }
        for level in stride(from: sizes.count - 2, through: 0, by: -1) {
            let (fw, fh) = sizes[level]
            let (cw, ch) = sizes[level + 1]
            for y in 0..<fh {
                for x in 0..<fw where !weights[level][y * fw + x] {
                    let i = y * fw + x
                    // A gutter texel takes the color and keeps its own alpha; a transparent one keeps its color too,
                    // since the model's author left it unseen (decision 559).
                    var filled = colors[level + 1][min(ch - 1, y / 2) * cw + min(cw - 1, x / 2)]
                    if level == 0 {
                        filled.w = colors[0][i].w
                        if filled.w == 0 { filled = colors[0][i] }
                    }
                    colors[level][i] = filled
                    weights[level][i] = true
                }
            }
            // The coarser level is done with.
            colors[level + 1] = []
            weights[level + 1] = []
        }
    }

    /// A texel in linear sRGB, and its alpha, in half floats: 8 bytes, a half of `SIMD4<Float>`'s.
    typealias Packed = SIMD4<Float16>

    static func pack(_ color: SIMD3<Float>, alpha: Packed) -> Packed {
        Packed(Float16(color.x), Float16(color.y), Float16(color.z), alpha.w)
    }

    static func unpack(_ texel: Packed) -> SIMD3<Float> { SIMD3(Float(texel.x), Float(texel.y), Float(texel.z)) }

    // MARK: Bands

    /// Runs `body` over `0..<count` in bands of at most `bandSize`, on at most half the cores when `parallel`; a band
    /// not yet started when `canceled` turns true is skipped (decision 551). `body` may run on several threads at once,
    /// so it writes only what belongs to its own band.
    static func inBands(
        _ count: Int, parallel: Bool, canceled: () -> Bool = { false }, _ body: (Range<Int>) -> Void
    ) {
        let bands = (count + bandSize - 1) / bandSize
        let lanes = parallel ? min(bands, max(1, ProcessInfo.processInfo.activeProcessorCount / 2)) : 1
        withoutActuallyEscaping(canceled) { canceled in
            withoutActuallyEscaping(body) { body in
                // Safe: bands never overlap, and `concurrentPerform` returns only once every lane has ended.
                nonisolated(unsafe) let canceled = canceled
                nonisolated(unsafe) let body = body
                let run: @Sendable (Int) -> Void = { lane in
                    for band in stride(from: lane, to: bands, by: max(1, lanes)) where !canceled() {
                        body((band * bandSize)..<min(count, (band + 1) * bandSize))
                    }
                }
                if lanes > 1 {
                    DispatchQueue.concurrentPerform(iterations: lanes, execute: run)
                } else {
                    run(0)
                }
            }
        }
    }

    /// The rows or vertices in one band.
    static let bandSize = 64
}

/// A flag a finish reads between its steps, set when the task that asked for it is canceled (decision 551).
public final class FinishCancellation: @unchecked Sendable {
    private let lock = NSLock()
    private var canceled = false

    public init() {}

    public func cancel() { lock.withLock { canceled = true } }

    public var isCanceled: Bool { lock.withLock { canceled } }
}
