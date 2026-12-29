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

        // The repeat. A value with two lengths is width then height, unless V and H markers say otherwise.
        var randomRepeat = false
        for value in fields(lines, verticalRepeatLabels) + fields(lines, repeatLabels) {
            if isRandom(value) {
                randomRepeat = true
                break
            }
            let found = markedLengths(in: value).filter { $0.meters.isFinite && $0.meters > 0 }
            if found.count >= 2 {
                let vertical = found.firstIndex { $0.marker == .vertical }
                let horizontal = found.firstIndex { $0.marker == .horizontal }
                switch (horizontal, vertical) {
                case (let h?, let v?) where h != v:
                    (reading.repeatWidth, reading.repeatHeight) = (found[h].meters, found[v].meters)
                case (nil, let v?):
                    (reading.repeatWidth, reading.repeatHeight) = (found[v == 0 ? 1 : 0].meters, found[v].meters)
                case (let h?, nil):
                    (reading.repeatWidth, reading.repeatHeight) = (found[h].meters, found[h == 0 ? 1 : 0].meters)
                default:
                    (reading.repeatWidth, reading.repeatHeight) = (found[0].meters, found[1].meters)
                }
                break
            }
            if let first = found.first {
                if first.marker == .horizontal {
                    reading.repeatWidth = first.meters
                } else {
                    reading.repeatHeight = first.meters
                }
                break
            }
        }
        if reading.repeatWidth == nil {
            reading.repeatWidth =
                fields(lines, horizontalRepeatLabels).lazy.compactMap { positiveLengths(in: $0).first }
                .first
        }
        // The match's values are read once the product is known, since a wallpaper's "offset" is its half drop.
        let matchValues = fields(lines, matchLabels)
        if matchValues.contains(where: isRandom) { randomRepeat = true }
        reading.rollWidth =
            fields(lines, rollWidthLabels).lazy.compactMap { positiveLengths(in: $0).first }.first
            ?? fields(lines, rollSizeLabels).lazy.compactMap(rollWidth(inSize:)).first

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
        let matchRead = randomRepeat || matchValues.contains { match($0, wallpaper: true) != .unknown }
        reading.product = product(kind: kind, heading: heading, body: body, reading: reading, matchRead: matchRead)

        // The match.
        for value in matchValues {
            switch match(value, wallpaper: reading.product == .wallpaper) {
            case .match(let match):
                reading.match = match
            case .unsupportedDrop(let fraction):
                reading.notes.append(
                    "The page gives a \(fraction) drop match, which Drawing Room does not draw: the swatch's repeat "
                        + "decides the match.")
            case .unknown:
                continue
            }
            break
        }
        if randomRepeat {
            reading.repeatWidth = nil
            reading.repeatHeight = nil
            reading.match = reading.match ?? .straight
            reading.notes.append("The page gives a random match: the pattern has no repeat to line up.")
        }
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
    static let rollWidthLabels: Set<String> = ["roll width", "width of roll"]
    static let rollSizeLabels: Set<String> = ["roll size", "roll dimensions"]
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

    /// What a match's value says.
    enum MatchReading: Equatable {
        case match(SurfaceTile.Match)
        /// A drop by a third or a quarter, which no `SurfaceTile.Match` draws: "⅓" or "¼".
        case unsupportedDrop(String)
        case unknown
    }

    /// The match a value names. A drop by half ("Half drop", "1/2 Drop", "Drop match") is a half drop; a drop by a
    /// third or a quarter is not drawn, so the swatch's shear decides. A random or free match is straight. An offset
    /// by a third or a quarter is that offset; a brick is a half brick; a bare "offset" or "1/2 offset" is a half drop
    /// on a wallpaper, where the word means one, and a half brick on anything else.
    static func match(_ value: String, wallpaper: Bool) -> MatchReading {
        let lower = value.lowercased()
        let spaced = words(value)
        let quarter = lower.contains("1/4") || lower.contains("¼") || containsWord("quarter", in: spaced)
        let third = lower.contains("1/3") || lower.contains("⅓") || containsWord("third", in: spaced)
        let half = lower.contains("1/2") || lower.contains("½") || containsWord("half", in: spaced)
        if isRandom(value) { return .match(.straight) }
        if containsWord("drop", in: spaced) {
            if third { return .unsupportedDrop("⅓") }
            if quarter { return .unsupportedDrop("¼") }
            return .match(.halfDrop)
        }
        if quarter { return .match(.offset(denominator: 4)) }
        if third { return .match(.offset(denominator: 3)) }
        if containsWord("brick", in: spaced) { return .match(.offset(denominator: 2)) }
        if containsWord("offset", in: spaced) || half {
            return .match(wallpaper ? .halfDrop : .offset(denominator: 2))
        }
        if containsWord("straight", in: spaced) || spaced.contains("set match") { return .match(.straight) }
        return .unknown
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

    /// What the page sells: a `wood` finish's page is a plank floor and a `tile` finish's a tile. Otherwise the
    /// words of the product's name, title and meta description, then of the text: a wallpaper's words first; a plank's
    /// unless the page gives a repeat, a match or a roll width, which a plank floor never does ("Faux Wood Plank
    /// Wallpaper" is a wallpaper); then a tile's. With no such word, a repeat, match or roll width read makes a
    /// wallpaper, a tile size a tile and a plank width a plank.
    static func product(
        kind: SurfaceKind?, heading: String, body: String, reading: SurfacePageReading, matchRead: Bool
    ) -> SurfacePageReading.Product {
        let plankWords = ["plank", "planks", "strip", "hardwood", "engineered", "lvp", "floorboard", "floorboards"]
        let wallpaperWords = ["wallpaper", "wallpapers", "wallcovering", "wallcoverings"]
        let tileWords = ["tile", "tiles", "porcelain", "ceramic", "mosaic", "terrazzo"]
        if kind == .wood { return .plank }
        if kind == .tile { return .tile }
        let patterned =
            matchRead || reading.repeatHeight != nil || reading.repeatWidth != nil || reading.rollWidth != nil
        for text in [heading, body] {
            if wallpaperWords.contains(where: { containsWord($0, in: text) }) { return .wallpaper }
            if !patterned, plankWords.contains(where: { containsWord($0, in: text) }) { return .plank }
            if tileWords.contains(where: { containsWord($0, in: text) }) { return .tile }
        }
        if patterned { return .wallpaper }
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

    /// A unit of length as a page writes it, ending where the word does and not followed by an area's or a volume's
    /// power ("m2", "ft²").
    private static let unitPattern =
        #"(?:(?:millimet(?:er|re)s?|mm|centimet(?:er|re)s?|cm|met(?:er|re)s?|m|inch(?:es)?|in|feet|foot|ft)(?![a-z0-9²³])|"(?![0-9²³])|'(?![0-9²³]))"#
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

    /// A roll's width from its size, which a page writes in either order: the length marked W, else the shortest, since
    /// a roll is longer than it is wide (decision 1612). Of one width given in two units, the first written.
    static func rollWidth(inSize value: String) -> Double? {
        let found = markedLengths(in: value).filter { $0.meters.isFinite && $0.meters > 0 }
        if let marked = found.first(where: { $0.marker == .width }) { return marked.meters }
        guard let shortest = found.map(\.meters).min() else { return nil }
        return found.first { $0.meters <= shortest * 1.02 }?.meters
    }

    /// Which way a length runs, when the page marks it: "27 in V", "21 in (H)", "27 in vertical", "20.5 in W".
    enum Marker: Equatable {
        case vertical
        case horizontal
        /// A roll's width; a repeat's length marked so is read as an unmarked one.
        case width
    }

    /// A V, H or W marker, or the word, right after a length.
    private static let markerPattern = try? NSRegularExpression(
        pattern: #"^\s*\)?\s*\(?\s*(v|vert|vertical|h|horiz|horizontal|w|wide|width)(?![a-z])"#,
        options: [.caseInsensitive])

    /// Every length in `text`, in meters, in order: feet and inches together ("1 ft 8.5 in", `8' 6"`), a size with
    /// one unit for both numbers ("12 x 24 in", "30 x 60 cm"), and single lengths in millimeters, centimeters,
    /// meters, inches or feet. Fractions ("20 1/2 in", "20½″") are read first; a number with no unit is not a length,
    /// and an area ("2.18 m2", "15 ft²") is not one. Each length is read by `Length.parse`.
    static func lengths(in text: String) -> [Double] {
        markedLengths(in: text).map(\.meters)
    }

    /// `lengths(in:)`, each single length with the V, H or W marker written right after it, if any. One length given in
    /// two units, `25.2 in (64 cm)`, is one length, the first written, with either's marker (decision 2024).
    static func markedLengths(in text: String) -> [(meters: Double, marker: Marker?)] {
        let normalized = normalizedForLengths(text)
        let range = NSRange(normalized.startIndex..., in: normalized)
        var found: [(meters: Double, marker: Marker?)] = []
        func marker(after match: NSTextCheckingResult) -> Marker? {
            guard let end = Range(match.range, in: normalized)?.upperBound else { return nil }
            let rest = String(normalized[end...])
            guard let found = markerPattern?.firstMatch(in: rest, range: NSRange(rest.startIndex..., in: rest)),
                let word = group(found, 1, in: rest)
            else { return nil }
            switch word.lowercased().first {
            case "v": return .vertical
            case "w": return .width
            default: return .horizontal
            }
        }
        // The unit the last length was written in and where it ended, to tell one length in two units from two lengths.
        var last: (unit: String, end: String.Index)?
        func add(_ meters: Double, unit: String, from start: String.Index, to end: String.Index, _ marker: Marker?) {
            defer { last = (unit, end) }
            if let last, let previous = found.last, last.unit != unit, last.end <= start,
                ["(", "[", "/", "="].contains(normalized[last.end..<start].filter { !$0.isWhitespace }),
                abs(previous.meters - meters) <= 0.02 * max(previous.meters, meters)
            {
                found[found.count - 1].marker = previous.marker ?? marker
                return
            }
            found.append((meters, marker))
        }
        for match in lengthPattern?.matches(in: normalized, range: range) ?? [] {
            guard let whole = Range(match.range, in: normalized) else { continue }
            if let feet = group(match, 1, in: normalized), let inches = group(match, 2, in: normalized) {
                if let meters = Length.parse("\(feet) ft \(inches) in") {
                    add(meters, unit: "ft", from: whole.lowerBound, to: whole.upperBound, marker(after: match))
                }
            } else if let first = group(match, 3, in: normalized), let second = group(match, 5, in: normalized),
                let secondUnit = group(match, 6, in: normalized)
            {
                let firstUnit = group(match, 4, in: normalized) ?? secondUnit
                if let meters = parse(first, firstUnit) {
                    add(meters, unit: canonicalUnit(firstUnit) ?? "", from: whole.lowerBound, to: whole.lowerBound, nil)
                }
                // The second length follows an x, never another unit's mark.
                last = nil
                if let meters = parse(second, secondUnit) {
                    add(
                        meters, unit: canonicalUnit(secondUnit) ?? "", from: whole.upperBound, to: whole.upperBound, nil
                    )
                }
            } else if let value = group(match, 7, in: normalized), let unit = group(match, 8, in: normalized),
                let meters = parse(value, unit)
            {
                add(
                    meters, unit: canonicalUnit(unit) ?? "", from: whole.lowerBound, to: whole.upperBound,
                    marker(after: match))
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
        canonicalUnit(unit).flatMap { Length.parse("\(number) \($0)") }
    }

    /// `unit` as `Length.parse` takes it, however the page writes it.
    private static func canonicalUnit(_ unit: String) -> String? {
        switch unit.lowercased() {
        case "mm", "millimeter", "millimeters", "millimetre", "millimetres": "mm"
        case "cm", "centimeter", "centimeters", "centimetre", "centimetres": "cm"
        case "m", "meter", "meters", "metre", "metres": "m"
        case "in", "inch", "inches", "\"": "in"
        case "ft", "foot", "feet", "'": "ft"
        default: nil
        }
    }

    private static let vulgarFraction = try? NSRegularExpression(pattern: "([0-9]+)?\\s*([½¼¾⅓⅔⅛])")
    private static let mixedFraction = try? NSRegularExpression(
        pattern: #"(?<![0-9./])([0-9]+)\s+([0-9]+)/([1-9][0-9]*)(?![0-9/])"#)
    private static let bareFraction = try? NSRegularExpression(
        pattern: #"(?<![0-9./])([0-9]+)/([1-9][0-9]*)(?![0-9/])"#)

    /// `text` with typographic quotes and primes made ASCII, `20½` and `20 1/2` made `20.5`, and a lone `1/2` made
    /// `0.5`, and commas read by `ProductDimensions.plainCommas` (decision 1612).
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
        return ProductDimensions.plainCommas(result)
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
