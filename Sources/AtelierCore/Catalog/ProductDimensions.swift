import Foundation

/// A plan size read from a name (`ProductDimensions.planSize(inName:)`, decision 1140): two lengths in meters in the
/// name's order, which is the width not known, and whether it is a round rug's diameter (both lengths the same).
public struct NamedPlanSize: Sendable, Equatable {
    public var first: Double
    public var second: Double
    public var isRound: Bool

    public init(first: Double, second: Double, isRound: Bool) {
        self.first = first
        self.second = second
        self.isRound = isRound
    }

    public var longer: Double { max(first, second) }
    public var shorter: Double { min(first, second) }

    /// Both lengths within a millimeter of `other`'s, in either order, and the same shape.
    public func isSameSize(as other: NamedPlanSize) -> Bool {
        isRound == other.isRound && abs(longer - other.longer) < 0.001 && abs(shorter - other.shorter) < 0.001
    }
}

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
    /// length with no unit takes the unit another length in the run names. Feet and inches together (`7'6"W`) are one
    /// length (decision 1612). A run with no letters yields nothing, since the order of an unlettered run is the
    /// page's to say.
    public static func overall(_ text: String) -> (width: Double?, depth: Double?, height: Double?) {
        let normalized = normalize(text)
        if let ordered = labeledOrder(normalized) { return ordered }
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
            let written: String
            if let inches = number.output.inches {
                written = "\(number.output.number) ft \(inches) in"
            } else {
                guard let unit = number.output.unit.map({ String($0).lowercased() }) ?? runUnit else { continue }
                written = "\(number.output.number) \(unit == "\"" ? "in" : unit)"
            }
            guard let meters = Length.parse(written).flatMap(checked) else { continue }
            switch letter {
            case "w", "width": if width == nil { width = meters }
            case "d", "depth", "l", "length": if depth == nil { depth = meters }
            case "h", "height": if height == nil { height = meters }
            default: break
            }
        }
        return (width, depth, height)
    }

    /// A run whose label gives its axes' order: `Dimensions (WxHxD): 56.7" x 32.5" x 1.0"` (decision 1859). `nil` when the
    /// label gives no order of three different axes, or the lengths after it are not three plain ones, each with a unit
    /// or taking the last one's: a run that letters its lengths, or gives a range (`34 / 35.8"`), is not read here.
    private static func labeledOrder(_ normalized: String) -> (width: Double?, depth: Double?, height: Double?)? {
        let axes = "([WDHL])"
        let by = "\\s*[x×*]\\s*"
        guard
            let label = try? Regex(
                "(?i)\\(\\s*\(axes)\(by)\(axes)\(by)\(axes)\\s*\\)\\s*:?",
                as: (
                    Substring, Substring, Substring, Substring
                ).self),
            let match = normalized.firstMatch(of: label)
        else { return nil }
        let letters = [match.output.1, match.output.2, match.output.3].map {
            $0.uppercased() == "L" ? "D" : $0.uppercased()
        }
        let parts = normalized[match.range.upperBound...].split { "xX×".contains($0) }
            .map { $0.trimmingCharacters(in: .whitespaces) }
        guard Set(letters).count == 3, parts.count == 3 else { return nil }
        let numbers = parts.map { $0.wholeMatch(of: /([0-9]+(?:\.[0-9]+)?)\s*("|in\.?|inches|inch|cm|mm|ft|m)?/) }
        guard let unit = numbers[2]?.output.2 else { return nil }
        var found: [String: Double] = [:]
        for (letter, number) in zip(letters, numbers) {
            guard let number else { return nil }
            let word = unitWord(number.output.2 ?? unit)
            guard let meters = Length.parse("\(number.output.1) \(word)").flatMap(checked) else { return nil }
            found[letter] = meters
        }
        return (found["W"], found["D"], found["H"])
    }

    /// Whose size a line states, by the label before its first number (decision 1611).
    public enum LineOwner: Sendable, Equatable {
        /// The product's, in words: "Overall: ", "Product dimensions: ".
        case product
        /// A part's or the package's: "Seat: ", "Interior dimensions (W x D x H): ", "Box 1: ".
        case part
        /// The line does not say.
        case unsaid
    }

    /// Whose size `line` states. The label is what stands before the line's first number, after its last comma,
    /// semicolon or full stop; it names a part when its last word, words for a size, an axis or a unit aside, is a
    /// part's or the package's (`Seat dimensions`), so a product named with one ("Arm Chair: ") is not taken for a
    /// part. What follows "with" or "including" says how the size was taken, and "Overall" is always the product's.
    public static func owner(of line: String) -> LineOwner {
        let label = line.prefix { !$0.isNumber }.split { ",;.".contains($0) }.last ?? ""
        var words = label.lowercased().split { !$0.isLetter }.map(String.init)
        if words.contains("overall") { return .product }
        // An axis order written as one word, "(WxHxD)", names no part and hides none.
        words.removeAll { $0.wholeMatch(of: /[wdhl](?:x[wdhl])+/) != nil }
        // What the size was taken with is not whose size it is: "Dimensions (with cushions): ".
        if let end = words.firstIndex(where: { inclusionWords.contains($0) }) { words.removeSubrange(end...) }
        // A shelf hung on a wall is a product of its own.
        if words.contains("floating") || words.contains("wall") { words.removeAll { $0.hasPrefix("shel") } }
        if let last = words.last(where: { !sizeWords.contains($0) }),
            [last, String(last.dropLast())].contains(where: { partWords.contains($0) || packageWords.contains($0) })
        {
            return .part
        }
        return words.contains("product") ? .product : .unsaid
    }

    private static let inclusionWords: Set<String> = [
        "with", "without", "including", "includes", "incl", "excluding", "excludes", "excl",
    ]
    /// A note between the label and its number of what the size was taken with: `Width (with arms): 30"`.
    nonisolated(unsafe) private static let inclusionNote =
        /(?i)\s*\((?:with|without|including|includes|incl|excluding|excludes|excl)\b[^)]*\)/
    private static let packageWords: Set<String> = [
        "package", "packaging", "packed", "box", "boxe", "carton", "shipping",
    ]
    private static let sizeWords: Set<String> = [
        "dimension", "dimensions", "size", "sizes", "measurement", "measurements", "width", "depth", "height", "length",
        "wide", "deep", "high", "tall", "long", "w", "d", "h", "l", "x", "in", "inch", "inches", "cm", "mm", "ft",
        "feet", "approx", "approximate", "each",
    ]

    /// The bounded, lettered dimension phrases in a product description, in text order, each written as `84 in W`,
    /// so `overall` can read them without splitting a whole paragraph on its commas and x's (decision 868). Two forms
    /// are found: a number then its axis (`84"W`, `84 in. W`, `84 inches wide`, `30 in tall`) and an axis then its
    /// number (`W 84 in`, `Width: 84"`, `Overall height 30 in`); the form with more matches in the text is read, the
    /// second on a tie. An axis named after `seat`, `arm`, `leg`, `back`, `shelf`, `drawer`, `cushion`, `clearance`,
    /// `opening` or `interior` is a part's, not the product's, and is skipped. Feet and inches together are one length,
    /// written `7 ft 6 in W` (decision 1612). An unlettered run (`84 x 38 x 30 in`) gives
    /// no phrase.
    public static func phrases(in description: String) -> [String] {
        let text = normalize(description)
        let after = text.matches(of: numberThenAxis).compactMap {
            phrase(
                $0.range, feet: $0.output.feet, number: $0.output.number, unit: $0.output.unit, axis: $0.output.axis,
                in: text)
        }
        let before = text.matches(of: axisThenNumber).compactMap {
            phrase(
                $0.range, feet: $0.output.feet, number: $0.output.number, unit: $0.output.unit, axis: $0.output.axis,
                in: text)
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
    /// line holds anything else, names a part or the package (`Seat Height (in): 18½`, `Box Width: 40"`), or gives no unit. A
    /// unit in parentheses after the label is moved after the number, and a note there of what the size was taken with
    /// is passed over (`Width (with arms): 30"`).
    public static func labeledLength(_ line: String) -> String? {
        let trimmed = line.trimmingCharacters(in: .whitespaces)
        guard trimmed.count <= 60, trimmed.contains(where: \.isNumber), owner(of: trimmed) != .part else { return nil }
        let moved = normalize(trimmed.replacing(inclusionNote, with: "")).replacing(labelUnit) { match in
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

    /// The two or three lengths of an unlettered run leading a line, as `unletteredPair` reads a pair, in the page's
    /// order: `24 x 36 in`, `Framed: 24 x 36 x 1.5 in` (decision 1197). A length with no unit takes the unit of the
    /// next length that names one, else of the nearest before it. `nil` for a lettered run, lengths with no unit, or a
    /// run of four.
    /// Which length is which is the caller's to say: wall art reads width, height and depth.
    public static func unletteredRun(_ line: String) -> [Double]? {
        let text = normalize(line).trimmingCharacters(in: .whitespaces)
        guard let match = text.wholeMatch(of: runPattern) else { return nil }
        var pieces: [(number: Substring, unit: String?)] = [
            (match.output.first, match.output.firstUnit.map { unitWord($0) }),
            (match.output.second, match.output.secondUnit.map { unitWord($0) }),
        ]
        if let third = match.output.third {
            pieces.append((third, match.output.thirdUnit.map { unitWord($0) }))
        }
        var lengths: [Double] = []
        for (index, piece) in pieces.enumerated() {
            let unit =
                piece.unit ?? pieces[(index + 1)...].lazy.compactMap(\.unit).first
                ?? pieces[..<index].reversed().lazy.compactMap(\.unit).first
            guard let unit, let meters = Length.parse("\(piece.number) \(unit)").flatMap(checked) else { return nil }
            lengths.append(meters)
        }
        return lengths
    }

    /// A plan size written in a product's or a variant's name (decision 1140): a pair of lengths such as `9'3" X 13'`
    /// or `5 x 8 ft`, or a round rug's diameter, `7'10" Round`, which is its width and depth. Feet and inches together
    /// (`9'3"`) are one length. A length with no unit takes the other's (feet when the other is written in feet and
    /// inches); a pair with no unit at all, such as a name's `10x7`, is not read. A lettered run (`21"W x 34"L`) or a run
    /// of three lengths is not a plan size. `nil` unless the name holds exactly one such size, since two cannot be
    /// told apart. Like `unletteredPair`, which number is the width is not known: the caller decides, and only a rug
    /// takes one (decision 1091).
    public static func planSize(inName name: String) -> NamedPlanSize? {
        let text = normalize(name)
        var found: [NamedPlanSize] = []
        func add(_ size: NamedPlanSize) {
            if !found.contains(where: { $0.isSameSize(as: size) }) { found.append(size) }
        }
        // A length after an `x` is the end of a longer run, never a plan size of its own.
        func followsARun(_ range: Range<String.Index>) -> Bool {
            let before = text[..<range.lowerBound].trimmingCharacters(in: .whitespaces).lowercased()
            return before.hasSuffix("x") && before.dropLast().last.map { $0.isNumber || " \"'".contains($0) } ?? false
                || before.hasSuffix("×")
        }
        for match in text.matches(of: namedPairPattern) where !followsARun(match.range) {
            let first = String(match.output.first)
            let second = String(match.output.second)
            let firstUnit = unitOf(first)
            let secondUnit = unitOf(second)
            guard let fallback = secondUnit ?? firstUnit,
                let a = namedLength(first, unit: firstUnit == nil ? fallback : nil),
                let b = namedLength(second, unit: secondUnit == nil ? fallback : nil)
            else { continue }
            add(NamedPlanSize(first: a, second: b, isRound: false))
        }
        for match in text.matches(of: namedRoundPattern) where !followsARun(match.range) {
            let length = String(match.output.length)
            guard unitOf(length) != nil, let diameter = namedLength(length, unit: nil) else { continue }
            add(NamedPlanSize(first: diameter, second: diameter, isRound: true))
        }
        return found.count == 1 ? found[0] : nil
    }

    /// The unit a name's length is written in: `ft` for feet, with or without inches after; `nil` with none.
    private static func unitOf(_ length: String) -> String? {
        let trimmed = length.trimmingCharacters(in: .whitespaces)
        if trimmed.contains("'") { return "ft" }
        guard let unit = trimmed.firstMatch(of: /(?i)("|cm|mm|ft|feet|inches|inch|in|m)\.?$/) else { return nil }
        return unitWord(Substring(unit.output.1))
    }

    /// A name's length in meters, `unit` appended when it has none of its own.
    private static func namedLength(_ length: String, unit: String?) -> Double? {
        var text = length.trimmingCharacters(in: .whitespaces)
        while text.hasSuffix(".") { text.removeLast() }
        if let unit { text += " \(unit)" }
        return Length.parse(text.lowercased()).flatMap(checked)
    }

    nonisolated(unsafe) private static let namedPairPattern =
        /(?i)(?:^|[^0-9.a-z])(?<first>[0-9]+(?:\.[0-9]+)?\s*(?:'\s*(?:[0-9]+(?:\.[0-9]+)?\s*")?|"|cm\b|mm\b|ft\b\.?|feet\b|inches\b|inch\b|in\b\.?|m\b)?)\s*[x×]\s*(?<second>[0-9]+(?:\.[0-9]+)?\s*(?:'\s*(?:[0-9]+(?:\.[0-9]+)?\s*")?|"|cm\b|mm\b|ft\b\.?|feet\b|inches\b|inch\b|in\b\.?|m\b)?)(?!\s*[x×]\s*[0-9])(?!\s?(?:w|d|h|l|width|depth|height|length)\b)(?![0-9.])/
    nonisolated(unsafe) private static let namedRoundPattern =
        /(?i)(?:^|[^0-9.a-z])(?<length>[0-9]+(?:\.[0-9]+)?\s*(?:'\s*(?:[0-9]+(?:\.[0-9]+)?\s*")?|"|cm\b|mm\b|ft\b\.?|feet\b|inches\b|inch\b|in\b\.?|m\b))\s*(?:round|diameter|dia\b)/

    nonisolated(unsafe) private static let labelUnit =
        /(?i)(?<label>[a-z]+)\s*\((?<unit>inches|inch|in|cm|mm|ft)\.?\)\s*:?\s*(?<number>[0-9]+(?:\.[0-9]+)?)/
    nonisolated(unsafe) private static let pairPattern =
        /(?i)(?:[a-z][a-z ]{0,20}:\s*)?(?<first>[0-9]+(?:\.[0-9]+)?)\s*(?<firstUnit>"|'|inches\b|inch\b|in\b\.?|cm\b|mm\b|ft\b\.?|feet\b)?\s*[x×]\s*(?<second>[0-9]+(?:\.[0-9]+)?)\s*(?<secondUnit>"|'|inches\b|inch\b|in\b\.?|cm\b|mm\b|ft\b\.?|feet\b)?\s*(?:[,;].*)?/
    /// `pairPattern` with an optional third length, for `unletteredRun`.
    nonisolated(unsafe) private static let runPattern =
        /(?i)(?:[a-z][a-z ]{0,20}:\s*)?(?<first>[0-9]+(?:\.[0-9]+)?)\s*(?<firstUnit>"|'|inches\b|inch\b|in\b\.?|cm\b|mm\b|ft\b\.?|feet\b)?\s*[x×]\s*(?<second>[0-9]+(?:\.[0-9]+)?)\s*(?<secondUnit>"|'|inches\b|inch\b|in\b\.?|cm\b|mm\b|ft\b\.?|feet\b)?(?:\s*[x×]\s*(?<third>[0-9]+(?:\.[0-9]+)?)\s*(?<thirdUnit>"|'|inches\b|inch\b|in\b\.?|cm\b|mm\b|ft\b\.?|feet\b)?)?\s*(?:[,;].*)?/

    private struct Phrase {
        var number: String
        var unit: String
        var axis: String
    }

    private static let partWords: Set<String> = [
        "seat", "arm", "leg", "back", "shelf", "drawer", "cushion", "clearance", "opening", "interior",
    ]

    nonisolated(unsafe) private static let numberThenAxis =
        /(?i)(?:(?<feet>[0-9]+(?:\.[0-9]+)?)\s*(?:'|ft\b\.?|feet\b)\s*-?\s*(?=[0-9]+(?:\.[0-9]+)?\s*(?:"|in)))?(?<number>[0-9]+(?:\.[0-9]+)?)\s*(?<unit>"|'|inches\b|inch\b|in\b\.?|cm\b|mm\b|ft\b\.?|feet\b)?\s*(?<axis>wide|deep|high|tall|long|w|d|h|l)\b/
    nonisolated(unsafe) private static let axisThenNumber =
        /(?i)\b(?<axis>width|depth|height|length|w|d|h|l)\b\s*[:=.]?\s*(?:(?<feet>[0-9]+(?:\.[0-9]+)?)\s*(?:'|ft\b\.?|feet\b)\s*-?\s*(?=[0-9]+(?:\.[0-9]+)?\s*(?:"|in)))?(?<number>[0-9]+(?:\.[0-9]+)?)\s*(?<unit>"|'|inches\b|inch\b|in\b|cm\b|mm\b|ft\b|feet\b)?/

    private static func phrase(
        _ range: Range<String.Index>, feet: Substring?, number: Substring, unit: Substring?, axis: Substring,
        in text: String
    ) -> Phrase? {
        let previous = text[..<range.lowerBound].split { !$0.isLetter }.last.map { $0.lowercased() }
        if let previous, partWords.contains(previous) || partWords.contains(String(previous.dropLast())) {
            return nil
        }
        return Phrase(
            number: feet.map { "\($0) ft \(number)" } ?? String(number), unit: unitWord(unit), axis: axisLetter(axis))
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
    /// A length: feet and inches together, else a number with its unit, if it has one.
    nonisolated(unsafe) private static let numberPattern =
        /(?<number>[0-9]+(?:\.[0-9]+)?)\s*(?:(?:'|(?i:feet|ft)\b\.?)\s*-?\s*(?<inches>[0-9]+(?:\.[0-9]+)?)\s*(?:"|(?i:inches|inch|in)\b)|(?<unit>"|(?i:inches|inch|in|cm|mm|ft|m)\b|'))?/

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
        return plainCommas(text)
    }

    /// `text` with a decimal comma made a point (`45,5 cm`) and a comma that groups thousands dropped (`1,200 mm`), by
    /// the one rule every page's lengths are read with (decision 1612). A comma before one or two digits is a decimal
    /// mark. Before exactly three it is one after a lone 0 (`0,535 m`) or when meters follow, since no page gives
    /// thousands of meters; it groups thousands when centimeters follow, as in a roll's length (`1,005 cm`), or when the
    /// line goes on to name millimeters.
    public static func plainCommas(_ text: String) -> String {
        guard text.contains(",") else { return text }
        return text.replacing(/([0-9]),([0-9]{1,2})(?![0-9])/) { "\($0.output.1).\($0.output.2)" }
            .replacing(/(^|[^0-9.,])0,([0-9]{3})(?![0-9,])/) { "\($0.output.1)0.\($0.output.2)" }
            .replacing(/(?i)([0-9]),([0-9]{3})(?=\s*(?:m|met(?:er|re)s?)\b)/) { "\($0.output.1).\($0.output.2)" }
            .replacing(
                /(?i)(^|[^0-9.,])([0-9]{1,3}),([0-9]{3})(?![0-9,])(?=\s*(?:cm|centimet(?:er|re)s?)\b|(?:|[^\n]*?[0-9])\s*(?:mm|millimet(?:er|re)s?)\b)/
            ) {
                "\($0.output.1)\($0.output.2)\($0.output.3)"
            }
    }

    private static func decimal(_ value: Double) -> String {
        var text = String(format: "%.6f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }
}
