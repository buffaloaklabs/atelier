import AtelierCore
import Foundation

/// A paint color as a web page states it (decision 838): its name, maker and code, and its color as six hex digits,
/// L*a*b* or both. `pageLRV` is the page's own "LRV" figure, kept only to compare: some sites print L* under that
/// name, so it is never taken as a reflectance.
public struct PaintColor: Sendable, Equatable {
    public var name: String?
    public var brand: String?
    public var code: String?
    /// `#RRGGBB` in capitals.
    public var hex: String?
    public var lab: LabColor?
    public var pageLRV: Double?

    public init(
        name: String? = nil, brand: String? = nil, code: String? = nil, hex: String? = nil, lab: LabColor? = nil,
        pageLRV: Double? = nil
    ) {
        self.name = name
        self.brand = brand
        self.code = code
        self.hex = hex
        self.lab = lab
        self.pageLRV = pageLRV
    }

    /// The color: the hex's when the page gives one, else its L*a*b*.
    public var color: LabColor? { hex.flatMap { LabColor(srgbHex: $0) } ?? lab }

    /// The finish's label: "<Brand> <Name> <Code>", each part left out when missing or already in the name, cut to
    /// `SurfaceFinish.maximumTextLength`; `nil` when the page names nothing.
    public var label: String? {
        var parts: [String] = []
        let name = name ?? ""
        if let brand, !name.localizedCaseInsensitiveContains(brand) { parts.append(brand) }
        if !name.isEmpty { parts.append(name) }
        if let code, !name.localizedCaseInsensitiveContains(code) { parts.append(code) }
        guard !parts.isEmpty else { return nil }
        return String(parts.joined(separator: " ").prefix(SurfaceFinish.maximumTextLength))
    }
}

/// Why a paint color's page gave no color.
public enum PaintPageError: Error, Sendable, Equatable, CustomStringConvertible {
    case notAWebAddress
    case load(PageLoadError)
    case noColor

    public var description: String {
        switch self {
        case .notAWebAddress: "Paste a paint color's page, a web address starting http:// or https://."
        case .load(let error): error.description
        case .noColor: "No paint color was found on that page: it labels no hex or L*a*b* value."
        }
    }
}

/// Reads a paint color from a loaded page (decision 838): first the page's labeled fields, a label on one line and
/// its value on the next or after a colon or tab ("Hex", "#4E6975"), the name, brand, code and LRV taken from the
/// labels nearest the color's; then, as a best effort, "Hex #…" or "Lab …" written inline in the visible text or the
/// page's meta description, named from the page's title. A page with neither is refused.
public enum PaintPageReader {
    public static func read(_ page: ProductPage) -> Result<PaintColor, PaintPageError> {
        let lines = (page.visibleText + "\n" + (page.detailsText ?? ""))
            .components(separatedBy: .newlines)
            .map { $0.trimmingCharacters(in: .whitespaces) }
            .filter { !$0.isEmpty }
        if let found = labeled(lines) { return .success(found) }
        if let found = inline(page) { return .success(found) }
        return .failure(.noColor)
    }

    // MARK: Labeled fields

    private static let hexLabels: Set<String> = ["hex", "hex code", "hex value", "hex color"]
    private static let labLabels: Set<String> = ["lab", "cielab", "l*a*b*", "lab values", "cie lab", "l*a*b"]
    private static let nameLabels: Set<String> = ["name", "color name", "colour name", "paint name"]
    private static let brandLabels: Set<String> = ["brand", "manufacturer", "maker", "paint brand"]
    private static let codeLabels: Set<String> = ["code", "color code", "colour code", "color number"]
    private static let lrvLabels: Set<String> = ["lrv", "light reflectance value", "light reflectance"]

    /// A labeled field: the line it was found on and its value.
    private struct Field {
        let index: Int
        let value: String
    }

    /// Every value `labels` labels: a line that is the label alone (a trailing colon allowed) gives the next line;
    /// a line starting with the label and a colon or tab gives the rest; with `spaced`, a label and a space too, for
    /// values whose shape is checked ("Hex #4E6975").
    private static func fields(_ lines: [String], _ labels: Set<String>, spaced: Bool = false) -> [Field] {
        var found: [Field] = []
        for (index, line) in lines.enumerated() {
            let lower = line.lowercased()
            let bare = lower.hasSuffix(":") ? String(lower.dropLast()).trimmingCharacters(in: .whitespaces) : lower
            if labels.contains(bare) {
                if index + 1 < lines.count { found.append(Field(index: index, value: lines[index + 1])) }
                continue
            }
            // The longest label first, so "Hex code: …" is not read as "Hex" with the value "code: …".
            for label in labels.sorted(by: { $0.count > $1.count }) where lower.hasPrefix(label) {
                let rest = line.dropFirst(label.count)
                guard let first = rest.first else { continue }
                if first == ":" || first == "\t" || (spaced && first == " ") {
                    let value = rest.dropFirst().trimmingCharacters(in: .whitespaces)
                    if !value.isEmpty { found.append(Field(index: index, value: value)) }
                    break
                }
            }
        }
        return found
    }

    /// The field nearest line `anchor`, within `window` lines, whose value `parse` accepts.
    private static func nearest<T>(_ fields: [Field], to anchor: Int, _ parse: (String) -> T?) -> T? {
        let sorted = fields.filter { abs($0.index - anchor) <= window }
            .sorted { abs($0.index - anchor) < abs($1.index - anchor) }
        for field in sorted {
            if let value = parse(field.value) { return value }
        }
        return nil
    }

    /// How far, in lines, a field may sit from the color it describes: the name, brand, code, LRV and the other of hex
    /// and L*a*b*.
    static let window = 40

    /// A color found on the page: the line it was labeled on, and whether it sits under a heading of other colors.
    private struct Candidate<Value> {
        let index: Int
        let value: Value
        let isRelated: Bool
    }

    /// A heading that starts other colors' swatches: similar, related or coordinating colors, matches, shades.
    private static let relatedHeading = try? NSRegularExpression(
        pattern:
            #"^(similar|related|coordinating|complementary|complementing|matching|closest|cross-brand|pairs? (well|with)|goes with|you may also|other colou?rs|more colou?rs|one shade|lighter|darker|shades of)\b"#,
        options: [.caseInsensitive])

    /// A heading that starts the page's own color's block again: its specifications or details.
    private static let ownHeading = try? NSRegularExpression(
        pattern: #"^(colou?r )?(specifications?|specs|details|data|information|info)\b|^about (this|the) colou?r"#,
        options: [.caseInsensitive])

    /// For each line, whether it sits under a heading of other colors: set by a related heading, cleared by a
    /// specifications heading. A heading is a short line.
    private static func relatedLines(_ lines: [String]) -> [Bool] {
        var related = false
        return lines.map { line in
            if line.count <= 60 {
                let range = NSRange(line.startIndex..., in: line)
                if ownHeading?.firstMatch(in: line, range: range) != nil {
                    related = false
                } else if relatedHeading?.firstMatch(in: line, range: range) != nil {
                    related = true
                }
            }
            return related
        }
    }

    /// The candidate to take: one outside other colors' headings when any is, then the nearest to the page's
    /// name or code fields when it has any, then the first.
    private static func best<Value>(_ candidates: [Candidate<Value>], identity: [Int]) -> Candidate<Value>? {
        let pool = candidates.contains { !$0.isRelated } ? candidates.filter { !$0.isRelated } : candidates
        func distance(_ candidate: Candidate<Value>) -> Int {
            identity.map { abs($0 - candidate.index) }.min() ?? 0
        }
        return pool.enumerated().min { lhs, rhs in
            (distance(lhs.element), lhs.offset) < (distance(rhs.element), rhs.offset)
        }?.element
    }

    /// The candidate nearest line `anchor` within `window`, outside other colors' headings.
    private static func partner<Value>(_ candidates: [Candidate<Value>], of anchor: Int) -> Value? {
        candidates.filter { !$0.isRelated && abs($0.index - anchor) <= window }
            .min { abs($0.index - anchor) < abs($1.index - anchor) }?.value
    }

    /// L*a*b* given as "L*", "a*" and "b*" fields one after another, each within a few lines of the last: "L*", "42.8",
    /// "a*", "-6.7", "b*", "-9.9", or "L*: 42.8" and so on.
    private static func splitLabs(_ lines: [String]) -> [Field] {
        let lFields = fields(lines, ["l*", "l"], spaced: true)
        let aFields = fields(lines, ["a*", "a"], spaced: true)
        let bFields = fields(lines, ["b*", "b"], spaced: true)
        func number(_ value: String) -> String? {
            let trimmed = value.trimmingCharacters(in: .whitespaces)
            // "42,8" is a number too, whose comma `lab` reads (decision 2028).
            let isDecimalComma = trimmed.wholeMatch(of: #/[-+−]?\d+,\d+/#) != nil
            return isDecimalComma || Double(trimmed) != nil ? trimmed : nil
        }
        var found: [Field] = []
        for l in lFields {
            guard let lValue = number(l.value),
                let a = aFields.first(where: { $0.index > l.index && $0.index - l.index <= 4 }),
                let aValue = number(a.value),
                let b = bFields.first(where: { $0.index > a.index && $0.index - a.index <= 4 }),
                let bValue = number(b.value)
            else { continue }
            found.append(Field(index: l.index, value: "\(lValue), \(aValue), \(bValue)"))
        }
        return found
    }

    private static func labeled(_ lines: [String]) -> PaintColor? {
        let related = relatedLines(lines)
        let hexes = fields(lines, hexLabels, spaced: true).compactMap { field in
            hex(field.value).map { Candidate(index: field.index, value: $0, isRelated: related[field.index]) }
        }
        // A whole line "L* 42.8 a* -6.7 b* -9.9" is a Lab too.
        let wholeLines = fields(lines, ["l*", "l"], spaced: true).map { Field(index: $0.index, value: lines[$0.index]) }
        let labs = (fields(lines, labLabels, spaced: true) + splitLabs(lines) + wholeLines).compactMap { field in
            lab(field.value).map { Candidate(index: field.index, value: $0, isRelated: related[field.index]) }
        }
        let names = fields(lines, nameLabels)
        let codes = fields(lines, codeLabels)
        let identity = (names.filter { words($0.value) != nil } + codes.filter { code($0.value) != nil })
            .filter { !related[$0.index] }.map(\.index)
        // The page's own color: a hex or an L*a*b*, outside other colors' headings when one is, nearest its name or
        // code; the other of the two only when it sits with it.
        let hexChoice = best(hexes, identity: identity)
        let labChoice = best(labs, identity: identity)
        var paint = PaintColor()
        let anchor: Int
        switch (hexChoice, labChoice) {
        case (nil, nil): return nil
        case (let hex?, nil):
            anchor = hex.index
            paint.hex = hex.value
        case (nil, let lab?):
            anchor = lab.index
            paint.lab = lab.value
        case (let hex?, let lab?):
            // The one that stands better, as `best` ranks them, then its partner.
            let hexFirst =
                best(
                    [
                        Candidate(index: hex.index, value: 0, isRelated: hex.isRelated),
                        Candidate(index: lab.index, value: 1, isRelated: lab.isRelated),
                    ], identity: identity)?.value == 0
            if hexFirst {
                anchor = hex.index
                paint.hex = hex.value
                paint.lab = partner(labs, of: anchor)
            } else {
                anchor = lab.index
                paint.lab = lab.value
                paint.hex = partner(hexes, of: anchor)
            }
        }
        paint.name = nearest(names.filter { !related[$0.index] }, to: anchor, words)
        paint.brand = nearest(fields(lines, brandLabels).filter { !related[$0.index] }, to: anchor, words)
        paint.code = nearest(codes.filter { !related[$0.index] }, to: anchor, code)
        paint.pageLRV = nearest(fields(lines, lrvLabels, spaced: true).filter { !related[$0.index] }, to: anchor, lrv)
        return paint
    }

    // MARK: Inline, the fallback

    private static func inline(_ page: ProductPage) -> PaintColor? {
        let texts = [page.metaDescription ?? "", page.visibleText]
        var paint = PaintColor()
        for text in texts {
            if paint.hex == nil,
                let match = firstMatch(#"(?i)\bhex(?:\s+code)?\s*[:=]?\s*(#?(?:[0-9a-f]{6}|[0-9a-f]{3}))\b"#, in: text)
            {
                paint.hex = hex(match[0])
            }
            if paint.lab == nil,
                let match = firstMatch(
                    #"(?i)\b(?:cie\s*)?l\*?a\*?b\*?\s*[:=]?\s*\(?([-−]?\d+,\d+\s*[,;/\s]\s*[-−]?\d+(?:,\d+)?\s*[,;/\s]\s*[-−]?\d+(?:,\d+)?)"#,
                    in: text), let numbers = decimalCommaNumbers(match[0])
            {
                paint.lab = labColor(numbers)
            }
            if paint.lab == nil,
                let match = firstMatch(
                    #"(?i)\b(?:cie\s*)?l\*?a\*?b\*?\s*[:=]?\s*\(?(-?\d+(?:\.\d+)?)[,;\s]+(-?\d+(?:\.\d+)?)[,;\s]+(-?\d+(?:\.\d+)?)"#,
                    in: text)
            {
                paint.lab = lab(match.joined(separator: ", "))
            }
            if paint.pageLRV == nil,
                let match = firstMatch(#"(?i)\bLRV\s*(?:of\s*)?[:=]?\s*(\d+(?:\.\d+)?)"#, in: text)
            {
                paint.pageLRV = lrv(match[0])
            }
        }
        guard paint.hex != nil || paint.lab != nil else { return nil }
        // The title's first part, before the site's name: "Made-Up Harbor Fog | Paints".
        let title = page.title.components(separatedBy: CharacterSet(charactersIn: "|—–")).first?
            .trimmingCharacters(in: .whitespaces)
        paint.name = title.flatMap(words)
        return paint
    }

    /// The capture groups of `pattern`'s first match in `text`.
    private static func firstMatch(_ pattern: String, in text: String) -> [String]? {
        guard let regex = try? NSRegularExpression(pattern: pattern),
            let match = regex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text))
        else { return nil }
        return (1..<match.numberOfRanges).compactMap { Range(match.range(at: $0), in: text).map { String(text[$0]) } }
    }

    // MARK: Values

    /// `#RRGGBB` from a value starting with six hex digits, or three (`#4E6` is `#44EE66`), with or without `#`.
    static func hex(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        let digits = trimmed.hasPrefix("#") ? trimmed.dropFirst() : Substring(trimmed)
        let run = digits.prefix(while: \.isHexDigit)
        if let next = digits.dropFirst(run.count).first, next.isLetter || next.isNumber { return nil }
        switch run.count {
        case 6: return "#" + run.uppercased()
        case 3: return "#" + run.uppercased().map { "\($0)\($0)" }.joined()
        default: return nil
        }
    }

    /// Three numbers, the first from 0 to 100, in any of the usual forms: "42.8, -6.7, -9.9", "L* 42.8 a* -6.7 b* -9.9"
    /// or "L 42.8, a -6.7, b -9.9". An illuminant or observer written with it ("D65", "2°") is not one of them.
    static func lab(_ value: String) -> LabColor? {
        guard let noise = try? NSRegularExpression(pattern: #"(?i)\b[dD]\d{2}\b|\d+(\.\d+)?\s*°"#),
            let number = try? NSRegularExpression(pattern: #"[-+−]?\d+(?:\.\d+)?"#)
        else { return nil }
        let cleaned = noise.stringByReplacingMatches(
            in: value, range: NSRange(value.startIndex..., in: value), withTemplate: " ")
        if let numbers = decimalCommaNumbers(cleaned) { return labColor(numbers) }
        let numbers = number.matches(in: cleaned, range: NSRange(cleaned.startIndex..., in: cleaned)).prefix(3)
            .compactMap {
                Range($0.range, in: cleaned).flatMap { Double(cleaned[$0].replacingOccurrences(of: "−", with: "-")) }
            }
        return labColor(numbers)
    }

    private static func labColor(_ numbers: [Double]) -> LabColor? {
        guard numbers.count == 3, numbers.allSatisfy(\.isFinite), (0...100).contains(numbers[0]) else { return nil }
        return LabColor(l: numbers[0], a: numbers[1], b: numbers[2])
    }

    /// The numbers of a value written with decimal commas, "42,8 / -6,7 / -9,9": exactly three, parted by a slash, a
    /// semicolon or a space, at least one with a comma inside it (decision 2028). `nil` for anything else, "43, 7, 10"
    /// and "43,7,10" among them, whose commas part the numbers.
    private static func decimalCommaNumbers(_ value: String) -> [Double]? {
        let marks = value.map { $0.isNumber || ",.-+−".contains($0) ? $0 : " " }
        let parts = String(marks).split(separator: " ").map {
            $0.trimmingCharacters(in: CharacterSet(charactersIn: ","))
        }
        .filter { $0.contains(where: \.isNumber) }
        guard parts.count == 3, parts.contains(where: { $0.contains(",") }),
            parts.allSatisfy({ $0.wholeMatch(of: #/[-+−]?\d+(,\d+)?/#) != nil })
        else { return nil }
        let numbers = parts.compactMap {
            Double($0.replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "−", with: "-"))
        }
        return numbers.count == 3 ? numbers : nil
    }

    /// A number from 0 to 100 at the start of the value: "43 (Medium Light)" gives 43.
    static func lrv(_ value: String) -> Double? {
        let number = value.prefix { $0.isNumber || $0 == "." }
        guard let parsed = Double(number), (0...100).contains(parsed) else { return nil }
        return parsed
    }

    /// Words: a short value that is not a number or a color.
    private static func words(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed.count <= 80, trimmed.contains(where: \.isLetter), hex(trimmed) == nil else {
            return nil
        }
        return trimmed
    }

    /// A paint code: short, one or two words, with a digit or a letter.
    private static func code(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        guard !trimmed.isEmpty, trimmed.count <= 24, trimmed.split(separator: " ").count <= 3 else { return nil }
        return trimmed
    }
}
