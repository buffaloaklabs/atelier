import AtelierCore
import Foundation
import USDKit

extension PieceModelCheck {
    /// The seat's or mattress's height above the bottom of an item of `kind` and `size` drawn as the model at `url`
    /// (`SeatFinder`, decision 1878); `nil` when the model cannot be read, refers to files outside it or shows no seat.
    public static func seatHeight(modelAt url: URL, kind: FurnitureKind, size: ItemSize) -> Double? {
        USDWork.begin()
        defer { USDWork.end() }
        guard outsideReferences(of: url).isEmpty, let stage = try? USDStage.open(url),
            let (root, _) = try? referencedPrim(in: stage)
        else { return nil }
        var triangles: [SeatFinder.Triangle] = []
        let meshes = try? eachMesh(in: stage, under: root) { points, counts, indices in
            var start = 0
            for count in counts.map(Int.init) {
                defer { start += count }
                guard count >= 3, start + count <= indices.count else { continue }
                let face = indices[start..<(start + count)].map(Int.init)
                guard face.allSatisfy({ points.indices.contains($0) }) else { continue }
                for corner in 1..<(count - 1) {
                    triangles.append((points[face[0]], points[face[corner]], points[face[corner + 1]]))
                }
            }
        }
        guard meshes != nil else { return nil }
        return SeatFinder.seatHeight(in: triangles, kind: kind, size: size)
    }
}
