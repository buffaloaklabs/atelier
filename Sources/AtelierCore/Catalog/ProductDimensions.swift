import Foundation

/// A product page's dimensions, read by Core from the page's own text or structured data, never from a model's
/// answer (decision 432). Every length is in meters and in (0, 6].
public enum ProductDimensions {
    /// The longest length read: 6 m, as the piece form takes.
    public static let maximumMeters = 6.0

    /// One length: `Length.parse`'s forms (`84"`, `7' 0"`, `213 cm`), mixed fractions (`18 1/8"`, `18 1/8 in`,
    /// `18-1/8"`), `''` for inches and a decimal comma (`45,5 cm`).
    public static func length(_ text: String) -> Double? {
        let normalized = normalize(text)
        guard let meters = Length.parse(normalized)
        else { return nil }
        return checked(meters)
    }

    /// A schema.org `QuantitativeValue`'s length: its value in the UN/CEFACT unit `unitCode` (`INH`, `CMT`, `MMT`,
    /// `MTR`, `FOT`).
    public static func length(value: Double, unitCode: String) -> Double? {
        let scale: Double
        switch unitCode.uppercased() {
        case "INH": scale = Length.metersPerInch
        case "CMT": scale = 0.01
        case "MMT": scale = 0.001
        case "MTR": scale = 1
        case "FOT": scale = Length.metersPerFoot
        default: return nil
        }
        return checked(value * scale)
    }

    /// An overall dimensions run such as `32.3'' H X 65.8'' W X 32.3'' D` or `30"D x 60"W x 34"H`: each length lands in
    /// the field its letter or word names (W or width; D, depth, L or length for depth; H or height), case ignored. A
    /// length with no unit takes the unit another length in the run names. A run with no letters yields nothing, since
    /// the order of an unlettered run is the page's to say.
    public static func overall(_ text: String) -> (width: Double?, depth: Double?, height: Double?) {
        let normalized = normalize(text)
        let segments = normalized.split { "xX×,;".contains($0) }.map(String.init)
        let runUnit = segments.lazy.compactMap(unitWord(in:)).first
        var width: Double?
        var depth: Double?
        var height: Double?
        for segment in segments {
            guard let match = segment.firstMatch(of: letterPattern),
                let number = segment.firstMatch(of: numberPattern)
            else { continue }
            let letter = match.output.1.lowercased()
            let unit = number.output.2.map { String($0).lowercased() } ?? runUnit
            guard let unit,
                let meters = Length.parse("\(number.output.1) \(unit == "\"" ? "in" : unit)").flatMap(checked)
            else { continue }
            switch letter {
            case "w", "width": if width == nil { width = meters }
            case "d", "depth", "l", "length": if depth == nil { depth = meters }
            case "h", "height": if height == nil { height = meters }
            default: break
            }
        }
        return (width, depth, height)
    }

    nonisolated(unsafe) private static let letterPattern = /(?i)\b(width|depth|height|length|w|d|h|l)\b/
    nonisolated(unsafe) private static let numberPattern =
        /([0-9]+(?:\.[0-9]+)?)\s*("|(?i:inches|inch|in|cm|mm|ft|m)\b|')?/

    private static func unitWord(in segment: String) -> String? {
        let units = ["\"", "in", "inches", "inch", "cm", "mm", "m", "ft", "'"]
        let compact = segment.lowercased()
        if compact.contains("\"") { return "in" }
        for unit in units.dropFirst() where compact.firstMatch(of: try! Regex("[0-9.]\\s*\(unit)\\b")) != nil {
            return unit == "'" ? "ft" : unit
        }
        return nil
    }

    private static func checked(_ meters: Double) -> Double? {
        meters.isFinite && meters > 0 && meters <= maximumMeters ? meters : nil
    }

    /// Quotes, inch marks and decimal commas made plain, and fractions turned into decimals.
    static func normalize(_ text: String) -> String {
        var text = text.replacingOccurrences(of: "''", with: "\"")
        for (mark, plain) in [("”", "\""), ("“", "\""), ("″", "\""), ("’", "'"), ("′", "'"), ("\u{00A0}", " ")] {
            text = text.replacingOccurrences(of: mark, with: plain)
        }
        let vulgar: [Character: Double] = [
            "¼": 0.25, "½": 0.5, "¾": 0.75, "⅛": 0.125, "⅜": 0.375, "⅝": 0.625, "⅞": 0.875,
        ]
        text = text.replacing(/([0-9]*)\s*([¼½¾⅛⅜⅝⅞])/) { match in
            let whole = Double(match.output.1) ?? 0
            return decimal(whole + (vulgar[match.output.2.first!] ?? 0))
        }
        text = text.replacing(/([0-9]+)[ -]+([0-9]+)\/([0-9]+)/) { match in
            guard let whole = Double(match.output.1), let numerator = Double(match.output.2),
                let denominator = Double(match.output.3), denominator > 0
            else { return String(match.output.0) }
            return decimal(whole + numerator / denominator)
        }
        // A bare fraction, not one inside a number: the character before it, if any, is kept.
        text = text.replacing(/(^|[^0-9.])([0-9]+)\/([0-9]+)/) { match in
            guard let numerator = Double(match.output.2), let denominator = Double(match.output.3), denominator > 0
            else { return String(match.output.0) }
            return String(match.output.1) + decimal(numerator / denominator)
        }
        text = text.replacing(/([0-9]),([0-9]{1,2})(?![0-9])/) { match in "\(match.output.1).\(match.output.2)" }
        return text
    }

    private static func decimal(_ value: Double) -> String {
        var text = String(format: "%.6f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }
}
