import AtelierCore
import Foundation

/// How the studio reads a finding's numbers, shared by the inspector and Compare All's cells so the two name the same
/// measurement in the same words (decision 263).
public enum FindingText {
    /// The finding's telling measurement, `RuleFinding.tellingMeasurement`: the first outside its acceptable range,
    /// else the lowest-scoring of those with both ranges, else the first; `nil` with none (decision 1400).
    public static func tellingMeasurement(of finding: RuleFinding) -> RuleMeasurement? {
        finding.tellingMeasurement
    }

    /// Whether `measurement` falls outside its acceptable range.
    public static func isFailing(_ measurement: RuleMeasurement) -> Bool {
        measurement.acceptable.map { !$0.contains(measurement.value) } ?? false
    }

    /// A measured value: a length in feet and inches, an angle in whole degrees, a ratio to two decimals.
    public static func value(_ measurement: RuleMeasurement) -> String {
        value(measurement.value, unit: measurement.unit)
    }

    public static func value(_ value: Double, unit: RuleMeasurement.Unit) -> String {
        switch unit {
        case .meters: Length.feetAndInches(value)
        case .degrees: String(format: "%.0f°", value)
        case .ratio: String(format: "%.2f", value)
        }
    }
}
