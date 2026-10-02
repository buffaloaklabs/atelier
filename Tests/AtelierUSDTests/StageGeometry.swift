import AtelierCore
import Foundation
import USDKit

/// The repo's `Fixtures/` directory, found from this source file's location.
let fixturesRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures")

let catalog = FixtureCatalog(root: fixturesRoot)

func temporaryDirectory() throws -> URL {
    let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
    return directory
}

/// A point in the room's frame: meters, Y up.
struct Point3: Equatable {
    var x: Double
    var y: Double
    var z: Double

    static func - (lhs: Point3, rhs: Point3) -> Point3 { Point3(x: lhs.x - rhs.x, y: lhs.y - rhs.y, z: lhs.z - rhs.z) }
    static func + (lhs: Point3, rhs: Point3) -> Point3 { Point3(x: lhs.x + rhs.x, y: lhs.y + rhs.y, z: lhs.z + rhs.z) }
    static func * (lhs: Point3, rhs: Double) -> Point3 { Point3(x: lhs.x * rhs, y: lhs.y * rhs, z: lhs.z * rhs) }

    func dot(_ other: Point3) -> Double { x * other.x + y * other.y + z * other.z }

    func cross(_ other: Point3) -> Point3 {
        Point3(x: y * other.z - z * other.y, y: z * other.x - x * other.z, z: x * other.y - y * other.x)
    }
}

/// An axis-aligned box in the room's frame.
struct Bounds3 {
    var min = Point3(x: .infinity, y: .infinity, z: .infinity)
    var max = Point3(x: -.infinity, y: -.infinity, z: -.infinity)

    mutating func add(_ point: Point3) {
        min = Point3(x: Swift.min(min.x, point.x), y: Swift.min(min.y, point.y), z: Swift.min(min.z, point.z))
        max = Point3(x: Swift.max(max.x, point.x), y: Swift.max(max.y, point.y), z: Swift.max(max.z, point.z))
    }

    func matches(_ other: Bounds3, within tolerance: Double) -> Bool {
        [
            min.x - other.min.x, min.y - other.min.y, min.z - other.min.z, max.x - other.max.x, max.y - other.max.y,
            max.z - other.max.z,
        ]
        .allSatisfy { abs($0) <= tolerance }
    }
}

/// A USD file read back with USDKit, its meshes in the room's frame: what the tests measure. USDKit has no bounding
/// box or ray query (it carries no `UsdGeom` API), so both are computed here from each mesh's `points` and faces and
/// the local transforms of it and its ancestors.
struct StageGeometry {
    let stage: USDStage

    init(url: URL) throws {
        stage = try USDStage.open(url)
    }

    /// One face of a mesh in the room's frame: its corners in order, and the normal written for its first corner.
    struct Face {
        var points: [Point3]
        var normal: Point3
    }

    /// Every mesh at or under `root`, in file order, with its faces in the room's frame.
    func meshFaces(under root: USDLayer.Path = .absoluteRoot) -> [(path: USDLayer.Path, faces: [Face])] {
        var result: [(path: USDLayer.Path, faces: [Face])] = []
        for prim in stage.allDescendants where prim.path.hasPrefix(root) && prim.isSchema(USDToken("Mesh")) {
            let matrix = worldMatrix(of: prim)
            guard
                let points: USDArray<USDValue.Vec3f> = prim.attribute(named: USDToken("points")).value(),
                let counts: USDArray<Int32> = prim.attribute(named: USDToken("faceVertexCounts")).value(),
                let indices: USDArray<Int32> = prim.attribute(named: USDToken("faceVertexIndices")).value()
            else { continue }
            let normals: USDArray<USDValue.Vec3f>? = prim.attribute(named: USDToken("normals")).value()
            let world = points.map { transform(Point3(x: Double($0.x), y: Double($0.y), z: Double($0.z)), matrix) }
            var faces: [Face] = []
            var cursor = 0
            for count in counts {
                let corners = (0..<Int(count)).map { Int(indices[cursor + $0]) }
                cursor += Int(count)
                // A normal is a direction: turned by the matrix, not moved.
                let normal = normals.map { list -> Point3 in
                    let n = list[corners[0]]
                    return rotate(Point3(x: Double(n.x), y: Double(n.y), z: Double(n.z)), matrix)
                }
                faces.append(Face(points: corners.map { world[$0] }, normal: normal ?? Point3(x: 0, y: 0, z: 0)))
            }
            result.append((prim.path, faces))
        }
        return result
    }

    /// The triangles of every mesh at or under `root`, in the room's frame.
    func triangles(under root: USDLayer.Path = .absoluteRoot) -> [[Point3]] {
        meshFaces(under: root).flatMap(\.faces).flatMap { face in
            (1..<(face.points.count - 1)).map { [face.points[0], face.points[$0], face.points[$0 + 1]] }
        }
    }

    /// The bounding box of every mesh at or under `root`.
    func bounds(under root: USDLayer.Path = .absoluteRoot) -> Bounds3 {
        var bounds = Bounds3()
        for point in triangles(under: root).joined() {
            bounds.add(point)
        }
        return bounds
    }

    /// Whether the segment from `start` to `end` passes through any triangle.
    func segmentHits(from start: Point3, to end: Point3, triangles: [[Point3]]) -> Bool {
        let direction = end - start
        return triangles.contains { triangle in
            // Möller–Trumbore, with the hit parameter limited to the segment.
            let edge1 = triangle[1] - triangle[0]
            let edge2 = triangle[2] - triangle[0]
            let p = direction.cross(edge2)
            let determinant = edge1.dot(p)
            guard abs(determinant) > 1e-12 else { return false }
            let inverse = 1 / determinant
            let s = start - triangle[0]
            let u = s.dot(p) * inverse
            guard u >= 0, u <= 1 else { return false }
            let q = s.cross(edge1)
            let v = direction.dot(q) * inverse
            guard v >= 0, u + v <= 1 else { return false }
            let t = edge2.dot(q) * inverse
            return t >= 0 && t <= 1
        }
    }

    /// The prim's local-to-room matrix, row-vector convention as in USD: a point is `[x y z 1] × M`.
    private func worldMatrix(of prim: USDPrim) -> [[Double]] {
        var matrix = identity
        var current: USDPrim? = prim
        while let node = current, node.path != .absoluteRoot {
            if let local = node.transform() {
                matrix = multiply(matrix, rows(of: local))
            }
            current = node.parent
        }
        return matrix
    }

    private var identity: [[Double]] {
        (0..<4).map { row in (0..<4).map { $0 == row ? 1 : 0 } }
    }

    private func rows(of matrix: USDValue.Matrix4d) -> [[Double]] {
        (0..<4).map { row in
            let vector = matrix[row]
            return (0..<4).map { vector[$0] }
        }
    }

    private func multiply(_ a: [[Double]], _ b: [[Double]]) -> [[Double]] {
        (0..<4).map { row in (0..<4).map { column in (0..<4).reduce(0) { $0 + a[row][$1] * b[$1][column] } } }
    }

    private func rotate(_ direction: Point3, _ m: [[Double]]) -> Point3 {
        let v = [direction.x, direction.y, direction.z, 0]
        let out = (0..<3).map { column in (0..<4).reduce(0) { $0 + v[$1] * m[$1][column] } }
        return Point3(x: out[0], y: out[1], z: out[2])
    }

    private func transform(_ point: Point3, _ m: [[Double]]) -> Point3 {
        let v = [point.x, point.y, point.z, 1]
        let out = (0..<4).map { column in (0..<4).reduce(0) { $0 + v[$1] * m[$1][column] } }
        return Point3(x: out[0] / out[3], y: out[1] / out[3], z: out[2] / out[3])
    }
}
