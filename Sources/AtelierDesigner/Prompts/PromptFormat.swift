import AtelierCore
import Foundation

/// How numbers are written in prompts: meters to two decimals, degrees and percentages whole. No imperial units, since
/// every number a model sees must be one it can use directly in its answer.
enum PromptFormat {
    /// `0.91` → `"0.91"`.
    /// Words joined as a person lists them: "A", "A and B", "A, B and C".
    static func list(_ words: [String]) -> String {
        switch words.count {
        case 0: ""
        case 1: words[0]
        default: words.dropLast().joined(separator: ", ") + " and " + words[words.count - 1]
        }
    }

    static func number(_ value: Double) -> String {
        let rounded = (value * 100).rounded() / 100
        return String(format: "%.2f", rounded == 0 ? 0 : rounded)
    }

    /// `0.91` → `"0.91 m"`.
    static func meters(_ value: Double) -> String {
        "\(number(value)) m"
    }

    /// `0.305` → `"0.305 m"`: three decimals, for a value two would round, such as half a path's width.
    static func preciseMeters(_ value: Double) -> String {
        let rounded = (value * 1000).rounded() / 1000
        return String(format: "%.3f m", rounded == 0 ? 0 : rounded)
    }

    /// A point as `(x, z)`.
    static func point(_ point: Vec2) -> String {
        "(\(number(point.x)), \(number(point.z)))"
    }

    /// A polygon's vertices as `(x, z)` points, dropping any vertex that prints the same as the one before it and a
    /// last vertex that repeats the first.
    static func points(_ vertices: [Vec2]) -> String {
        var printed: [String] = []
        for vertex in vertices {
            let text = point(vertex)
            if printed.last != text { printed.append(text) }
        }
        if printed.count > 1, printed.last == printed.first { printed.removeLast() }
        return printed.joined(separator: ", ")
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
        let lower = range.lowerBound
        let upper = range.upperBound
        if !upper.isFinite { return lower.isFinite ? "at least \(format(lower))" : "any" }
        return lower > 0 && lower.isFinite ? "\(format(lower))–\(format(upper))" : "at most \(format(upper))"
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
