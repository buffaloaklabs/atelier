import AtelierCore
import Foundation

/// How the studio's style fit panel reads a `ProfileFit` and a report's deferrals, in the words of the CLI's
/// `atelier profiles fit` and `atelier check --profile`, so the app and the CLI agree (decision 286). A length is in
/// feet and inches, a count as the CLI prints it, a share as a percentage rather than a fraction (decision 1250), and a
/// density of lamps per 100 sq ft rather than per 10 m². Settings' Taste tab and `atelier taste` write targets the same
/// way.
public enum StyleFitText {
    /// One targeted reading as the panel shows it.
    public struct Row: Sendable, Equatable {
        public enum Status: Sendable, Equatable {
            /// The reading meets its target.
            case inside
            /// The reading misses its target by `miss`, over its unit's scale and capped at 1.
            case outside(miss: Double)
            /// The layout holds nothing the reading measures.
            case nothingToMeasure
        }

        public var measure: TendencyMeasure
        /// The reading in words for people: "Seats with a table and lamp".
        public var name: String
        /// The CLI's name for the reading, the measure's raw value: "seatsServed"; the row's help text.
        public var id: String
        /// "at least 85%", "at most 0′ 6″", "45% to 75%", "exactly 1".
        public var target: String
        /// "62%", "1′ 4″", "n/a"; "just under 85%" for one outside its target that rounds to its bound.
        public var reading: String
        public var status: Status

        /// "inside", "outside" or "nothing to measure", as the CLI says it.
        public var statusText: String {
            switch status {
            case .inside: "inside"
            case .outside: "outside"
            case .nothingToMeasure: "nothing to measure"
            }
        }

        /// "miss 0.26" when the target is missed; `nil` otherwise.
        public var missText: String? {
            guard case .outside(let miss) = status else { return nil }
            return StyleFitText.miss(miss)
        }
    }

    /// The rows of the readings the fit's profile targets, in `TendencyMeasure`'s order; none with no profile.
    public static func rows(_ fit: ProfileFit) -> [Row] {
        fit.readings.compactMap { reading in
            guard let target = reading.target else { return nil }
            let status: Row.Status =
                switch (reading.inside, reading.miss) {
                case (true?, _): .inside
                case (false?, let miss?): .outside(miss: miss)
                case (false?, nil): .outside(miss: 1)
                case (nil, _): .nothingToMeasure
                }
            return Row(
                measure: reading.measure, name: name(of: reading.measure), id: reading.measure.rawValue,
                target: Self.target(target), reading: words(reading, against: target), status: status)
        }
    }

    /// A miss in words: "miss 0.26", or "miss under 0.01" for one that would read as none (decision 1486).
    public static func miss(_ miss: Double) -> String {
        let text = String(format: "%.2f", miss)
        return miss > 0 && text == "0.00" ? "miss under 0.01" : "miss \(text)"
    }

    /// The reading's value, told apart from the bound it misses when both round to the same words (decision 1486).
    private static func words(_ reading: TendencyReading, against target: Tendency) -> String {
        let text = value(reading.value, of: reading.measure)
        guard reading.inside == false, let value = reading.value else { return text }
        func looksEqual(_ limit: Double) -> Bool {
            text == Self.value(limit, of: reading.measure)
                || bound(value, of: reading.measure) == bound(limit, of: reading.measure)
        }
        if let minimum = target.minimum, value < minimum, looksEqual(minimum) { return "just under \(text)" }
        if let maximum = target.maximum, value > maximum, looksEqual(maximum) { return "just over \(text)" }
        return text
    }

    /// A reading's name in words (`TendencyMeasure.displayName`, which `atelier profiles fit` prints too), as the
    /// inspector's findings name their rules in words; the row keeps the raw value (`seatsServed`) as its help text.
    public static func name(of measure: TendencyMeasure) -> String {
        measure.displayName
    }

    /// "5 of 7 targets met, mean miss 0.12", as the CLI's header says it; "nothing to measure" when no target has a
    /// reading.
    public static func summary(_ fit: ProfileFit) -> String {
        guard fit.targeted > 0 else { return "nothing to measure" }
        return "\(fit.inside) of \(fit.targeted) targets met, mean miss \(String(format: "%.2f", fit.miss))"
    }

    /// A target in the CLI's words: `at least`, `at most`, `<minimum> to <maximum>` or `exactly`, each value in the
    /// measure's unit as `value(_:of:)` writes it.
    public static func target(_ target: Tendency) -> String {
        let measure = target.measure
        switch (target.minimum, target.maximum) {
        case (let minimum?, let maximum?):
            return minimum == maximum
                ? "exactly \(bound(minimum, of: measure))"
                : "\(bound(minimum, of: measure)) to \(bound(maximum, of: measure))"
        case (let minimum?, nil): return "at least \(bound(minimum, of: measure))"
        case (nil, let maximum?): return "at most \(bound(maximum, of: measure))"
        case (nil, nil): return "any"
        }
    }

    /// A reading's value: a distance in feet and inches, a density per 100 sq ft to two decimals, a share as a whole
    /// percentage, and a count as a whole number when it is one, else to two decimals; "n/a" with nothing to measure.
    public static func value(_ value: Double?, of measure: TendencyMeasure) -> String {
        guard let value else { return "n/a" }
        switch measure.unit {
        case .meters: return Length.feetAndInches(value)
        case .perTenSquareMeters: return String(format: "%.2f per 100 sq ft", perHundredSquareFeet(value))
        case .count where value == value.rounded(): return String(format: "%.0f", value)
        case .count: return String(format: "%.2f", value)
        case .ratio: return percent(value)
        }
    }

    /// A target's bound: as `value(_:of:)`, but a density or count without trailing zeros ("at least 85%", "exactly 1").
    static func bound(_ value: Double, of measure: TendencyMeasure) -> String {
        switch measure.unit {
        case .meters: Length.feetAndInches(value)
        case .perTenSquareMeters: "\(number(perHundredSquareFeet(value))) per 100 sq ft"
        case .count: number(value)
        case .ratio: percent(value)
        }
    }

    /// A share as a whole percentage: "57%" for 0.57.
    static func percent(_ share: Double) -> String { "\(Int((share * 100).rounded()))%" }

    /// A number to two decimals with trailing zeros dropped, as the CLI's `ReportFormatter.number` writes it; the two
    /// are kept alike by hand, since `AtelierStudio` does not import `AtelierDesigner`.
    static func number(_ value: Double) -> String {
        var text = String(format: "%.2f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }

    /// Square meters in 100 square feet: 100 × 0.3048².
    static let squareMetersPerHundredSquareFeet = 9.290304

    /// A density per 10 m² as one per 100 sq ft.
    static func perHundredSquareFeet(_ perTenSquareMeters: Double) -> Double {
        perTenSquareMeters * squareMetersPerHundredSquareFeet / 10
    }

    /// A deferral as `atelier check --profile` lists it, the same text as `ReportFormatter.deferralLine`, kept alike by
    /// hand: "DEFERRED balance → symmetry (sofa-1), scored 0.62, balance
    /// deferred 40%".
    public static func deferralLine(_ deferral: RuleDeferral) -> String {
        var line = "DEFERRED \(deferral.ruleID) → \(deferral.dimension.rawValue)"
        if !deferral.itemIDs.isEmpty { line += " (\(deferral.itemIDs.joined(separator: ", ")))" }
        if let score = deferral.score { line += ", scored \(String(format: "%.2f", score))" }
        if let share = deferral.share { line += ", \(deferral.ruleID) deferred \(Int((share * 100).rounded()))%" }
        return line
    }
}
