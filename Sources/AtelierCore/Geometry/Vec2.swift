import Foundation

/// A point or direction on the floor plane, in meters.
///
/// The frame is spec section 3's: +x points right and +z points down the page in a plan view. Because +z points down,
/// a turn that looks counterclockwise from above has a *negative* `cross` product.
public struct Vec2: Codable, Sendable, Hashable {
    public var x: Double
    public var z: Double

    public init(x: Double, z: Double) {
        self.x = x
        self.z = z
    }

    public static let zero = Vec2(x: 0, z: 0)

    public static func + (lhs: Vec2, rhs: Vec2) -> Vec2 {
        Vec2(x: lhs.x + rhs.x, z: lhs.z + rhs.z)
    }

    public static func - (lhs: Vec2, rhs: Vec2) -> Vec2 {
        Vec2(x: lhs.x - rhs.x, z: lhs.z - rhs.z)
    }

    public static prefix func - (vector: Vec2) -> Vec2 {
        Vec2(x: -vector.x, z: -vector.z)
    }

    public static func * (vector: Vec2, scalar: Double) -> Vec2 {
        Vec2(x: vector.x * scalar, z: vector.z * scalar)
    }

    public static func * (scalar: Double, vector: Vec2) -> Vec2 {
        vector * scalar
    }

    public func dot(_ other: Vec2) -> Double {
        x * other.x + z * other.z
    }

    /// `x1 * z2 - z1 * x2`. Negative when `other` lies counterclockwise of `self` as seen from above.
    public func cross(_ other: Vec2) -> Double {
        x * other.z - z * other.x
    }

    public var length: Double {
        (x * x + z * z).squareRoot()
    }

    /// The unit vector in this direction, or `.zero` for the zero vector.
    public var normalized: Vec2 {
        let length = self.length
        return length > 0 ? Vec2(x: x / length, z: z / length) : .zero
    }

    /// This vector rotated about +Y, counterclockwise as seen from above. `(0, 1)` rotated by 90 is `(1, 0)`.
    public func rotated(byDegrees degrees: Double) -> Vec2 {
        let radians = degrees * .pi / 180
        let cosine = cos(radians)
        let sine = sin(radians)
        return Vec2(x: x * cosine + z * sine, z: -x * sine + z * cosine)
    }

    public func distance(to other: Vec2) -> Double {
        (self - other).length
    }

    /// Whether both components are finite (neither NaN nor infinite).
    public var isFinite: Bool {
        x.isFinite && z.isFinite
    }
}
