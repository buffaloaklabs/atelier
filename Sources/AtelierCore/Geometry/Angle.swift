import Foundation

/// Helpers for angles in degrees.
public enum Angle {
    /// `degrees` moved into [0, 360), for output from a model or a user edit before it becomes part of a contract.
    ///
    /// Contract files store yaw in [0, 360) and validation reports anything else as an issue rather than fixing it,
    /// so call this before building a contract from a number that may be out of range. Non-finite input comes back
    /// unchanged, for validation to report.
    public static func normalized(_ degrees: Double) -> Double {
        guard degrees.isFinite else { return degrees }
        var result = degrees.truncatingRemainder(dividingBy: 360)
        if result < 0 { result += 360 }
        if result >= 360 { result -= 360 }
        return result == 0 ? 0 : result
    }
}
