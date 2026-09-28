import Foundation

/// A circular sector on the floor plane, such as a door's swing.
///
/// Angles use the yaw convention: the direction at angle θ is `Vec2(x: 0, z: 1).rotated(byDegrees: θ)`, so 0 points
/// along +z and 90 along +x. A positive sweep runs counterclockwise as seen from above, a negative one clockwise.
public struct Sector: Codable, Sendable, Hashable {
    public var center: Vec2
    public var radius: Double
    public var startDegrees: Double
    public var sweepDegrees: Double

    public init(center: Vec2, radius: Double, startDegrees: Double, sweepDegrees: Double) {
        self.center = center
        self.radius = radius
        self.startDegrees = startDegrees
        self.sweepDegrees = sweepDegrees
    }

    /// The unit vector at `degrees` in the yaw convention.
    public static func direction(atDegrees degrees: Double) -> Vec2 {
        Vec2(x: 0, z: 1).rotated(byDegrees: degrees)
    }

    /// The sector approximated by its center and `segments + 1` points on the arc. Only sweeps of at most 180° are
    /// convex, so larger sweeps are clamped to 180°.
    public func shape(segments: Int = 12) -> ConvexShape {
        let count = max(segments, 1)
        let sweep = min(max(sweepDegrees, -180), 180)
        let arc = (0...count).map { step in
            center + Sector.direction(atDegrees: startDegrees + sweep * Double(step) / Double(count)) * radius
        }
        return ConvexShape(vertices: [center] + arc)
    }
}
