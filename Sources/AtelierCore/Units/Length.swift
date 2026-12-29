import Foundation

/// Conversions between meters, which every contract and computation uses, and the feet and inches shown to a person.
public enum Length {
    public static let metersPerInch = 0.0254
    public static let metersPerFoot = 0.3048

    /// `meters` as feet and inches rounded to the nearest half inch, such as `1′ 4″`, `8′ 0″` or `0′ ½″`.
    public static func feetAndInches(_ meters: Double) -> String {
        guard meters.isFinite else { return "—" }
        // Past a kilometer no one reads feet and inches, and the half inches would not fit an `Int`.
        guard abs(meters) <= 1000 else { return String(format: "%.0f m", meters) }
        let halfInches = Int((abs(meters) / metersPerInch * 2).rounded())
        let feet = halfInches / 24
        let remainder = halfInches % 24
        let wholeInches = remainder / 2
        let inches: String
        switch (wholeInches, remainder % 2 == 1) {
        case (0, true): inches = "½"
        case (_, true): inches = "\(wholeInches)½"
        default: inches = "\(wholeInches)"
        }
        let sign = meters < 0 && halfInches > 0 ? "−" : ""
        return "\(sign)\(feet)′ \(inches)″"
    }

    /// `meters` in inches alone, to the half inch: "5″", "5½″", "30″".
    public static func inches(_ meters: Double) -> String {
        guard meters.isFinite else { return "—" }
        // As in `feetAndInches`: past a kilometer the half inches would not fit an `Int`.
        guard abs(meters) <= 1000 else { return String(format: "%.0f m", meters) }
        let halves = Int((abs(meters) / metersPerInch * 2).rounded())
        let whole = halves / 2
        let sign = meters < 0 && halves > 0 ? "−" : ""
        if halves % 2 == 0 { return "\(sign)\(whole)″" }
        return whole == 0 ? "\(sign)½″" : "\(sign)\(whole)½″"
    }

    /// Parses a length typed by a person and returns meters, or `nil` when the text is not a length.
    ///
    /// Accepts feet and inches (`8'`, `8' 6"`, `8ft 6in`, `102"`, `8′ 6½″`, `6¼ inches`,
    /// `8 ¾″`), with curly quotes as with straight ones (`8’ 6”`; decision 2006), and a single metric value (`2.5m`, `250 cm`, `1200mm`). Every number needs a unit.
    public static func parse(_ text: String) -> Double? {
        var scanner = Substring(text)
        var feet: Double?
        var inches: Double?
        var metric: Double?

        while true {
            scanner = scanner.drop { $0.isWhitespace }
            if scanner.isEmpty { break }
            guard let value = scanNumber(&scanner) else { return nil }
            scanner = scanner.drop { $0.isWhitespace }
            let unitText = scanner.prefix { !$0.isNumber && !$0.isWhitespace && fractions[$0] == nil && $0 != "." }
            scanner = scanner.dropFirst(unitText.count)
            guard let unit = Unit(unitText.lowercased()) else { return nil }
            switch unit {
            case .feet:
                guard feet == nil, inches == nil, metric == nil else { return nil }
                feet = value
            case .inches:
                guard inches == nil, metric == nil else { return nil }
                inches = value
            case .meters(let scale):
                guard feet == nil, inches == nil, metric == nil else { return nil }
                metric = value * scale
            }
        }

        if let metric { return metric }
        guard feet != nil || inches != nil else { return nil }
        return (feet ?? 0) * metersPerFoot + (inches ?? 0) * metersPerInch
    }

    private enum Unit {
        case feet
        case inches
        case meters(scale: Double)

        init?(_ text: String) {
            switch text {
            case "'", "′", "’", "‘", "ft", "foot", "feet": self = .feet
            case "\"", "″", "”", "“", "in", "inch", "inches": self = .inches
            case "m", "meter", "meters": self = .meters(scale: 1)
            case "cm": self = .meters(scale: 0.01)
            case "mm": self = .meters(scale: 0.001)
            default: return nil
            }
        }
    }

    /// The fractions written as one character, those `LengthWords` counts as a stated length (decision 1681).
    private static let fractions: [Character: Double] = [
        "½": 0.5, "¼": 0.25, "¾": 0.75, "⅓": 1.0 / 3, "⅔": 2.0 / 3, "⅛": 0.125, "⅜": 0.375, "⅝": 0.625, "⅞": 0.875,
    ]

    /// Reads an unsigned decimal number, optionally followed by one of `fractions`, or a lone fraction. A space may stand
    /// between a whole number and its fraction.
    private static func scanNumber(_ scanner: inout Substring) -> Double? {
        let digits = scanner.prefix { $0.isASCII && ($0.isNumber || $0 == ".") }
        scanner = scanner.dropFirst(digits.count)
        var value: Double?
        if !digits.isEmpty {
            guard let parsed = Double(digits) else { return nil }
            value = parsed
        }
        let rest = digits.contains(".") ? scanner : scanner.drop { $0.isWhitespace }
        if let fraction = rest.first.flatMap({ fractions[$0] }) {
            scanner = rest.dropFirst()
            value = (value ?? 0) + fraction
        }
        return value
    }
}
