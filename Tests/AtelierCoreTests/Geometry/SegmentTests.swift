import Testing

@testable import AtelierCore

struct SegmentTests {
    let unitSpan = Segment(a: Vec2(x: -1, z: 0), b: Vec2(x: 1, z: 0))

    @Test func distanceToPointAboveTheMiddleIsPerpendicular() {
        #expect(isClose(unitSpan.distance(to: Vec2(x: 0, z: 1)), 1))
    }

    @Test func distanceToPointPastTheEndIsToTheEndpoint() {
        #expect(isClose(unitSpan.distance(to: Vec2(x: 3, z: 0)), 2))
        #expect(unitSpan.closestPoint(to: Vec2(x: 3, z: 0)) == Vec2(x: 1, z: 0))
    }

    @Test func lengthDirectionAndPointAtDistance() {
        #expect(unitSpan.length == 2)
        #expect(unitSpan.direction == Vec2(x: 1, z: 0))
        #expect(unitSpan.point(at: 0.5) == Vec2(x: -0.5, z: 0))
    }

    @Test func crossingSegmentsIntersect() {
        let other = Segment(a: Vec2(x: 0, z: -1), b: Vec2(x: 0, z: 1))
        #expect(unitSpan.intersects(other))
        #expect(unitSpan.distance(to: other) == 0)
    }

    @Test func parallelSegmentsDoNotIntersect() {
        let other = Segment(a: Vec2(x: -1, z: 1), b: Vec2(x: 1, z: 1))
        #expect(!unitSpan.intersects(other))
    }

    @Test func distanceBetweenParallelUnitSeparatedSegmentsIsOne() {
        let other = Segment(a: Vec2(x: -0.5, z: 1), b: Vec2(x: 2, z: 1))
        #expect(isClose(unitSpan.distance(to: other), 1))
    }
}
