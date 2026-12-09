import Foundation
import USDKit

/// Counts in a model, read with USDKit (decisions 437 and 438).
public enum ModelStatistics {
    /// The triangles of every mesh under the model's referenced prim, a face of n corners counting n − 2.
    public static func triangles(modelAt url: URL) throws(PieceModelError) -> Int {
        let stage: USDStage
        do {
            stage = try USDStage.open(url)
        } catch {
            throw .unreadable(String(describing: error))
        }
        let (root, _) = try PieceModelCheck.referencedPrim(in: stage)
        var triangles = 0
        _ = try PieceModelCheck.eachMesh(in: stage, under: root) { _, counts, _ in
            triangles += counts.reduce(0) { $0 + max(0, Int($1) - 2) }
        }
        return triangles
    }
}
