import AtelierCore
import Foundation

/// What a wallpaper's, tile's or plank floor's page says of its size and how it repeats, read with no model call
/// (decision 1189; the tiled-surfaces spec's "Finding the tiling", step 1). Every length is in meters.
public struct SurfacePageReading: Sendable, Equatable {
    /// What the page sells, which decides how its swatch is read: a plank floor by its seams, anything else by its
    /// repeat.
    public enum Product: Sendable, Equatable {
        case wallpaper
        case tile
        case plank
        case unknown
    }

    public var product: Product
    /// The pattern's horizontal repeat, in meters.
    public var repeatWidth: Double?
    /// The pattern's vertical repeat, in meters.
    public var repeatHeight: Double?
    /// A wallpaper roll's width, the fallback for the horizontal repeat.
    public var rollWidth: Double?
    public var match: SurfaceTile.Match?
    /// A tile's face size, as the page writes it: its first length, then its second.
    public var tileWidth: Double?
    public var tileHeight: Double?
    /// One plank's face width; `nil` when the page names none, or several.
    public var plankFaceWidth: Double?
    /// Every distinct plank width the page names, in page order: more than one is a mixed-width floor, which is not
    /// counted.
    public var plankWidthsNamed: [Double]
    /// A laying pattern the studio does not draw as laid: "herringbone", "chevron", "parquet" or "mosaic".
    public var layoutNotDrawn: String?
    public var name: String?
    /// The page's http or https address, its canonical one when it gives one.
    public var page: String?
    public var notes: [String]

    public init(
        product: Product, repeatWidth: Double? = nil, repeatHeight: Double? = nil, rollWidth: Double? = nil,
        match: SurfaceTile.Match? = nil, tileWidth: Double? = nil, tileHeight: Double? = nil,
        plankFaceWidth: Double? = nil, plankWidthsNamed: [Double] = [], layoutNotDrawn: String? = nil,
        name: String? = nil, page: String? = nil, notes: [String] = []
    ) {
        self.product = product
        self.repeatWidth = repeatWidth
        self.repeatHeight = repeatHeight
        self.rollWidth = rollWidth
        self.match = match
        self.tileWidth = tileWidth
        self.tileHeight = tileHeight
        self.plankFaceWidth = plankFaceWidth
        self.plankWidthsNamed = plankWidthsNamed
        self.layoutNotDrawn = layoutNotDrawn
        self.name = name
        self.page = page
        self.notes = notes
    }
}

/// Reads a surface product's page (decision 1189): its visible text, its details, its meta description and its
/// JSON-LD `additionalProperty` pairs, as labeled fields in the style of `PaintPageReader` (a label alone on a line
/// and its value on the next, or a label and a colon or tab before the value), each length read by `Length.parse`.
///
/// - A wallpaper's vertical and horizontal repeat, its match and its roll width. A repeat of 0, "none" or a random
///   match is no repeat; a random match reads as `straight`.
/// - A tile's face size, from its size or dimensions.
/// - A plank's face width: "face width", "plank width", a length written before "face width", or a "width" beside
///   lengths labeled as a range. An overall width and the coverage per box are never it. Several widths named make
///   a mixed-width floor, which is not counted.
/// - What the page sells, from the finish's kind and the page's words.
public enum SurfacePageReader {
    public static func read(_ page: ProductPage, kind: SurfaceKind?) -> SurfacePageReading {
        let lines = textLines(page)
        let listing = ListingParser.parse(page)
        var reading = SurfacePageReading(product: .unknown)
        reading.name = listing.name
        reading.page = [page.canonicalURL, page.finalURL].lazy.compactMap { $0 }.first(where: Piece.isWebAddress)

        // The repeat and the match.
        var randomRepeat = false
        for value in fields(lines, verticalRepeatLabels) + fields(lines, repeatLabels) {
            if isRandom(value) {
                randomRepeat = true
                break
            }
            let found = positiveLengths(in: value)
            if found.count >= 2 {
                reading.repeatWidth = found[0]
                reading.repeatHeight = found[1]
                break
            }
            if let first = found.first {
                reading.repeatHeight = first
                break
            }
        }
        if reading.repeatWidth == nil {
            reading.repeatWidth =
                fields(lines, horizontalRepeatLabels).lazy.compactMap { positiveLengths(in: $0).first }
                .first
        }
        for value in fields(lines, matchLabels) {
            if let match = match(value) {
                reading.match = match
                if isRandom(value) { randomRepeat = true }
                break
            }
        }
        if randomRepeat {
            reading.repeatWidth = nil
            reading.repeatHeight = nil
            reading.match = reading.match ?? .straight
            reading.notes.append("The page gives a random match: the pattern has no repeat to line up.")
        }
        reading.rollWidth = fields(lines, rollWidthLabels).lazy.compactMap { positiveLengths(in: $0).first }.first

        // A tile's face size.
        for value in fields(lines, tileSizeLabels) {
            let found = positiveLengths(in: value)
            if found.count >= 2 {
                reading.tileWidth = found[0]
                reading.tileHeight = found[1]
                break
            }
        }

        // A plank's face width.
        var widths: [Double] = []
        func addWidth(_ meters: Double) {
            if !widths.contains(where: { abs($0 - meters) < 0.0005 }) { widths.append(meters) }
        }
        for value in fields(lines, plankWidthLabels) {
            positiveLengths(in: value).forEach(addWidth)
        }
        for line in lines {
            inlineFaceWidths(in: line).forEach(addWidth)
        }
        if widths.isEmpty, hasLengthRange(lines) {
            for value in fields(lines, ["width"]) {
                positiveLengths(in: value).prefix(1).forEach(addWidth)
            }
        }
        reading.plankWidthsNamed = widths
        if widths.count == 1 {
            reading.plankFaceWidth = widths[0]
        } else if widths.count > 1 {
            reading.notes.append(
                "The page names \(widths.count) plank widths, so the planks are not counted: type the swatch's width.")
        }

        // What the page sells.
        let heading = words([listing.name, page.title, page.metaDescription].compactMap { $0 }.joined(separator: " "))
        let body = words(lines.joined(separator: " "))
        reading.product = product(kind: kind, heading: heading, body: body, reading: reading)
        if reading.product == .plank || reading.product == .tile {
            reading.layoutNotDrawn = notDrawnLayouts.first {
                containsWord($0, in: heading) || containsWord($0, in: body)
            }
        }
        return reading
    }

    // MARK: Labels

    static let verticalRepeatLabels: Set<String> = [
        "vertical repeat", "vertical pattern repeat", "pattern repeat (vertical)", "repeat (vertical)", "v repeat",
        "vertical", "repeat length",
    ]
    static let repeatLabels: Set<String> = ["pattern repeat", "repeat", "pattern repeat size"]
    static let horizontalRepeatLabels: Set<String> = [
        "horizontal repeat", "horizontal pattern repeat", "pattern repeat (horizontal)", "repeat (horizontal)",
        "h repeat", "horizontal", "repeat width",
    ]
    static let matchLabels: Set<String> = ["match", "pattern match", "match type", "pattern match type"]
    static let rollWidthLabels: Set<String> = ["roll width", "width of roll", "roll size", "roll dimensions"]
    static let tileSizeLabels: Set<String> = [
        "tile size", "size", "nominal size", "actual size", "face size", "dimensions", "tile dimensions",
        "nominal dimensions", "actual dimensions", "product size",
    ]
    static let plankWidthLabels: Set<String> = [
        "face width", "plank width", "plank widths", "plank face width", "visible width", "board width",
        "board widths", "mixed widths", "available widths", "widths",
    ]
    /// The laying patterns the studio draws as their swatch repeated straight, not as laid.
    static let notDrawnLayouts = ["herringbone", "chevron", "parquet", "mosaic"]

    // MARK: The text

    /// The page's lines: its visible text, its details and its meta description, then one `name: value` line for each
    /// JSON-LD `additionalProperty`, each trimmed, empty lines dropped.
    static func textLines(_ page: ProductPage) -> [String] {
        var text = [page.visibleText, page.detailsText ?? "", page.metaDescription ?? ""].joined(separator: "\n")
        for block in page.jsonLD {
            guard let data = block.data(using: .utf8),
                let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
            else { continue }
            for node in ListingParser.flatten(object) {
                for property in ListingParser.flatten(node["additionalProperty"] ?? [Any]()) {
                    guard let name = ListingParser.text(property["name"]), let value = propertyValue(property) else {
                        continue
                    }
                    text += "\n\(name): \(value)"
                }
            }
        }
        return text.components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
    }

    /// A `PropertyValue`'s value with its unit, from `unitText` or a UN/CEFACT `unitCode`.
    static func propertyValue(_ property: [String: Any]) -> String? {
        let value: String
        switch property["value"] {
        case let number as NSNumber: value = "\(number)"
        case let string as String: value = string
        default: return nil
        }
        let codes = ["INH": "in", "CMT": "cm", "MMT": "mm", "MTR": "m", "FOT": "ft"]
        let unit =
            ListingParser.text(property["unitText"])
            ?? ListingParser.text(property["unitCode"]).flatMap { codes[$0.uppercased()] }
        return [value, unit].compactMap { $0 }.joined(separator: " ")
    }

    /// Every value `labels` labels: a line that is a label alone (a trailing colon allowed) gives the next line; a
    /// line starting with a label and a colon or tab gives the rest. Labels are matched without case.
    static func fields(_ lines: [String], _ labels: Set<String>) -> [String] {
        var found: [String] = []
        let longestFirst = labels.sorted { $0.count > $1.count }
        for (index, line) in lines.enumerated() {
            let lower = line.lowercased()
            let bare = lower.hasSuffix(":") ? String(lower.dropLast()).trimmingCharacters(in: .whitespaces) : lower
            if labels.contains(bare) {
                if index + 1 < lines.count { found.append(lines[index + 1]) }
                continue
            }
            for label in longestFirst where lower.hasPrefix(label) {
                let rest = line.dropFirst(label.count).drop { $0 == " " }
                guard let first = rest.first, first == ":" || first == "\t" else { continue }
                let value = rest.dropFirst().trimmingCharacters(in: .whitespaces)
                if !value.isEmpty { found.append(value) }
                break
            }
        }
        return found
    }

    /// Whether a value says the pattern does not repeat: a random or free match.
    static func isRandom(_ value: String) -> Bool {
        let lower = words(value)
        return containsWord("random", in: lower) || lower.contains("free match")
    }

    /// The match a value names.
    static func match(_ value: String) -> SurfaceTile.Match? {
        let lower = value.lowercased()
        let spaced = words(value)
        if isRandom(value) { return .straight }
        if spaced.contains("half drop") || spaced.contains("drop match") { return .halfDrop }
        if lower.contains("1/4") || lower.contains("¼") || spaced.contains("quarter") { return .offset(denominator: 4) }
        if lower.contains("1/3") || lower.contains("⅓") || spaced.contains("third") { return .offset(denominator: 3) }
        if spaced.contains("half brick") || spaced.contains("brick") || spaced.contains("offset")
            || lower.contains("1/2")
        {
            return .offset(denominator: 2)
        }
        if spaced.contains("straight") || spaced.contains("set match") || spaced.contains("straight across") {
            return .straight
        }
        return nil
    }

    /// Whether the page labels lengths as a range ("Lengths: 12 in to 72 in", "random lengths"), as a plank floor's
    /// page does beside its width.
    static func hasLengthRange(_ lines: [String]) -> Bool {
        fields(lines, ["length", "lengths", "plank length", "plank lengths", "board lengths"]).contains { value in
            let lower = words(value)
            return containsWord("random", in: lower) || containsWord("to", in: lower) || value.contains("–")
                || value.contains("-") || positiveLengths(in: value).count >= 2
        }
    }

    /// What the page sells: a `wood` finish's page, or one whose words name a plank, is a plank floor; then a
    /// wallpaper by its words or by a repeat, match or roll width read; then a `tile` finish's page or one whose
    /// words name a tile, or a tile size read.
    static func product(
        kind: SurfaceKind?, heading: String, body: String, reading: SurfacePageReading
    ) -> SurfacePageReading.Product {
        let plankWords = ["plank", "planks", "strip", "hardwood", "engineered", "lvp", "floorboard", "floorboards"]
        let wallpaperWords = ["wallpaper", "wallpapers", "wallcovering", "wallcoverings"]
        let tileWords = ["tile", "tiles", "porcelain", "ceramic", "mosaic", "terrazzo"]
        if kind == .wood { return .plank }
        if kind == .tile { return .tile }
        for text in [heading, body] {
            if plankWords.contains(where: { containsWord($0, in: text) }) { return .plank }
            if wallpaperWords.contains(where: { containsWord($0, in: text) }) { return .wallpaper }
            if tileWords.contains(where: { containsWord($0, in: text) }) { return .tile }
        }
        if reading.repeatHeight != nil || reading.repeatWidth != nil || reading.rollWidth != nil {
            return .wallpaper
        }
        if reading.tileWidth != nil { return .tile }
        if reading.plankFaceWidth != nil || reading.plankWidthsNamed.count > 1 { return .plank }
        return .unknown
    }

    /// `text` lowercased, letters and digits only, one space between words.
    static func words(_ text: String) -> String { ListingParser.words(text) }

    /// Whether `word` is one of the words of `text`, which `words` made.
    static func containsWord(_ word: String, in text: String) -> Bool {
        (" " + text + " ").contains(" " + word + " ")
    }

    // MARK: Lengths

    /// A unit of length as a page writes it; a unit of letters ends where the word does.
    private static let unitPattern =
        #"(?:millimet(?:er|re)s?|mm(?![a-z])|centimet(?:er|re)s?|cm(?![a-z])|met(?:er|re)s?|m(?![a-z])|inch(?:es)?|in(?![a-z])|feet|foot|ft(?![a-z])|"|')"#
    private static let numberPattern = #"(?<![0-9a-z.])([0-9]+(?:\.[0-9]+)?)"#

    /// Feet and inches together; a size with one unit for both numbers, or a unit each; a single length.
    private static let lengthPattern = try? NSRegularExpression(
        pattern: #"\#(numberPattern)\s*(?:feet|foot|ft|')\s*([0-9]+(?:\.[0-9]+)?)\s*(?:inch(?:es)?|in(?![a-z])|")"#
            + #"|\#(numberPattern)\s*(\#(unitPattern))?\s*(?:x|×|by)\s*([0-9]+(?:\.[0-9]+)?)\s*(\#(unitPattern))"#
            + #"|\#(numberPattern)\s*(\#(unitPattern))"#,
        options: [.caseInsensitive])

    /// A length written before "face width" or "plank width", as "5 in face width".
    private static let inlineFaceWidth = try? NSRegularExpression(
        pattern: #"\#(numberPattern)\s*(\#(unitPattern))\s*(?:wide\s+)?(?:face|plank|visible)\s+width"#,
        options: [.caseInsensitive])

    /// The lengths written before "face width" or "plank width" in `line`, after `normalizedForLengths`.
    static func inlineFaceWidths(in line: String) -> [Double] {
        let text = normalizedForLengths(line)
        let range = NSRange(text.startIndex..., in: text)
        return (inlineFaceWidth?.matches(in: text, range: range) ?? []).compactMap { match in
            guard let number = group(match, 1, in: text), let unit = group(match, 2, in: text) else { return nil }
            return parse(number, unit).flatMap { $0 > 0 ? $0 : nil }
        }
    }

    /// Every length in `text`, in meters, in order: feet and inches together ("1 ft 8.5 in", `8' 6"`), a size with
    /// one unit for both numbers ("12 x 24 in", "30 x 60 cm"), and single lengths in millimeters, centimeters,
    /// meters, inches or feet. Fractions ("20 1/2 in", "20½″") are read first; a number with no unit is not a length.
    /// Each length is read by `Length.parse`.
    static func lengths(in text: String) -> [Double] {
        let normalized = normalizedForLengths(text)
        let range = NSRange(normalized.startIndex..., in: normalized)
        var found: [Double] = []
        for match in lengthPattern?.matches(in: normalized, range: range) ?? [] {
            if let feet = group(match, 1, in: normalized), let inches = group(match, 2, in: normalized) {
                if let meters = Length.parse("\(feet) ft \(inches) in") { found.append(meters) }
            } else if let first = group(match, 3, in: normalized), let second = group(match, 5, in: normalized),
                let secondUnit = group(match, 6, in: normalized)
            {
                let firstUnit = group(match, 4, in: normalized) ?? secondUnit
                for (number, unit) in [(first, firstUnit), (second, secondUnit)] {
                    if let meters = parse(number, unit) { found.append(meters) }
                }
            } else if let value = group(match, 7, in: normalized), let unit = group(match, 8, in: normalized),
                let meters = parse(value, unit)
            {
                found.append(meters)
            }
        }
        return found
    }

    /// The lengths in `text` that are more than 0.
    static func positiveLengths(in text: String) -> [Double] {
        lengths(in: text).filter { $0.isFinite && $0 > 0 }
    }

    private static func group(_ match: NSTextCheckingResult, _ index: Int, in text: String) -> String? {
        guard index < match.numberOfRanges, let range = Range(match.range(at: index), in: text) else { return nil }
        return String(text[range])
    }

    private static func parse(_ number: String, _ unit: String) -> Double? {
        let canonical: String
        switch unit.lowercased() {
        case "mm", "millimeter", "millimeters", "millimetre", "millimetres": canonical = "mm"
        case "cm", "centimeter", "centimeters", "centimetre", "centimetres": canonical = "cm"
        case "m", "meter", "meters", "metre", "metres": canonical = "m"
        case "in", "inch", "inches", "\"": canonical = "in"
        case "ft", "foot", "feet", "'": canonical = "ft"
        default: return nil
        }
        return Length.parse("\(number) \(canonical)")
    }

    private static let vulgarFraction = try? NSRegularExpression(pattern: "([0-9]+)?\\s*([½¼¾⅓⅔⅛])")
    private static let mixedFraction = try? NSRegularExpression(
        pattern: #"(?<![0-9./])([0-9]+)\s+([0-9]+)/([1-9][0-9]*)(?![0-9/])"#)
    private static let bareFraction = try? NSRegularExpression(
        pattern: #"(?<![0-9./])([0-9]+)/([1-9][0-9]*)(?![0-9/])"#)

    /// `text` with typographic quotes and primes made ASCII, `20½` and `20 1/2` made `20.5`, and a lone `1/2` made
    /// `0.5`.
    static func normalizedForLengths(_ text: String) -> String {
        var result = text
        for (from, to) in [
            ("″", "\""), ("”", "\""), ("“", "\""), ("''", "\""), ("′", "'"), ("’", "'"), ("‘", "'"),
        ] {
            result = result.replacingOccurrences(of: from, with: to)
        }
        let vulgar: [String: Double] = ["½": 0.5, "¼": 0.25, "¾": 0.75, "⅓": 1.0 / 3, "⅔": 2.0 / 3, "⅛": 0.125]
        result = replacing(vulgarFraction, in: result) { groups in
            let whole = groups[0].flatMap(Double.init) ?? 0
            return format(whole + (groups[1].flatMap { vulgar[$0] } ?? 0))
        }
        result = replacing(mixedFraction, in: result) { groups in
            guard let whole = groups[0].flatMap(Double.init), let top = groups[1].flatMap(Double.init),
                let bottom = groups[2].flatMap(Double.init)
            else { return nil }
            return format(whole + top / bottom)
        }
        result = replacing(bareFraction, in: result) { groups in
            guard let top = groups[0].flatMap(Double.init), let bottom = groups[1].flatMap(Double.init) else {
                return nil
            }
            return format(top / bottom)
        }
        return result
    }

    /// `text` with each match of `regex` replaced by what `replacement` makes of its groups, from the first on; a
    /// `nil` keeps the match.
    private static func replacing(
        _ regex: NSRegularExpression?, in text: String, with replacement: ([String?]) -> String?
    ) -> String {
        guard let regex else { return text }
        var result = text
        let matches = regex.matches(in: text, range: NSRange(text.startIndex..., in: text))
        for match in matches.reversed() {
            let groups = (1..<match.numberOfRanges).map { group(match, $0, in: text) }
            guard let range = Range(match.range, in: result), let new = replacement(groups) else { continue }
            result.replaceSubrange(range, with: new)
        }
        return result
    }

    /// A number as plain decimal text, at most six places.
    private static func format(_ value: Double) -> String {
        var text = String(format: "%.6f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return text
    }
}
