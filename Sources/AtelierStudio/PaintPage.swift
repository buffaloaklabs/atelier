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

    /// The field nearest line `anchor`, within 40 lines, whose value `parse` accepts.
    private static func nearest<T>(_ fields: [Field], to anchor: Int, _ parse: (String) -> T?) -> T? {
        let sorted = fields.filter { abs($0.index - anchor) <= 40 }
            .sorted { abs($0.index - anchor) < abs($1.index - anchor) }
        for field in sorted {
            if let value = parse(field.value) { return value }
        }
        return nil
    }

    private static func labeled(_ lines: [String]) -> PaintColor? {
        let hexes = fields(lines, hexLabels, spaced: true).compactMap { field in hex(field.value).map { (field, $0) } }
        let labs = fields(lines, labLabels, spaced: true).compactMap { field in lab(field.value).map { (field, $0) } }
        guard let anchor = hexes.first?.0.index ?? labs.first?.0.index else { return nil }
        var paint = PaintColor()
        paint.hex = hexes.min { abs($0.0.index - anchor) < abs($1.0.index - anchor) }?.1
        paint.lab = labs.min { abs($0.0.index - anchor) < abs($1.0.index - anchor) }?.1
        paint.name = nearest(fields(lines, nameLabels), to: anchor, words)
        paint.brand = nearest(fields(lines, brandLabels), to: anchor, words)
        paint.code = nearest(fields(lines, codeLabels), to: anchor, code)
        paint.pageLRV = nearest(fields(lines, lrvLabels, spaced: true), to: anchor, lrv)
        return paint
    }

    // MARK: Inline, the fallback

    private static func inline(_ page: ProductPage) -> PaintColor? {
        let texts = [page.metaDescription ?? "", page.visibleText]
        var paint = PaintColor()
        for text in texts {
            if paint.hex == nil, let match = firstMatch(#"(?i)\bhex(?:\s+code)?\s*[:=]?\s*#?([0-9a-f]{6})\b"#, in: text)
            {
                paint.hex = hex(match[0])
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

    /// `#RRGGBB` from a value starting with six hex digits, with or without `#`.
    static func hex(_ value: String) -> String? {
        let trimmed = value.trimmingCharacters(in: .whitespaces)
        let digits = trimmed.hasPrefix("#") ? trimmed.dropFirst() : Substring(trimmed)
        let six = digits.prefix(6)
        guard six.count == 6, six.allSatisfy(\.isHexDigit) else { return nil }
        if let next = digits.dropFirst(6).first, next.isLetter || next.isNumber { return nil }
        return "#" + six.uppercased()
    }

    /// Three numbers, the first from 0 to 100, separated by commas, semicolons or spaces: "42.8, -6.7, -9.9".
    static func lab(_ value: String) -> LabColor? {
        let numbers = value.split(whereSeparator: { $0 == "," || $0 == ";" || $0 == " " || $0 == "(" || $0 == ")" })
            .prefix(3).compactMap { Double($0) }
        guard numbers.count == 3, numbers.allSatisfy(\.isFinite), (0...100).contains(numbers[0]) else { return nil }
        return LabColor(l: numbers[0], a: numbers[1], b: numbers[2])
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
