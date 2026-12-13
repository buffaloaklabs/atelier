import AtelierCore
import Foundation
import simd

/// The color of a fabric from an image of it (decisions 546 and 547): the label a finish is saved with, and the color of
/// the woven stand-in when the page shows a photo of the fabric but no swatch.
public enum FinishColorSampler {
    /// The share of a swatch's side its color is read from, centered.
    public static let swatchCenterShare = 0.6
    /// The share of the swatch's pixels, by lightness, kept for its mean: the middle 80%.
    public static let swatchKeptShare = 0.8
    /// A photo is read at this side.
    public static let photoSide = 128
    /// A photo's pixel with every channel at or over this value is its white ground, not the fabric.
    public static let photoWhite: UInt8 = 235

    /// A swatch's color: the mean in L*a*b* of its central `swatchCenterShare`, its darkest and lightest tenth left
    /// out. `nil` for an image with no pixels.
    public static func swatchColor(_ rgba: [UInt8], width: Int, height: Int) -> LabColor? {
        guard width > 0, height > 0, rgba.count >= width * height * 4 else { return nil }
        let (w, h) = (Double(width) * swatchCenterShare, Double(height) * swatchCenterShare)
        let x0 = Int((Double(width) - w) / 2)
        let y0 = Int((Double(height) - h) / 2)
        var colors: [SIMD3<Float>] = []
        for y in y0..<max(y0 + 1, y0 + Int(h)) {
            for x in x0..<max(x0 + 1, x0 + Int(w)) {
                colors.append(lab(rgba, (y * width + x) * 4))
            }
        }
        colors.sort { $0.x < $1.x }
        let cut = Int(Double(colors.count) * (1 - swatchKeptShare) / 2)
        let kept = colors.count > 2 * cut ? colors[cut..<(colors.count - cut)] : colors[...]
        let mean = kept.reduce(SIMD3<Float>.zero, +) / Float(kept.count)
        return LabColor(l: Double(mean.x), a: Double(mean.y), b: Double(mean.z))
    }

    /// The fabric's color in a photo of the product: the photo read at `photoSide`, its white ground left out, and the
    /// mean of the largest of `FinishSplit`'s color clusters, weighted and seeded as the split's. `nil` when the photo
    /// is all ground.
    public static func fabricColor(inPhoto rgba: [UInt8], width: Int, height: Int) -> LabColor? {
        guard width > 0, height > 0, rgba.count >= width * height * 4 else { return nil }
        var colors: [SIMD3<Float>] = []
        for row in 0..<photoSide {
            for column in 0..<photoSide {
                let x = min(width - 1, column * width / photoSide)
                let y = min(height - 1, row * height / photoSide)
                let i = (y * width + x) * 4
                guard rgba[i] < photoWhite || rgba[i + 1] < photoWhite || rgba[i + 2] < photoWhite else { continue }
                colors.append(lab(rgba, i))
            }
        }
        guard !colors.isEmpty else { return nil }
        let weight = SIMD3<Float>(FinishSplit.clusterLightnessWeight, 1, 1)
        var centers = (0..<FinishSplit.clusters).map { SIMD3<Float>(30 + 30 * Float($0), 0, 0) }
        var members = [Int](repeating: 0, count: colors.count)
        for _ in 0..<FinishSplit.iterations {
            var sums = [SIMD3<Float>](repeating: .zero, count: centers.count)
            var counts = [Int](repeating: 0, count: centers.count)
            for (n, color) in colors.enumerated() {
                let best = centers.indices.min {
                    simd_length_squared((color - centers[$0]) * weight)
                        < simd_length_squared((color - centers[$1]) * weight)
                }!
                members[n] = best
                sums[best] += color
                counts[best] += 1
            }
            for j in centers.indices where counts[j] > 0 { centers[j] = sums[j] / Float(counts[j]) }
        }
        var counts = [Int](repeating: 0, count: centers.count)
        for member in members { counts[member] += 1 }
        let largest = counts.indices.max { counts[$0] < counts[$1] }!
        let center = centers[largest]
        return LabColor(l: Double(center.x), a: Double(center.y), b: Double(center.z))
    }

    /// A Nix reading's swatch, when its text cannot be read (decision 859): the median of each sRGB channel over the
    /// image's top-left `nixRegion`, away from the text at the lower left and the mark at the lower right, as
    /// `RRGGBB`. `nil` for an image with no pixels.
    public static func nixSwatchHex(_ rgba: [UInt8], width: Int, height: Int) -> String? {
        guard width > 0, height > 0, rgba.count >= width * height * 4 else { return nil }
        let w = max(1, Int(Double(width) * nixRegion.width))
        let h = max(1, Int(Double(height) * nixRegion.height))
        // A count of each channel's values, so a large image needs no sort.
        var counts = [[Int]](repeating: [Int](repeating: 0, count: 256), count: 3)
        for y in 0..<h {
            for x in 0..<w {
                let i = (y * width + x) * 4
                for c in 0..<3 { counts[c][Int(rgba[i + c])] += 1 }
            }
        }
        let middle = w * h / 2
        return counts.map { histogram in
            var seen = 0
            let value =
                histogram.firstIndex { count in
                    seen += count
                    return seen > middle
                } ?? 0
            return String(format: "%02X", value)
        }.joined()
    }

    /// The share of a Nix reading's width and height its swatch is read from, from the top left.
    public static let nixRegion = (width: 0.4, height: 0.5)

    private static func lab(_ rgba: [UInt8], _ i: Int) -> SIMD3<Float> {
        FinishColor.lab(
            SIMD3(
                FinishColor.toLinear(Float(rgba[i]) / 255), FinishColor.toLinear(Float(rgba[i + 1]) / 255),
                FinishColor.toLinear(Float(rgba[i + 2]) / 255)))
    }
}
