import AtelierCore
import Foundation
import simd

/// A camera that circles a point of the room, moved by fingers (decision 1469). Angles are degrees, lengths meters.
public struct OrbitCamera: Sendable, Equatable {
    /// The point looked at.
    public var target: SIMD3<Float>
    /// Where the camera stands around the target, in the room's yaw: 0 on its +z side, 90 on its +x side.
    public var yaw: Double
    /// How far above the horizon it stands.
    public var pitch: Double
    public var distance: Double

    /// The camera's vertical field of view.
    public static let fieldOfView = 40.0
    static let pitches = 5.0...89.0
    private let distances: ClosedRange<Double>

    /// A three-quarter view from above that shows all of `room` in a view `aspect` times as wide as it is high.
    public init(framing room: Room, aspect: Double) {
        let xs = room.outline.map(\.x)
        let zs = room.outline.map(\.z)
        let low = (x: xs.min() ?? 0, z: zs.min() ?? 0)
        let high = (x: xs.max() ?? 1, z: zs.max() ?? 1)
        let height = room.ceilingHeight
        target = SIMD3(Float((low.x + high.x) / 2), Float(height * 0.3), Float((low.z + high.z) / 2))
        yaw = 33
        pitch = 48
        // The sphere around the target that holds the room, and a little more, fits the narrower of the view's two angles.
        let radius = 1.05 * hypot(hypot(high.x - low.x, high.z - low.z) / 2, height * 0.7)
        let vertical = Self.fieldOfView * .pi / 360
        let half = min(vertical, atan(tan(vertical) * max(aspect, 0.1)))
        distance = max(radius, 0.5) / sin(half)
        distances = 0.5...(distance * 2.5)
    }

    public var position: SIMD3<Float> {
        let (yaw, pitch) = (yaw * .pi / 180, pitch * .pi / 180)
        return target
            + Float(distance) * SIMD3(Float(sin(yaw) * cos(pitch)), Float(sin(pitch)), Float(cos(yaw) * cos(pitch)))
    }

    /// Which of `room`'s walls stand between the camera and the room, in the room's order: those it is outside of. The
    /// 3D view leaves them out, so a near wall never hides what stands against it (decision 1470).
    public func isOutside(wallsOf room: Room) -> [Bool] {
        let camera = Vec2(x: Double(position.x), z: Double(position.z))
        let outline = room.outline
        // Twice the outline's signed area: a point inside lies on the side of each wall that has its sign.
        let area = outline.indices.reduce(0) { sum, index in
            sum + outline[index].cross(outline[(index + 1) % outline.count])
        }
        return room.walls.map { ($0.end - $0.start).cross(camera - $0.start) * area < 0 }
    }

    /// One finger dragged by `x` and `y` points: the room turns with the finger.
    public mutating func orbit(x: Double, y: Double) {
        yaw = Angle.normalized(yaw - x * 0.4)
        pitch = min(max(pitch + y * 0.3, Self.pitches.lowerBound), Self.pitches.upperBound)
    }

    /// One step around the room, for VoiceOver (decision 1712): to the right turns it as a finger dragged right does.
    public mutating func step(right: Bool) {
        yaw = Angle.normalized(yaw + (right ? -Self.stepDegrees : Self.stepDegrees))
    }

    /// Changeable.
    static let stepDegrees = 15.0

    /// Fingers spread by `scale`: above 1 comes closer.
    public mutating func zoom(by scale: Double) {
        guard scale > 0, scale.isFinite else { return }
        distance = min(max(distance / scale, distances.lowerBound), distances.upperBound)
    }

    /// Two fingers dragged by `x` and `y` points in a view `height` points high: the floor moves with the fingers.
    public mutating func pan(x: Double, y: Double, viewHeight height: Double) {
        guard height > 0 else { return }
        let metersPerPoint = 2 * distance * tan(Self.fieldOfView * .pi / 360) / height
        let turn = yaw * .pi / 180
        let right = SIMD3(Float(cos(turn)), 0, Float(-sin(turn)))
        let toward = SIMD3(Float(sin(turn)), 0, Float(cos(turn)))
        target -= right * Float(x * metersPerPoint)
        target -= toward * Float(y * metersPerPoint / max(sin(pitch * .pi / 180), 0.3))
    }
}
