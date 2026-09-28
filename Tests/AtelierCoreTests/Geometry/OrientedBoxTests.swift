import Testing

@testable import AtelierCore

struct OrientedBoxTests {
    let box = OrientedBox(center: .zero, width: 2.0, depth: 1.0, yawDegrees: 0)

    @Test func frontEdgeAtYawZeroFacesPlusZ() {
        let edge = box.frontEdge
        let ends = [edge.a, edge.b]
        #expect(ends.contains { isClose($0, Vec2(x: -1, z: 0.5)) })
        #expect(ends.contains { isClose($0, Vec2(x: 1, z: 0.5)) })
        #expect(isClose(box.forward, Vec2(x: 0, z: 1)))
    }

    @Test func yaw90FacesPlusXAndSpansDepthAlongX() {
        let turned = OrientedBox(center: .zero, width: 2.0, depth: 1.0, yawDegrees: 90)
        #expect(isClose(turned.forward, Vec2(x: 1, z: 0)))
        let bounds = turned.shape.boundingBox
        #expect(isClose(bounds.max.x - bounds.min.x, 1.0))
        #expect(isClose(bounds.max.z - bounds.min.z, 2.0))
    }

    @Test func cornersRunFrontLeftFrontRightBackRightBackLeftCounterclockwise() {
        let corners = box.corners
        #expect(isClose(corners[0], Vec2(x: -1, z: 0.5)))
        #expect(isClose(corners[1], Vec2(x: 1, z: 0.5)))
        #expect(isClose(corners[2], Vec2(x: 1, z: -0.5)))
        #expect(isClose(corners[3], Vec2(x: -1, z: -0.5)))
        #expect(Polygon(vertices: corners).isCounterclockwiseFromAbove)
    }

    @Test func zoneInFrontSitsAgainstTheFrontEdge() {
        let zone = box.zone(inFront: 0.5)
        #expect(isClose(zone.center, Vec2(x: 0, z: 0.75)))
        #expect(isClose(zone.depth, 0.5))
        #expect(isClose(zone.width, 2.0))
        #expect(zone.yawDegrees == box.yawDegrees)
    }

    @Test func zonesBehindAndBesideAreOnTheirSides() {
        #expect(isClose(box.zone(behind: 0.4).center, Vec2(x: 0, z: -0.7)))
        #expect(isClose(box.zone(rightOf: 0.4).center, Vec2(x: 1.2, z: 0)))
        #expect(isClose(box.zone(leftOf: 0.4).center, Vec2(x: -1.2, z: 0)))
        #expect(isClose(box.zone(rightOf: 0.4).depth, 1.0))
    }

    @Test func expandedGrowsEachSideIndependently() {
        let grown = box.expanded(front: 0.3, back: 0.1, left: 0, right: 0.2)
        #expect(isClose(grown.width, 2.2))
        #expect(isClose(grown.depth, 1.4))
        #expect(isClose(grown.frontEdge.a.z, 0.8))
        #expect(isClose(grown.backEdge.a.z, -0.6))
        #expect(isClose(grown.center, Vec2(x: 0.1, z: 0.1)))
    }

    @Test func edgesOfARotatedBoxMatchItsCorners() {
        let turned = OrientedBox(center: Vec2(x: 1, z: 2), width: 1.2, depth: 0.8, yawDegrees: 37)
        let corners = turned.corners
        #expect(turned.frontEdge == Segment(a: corners[0], b: corners[1]))
        #expect(turned.rightEdge == Segment(a: corners[1], b: corners[2]))
        #expect(turned.backEdge == Segment(a: corners[2], b: corners[3]))
        #expect(turned.leftEdge == Segment(a: corners[3], b: corners[0]))
        #expect(isClose(turned.right.dot(turned.forward), 0))
    }
}
