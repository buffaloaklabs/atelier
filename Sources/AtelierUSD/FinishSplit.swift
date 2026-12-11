import AtelierCore
import Foundation
import simd

/// Splits a model's triangles into the legs (with the frame of their color: the wood) and the upholstery, from its
/// shape and its texture's colors (decision 540), then cleans the split by the mesh's connectivity (decision 546).
/// A triangle's part is `nil` when its color is kept: a trim, a cushion of another color.
public enum FinishSplit {
    /// Horizontal bands the model is cut into to find where its legs end.
    public static let bands = 60
    /// The occupancy grid's cells across each band.
    public static let grid = 96
    /// A band is a leg band when its filled area is under this share of the widest band's.
    public static let legShareOfWidest: Float = 0.2
    /// The fewest leg bands, from the floor, that make legs.
    public static let minimumLegBands = 2
    /// The frame joins the wood within `max(frameMinimumDistance, 2 × the wood's spread)` of its mean color, lightness
    /// weighted by `frameLightnessWeight`.
    public static let frameLightnessWeight: Float = 0.5
    public static let frameMinimumDistance: Float = 10
    /// The body's colors are clustered from `clusters` seeds at L 30, 60 and 90, and one at the wood's color when legs
    /// were found (decision 546), for `iterations`, lightness weighted
    /// by `clusterLightnessWeight` so shading does not split a fabric; clusters within `mergeDistance` of the largest
    /// are its fabric too.
    public static let clusters = 3
    public static let iterations = 12
    public static let clusterLightnessWeight: Float = 0.35
    public static let mergeDistance: Float = 15
    /// A connected patch of one part under this share of the model's area takes its neighbors' part (decision 546).
    public static let smallPatchShare: Float = 0.004
    public static let cleanupPasses = 4
    /// An upholstery patch under this share of the largest one, bordered mostly by wood, is wood (decision 546).
    public static let detachedUpholsteryShare: Float = 0.1

    /// What the split says when it finds no legs, or no upholstery (decision 547).
    public static let noLegsSentence = "Drawing Room found no legs on this model, so the leg finish was not applied."
    public static let noUpholsterySentence =
        "Drawing Room found no upholstery on this model, so the fabric was not applied."

    public struct Result: Sendable {
        /// Each triangle's part; `nil` keeps its color.
        public var parts: [AppliedFinish.Part?]
        /// The height in meters, from the model's lowest point, where its legs end; `nil` without legs.
        public var legTop: Float?
        /// The connected pieces of wood below `legTop`: 4 for a four-legged stool.
        public var legClusters: Int
        public var notes: [String]
    }

    private enum Label: UInt8 {
        case keep = 0
        case wood = 1
        case upholstery = 2
    }

    public static func split(_ mesh: FinishMesh, texture: FinishTexture) -> Result {
        let count = mesh.triangles.count
        guard count > 0 else {
            return Result(parts: [], legTop: nil, legClusters: 0, notes: ["The model has no faces."])
        }
        let linear = texture.linear()
        let colors = (0..<count).map { triangleLab($0, mesh: mesh, texture: texture, linear: linear) }
        var label = [Label](repeating: .keep, count: count)
        var notes: [String] = []

        // Legs: the bands from the floor whose filled area is a small share of the widest band's.
        var low = SIMD3<Float>(repeating: .infinity)
        var high = SIMD3<Float>(repeating: -.infinity)
        for p in mesh.points {
            low = simd_min(low, p)
            high = simd_max(high, p)
        }
        let size = simd_max(high - low, SIMD3(repeating: 1e-6))
        let legTop = legTop(mesh, low: low, size: size)
        if let legTop {
            let top = low.y + legTop
            for (k, t) in mesh.triangles.enumerated()
            where max(mesh.points[Int(t.x)].y, mesh.points[Int(t.y)].y, mesh.points[Int(t.z)].y) <= top + 1e-5 {
                label[k] = .wood
            }
            // The frame the legs' color: within the wood's spread of its mean.
            let weight = SIMD3<Float>(frameLightnessWeight, 1, 1)
            let wood = mean(colors, mesh, where: { label[$0] == .wood })
            var spread: Float = 0
            var n: Float = 0
            for k in 0..<count where label[k] == .wood {
                spread += simd_length_squared((colors[k] - wood) * weight)
                n += 1
            }
            let threshold = max(frameMinimumDistance, 2 * (spread / max(n, 1)).squareRoot())
            for k in 0..<count where label[k] == .keep && simd_length((colors[k] - wood) * weight) < threshold {
                label[k] = .wood
            }
        } else {
            notes.append(noLegsSentence)
        }

        // Upholstery: the largest cluster of the body's colors, and those near it.
        let body = (0..<count).filter { label[$0] == .keep }
        if !body.isEmpty {
            let weight = SIMD3<Float>(clusterLightnessWeight, 1, 1)
            // Seeded gray at L 30, 60 and 90, and at the wood's color when legs were found, so the wood's hue lit
            // lighter (a rail, an apron) gathers apart from a fabric of a similar lightness (decision 546).
            var centers = (0..<clusters).map { SIMD3<Float>(30 + 30 * Float($0), 0, 0) }
            if label.contains(.wood) { centers.append(mean(colors, mesh, where: { label[$0] == .wood })) }
            let seeds = centers.count
            var cluster = [Int](repeating: 0, count: count)
            for _ in 0..<iterations {
                var sums = [SIMD3<Float>](repeating: .zero, count: seeds)
                var weights = [Float](repeating: 0, count: seeds)
                for k in body {
                    let best = (0..<seeds).min {
                        simd_length_squared((colors[k] - centers[$0]) * weight)
                            < simd_length_squared((colors[k] - centers[$1]) * weight)
                    }!
                    cluster[k] = best
                    sums[best] += colors[k] * mesh.areas[k]
                    weights[best] += mesh.areas[k]
                }
                for j in 0..<seeds where weights[j] > 0 { centers[j] = sums[j] / weights[j] }
            }
            var weights = [Float](repeating: 0, count: seeds)
            for k in body { weights[cluster[k]] += mesh.areas[k] }
            let dominant = weights.indices.max { weights[$0] < weights[$1] }!
            let near = Set(
                centers.indices.filter { simd_length((centers[$0] - centers[dominant]) * weight) < mergeDistance })
            for k in body where near.contains(cluster[k]) { label[k] = .upholstery }
        }

        cleanSmallPatches(&label, mesh: mesh)
        keptPatchesNearTheWoodAreWood(&label, mesh: mesh, colors: colors)
        detachedUpholsteryIsWood(&label, mesh: mesh)

        var legClusters = 0
        if let legTop {
            let top = low.y + legTop
            let below = (0..<count).filter {
                label[$0] == .wood && mesh.points[Int(mesh.triangles[$0].x)].y <= top + 1e-5
                    && mesh.points[Int(mesh.triangles[$0].y)].y <= top + 1e-5
                    && mesh.points[Int(mesh.triangles[$0].z)].y <= top + 1e-5
            }
            legClusters = patches(of: Set(below), mesh: mesh).count
        }
        let parts: [AppliedFinish.Part?] = label.map {
            switch $0 {
            case .keep: nil
            case .wood: .legs
            case .upholstery: .upholstery
            }
        }
        if !parts.contains(.upholstery) { notes.append(noUpholsterySentence) }
        return Result(parts: parts, legTop: legTop, legClusters: legClusters, notes: notes)
    }

    // MARK: Colors

    /// A triangle's color: the mean Lab of its texture at its coordinates' centroid and at each corner pulled 30%
    /// toward it.
    static func triangleLab(_ k: Int, mesh: FinishMesh, texture: FinishTexture, linear: [SIMD3<Float>]) -> SIMD3<Float>
    {
        let uv = mesh.cornerUVs[(k * 3)..<(k * 3 + 3)]
        let center = uv.reduce(SIMD2<Float>.zero, +) / 3
        var sum = FinishColor.lab(linear[texture.index(center)])
        for corner in uv { sum += FinishColor.lab(linear[texture.index(corner * 0.7 + center * 0.3)]) }
        return sum / 4
    }

    private static func mean(_ colors: [SIMD3<Float>], _ mesh: FinishMesh, where included: (Int) -> Bool)
        -> SIMD3<Float>
    {
        var sum = SIMD3<Float>.zero
        var area: Float = 0
        for k in colors.indices where included(k) {
            sum += colors[k] * mesh.areas[k]
            area += mesh.areas[k]
        }
        return sum / max(area, 1e-12)
    }

    // MARK: Legs

    /// The height above the lowest point where the legs end, from the bands' filled shares; `nil` when fewer than
    /// `minimumLegBands` bands from the floor are leg bands.
    static func legTop(_ mesh: FinishMesh, low: SIMD3<Float>, size: SIMD3<Float>) -> Float? {
        let bandHeight = size.y / Float(bands)
        var occupancy = [[Bool]](repeating: [Bool](repeating: false, count: grid * grid), count: bands)
        // Each triangle sampled at least six steps an edge and finer than half a grid cell, so a large face fills
        // its cells.
        let cell = min(size.x, size.z) / Float(grid)
        for t in mesh.triangles {
            let ps = [mesh.points[Int(t.x)], mesh.points[Int(t.y)], mesh.points[Int(t.z)]]
            let edge = max(simd_length(ps[1] - ps[0]), simd_length(ps[2] - ps[1]), simd_length(ps[0] - ps[2]))
            let steps = min(256, max(6, Int((2 * edge / max(cell, 1e-6)).rounded(.up))))
            for i in 0...steps {
                for j in 0...(steps - i) {
                    let p =
                        ps[0] * (1 - Float(i + j) / Float(steps)) + ps[1] * Float(i) / Float(steps)
                        + ps[2] * Float(j) / Float(steps)
                    let band = min(bands - 1, max(0, Int((p.y - low.y) / bandHeight)))
                    let gx = min(grid - 1, max(0, Int((p.x - low.x) / size.x * Float(grid))))
                    let gz = min(grid - 1, max(0, Int((p.z - low.z) / size.z * Float(grid))))
                    occupancy[band][gz * grid + gx] = true
                }
            }
        }
        let shares = occupancy.map(filledShare)
        guard let widest = shares.max(), widest > 0 else { return nil }
        var topBand = -1
        for band in 0..<bands {
            if shares[band] < legShareOfWidest * widest { topBand = band } else { break }
        }
        guard topBand + 1 >= minimumLegBands else { return nil }
        return Float(topBand + 1) * bandHeight
    }

    /// The share of a band's grid inside its outline: every cell the outside cannot reach.
    private static func filledShare(_ occupied: [Bool]) -> Float {
        var outside = [Bool](repeating: false, count: occupied.count)
        var stack: [Int] = []
        for i in 0..<grid {
            for k in [i, (grid - 1) * grid + i, i * grid, i * grid + grid - 1] where !occupied[k] && !outside[k] {
                outside[k] = true
                stack.append(k)
            }
        }
        while let k = stack.popLast() {
            let (x, z) = (k % grid, k / grid)
            for (dx, dz) in [(1, 0), (-1, 0), (0, 1), (0, -1)] {
                let (nx, nz) = (x + dx, z + dz)
                guard nx >= 0, nz >= 0, nx < grid, nz < grid else { continue }
                let m = nz * grid + nx
                if !occupied[m] && !outside[m] {
                    outside[m] = true
                    stack.append(m)
                }
            }
        }
        return Float(outside.lazy.filter { !$0 }.count) / Float(grid * grid)
    }

    // MARK: Cleanups (decision 546)

    /// The connected patches of `members`, triangles joined across welded edges.
    private static func patches(of members: Set<Int>, mesh: FinishMesh) -> [[Int]] {
        var seen = Set<Int>()
        var found: [[Int]] = []
        for start in members.sorted() where !seen.contains(start) {
            var patch = [start]
            seen.insert(start)
            var i = 0
            while i < patch.count {
                for m in mesh.neighbors[patch[i]].map(Int.init) where members.contains(m) && !seen.contains(m) {
                    seen.insert(m)
                    patch.append(m)
                }
                i += 1
            }
            found.append(patch)
        }
        return found
    }

    /// The connected patches of one label each, over every triangle.
    private static func labelPatches(_ label: [Label], mesh: FinishMesh) -> [[Int]] {
        var seen = [Bool](repeating: false, count: label.count)
        var found: [[Int]] = []
        for start in label.indices where !seen[start] {
            var patch = [start]
            seen[start] = true
            var i = 0
            while i < patch.count {
                for m in mesh.neighbors[patch[i]].map(Int.init) where !seen[m] && label[m] == label[start] {
                    seen[m] = true
                    patch.append(m)
                }
                i += 1
            }
            found.append(patch)
        }
        return found
    }

    /// Each patch under `smallPatchShare` of the model's area takes the label it shares the most edges with, up to
    /// `cleanupPasses` times.
    private static func cleanSmallPatches(_ label: inout [Label], mesh: FinishMesh) {
        let total = mesh.areas.reduce(0, +)
        for _ in 0..<cleanupPasses {
            var changed = false
            for patch in labelPatches(label, mesh: mesh) {
                let area = patch.reduce(Float(0)) { $0 + mesh.areas[$1] }
                guard area < smallPatchShare * total else { continue }
                let own = label[patch[0]]
                var border = [Float](repeating: 0, count: 3)
                for k in patch {
                    for m in mesh.neighbors[k].map(Int.init) where label[m] != own {
                        border[Int(label[m].rawValue)] += 1
                    }
                }
                guard let best = border.indices.max(by: { border[$0] < border[$1] }), border[best] > 0 else { continue }
                for k in patch { label[k] = Label(rawValue: UInt8(best))! }
                changed = true
            }
            if !changed { break }
        }
    }

    /// A kept patch touching the wood whose mean color is nearer the wood's than the upholstery's in hue and chroma
    /// alone is wood: a lit rail is lighter wood, not another color.
    private static func keptPatchesNearTheWoodAreWood(_ label: inout [Label], mesh: FinishMesh, colors: [SIMD3<Float>])
    {
        guard label.contains(.wood) else { return }
        let wood = mean(colors, mesh, where: { label[$0] == .wood })
        let fabric = label.contains(.upholstery) ? mean(colors, mesh, where: { label[$0] == .upholstery }) : nil
        let weight = SIMD3<Float>(0, 1, 1)
        for patch in labelPatches(label, mesh: mesh) where label[patch[0]] == .keep {
            guard patch.contains(where: { k in mesh.neighbors[k].contains { label[Int($0)] == .wood } }) else {
                continue
            }
            let members = Set(patch)
            let own = mean(colors, mesh, where: { members.contains($0) })
            let toWood = simd_length((own - wood) * weight)
            if let fabric, toWood >= simd_length((own - fabric) * weight) { continue }
            for k in patch { label[k] = .wood }
        }
    }

    /// An upholstery patch under `detachedUpholsteryShare` of the largest, whose border is mostly wood, is wood: a
    /// band of the fabric's color around a back post. A second cushion is larger, or borders the fabric.
    private static func detachedUpholsteryIsWood(_ label: inout [Label], mesh: FinishMesh) {
        let upholstery = labelPatches(label, mesh: mesh).filter { label[$0[0]] == .upholstery }
        let areas = upholstery.map { $0.reduce(Float(0)) { $0 + mesh.areas[$1] } }
        guard let largest = areas.max() else { return }
        for (patch, area) in zip(upholstery, areas) where area < detachedUpholsteryShare * largest {
            var border = [Float](repeating: 0, count: 3)
            for k in patch {
                for m in mesh.neighbors[k].map(Int.init) where label[m] != .upholstery {
                    border[Int(label[m].rawValue)] += 1
                }
            }
            if border[Int(Label.wood.rawValue)] > border[Int(Label.keep.rawValue)] {
                for k in patch { label[k] = .wood }
            }
        }
    }
}
