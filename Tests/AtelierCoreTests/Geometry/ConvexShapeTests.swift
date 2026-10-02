import Testing

@testable import AtelierCore

struct ConvexShapeTests {
    /// Places a box at `yawDegrees` so that its corner nearest to `boxA` sits `penetration` meters inside `boxA`'s
    /// right edge, at that edge's midpoint. A negative penetration leaves a gap.
    private func box(at yawDegrees: Double, cornerInto boxA: OrientedBox, penetration: Double) -> OrientedBox {
        let outward = boxA.right
        let edgeMiddle = boxA.center + outward * (boxA.width / 2)
        let unplaced = OrientedBox(center: .zero, width: 0.9, depth: 0.5, yawDegrees: yawDegrees)
        let nearest = unplaced.corners.min { $0.dot(outward) < $1.dot(outward) }!
        let target = edgeMiddle - outward * penetration
        return OrientedBox(center: target - nearest, width: 0.9, depth: 0.5, yawDegrees: yawDegrees)
    }

    @Test func boxesAt37And112DegreesTouchingAtACornerOverlap() {
        let boxA = OrientedBox(center: Vec2(x: 2, z: 1), width: 1.0, depth: 0.6, yawDegrees: 37)
        let penetrating = box(at: 112, cornerInto: boxA, penetration: 0.01)
        #expect(boxA.shape.overlaps(penetrating.shape))
        #expect(penetrating.shape.overlaps(boxA.shape))

        let pulledBack = box(at: 112, cornerInto: boxA, penetration: -0.01)
        #expect(!boxA.shape.overlaps(pulledBack.shape))
        #expect(isClose(boxA.shape.distance(to: pulledBack.shape), 0.01))
    }

    @Test func touchingBoxesDoNotOverlap() {
        let left = OrientedBox(center: Vec2(x: 0, z: 0), width: 1, depth: 1, yawDegrees: 0)
        let right = OrientedBox(center: Vec2(x: 1, z: 0.3), width: 1, depth: 1, yawDegrees: 0)
        #expect(!left.shape.overlaps(right.shape))
        #expect(isClose(left.shape.distance(to: right.shape), 0, within: 1e-12))
    }

    @Test func toleranceIgnoresShallowPenetration() {
        let left = OrientedBox(center: Vec2(x: 0, z: 0), width: 1, depth: 1, yawDegrees: 0)
        let right = OrientedBox(center: Vec2(x: 0.995, z: 0), width: 1, depth: 1, yawDegrees: 0)
        #expect(left.shape.overlaps(right.shape))
        #expect(!left.shape.overlaps(right.shape, tolerance: 0.01))
    }

    @Test func distanceBetweenSeparatedBoxesMatchesGap() {
        let left = OrientedBox(center: Vec2(x: 0, z: 0), width: 1, depth: 1, yawDegrees: 0)
        let right = OrientedBox(center: Vec2(x: 1.43, z: 0.2), width: 1, depth: 1, yawDegrees: 0)
        #expect(isClose(left.shape.distance(to: right.shape), 0.43))

        let turnedA = OrientedBox(center: Vec2(x: 0, z: 0), width: 1.2, depth: 0.7, yawDegrees: 23)
        let turnedB = OrientedBox(center: Vec2(x: 1.9, z: 0.8), width: 0.8, depth: 0.5, yawDegrees: 71)
        #expect(isClose(turnedA.shape.distance(to: turnedB.shape), bruteForceDistance(turnedA, turnedB)))
        #expect(turnedA.shape.distance(to: turnedB.shape) > 0.1)
    }

    @Test func overlappingShapesHaveZeroDistance() {
        let a = OrientedBox(center: .zero, width: 1, depth: 1, yawDegrees: 10)
        let b = OrientedBox(center: Vec2(x: 0.5, z: 0.2), width: 1, depth: 1, yawDegrees: 50)
        #expect(a.shape.distance(to: b.shape) == 0)
    }

    @Test func minimumTranslationSeparatesBoxes() throws {
        let fixed = OrientedBox(center: .zero, width: 2, depth: 1, yawDegrees: 0)
        let moving = OrientedBox(center: Vec2(x: 1.3, z: 0.1), width: 1, depth: 1, yawDegrees: 0)
        let translation = try #require(moving.shape.minimumTranslation(awayFrom: fixed.shape))
        #expect(isClose(translation, Vec2(x: 0.2, z: 0)))

        let rotated = OrientedBox(center: Vec2(x: 0.9, z: 0.4), width: 0.8, depth: 0.6, yawDegrees: 33)
        let push = try #require(rotated.shape.minimumTranslation(awayFrom: fixed.shape))
        let moved = OrientedBox(
            center: rotated.center + push * 1.000_001, width: 0.8, depth: 0.6, yawDegrees: 33)
        #expect(!moved.shape.overlaps(fixed.shape))
        #expect(push.dot(rotated.center - fixed.center) > 0)
    }

    @Test func minimumTranslationIsNilWhenApart() {
        let a = OrientedBox(center: .zero, width: 1, depth: 1, yawDegrees: 0)
        let b = OrientedBox(center: Vec2(x: 3, z: 0), width: 1, depth: 1, yawDegrees: 0)
        #expect(a.shape.minimumTranslation(awayFrom: b.shape) == nil)
    }

    @Test func containsAreaCentroidAndBoundingBox() {
        let shape = OrientedBox(center: Vec2(x: 1, z: 2), width: 2, depth: 1, yawDegrees: 0).shape
        #expect(shape.contains(Vec2(x: 1.9, z: 2.4)))
        #expect(shape.contains(Vec2(x: 2, z: 2)))
        #expect(!shape.contains(Vec2(x: 2.1, z: 2)))
        #expect(isClose(shape.area, 2))
        #expect(isClose(shape.centroid, Vec2(x: 1, z: 2)))
        #expect(shape.boundingBox == BoundingBox(min: Vec2(x: 0, z: 1.5), max: Vec2(x: 2, z: 2.5)))
    }

    /// Re-review N2: a point with a NaN or infinite coordinate is never inside, so a position computed badly before
    /// validation cannot read as contained.
    @Test func aNonFinitePointIsNotInside() {
        let shape = OrientedBox(center: Vec2(x: 1, z: 2), width: 2, depth: 1, yawDegrees: 0).shape
        #expect(!shape.contains(Vec2(x: .nan, z: 2)))
        #expect(!shape.contains(Vec2(x: 1, z: .nan)))
        #expect(!shape.contains(Vec2(x: .infinity, z: 2)))
        #expect(shape.contains(Vec2(x: 1, z: 2), edges: shape.edges))
        #expect(!shape.contains(Vec2(x: .nan, z: .nan), edges: shape.edges))
    }

    @Test func clockwiseInputIsStoredCounterclockwise() {
        let clockwise = ConvexShape(vertices: [
            Vec2(x: 0, z: 0), Vec2(x: 1, z: 0), Vec2(x: 1, z: 1), Vec2(x: 0, z: 1),
        ])
        #expect(Polygon(vertices: clockwise.vertices).isCounterclockwiseFromAbove)
    }

    private func bruteForceDistance(_ a: OrientedBox, _ b: OrientedBox) -> Double {
        let edgesA = [a.frontEdge, a.rightEdge, a.backEdge, a.leftEdge]
        let edgesB = [b.frontEdge, b.rightEdge, b.backEdge, b.leftEdge]
        let fromA = a.corners.flatMap { corner in edgesB.map { $0.distance(to: corner) } }
        let fromB = b.corners.flatMap { corner in edgesA.map { $0.distance(to: corner) } }
        return (fromA + fromB).min()!
    }
}
