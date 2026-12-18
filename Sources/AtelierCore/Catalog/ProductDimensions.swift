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

    /// The bounded, lettered dimension phrases in a product description, in text order, each written as `84 in W`,
    /// so `overall` can read them without splitting a whole paragraph on its commas and x's (decision 868). Two forms
    /// are found: a number then its axis (`84"W`, `84 in. W`, `84 inches wide`, `30 in tall`) and an axis then its
    /// number (`W 84 in`, `Width: 84"`, `Overall height 30 in`); the form with more matches in the text is read, the
    /// second on a tie. An axis named after `seat`, `arm`, `leg`, `back`, `shelf`, `drawer`, `cushion`, `clearance`,
    /// `opening` or `interior` is a part's, not the product's, and is skipped. An unlettered run (`84 x 38 x 30 in`)
    /// gives no phrase.
    public static func phrases(in description: String) -> [String] {
        let text = normalize(description)
        let after = text.matches(of: numberThenAxis).compactMap {
            phrase($0.range, number: $0.output.number, unit: $0.output.unit, axis: $0.output.axis, in: text)
        }
        let before = text.matches(of: axisThenNumber).compactMap {
            phrase($0.range, number: $0.output.number, unit: $0.output.unit, axis: $0.output.axis, in: text)
        }
        return (after.count > before.count ? after : before).map { phrase in
            phrase.unit.isEmpty ? "\(phrase.number) \(phrase.axis)" : "\(phrase.number) \(phrase.unit) \(phrase.axis)"
        }
    }

    /// The width, depth and height a description gives in lettered phrases: `overall` over `phrases(in:)`.
    public static func described(_ description: String) -> (width: Double?, depth: Double?, height: Double?) {
        let found = phrases(in: description)
        guard !found.isEmpty else { return (nil, nil, nil) }
        return overall(found.joined(separator: " x "))
    }

    /// One length named by its axis alone on a short line, as a details list gives one per line: `Height (in): 28½`,
    /// `Width: 84"`, `84" W` (decision 1090). The phrase, as `phrases(in:)` writes it (`27.375 in H`), or `nil` when the
    /// line holds anything else, names a part (`Seat Height (in): 18½`), or gives no unit. A unit in parentheses after
    /// the label is moved after the number.
    public static func labeledLength(_ line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.count <= 60, trimmed.contains(where: \.isNumber) else { return nil }
        let moved = normalize(trimmed).replacing(labelUnit) { match in
            "\(match.output.label): \(match.output.number) \(match.output.unit)"
        }
        guard moved.matches(of: /[0-9]+(?:\.[0-9]+)?/).count == 1 else { return nil }
        let found = phrases(in: moved)
        guard found.count == 1, let phrase = found.first, phrase.split(separator: " ").count == 3 else { return nil }
        return phrase
    }

    /// The two lengths of an unlettered plan size leading a line, such as a rug's or a mat's variant line
    /// (`24" x 36", 1"D, 6 lbs.`, `Size: 5 x 8 ft`), in the page's order (decision 1091). `nil` for a run of three
    /// lengths, a lettered run (`21"W x 34"L`), or lengths with no unit. What follows a comma or semicolon after the
    /// pair is not read, so a lettered thickness there (`1"D`) is ignored.
    public static func unletteredPair(_ line: String) -> (first: Double, second: Double)? {
        let text = normalize(line).trimmingCharacters(in: .whitespaces)
        guard let match = text.wholeMatch(of: pairPattern) else { return nil }
        let firstUnit = match.output.firstUnit.map { unitWord($0) }
        let secondUnit = match.output.secondUnit.map { unitWord($0) }
        guard let shared = secondUnit ?? firstUnit,
            let first = Length.parse("\(match.output.first) \(firstUnit ?? shared)").flatMap(checked),
            let second = Length.parse("\(match.output.second) \(secondUnit ?? shared)").flatMap(checked)
        else { return nil }
        return (first, second)
    }

    nonisolated(unsafe) private static let labelUnit =
        /(?i)(?<label>[a-z]+)\s*\((?<unit>inches|inch|in|cm|mm|ft)\.?\)\s*:?\s*(?<number>[0-9]+(?:\.[0-9]+)?)/
    nonisolated(unsafe) private static let pairPattern =
        /(?i)(?:[a-z][a-z ]{0,20}:\s*)?(?<first>[0-9]+(?:\.[0-9]+)?)\s*(?<firstUnit>"|'|inches\b|inch\b|in\b\.?|cm\b|mm\b|ft\b\.?|feet\b)?\s*[x×]\s*(?<second>[0-9]+(?:\.[0-9]+)?)\s*(?<secondUnit>"|'|inches\b|inch\b|in\b\.?|cm\b|mm\b|ft\b\.?|feet\b)?\s*(?:[,;].*)?/

    private struct Phrase {
        var number: String
        var unit: String
        var axis: String
    }

    private static let partWords: Set<String> = [
        "seat", "arm", "leg", "back", "shelf", "drawer", "cushion", "clearance", "opening", "interior",
    ]

    nonisolated(unsafe) private static let numberThenAxis =
        /(?i)(?<number>[0-9]+(?:\.[0-9]+)?)\s*(?<unit>"|'|inches\b|inch\b|in\b\.?|cm\b|mm\b|ft\b\.?|feet\b)?\s*(?<axis>wide|deep|high|tall|long|w|d|h|l)\b/
    nonisolated(unsafe) private static let axisThenNumber =
        /(?i)\b(?<axis>width|depth|height|length|w|d|h|l)\b\s*[:=.]?\s*(?<number>[0-9]+(?:\.[0-9]+)?)\s*(?<unit>"|'|inches\b|inch\b|in\b|cm\b|mm\b|ft\b|feet\b)?/

    private static func phrase(
        _ range: Range<String.Index>, number: Substring, unit: Substring?, axis: Substring, in text: String
    ) -> Phrase? {
        let previous = text[..<range.lowerBound].split { !$0.isLetter }.last.map { $0.lowercased() }
        if let previous, partWords.contains(previous) || partWords.contains(String(previous.dropLast())) {
            return nil
        }
        return Phrase(number: String(number), unit: unitWord(unit), axis: axisLetter(axis))
    }

    private static func unitWord(_ unit: Substring?) -> String {
        guard let unit else { return "" }
        switch unit.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ".")) {
        case "\"", "inches", "inch", "in": return "in"
        case "'", "ft", "feet": return "ft"
        case let other: return other
        }
    }

    private static func axisLetter(_ axis: Substring) -> String {
        switch axis.lowercased() {
        case "w", "wide", "width": "W"
        case "d", "deep", "depth": "D"
        case "h", "high", "tall", "height": "H"
        default: "L"
        }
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
