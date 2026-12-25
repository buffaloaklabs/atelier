import Foundation
import USDKit

/// Counts and bounds of a model, read with USDKit (decisions 437, 438 and 516).
public enum ModelStatistics {
    /// A model's triangles and the size of its bounds in meters, Y up.
    public struct Summary: Sendable, Equatable {
        public var triangles: Int
        public var extent: SIMD3<Double>
    }

    /// The triangles of every mesh under the model's referenced prim, a face of n corners counting n − 2.
    public static func triangles(modelAt url: URL) throws(PieceModelError) -> Int {
        try summary(modelAt: url).triangles
    }

    /// The triangles of every mesh under the model's referenced prim and the size of their points' bounds, through
    /// every ancestor's transform; a model with no points has a zero extent.
    public static func summary(modelAt url: URL) throws(PieceModelError) -> Summary {
        USDWork.begin()
        defer { USDWork.end() }
        let stage: USDStage
        do {
            stage = try USDStage.open(url)
        } catch {
            throw .unreadable(String(describing: error))
        }
        let (root, _) = try PieceModelCheck.referencedPrim(in: stage)
        var triangles = 0
        var low = SIMD3<Double>(repeating: .infinity)
        var high = SIMD3<Double>(repeating: -.infinity)
        _ = try PieceModelCheck.eachMesh(in: stage, under: root) { points, counts, _ in
            triangles += counts.reduce(0) { $0 + max(0, Int($1) - 2) }
            for point in points {
                low = pointwiseMin(low, point)
                high = pointwiseMax(high, point)
            }
        }
        let extent = low.x <= high.x ? high - low : .zero
        return Summary(triangles: triangles, extent: extent)
    }
}
