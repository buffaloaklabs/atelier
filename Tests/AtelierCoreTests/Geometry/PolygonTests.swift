import Testing

@testable import AtelierCore

struct PolygonTests {
    @Test func lShapedOutlineIsCounterclockwiseWithNegativeShoelace() {
        #expect(lShapedOutline.signedArea < 0)
        #expect(lShapedOutline.isCounterclockwiseFromAbove)
        #expect(lShapedOutline.isSimple)
        #expect(lShapedOutline.edges.count == 6)
    }

    @Test func pointInNotchIsOutside() {
        #expect(!lShapedOutline.contains(Vec2(x: 5, z: 1)))
        #expect(lShapedOutline.contains(Vec2(x: 5, z: 3)))
        #expect(lShapedOutline.contains(Vec2(x: 2, z: 1)))
    }

    @Test func boxInsideBoundingBoxButInNotchIsNotContained() {
        let box = OrientedBox(center: Vec2(x: 4.75, z: 1.0), width: 1.0, depth: 1.0, yawDegrees: 0)
        #expect(lShapedOutline.boundingBox.contains(box.shape.boundingBox))
        #expect(!lShapedOutline.contains(box.shape, tolerance: 0.01))
    }

    @Test func boxWithCornersInsideButSpanningTheNotchIsNotContained() {
        // A thin box from (3.0, 1.0) to (4.5, 2.5): both ends are in the room, its middle crosses the notch.
        let box = OrientedBox(center: Vec2(x: 3.75, z: 1.75), width: 0.1, depth: 2.12, yawDegrees: 45)
        #expect(box.corners.allSatisfy { lShapedOutline.contains($0) })
        #expect(!lShapedOutline.contains(box.shape, tolerance: 0.01))
    }

    @Test func boxAt45DegreesWithCornerThroughWallIsNotContained() {
        let square = OrientedBox(center: Vec2(x: 0.7, z: 2.5), width: 1.2, depth: 1.2, yawDegrees: 0)
        #expect(lShapedOutline.contains(square.shape, tolerance: 0.01))
        let turned = OrientedBox(center: Vec2(x: 0.7, z: 2.5), width: 1.2, depth: 1.2, yawDegrees: 45)
        #expect(!lShapedOutline.contains(turned.shape, tolerance: 0.01))
    }

    @Test func boxWithinToleranceOfAWallIsContained() {
        let flush = OrientedBox(center: Vec2(x: 0.495, z: 2.5), width: 1.0, depth: 0.5, yawDegrees: 0)
        #expect(lShapedOutline.contains(flush.shape, tolerance: 0.01))
        let through = OrientedBox(center: Vec2(x: 0.48, z: 2.5), width: 1.0, depth: 0.5, yawDegrees: 0)
        #expect(!lShapedOutline.contains(through.shape, tolerance: 0.01))
    }

    @Test func toleranceIsEuclideanAtARightAngleCorner() {
        let room = rectangle(width: 4, depth: 4)
        // 9 mm through each of the two walls meeting at (0, 0): the corner is 12.7 mm outside the room.
        let intoCorner = OrientedBox(center: Vec2(x: 0.491, z: 0.491), width: 1, depth: 1, yawDegrees: 0)
        #expect(!room.contains(intoCorner.shape, tolerance: 0.01))
        // 9 mm through one wall only.
        let againstWall = OrientedBox(center: Vec2(x: 0.491, z: 0.6), width: 1, depth: 1, yawDegrees: 0)
        #expect(room.contains(againstWall.shape, tolerance: 0.01))
    }

    @Test func areaOfLShapeIsOuterMinusNotch() {
        #expect(isClose(lShapedOutline.area, 6.0 * 5.0 - 2.5 * 2.0))
    }

    @Test func centroidOfRectangleIsItsCenter() {
        #expect(isClose(rectangle(width: 4, depth: 2).centroid, Vec2(x: 2, z: 1)))
    }

    @Test func distanceToBoundaryIsToTheNearestWall() {
        #expect(isClose(lShapedOutline.distanceToBoundary(from: Vec2(x: 3, z: 1)), 0.5))
    }

    @Test func normalizedFixesClockwiseOrder() {
        let clockwise = Polygon(vertices: lShapedOutline.vertices.reversed())
        #expect(!clockwise.isCounterclockwiseFromAbove)
        let fixed = clockwise.normalized()
        #expect(fixed.isCounterclockwiseFromAbove)
        #expect(fixed.vertices.first == clockwise.vertices.first)
        #expect(isClose(fixed.area, 25))
    }

    @Test func normalizedDropsRepeatedClosingVertexAndCollinearPoints() {
        let messy = Polygon(vertices: [
            Vec2(x: 0, z: 0),
            Vec2(x: 0, z: 2),
            Vec2(x: 0, z: 4),
            Vec2(x: 3, z: 4),
            Vec2(x: 3, z: 4),
            Vec2(x: 3, z: 0),
            Vec2(x: 1.5, z: 0),
            Vec2(x: 0, z: 0),
        ])
        let clean = messy.normalized()
        #expect(
            clean.vertices == [Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: 3, z: 4), Vec2(x: 3, z: 0)])
    }

    @Test func normalizedCollapsesThreeCollinearPointsBelowAPolygon() {
        let line = Polygon(vertices: [Vec2(x: 0, z: 0), Vec2(x: 2, z: 0), Vec2(x: 4, z: 0)])
        #expect(line.normalized().vertices.count < 3)
    }

    @Test func bowTieIsNotSimple() {
        let bowTie = Polygon(vertices: [
            Vec2(x: 0, z: 0), Vec2(x: 2, z: 2), Vec2(x: 2, z: 0), Vec2(x: 0, z: 2),
        ])
        #expect(!bowTie.isSimple)
    }

    @Test func fewerThanThreeVerticesIsNotSimple() {
        #expect(!Polygon(vertices: [Vec2(x: 0, z: 0), Vec2(x: 1, z: 0)]).isSimple)
    }

    @Test func clippingTheLShapeToABoxKeepsOnlyTheRoomPart() {
        // A 2 × 2 box centered on the reflex corner (3.5, 2): three quarters of it are in the room.
        let box = OrientedBox(center: Vec2(x: 3.5, z: 2), width: 2, depth: 2, yawDegrees: 0).shape
        let clipped = lShapedOutline.clipped(to: box)
        #expect(isClose(clipped.area, 3))
        #expect(clipped.vertices.allSatisfy { lShapedOutline.contains($0) && box.contains($0) })
    }

    @Test func clippingIgnoresTheClipShapesWinding() {
        let counterclockwise = OrientedBox(center: Vec2(x: 3.5, z: 2), width: 2, depth: 2, yawDegrees: 0).shape.vertices
        let clockwise = Array(counterclockwise.reversed())
        #expect(shoelaceSum(clockwise) > 0)
        #expect(isClose(lShapedOutline.clipped(toConvex: clockwise).area, 3))
        #expect(isClose(lShapedOutline.clipped(toConvex: counterclockwise).area, 3))
    }

    @Test func clippingToABoxOutsideLeavesNothing() {
        let box = OrientedBox(center: Vec2(x: 5, z: 1), width: 1, depth: 1, yawDegrees: 0).shape
        #expect(lShapedOutline.clipped(to: box).area < 1e-12)
    }

    @Test func overlapsNeedsSharedArea() {
        let inNotch = OrientedBox(center: Vec2(x: 5, z: 1), width: 1, depth: 1, yawDegrees: 0).shape
        #expect(!lShapedOutline.overlaps(inNotch))
        let touching = OrientedBox(center: Vec2(x: 4.5, z: 1), width: 2, depth: 1, yawDegrees: 0).shape
        #expect(!lShapedOutline.overlaps(touching))
        let straddling = OrientedBox(center: Vec2(x: 3.5, z: 1), width: 1, depth: 1, yawDegrees: 0).shape
        #expect(lShapedOutline.overlaps(straddling))
        let inside = OrientedBox(center: Vec2(x: 1, z: 1), width: 0.5, depth: 0.5, yawDegrees: 30).shape
        #expect(lShapedOutline.overlaps(inside))
        let covering = OrientedBox(center: Vec2(x: 3, z: 2.5), width: 10, depth: 10, yawDegrees: 0).shape
        #expect(lShapedOutline.overlaps(covering))
    }

    /// A room 4 m square with partitions 0.1 m thick standing up from its bottom edge at each x of `partitions`, their
    /// tops at z = 1.
    private func partitioned(at partitions: [Double]) -> Polygon {
        var vertices = [Vec2(x: 0, z: 0), Vec2(x: 0, z: 4)]
        for x in partitions {
            vertices += [Vec2(x: x, z: 4), Vec2(x: x, z: 1), Vec2(x: x + 0.1, z: 1), Vec2(x: x + 0.1, z: 4)]
        }
        return Polygon(vertices: vertices + [Vec2(x: 4, z: 4), Vec2(x: 4, z: 0)])
    }

    /// The box from the left wall to x = `reach`, from z = 2 to z = 3, and its edge on that wall.
    private func reaching(_ reach: Double) -> (shape: ConvexShape, span: Segment) {
        let span = Segment(a: Vec2(x: 0, z: 2), b: Vec2(x: 0, z: 3))
        return (ConvexShape(vertices: [span.a, span.b, Vec2(x: reach, z: 3), Vec2(x: reach, z: 2)]), span)
    }

    @Test(
        arguments: [
            ([1.0], 2.0, 2), ([1.0, 1.5], 2.0, 3), ([1.0, 1.9], 2.0, 2), ([1.0], 1.1, 1), ([3.0], 2.0, 1),
        ] as [([Double], Double, Int)])
    func clippingFallsIntoItsPieces(partitions: [Double], reach: Double, count: Int) {
        let room = partitioned(at: partitions)
        let (shape, span) = reaching(reach)
        #expect(room.isSimple)
        let whole = room.clipped(to: shape)
        let pieces = whole.pieces(along: shape)
        #expect(pieces.count == count)
        #expect(abs(pieces.reduce(0) { $0 + $1.area } - whole.area) < 1e-9)
        #expect(pieces.allSatisfy { $0.isSimple && $0.isCounterclockwiseFromAbove })
        // The piece by the span ends at the first partition, or at the shape's own edge.
        let near = room.clipped(to: shape, reachedFrom: span)
        #expect(abs(near.area - min(partitions[0], reach)) < 1e-9)
        if count == 1 { #expect(near == whole) }
    }

    /// The same cut at any angle, with the outline's own edge along the shape's.
    @Test(arguments: [0.0, 17, 45, 133, 271])
    func clippingFallsIntoItsPiecesTurned(degrees: Double) {
        func turned(_ points: [Vec2]) -> [Vec2] {
            points.map { $0.rotated(byDegrees: degrees) + Vec2(x: 3.7, z: -1.3) }
        }
        let (shape, span) = reaching(2)
        let room = Polygon(vertices: turned(partitioned(at: [1]).vertices))
        let ends = turned([span.a, span.b])
        let near = room.clipped(
            to: ConvexShape(vertices: turned(shape.vertices)), reachedFrom: Segment(a: ends[0], b: ends[1]))
        #expect(abs(near.area - 1) < 1e-9)
    }

    /// A partition that covers only part of the shape's width leaves one piece, unchanged.
    @Test func aPartitionAcrossPartOfTheShapeLeavesItWhole() {
        let room = partitioned(at: [1])
        let span = Segment(a: Vec2(x: 0, z: 0.5), b: Vec2(x: 0, z: 1.5))
        let shape = ConvexShape(vertices: [span.a, span.b, Vec2(x: 2, z: 1.5), Vec2(x: 2, z: 0.5)])
        #expect(room.clipped(to: shape, reachedFrom: span) == room.clipped(to: shape))
        #expect(room.clipped(to: shape).pieces(along: shape).count == 1)
    }
}
