import Foundation

/// A rectangle on the floor plane with a facing: an item's footprint.
///
/// `width` runs along the local x axis and `depth` along the local z axis. The front faces local +z, so at yaw 0 the
/// front faces +z (down the page) and at yaw 90 it faces +x. "Left" and "right" are as seen by someone standing in
/// front of the box looking at its front, which puts `right` on local +x.
public struct OrientedBox: Codable, Sendable, Hashable {
    public var center: Vec2
    public var width: Double
    public var depth: Double
    public var yawDegrees: Double

    public init(center: Vec2, width: Double, depth: Double, yawDegrees: Double) {
        self.center = center
        self.width = width
        self.depth = depth
        self.yawDegrees = yawDegrees
    }

    /// The unit vector the front faces.
    public var forward: Vec2 {
        Vec2(x: 0, z: 1).rotated(byDegrees: yawDegrees)
    }

    /// The unit vector along local +x.
    public var right: Vec2 {
        Vec2(x: 1, z: 0).rotated(byDegrees: yawDegrees)
    }

    /// Front-left, front-right, back-right, back-left. This order runs counterclockwise as seen from above.
    public var corners: [Vec2] {
        let halfForward = forward * (depth / 2)
        let halfRight = right * (width / 2)
        return [
            center + halfForward - halfRight,
            center + halfForward + halfRight,
            center - halfForward + halfRight,
            center - halfForward - halfRight,
        ]
    }

    /// From front-left to front-right.
    public var frontEdge: Segment {
        let corners = self.corners
        return Segment(a: corners[0], b: corners[1])
    }

    /// From front-right to back-right.
    public var rightEdge: Segment {
        let corners = self.corners
        return Segment(a: corners[1], b: corners[2])
    }

    /// From back-right to back-left.
    public var backEdge: Segment {
        let corners = self.corners
        return Segment(a: corners[2], b: corners[3])
    }

    /// From back-left to front-left.
    public var leftEdge: Segment {
        let corners = self.corners
        return Segment(a: corners[3], b: corners[0])
    }

    public var shape: ConvexShape {
        ConvexShape(vertices: corners)
    }

    /// This box grown outward by the given distance on each side. Negative values shrink it.
    public func expanded(front: Double = 0, back: Double = 0, left: Double = 0, right: Double = 0) -> OrientedBox {
        let shift = forward * ((front - back) / 2) + self.right * ((right - left) / 2)
        return OrientedBox(
            center: center + shift,
            width: width + left + right,
            depth: depth + front + back,
            yawDegrees: yawDegrees
        )
    }

    /// The rectangle `depth` deep directly in front of the front edge, as wide as this box.
    public func zone(inFront depth: Double) -> OrientedBox {
        OrientedBox(
            center: center + forward * ((self.depth + depth) / 2), width: width, depth: depth, yawDegrees: yawDegrees)
    }

    /// The rectangle `depth` deep directly behind the back edge, as wide as this box.
    public func zone(behind depth: Double) -> OrientedBox {
        OrientedBox(
            center: center - forward * ((self.depth + depth) / 2), width: width, depth: depth, yawDegrees: yawDegrees)
    }

    /// The rectangle `width` wide directly beyond the left edge, as deep as this box.
    public func zone(leftOf width: Double) -> OrientedBox {
        OrientedBox(
            center: center - right * ((self.width + width) / 2), width: width, depth: depth, yawDegrees: yawDegrees)
    }

    /// The rectangle `width` wide directly beyond the right edge, as deep as this box.
    public func zone(rightOf width: Double) -> OrientedBox {
        OrientedBox(
            center: center + right * ((self.width + width) / 2), width: width, depth: depth, yawDegrees: yawDegrees)
    }
}
