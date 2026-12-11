import AtelierCore
import Foundation
import simd

/// A fabric to bake onto upholstery (decision 546): a square image that tiles, in linear sRGB, and the real width it
/// spans, so its weave lands at true scale.
public struct FabricSwatch: Sendable {
    /// The width a swatch spans when its page does not say: 10 cm.
    public static let defaultSwatchMeters = 0.10
    /// A swatch image is resampled to this side.
    public static let side = 512
    /// The share of the side over which each edge is blended with the opposite one so the image tiles.
    public static let blendShare = 0.12

    public var side: Int
    public var linear: [SIMD3<Float>]
    public var meters: Double

    public init(side: Int, linear: [SIMD3<Float>], meters: Double) {
        precondition(linear.count == side * side, "one color a pixel")
        self.side = side
        self.linear = linear
        self.meters = meters
    }

    /// A swatch from an image of the fabric (RGBA, rows from the top): its central 80% cropped to a square,
    /// resampled to `side`, each edge blended with the opposite one over `blendShare` of the side, spanning `meters`
    /// (`defaultSwatchMeters` when `nil`). `nil` for an image under 16 pixels on a side.
    public static func fromImage(_ rgba: [UInt8], width: Int, height: Int, meters: Double?) -> FabricSwatch? {
        guard width >= 16, height >= 16, rgba.count >= width * height * 4 else { return nil }
        let crop = Float(min(width, height)) * 0.8
        let origin = SIMD2(Float(width) - crop, Float(height) - crop) / 2
        func pixel(_ x: Int, _ y: Int) -> SIMD3<Float> {
            let i = (min(height - 1, max(0, y)) * width + min(width - 1, max(0, x))) * 4
            return SIMD3(
                FinishColor.toLinear(Float(rgba[i]) / 255), FinishColor.toLinear(Float(rgba[i + 1]) / 255),
                FinishColor.toLinear(Float(rgba[i + 2]) / 255))
        }
        let n = side
        var image = [SIMD3<Float>](repeating: .zero, count: n * n)
        for y in 0..<n {
            for x in 0..<n {
                let p = origin + (SIMD2(Float(x), Float(y)) + 0.5) * crop / Float(n) - 0.5
                let (x0, y0) = (Int(floor(p.x)), Int(floor(p.y)))
                let (tx, ty) = (p.x - floor(p.x), p.y - floor(p.y))
                let top = pixel(x0, y0) * (1 - tx) + pixel(x0 + 1, y0) * tx
                let bottom = pixel(x0, y0 + 1) * (1 - tx) + pixel(x0 + 1, y0 + 1) * tx
                image[y * n + x] = top * (1 - ty) + bottom * ty
            }
        }
        // The stated width is the whole image's; the tile is the crop of it (decision 556).
        let tileMeters = (meters ?? defaultSwatchMeters) * Double(crop) / Double(width)
        return FabricSwatch(side: n, linear: madeToTile(image, side: n), meters: tileMeters)
    }

    /// `image` blended across each edge with the opposite edge, mirrored, so its wrapped seams match: a pixel `x`
    /// within the band takes `w × image(x) + (1 − w) × image(side − 1 − x)`, `w` from ½ at the edge to 1 at the band's
    /// inner side; then the same down the rows.
    static func madeToTile(_ image: [SIMD3<Float>], side n: Int) -> [SIMD3<Float>] {
        let band = max(1, Int((Double(n) * blendShare).rounded()))
        var across = image
        for y in 0..<n {
            for x in 0..<band {
                let w = 0.5 + 0.5 * Float(x) / Float(band)
                let (left, right) = (y * n + x, y * n + n - 1 - x)
                across[left] = image[left] * w + image[right] * (1 - w)
                across[right] = image[right] * w + image[left] * (1 - w)
            }
        }
        var out = across
        for x in 0..<n {
            for y in 0..<band {
                let w = 0.5 + 0.5 * Float(y) / Float(band)
                let (top, bottom) = (y * n + x, (n - 1 - y) * n + x)
                out[top] = across[top] * w + across[bottom] * (1 - w)
                out[bottom] = across[bottom] * w + across[top] * (1 - w)
            }
        }
        return out
    }

    /// A made-up plain weave for a fabric whose color is known and whose swatch is not: 64 threads across 10 cm, a
    /// little heather and slub, periodic so it tiles, its mean exactly `color`.
    public static func woven(_ color: LabColor) -> FabricSwatch {
        let n = side
        let threads = 64
        let cell = Float(n) / Float(threads)
        var shade = [Float](repeating: 0, count: n * n)
        for y in 0..<n {
            for x in 0..<n {
                let (fx, fy) = (Float(x), Float(y))
                let (tx, ty) = (Int(fx / cell), Int(fy / cell))
                let over = (tx + ty) % 2 == 0
                let along = over ? fx / cell - Float(tx) : fy / cell - Float(ty)
                let thread = over ? fy / cell - Float(ty) : fx / cell - Float(tx)
                let yarn = 0.82 + 0.18 * sin(Float.pi * thread) - 0.06 * abs(sin(Float.pi * 2 * along))
                let heather = 0.85 + 0.3 * periodicNoise(fx, fy, side: n, period: 128, seed: 7)
                let slub = 0.92 + 0.16 * periodicNoise(fx, fy, side: n, period: 16, seed: 3)
                shade[y * n + x] = yarn * heather * slub
            }
        }
        let mean = shade.reduce(0, +) / Float(shade.count)
        let target = simd_max(FinishColor.linear(lab: FinishColor.lab(color)), .zero)
        return FabricSwatch(side: n, linear: shade.map { target * ($0 / mean) }, meters: defaultSwatchMeters)
    }

    /// The swatch's color at a point `meters` across and down it, bilinear and wrapping.
    func sample(_ u: Float, _ v: Float) -> SIMD3<Float> {
        let span = Float(meters)
        let x = (u / span - floor(u / span)) * Float(side) - 0.5
        let y = (v / span - floor(v / span)) * Float(side) - 0.5
        let (fx, fy) = (floor(x), floor(y))
        let x0 = (Int(fx) % side + side) % side
        let y0 = (Int(fy) % side + side) % side
        let (x1, y1) = ((x0 + 1) % side, (y0 + 1) % side)
        let (tx, ty) = (x - fx, y - fy)
        let top = linear[y0 * side + x0] * (1 - tx) + linear[y0 * side + x1] * tx
        let bottom = linear[y1 * side + x0] * (1 - tx) + linear[y1 * side + x1] * tx
        return top * (1 - ty) + bottom * ty
    }

    /// The swatch's mean color.
    public var meanColor: LabColor {
        let mean = linear.reduce(SIMD3<Float>.zero, +) / Float(linear.count)
        let lab = FinishColor.lab(mean)
        return LabColor(l: Double(lab.x), a: Double(lab.y), b: Double(lab.z))
    }

    private static func hash(_ x: Int, _ y: Int, _ seed: Int) -> Float {
        var h = UInt32(truncatingIfNeeded: x &* 374_761_393 &+ y &* 668_265_263 &+ seed &* 2_147_483_647)
        h = (h ^ (h >> 13)) &* 1_274_126_177
        return Float((h ^ (h >> 16)) & 0xFFFF) / 65535
    }

    private static func periodicNoise(_ x: Float, _ y: Float, side: Int, period: Int, seed: Int) -> Float {
        let fx = x * Float(period) / Float(side)
        let fy = y * Float(period) / Float(side)
        let (x0, y0) = (Int(floor(fx)), Int(floor(fy)))
        let (tx, ty) = (fx - Float(x0), fy - Float(y0))
        func v(_ i: Int, _ j: Int) -> Float {
            hash((i % period + period) % period, (j % period + period) % period, seed)
        }
        let sx = tx * tx * (3 - 2 * tx)
        let sy = ty * ty * (3 - 2 * ty)
        let a = v(x0, y0) * (1 - sx) + v(x0 + 1, y0) * sx
        let b = v(x0, y0 + 1) * (1 - sx) + v(x0 + 1, y0 + 1) * sx
        return a * (1 - sy) + b * sy
    }
}
