import Foundation

/// A 4 × 4 affine transform stored column-major, as ARKit's and RoomPlan's `simd_float4x4` values are written into
/// capture files.
struct Transform4: Sendable, Equatable {
    /// Sixteen values, column-major: `values[column * 4 + row]`.
    var values: [Double]

    /// `nil` unless `values` holds exactly sixteen finite numbers.
    init?(_ values: [Double]) {
        guard values.count == 16, values.allSatisfy(\.isFinite) else { return nil }
        self.values = values
    }

    static let identity = Transform4(columns: (1, 0, 0), (0, 1, 0), (0, 0, 1), translation: (0, 0, 0))

    /// A rigid transform from its three axis columns and its translation.
    init(columns x: Point3, _ y: Point3, _ z: Point3, translation t: Point3) {
        values = [x.x, x.y, x.z, 0, y.x, y.y, y.z, 0, z.x, z.y, z.z, 0, t.x, t.y, t.z, 1]
    }

    /// A rigid transform whose local x runs along `xAxis` and local y along `yAxis` (both unit and perpendicular), with
    /// local z completing a right-handed frame, placed at `origin`.
    init(xAxis: Point3, yAxis: Point3, origin: Point3) {
        self.init(columns: xAxis, yAxis, cross3(xAxis, yAxis), translation: origin)
    }

    func column(_ index: Int) -> Point3 {
        (values[index * 4], values[index * 4 + 1], values[index * 4 + 2])
    }

    var translation: Point3 {
        column(3)
    }

    func apply(_ point: Point3) -> Point3 {
        let x = column(0)
        let y = column(1)
        let z = column(2)
        let t = column(3)
        return (
            x.x * point.x + y.x * point.y + z.x * point.z + t.x,
            x.y * point.x + y.y * point.y + z.y * point.z + t.y,
            x.z * point.x + y.z * point.y + z.z * point.z + t.z
        )
    }

    /// Applies the linear part only, for directions.
    func applyDirection(_ direction: Point3) -> Point3 {
        let x = column(0)
        let y = column(1)
        let z = column(2)
        return (
            x.x * direction.x + y.x * direction.y + z.x * direction.z,
            x.y * direction.x + y.y * direction.y + z.y * direction.z,
            x.z * direction.x + y.z * direction.y + z.z * direction.z
        )
    }

    /// `self` applied after `other`.
    func concatenating(_ other: Transform4) -> Transform4 {
        let columns = (0..<4).map { index -> [Double] in
            let column = other.column(index)
            let w = other.values[index * 4 + 3]
            let linear = applyDirection(column)
            let t = translation
            return [linear.x + t.x * w, linear.y + t.y * w, linear.z + t.z * w, w]
        }
        return Transform4(unchecked: columns.flatMap { $0 })
    }

    private init(unchecked values: [Double]) {
        self.values = values
    }
}

func cross3(_ a: Point3, _ b: Point3) -> Point3 {
    (a.y * b.z - a.z * b.y, a.z * b.x - a.x * b.z, a.x * b.y - a.y * b.x)
}

func dot3(_ a: Point3, _ b: Point3) -> Double {
    a.x * b.x + a.y * b.y + a.z * b.z
}

func norm3(_ a: Point3) -> Double {
    dot3(a, a).squareRoot()
}

/// The floor-plane part of a 3D point or direction.
func planPoint(_ point: Point3) -> Vec2 {
    Vec2(x: point.x, z: point.z)
}
