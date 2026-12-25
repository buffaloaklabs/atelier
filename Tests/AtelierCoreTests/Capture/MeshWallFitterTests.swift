import Foundation
import Testing

@testable import AtelierCore

/// Walls fitted to a room anchor's wall triangles, wherever the capture's origin lies (decision 1685).
struct MeshWallFitterTests {
    /// The walls of `outline` as a mesh: 0.2 m columns of triangles, each turned about its own center by up to
    /// `degrees`, as a real mesh's are, in the anchor's space.
    private func mesh(of segments: [Segment], height: Double, degrees: Double, seed: UInt64)
        -> VisionCaptureBundle.ClassifiedGeometry
    {
        var random = SeededGenerator(seed: seed)
        var vertices: [[Double]] = []
        var indices: [UInt32] = []
        for segment in segments {
            let columns = max(Int((segment.length / 0.2).rounded()), 1)
            let rows = 6
            let step = (segment.b - segment.a) * (1 / Double(columns))
            for column in 0..<columns {
                for row in 0..<rows {
                    let left = segment.a + step * Double(column)
                    let right = left + step
                    let low = height * Double(row) / Double(rows)
                    let high = height * Double(row + 1) / Double(rows)
                    for corners in [
                        [(left, low), (right, low), (right, high)], [(left, low), (right, high), (left, high)],
                    ] {
                        let center = corners.reduce(Vec2.zero) { $0 + $1.0 } * (1.0 / 3)
                        let turn = Double.random(in: -degrees...degrees, using: &random)
                        for (point, y) in corners {
                            let turned = center + (point - center).rotated(byDegrees: turn)
                            indices.append(UInt32(vertices.count))
                            vertices.append([turned.x, y, turned.z])
                        }
                    }
                }
            }
        }
        return VisionCaptureBundle.ClassifiedGeometry(
            classification: "wall", vertices: vertices, triangleIndices: indices)
    }

    private func anchor(_ geometry: VisionCaptureBundle.ClassifiedGeometry, at origin: Vec2)
        -> VisionCaptureBundle.RoomAnchorRecord
    {
        VisionCaptureBundle.RoomAnchorRecord(
            id: "room-anchor", worldFromAnchor: RoomFrame(yawDegrees: 0, origin: origin, floorY: 0).worldFromRoom,
            isCurrentRoom: true, planeAnchorIDs: [], meshAnchorIDs: [], classifiedGeometries: [geometry])
    }

    /// One flat wall is one wall, and as long, whether the capture started beside it or 40 m along it.
    @Test(arguments: [0.0, 10, 20, 40])
    func aWallIsOneWallHoweverFarTheOrigin(distance: Double) throws {
        let geometry = mesh(
            of: [Segment(a: Vec2(x: 0, z: 0), b: Vec2(x: 4, z: 0))], height: 2.4, degrees: 1, seed: 7)
        let walls = MeshWallFitter.fit(anchor(geometry, at: Vec2(x: distance, z: 0)), floorY: 0)
        #expect(walls.count == 1)
        let wall = try #require(walls.first)
        #expect(abs(wall.segment.length - 4) < 0.02, "\(wall.segment.length)")
        #expect(abs(wall.segment.a.z) < 0.02 && abs(wall.segment.b.z) < 0.02, "\(wall.segment)")
    }

    /// A finished room from the mesh alone, its wall planes missing.
    @Test(arguments: ["living-rect", "bedroom-bay", "living-l-shaped"], [0.0, 20, 40])
    func aRoomFromAMeshIsTheSameHoweverFarTheOrigin(name: String, distance: Double) throws {
        let fixture = try fixtureRoom(name)
        var worst = 0.0
        var broken = 0
        for seed in UInt64(1)...5 {
            let placement = RoomFrame(yawDegrees: 33, origin: Vec2(x: distance, z: -distance / 3), floorY: 1.1)
                .worldFromRoom
            var bundle = SyntheticCapture.visionBundle(
                from: fixture, worldFromRoom: placement, noise: .clean, seed: seed)
            bundle.planes.removeAll { $0.classification == "wall" }
            bundle.roomAnchors[0].worldFromAnchor = placement
            bundle.roomAnchors[0].classifiedGeometries = [
                mesh(
                    of: fixture.walls.map { Segment(a: $0.start, b: $0.end) }, height: fixture.ceilingHeight,
                    degrees: 1, seed: seed)
            ]
            guard let extracted = try? VisionCaptureExtractor().extract(bundle, name: fixture.name) else {
                broken += 1
                continue
            }
            let found = difference(extracted.room, from: fixture, kinds: visionKinds)
            if found.wallCountMatches { worst = max(worst, found.maximumWallError) } else { broken += 1 }
        }
        #expect(broken == 0 && worst <= 0.04, "\(name) at \(distance) m: worst \(worst) m, \(broken) of 5 broken")
    }
}
