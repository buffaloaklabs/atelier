import Foundation

/// Fits vertical wall planes to a room anchor's wall-classified triangles.
///
/// Offsets are measured from the triangles' own middle, not the capture's origin: a triangle's normal is a degree or
/// so off its wall's, and that error times the distance to the point offsets are measured from would split one wall
/// into several when the capture started far from the room (decision 1685).
enum MeshWallFitter {
    /// Triangles within this angle of each other…
    static let angleDegrees = 5.0
    /// …and this far apart along their normal belong to one plane.
    static let offsetTolerance = 0.10

    static func fit(_ anchor: VisionCaptureBundle.RoomAnchorRecord, floorY: Double) -> [WallObservation] {
        guard let worldFromAnchor = Transform4(anchor.worldFromAnchor) else { return [] }
        struct Triangle {
            var normal: Vec2
            var centroid: Vec2
            var area: Double
            var points: [Point3]
        }
        var triangles: [Triangle] = []
        for geometry in anchor.classifiedGeometries where caseLabel(geometry.classification) == "wall" {
            let vertices = geometry.vertices.map { values -> Point3? in
                guard values.count == 3 else { return nil }
                return worldFromAnchor.apply((values[0], values[1], values[2]))
            }
            let indices = geometry.triangleIndices.map(Int.init)
            for start in stride(from: 0, to: indices.count - 2, by: 3) {
                let corners = [indices[start], indices[start + 1], indices[start + 2]]
                guard corners.allSatisfy({ $0 < vertices.count }),
                    let a = vertices[corners[0]], let b = vertices[corners[1]], let c = vertices[corners[2]]
                else { continue }
                let n = cross3((b.x - a.x, b.y - a.y, b.z - a.z), (c.x - a.x, c.y - a.y, c.z - a.z))
                let doubleArea = norm3(n)
                guard doubleArea > 1e-9, abs(n.y) / doubleArea < 0.3 else { continue }
                let normal = planPoint(n).normalized
                let centroid = Vec2(x: (a.x + b.x + c.x) / 3, z: (a.z + b.z + c.z) / 3)
                triangles.append(
                    Triangle(normal: normal, centroid: centroid, area: doubleArea / 2, points: [a, b, c]))
            }
        }

        guard !triangles.isEmpty else { return [] }
        let middle = triangles.reduce(Vec2.zero) { $0 + $1.centroid } * (1 / Double(triangles.count))

        // Group by normal and offset, largest triangles first, treating opposite normals as the same plane.
        let cosine = cos(angleDegrees * .pi / 180)
        var groups: [(normal: Vec2, offset: Double, area: Double, triangles: [Triangle])] = []
        for triangle in triangles.sorted(by: { $0.area > $1.area }) {
            let ownOffset = triangle.normal.dot(triangle.centroid - middle)
            var matched = false
            for index in groups.indices {
                let group = groups[index]
                let alignment = group.normal.dot(triangle.normal)
                guard abs(alignment) >= cosine else { continue }
                let sign = alignment < 0 ? -1.0 : 1.0
                let offset = ownOffset * sign
                guard abs(offset - group.offset) <= offsetTolerance else { continue }
                let total = group.area + triangle.area
                groups[index].normal = (group.normal * group.area + triangle.normal * (sign * triangle.area)).normalized
                groups[index].offset = (group.offset * group.area + offset * triangle.area) / total
                groups[index].area = total
                groups[index].triangles.append(triangle)
                matched = true
                break
            }
            if !matched {
                groups.append((triangle.normal, ownOffset, triangle.area, [triangle]))
            }
        }

        // Each group can hold separate stretches of one line, such as the walls either side of a bay: split where no
        // triangle covers the line.
        var walls: [WallObservation] = []
        for (groupIndex, group) in groups.enumerated() where group.area >= 0.1 {
            let direction = Vec2(x: group.normal.z, z: -group.normal.x)
            let base = middle + group.normal * group.offset
            let spans = group.triangles.map { triangle -> (low: Double, high: Double, top: Double) in
                let along = triangle.points.map { (planPoint($0) - base).dot(direction) }
                return (along.min() ?? 0, along.max() ?? 0, triangle.points.map(\.y).max() ?? 0)
            }
            .sorted { $0.low < $1.low }
            var runs: [(low: Double, high: Double, top: Double)] = []
            for span in spans {
                if let last = runs.last, span.low <= last.high + 0.05 {
                    runs[runs.count - 1].high = max(last.high, span.high)
                    runs[runs.count - 1].top = max(last.top, span.top)
                } else {
                    runs.append(span)
                }
            }
            for (runIndex, run) in runs.enumerated() {
                walls.append(
                    WallObservation(
                        segment: Segment(a: base + direction * run.low, b: base + direction * run.high),
                        height: run.top - floorY,
                        sourceIDs: ["\(anchor.id)#wall-geometry-\(groupIndex + 1).\(runIndex + 1)"]))
            }
        }
        return walls
    }
}
