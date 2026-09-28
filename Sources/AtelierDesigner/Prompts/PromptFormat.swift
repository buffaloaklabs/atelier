import AtelierCore
import Foundation

/// How numbers are written in prompts: meters to two decimals, degrees and percentages whole. No imperial units, since
/// every number a model sees must be one it can use directly in its answer.
enum PromptFormat {
    /// `0.91` → `"0.91"`.
    static func number(_ value: Double) -> String {
        String(format: "%.2f", value)
    }

    /// `0.91` → `"0.91 m"`.
    static func meters(_ value: Double) -> String {
        "\(number(value)) m"
    }

    /// A point as `(x, z)`.
    static func point(_ point: Vec2) -> String {
        "(\(number(point.x)), \(number(point.z)))"
    }

    /// `15` → `"15°"`.
    static func degrees(_ value: Double) -> String {
        String(format: "%.0f°", value)
    }

    /// `0.667` → `"67%"`.
    static func percent(_ value: Double) -> String {
        String(format: "%.0f%%", value * 100)
    }

    /// A range of meters in words: `"at least 0.91 m"`, `"at most 0.15 m"` or `"0.41–0.46 m"`.
    static func meters(_ range: ClosedRange<Double>) -> String {
        bounded(range, format: number) + " m"
    }

    /// A range of shares as percentages: `"at most 67%"` or `"20–50%"`.
    static func percent(_ range: ClosedRange<Double>) -> String {
        bounded(range) { String(format: "%.0f", $0 * 100) } + "%"
    }

    /// A range of plain ratios to two decimals: `"at least 1.00"` or `"1.50–2.00"`.
    static func ratio(_ range: ClosedRange<Double>) -> String {
        bounded(range, format: number)
    }

    /// A range of degrees: `"at most 15°"`.
    static func degrees(_ range: ClosedRange<Double>) -> String {
        bounded(range) { String(format: "%.0f", $0) } + "°"
    }

    private static func bounded(_ range: ClosedRange<Double>, format: (Double) -> String) -> String {
        switch (range.lowerBound > 0 && range.lowerBound.isFinite, range.upperBound.isFinite) {
        case (true, false): "at least \(format(range.lowerBound))"
        case (false, true): "at most \(format(range.upperBound))"
        case (true, true): "\(format(range.lowerBound))–\(format(range.upperBound))"
        case (false, false): "any"
        }
    }

    /// The yaw that faces along `direction` (yaw 0 faces +z, yaw 90 faces +x), in [0, 360).
    static func yaw(facing direction: Vec2) -> Double {
        let degrees = (atan2(direction.x, direction.z) * 180 / .pi).rounded()
        return Angle.normalized(degrees)
    }

    /// An axis name for a direction along an axis (`"+x"`), or the direction as a vector otherwise.
    static func direction(_ direction: Vec2) -> String {
        let axes: [(Vec2, String)] = [
            (Vec2(x: 1, z: 0), "+x"), (Vec2(x: -1, z: 0), "-x"), (Vec2(x: 0, z: 1), "+z"), (Vec2(x: 0, z: -1), "-z"),
        ]
        if let axis = axes.first(where: { $0.0.dot(direction.normalized) > 0.9999 }) { return axis.1 }
        return point(direction.normalized)
    }
}
