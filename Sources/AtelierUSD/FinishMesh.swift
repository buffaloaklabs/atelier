import AtelierCore
import Foundation
import simd

/// A model's triangles for finishing (decisions 540 and 546): its points in meters with Y up, each triangle's three
/// texture coordinates (so vertex and face-varying coordinates read alike), and what the split and the bake read of
/// its connectivity, computed once: points welded within 0.1 mm, the triangles sharing a welded edge, the welded
/// vertices sharing an edge, area-weighted normals over the welded vertices, and each triangle's area.
public struct FinishMesh: Sendable {
    public var points: [SIMD3<Float>]
    /// Three per triangle, in its corners' order.
    public var cornerUVs: [SIMD2<Float>]
    public var triangles: [SIMD3<Int32>]
    /// Each point's welded vertex.
    public let welded: [Int32]
    public let weldedCount: Int
    /// Each triangle's neighbors across a welded edge.
    public let neighbors: [[Int32]]
    /// Each welded vertex's neighbors along an edge.
    public let vertexNeighbors: [[Int32]]
    /// Each welded vertex's normal, the area-weighted sum of its triangles' normals.
    public let smoothNormals: [SIMD3<Float>]
    public let areas: [Float]

    public init(points: [SIMD3<Float>], cornerUVs: [SIMD2<Float>], triangles: [SIMD3<Int32>]) {
        precondition(cornerUVs.count == triangles.count * 3, "three coordinates a triangle")
        self.points = points
        self.cornerUVs = cornerUVs
        self.triangles = triangles
        var keys: [SIMD3<Int32>: Int32] = [:]
        var welded = [Int32](repeating: 0, count: points.count)
        for (index, point) in points.enumerated() {
            let key = SIMD3<Int32>(Self.weldKey(point.x), Self.weldKey(point.y), Self.weldKey(point.z))
            if let found = keys[key] {
                welded[index] = found
            } else {
                let next = Int32(keys.count)
                keys[key] = next
                welded[index] = next
            }
        }
        self.welded = welded
        weldedCount = keys.count
        var normals = [SIMD3<Float>](repeating: .zero, count: keys.count)
        var areas = [Float](repeating: 0, count: triangles.count)
        var edges: [SIMD2<Int32>: [Int32]] = [:]
        var vertexNeighbors = [Set<Int32>](repeating: [], count: keys.count)
        for (k, t) in triangles.enumerated() {
            let (a, b, c) = (points[Int(t.x)], points[Int(t.y)], points[Int(t.z)])
            let n = simd_cross(b - a, c - a)
            areas[k] = simd_length(n) / 2
            let w = [welded[Int(t.x)], welded[Int(t.y)], welded[Int(t.z)]]
            for v in w { normals[Int(v)] += n }
            for (i, j) in [(0, 1), (1, 2), (2, 0)] where w[i] != w[j] {
                edges[SIMD2(min(w[i], w[j]), max(w[i], w[j])), default: []].append(Int32(k))
                vertexNeighbors[Int(w[i])].insert(w[j])
                vertexNeighbors[Int(w[j])].insert(w[i])
            }
        }
        var neighbors = [[Int32]](repeating: [], count: triangles.count)
        for list in edges.values where list.count > 1 {
            for i in list { for j in list where j != i { neighbors[Int(i)].append(j) } }
        }
        self.neighbors = neighbors
        self.vertexNeighbors = vertexNeighbors.map { $0.sorted() }
        smoothNormals = normals.map { simd_length($0) > 0 ? simd_normalize($0) : SIMD3(0, 1, 0) }
        self.areas = areas
    }

    /// A coordinate in tenths of a millimeter, clamped, so a point far away or not a number never traps.
    static func weldKey(_ value: Float) -> Int32 {
        let scaled = (value * 1e4).rounded()
        guard scaled.isFinite else { return scaled.isNaN ? 0 : (scaled > 0 ? .max : .min) }
        return Int32(max(Float(Int32.min), min(Float(Int32.max) - 128, scaled)))
    }
}

/// A model's base color texture for finishing: RGBA, rows from the top, and the material's `UsdTransform2d` on the
/// texture coordinates (a generated model's is scale (1, −1) and translation (0, 1)); a coordinate's `v` runs up the
/// image, as `UsdUVTexture` reads it.
public struct FinishTexture: Sendable {
    public var width: Int
    public var height: Int
    public var rgba: [UInt8]
    public var scale: SIMD2<Float>
    public var rotationDegrees: Float
    public var translation: SIMD2<Float>
    /// Whether the texture repeats past its edges, as `UsdUVTexture`'s `wrapS` and `wrapT` of `repeat` (or the
    /// default, `useMetadata`) say; a coordinate outside it then reads its fractional part (decision 549).
    public var repeats: Bool

    public init(
        width: Int, height: Int, rgba: [UInt8], scale: SIMD2<Float> = SIMD2(1, 1), rotationDegrees: Float = 0,
        translation: SIMD2<Float> = .zero, repeats: Bool = true
    ) {
        self.repeats = repeats
        self.width = width
        self.height = height
        self.rgba = rgba
        self.scale = scale
        self.rotationDegrees = rotationDegrees
        self.translation = translation
    }

    /// The texel position (x across, y down from the top) a texture coordinate reads: scaled, turned and moved as
    /// `UsdTransform2d` does, then `v` up the image.
    public func texel(_ uv: SIMD2<Float>) -> SIMD2<Float> {
        var st = uv * scale
        if rotationDegrees != 0 {
            let r = rotationDegrees * .pi / 180
            st = SIMD2(st.x * cos(r) - st.y * sin(r), st.x * sin(r) + st.y * cos(r))
        }
        st += translation
        return SIMD2(st.x * Float(width), (1 - st.y) * Float(height))
    }

    /// The texel index a coordinate reads: wrapped when the texture repeats, else clamped to the image.
    func index(_ uv: SIMD2<Float>) -> Int {
        let t = texel(uv)
        guard t.x.isFinite, t.y.isFinite else { return 0 }
        if repeats {
            return wrapped(Int(floor(t.y)), height) * width + wrapped(Int(floor(t.x)), width)
        }
        return min(height - 1, max(0, Int(t.y))) * width + min(width - 1, max(0, Int(t.x)))
    }

    /// Whether every coordinate lies on the image, within half a texel.
    func coversOnly(_ uvs: [SIMD2<Float>]) -> Bool {
        uvs.allSatisfy { uv in
            let t = texel(uv)
            return t.x >= -0.5 && t.y >= -0.5 && t.x <= Float(width) + 0.5 && t.y <= Float(height) + 0.5
        }
    }

    /// Every texel in linear sRGB with its alpha, in half floats, for the bake (decision 550).
    func linearPacked() -> [SIMD4<Float16>] {
        (0..<(width * height)).map { i in
            SIMD4(
                Float16(FinishColor.toLinear(Float(rgba[i * 4]) / 255)),
                Float16(FinishColor.toLinear(Float(rgba[i * 4 + 1]) / 255)),
                Float16(FinishColor.toLinear(Float(rgba[i * 4 + 2]) / 255)), Float16(Float(rgba[i * 4 + 3]) / 255))
        }
    }

    /// The most pixels on a side the bake takes; a larger texture is downsampled to it (decision 550).
    public static let maximumSide = 4096

    /// `pixels` box-filtered down by the smallest whole factor that brings both sides to `maximumSide` or under, and
    /// the factor; 1 when they already are.
    static func downsampled(
        _ pixels: (width: Int, height: Int, rgba: [UInt8]), maximumSide: Int = maximumSide
    ) -> (width: Int, height: Int, rgba: [UInt8], factor: Int) {
        let factor = max(1, Int((Double(max(pixels.width, pixels.height)) / Double(maximumSide)).rounded(.up)))
        guard factor > 1 else { return (pixels.width, pixels.height, pixels.rgba, 1) }
        let (w, h) = (pixels.width / factor, pixels.height / factor)
        var out = [UInt8](repeating: 0, count: w * h * 4)
        for y in 0..<h {
            for x in 0..<w {
                for channel in 0..<4 {
                    var sum = 0
                    for dy in 0..<factor {
                        for dx in 0..<factor {
                            sum += Int(pixels.rgba[((y * factor + dy) * pixels.width + x * factor + dx) * 4 + channel])
                        }
                    }
                    out[(y * w + x) * 4 + channel] = UInt8(sum / (factor * factor))
                }
            }
        }
        return (w, h, out, factor)
    }

    /// Every texel in linear sRGB.
    func linear() -> [SIMD3<Float>] {
        (0..<(width * height)).map { i in
            SIMD3(
                FinishColor.toLinear(Float(rgba[i * 4]) / 255), FinishColor.toLinear(Float(rgba[i * 4 + 1]) / 255),
                FinishColor.toLinear(Float(rgba[i * 4 + 2]) / 255))
        }
    }
}

/// sRGB, linear sRGB and CIE L*a*b* (D65) in `Float`, for finishing a texture's millions of texels; `LabColor` is the
/// same space in `Double`.
enum FinishColor {
    static func toLinear(_ c: Float) -> Float { c <= 0.04045 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4) }

    static func toSRGB(_ c: Float) -> Float {
        let v = min(1, max(0, c))
        return v <= 0.0031308 ? v * 12.92 : 1.055 * pow(v, 1 / 2.4) - 0.055
    }

    private static func f(_ t: Float) -> Float { t > 216 / 24389 ? cbrt(t) : (24389 / 27 * t + 16) / 116 }
    private static func finv(_ t: Float) -> Float { t * t * t > 216 / 24389 ? t * t * t : (116 * t - 16) * 27 / 24389 }

    static func lab(_ c: SIMD3<Float>) -> SIMD3<Float> {
        let x = (0.4124564 * c.x + 0.3575761 * c.y + 0.1804375 * c.z) / 0.95047
        let y = 0.2126729 * c.x + 0.7151522 * c.y + 0.0721750 * c.z
        let z = (0.0193339 * c.x + 0.1191920 * c.y + 0.9503041 * c.z) / 1.08883
        // Lightness clamped to 0 to 100, as `LabColor(red:green:blue:)` does: white would come out a hair above 100
        // (decision 730).
        return SIMD3(min(100, max(0, 116 * f(y) - 16)), 500 * (f(x) - f(y)), 200 * (f(y) - f(z)))
    }

    static func linear(lab l: SIMD3<Float>) -> SIMD3<Float> {
        let fy = (l.x + 16) / 116
        let x = finv(fy + l.y / 500) * 0.95047
        let y = finv(fy)
        let z = finv(fy - l.z / 200) * 1.08883
        return SIMD3(
            3.2404542 * x - 1.5371385 * y - 0.4985314 * z, -0.9692660 * x + 1.8760108 * y + 0.0415560 * z,
            0.0556434 * x - 0.2040259 * y + 1.0572252 * z)
    }

    static func lab(_ color: LabColor) -> SIMD3<Float> { SIMD3(Float(color.l), Float(color.a), Float(color.b)) }

    static func luminance(_ c: SIMD3<Float>) -> Float { 0.2126729 * c.x + 0.7151522 * c.y + 0.0721750 * c.z }
}

/// `value` wrapped into `0..<count`.
func wrapped(_ value: Int, _ count: Int) -> Int {
    let r = value % count
    return r < 0 ? r + count : r
}
