import Testing

@testable import AtelierCore

struct SectorTests {
    @Test func quarterSectorFromYawZeroSweepsTowardPlusX() {
        let sector = Sector(center: .zero, radius: 0.9, startDegrees: 0, sweepDegrees: 90)
        let shape = sector.shape(segments: 12)
        #expect(shape.vertices.count == 14)
        #expect(shape.contains(Vec2(x: 0.4, z: 0.4)))
        #expect(!shape.contains(Vec2(x: -0.1, z: 0.4)))
        #expect(!shape.contains(Vec2(x: 0.4, z: -0.1)))
        let bounds = shape.boundingBox
        #expect(isClose(bounds.max.x, 0.9))
        #expect(isClose(bounds.max.z, 0.9))
    }

    @Test func everyArcVertexIsAtTheRadius() {
        let sector = Sector(center: Vec2(x: 1, z: 1), radius: 0.8, startDegrees: 200, sweepDegrees: -90)
        let arc = sector.shape().vertices.filter { $0 != sector.center }
        #expect(arc.count == 13)
        #expect(arc.allSatisfy { isClose($0.distance(to: sector.center), 0.8) })
    }
}
