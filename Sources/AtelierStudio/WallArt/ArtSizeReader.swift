import AtelierCore
import Foundation

/// Wall art's size as its page states it (decision 1197): width and height, a depth when the page gives one, and the
/// label the size was read under.
public struct ArtSizeReading: Sendable, Equatable {
    /// What the size measures, in the order it is preferred: the framed or overall size, then a lettered size, then an
    /// unlabeled pair, then the print's, image's or artwork's size, which leaves out a frame or a mat.
    public enum Label: String, Sendable, CaseIterable {
        case framed, overall, lettered, unlabeled, print
    }

    public var width: ReadValue<Double>
    public var height: ReadValue<Double>
    public var depth: ReadValue<Double>?
    public var label: Label

    public init(width: ReadValue<Double>, height: ReadValue<Double>, depth: ReadValue<Double>?, label: Label) {
        self.width = width
        self.height = height
        self.depth = depth
        self.label = label
    }

    /// Width and height within a millimeter of `other`'s.
    func isSameSize(as other: ArtSizeReading) -> Bool {
        abs(width.value - other.width.value) < 0.001 && abs(height.value - other.height.value) < 0.001
    }
}

/// Reads wall art's size from a listing with no model call (decision 1197), through `ProductDimensions`' readers: the
/// page's lines (its own visible text, its details and its JSON-LD `additionalProperty` pairs), its lettered
/// dimensions, and its product group's variants.
public enum ArtSizeReader {
    /// The artwork's size: a framed or overall size over a lettered one, over an unlabeled pair, over a print's,
    /// image's or artwork's size. An unlettered pair is width × height and a third number is the depth. With several
    /// sizes listed, the page's chosen variant's, else nil.
    public static func read(_ listing: ProductListing) -> ArtSizeReading? {
        if let variants = listing.variantSizes, distinctCount(variants) > 1 {
            return chosenVariant(variants, selection: listing.selection).flatMap(reading(of:))
        }
        var readings = lines(of: listing).compactMap(reading(ofLine:))
        if let dimensions = structuredReading(listing.dimensions) { readings.append(dimensions) }
        for label in ArtSizeReading.Label.allCases {
            let found = readings.filter { $0.reading.label == label }
            guard let first = found.first else { continue }
            var sizes: [(reading: ArtSizeReading, name: String?)] = []
            for candidate in found where !sizes.contains(where: { $0.reading.isSameSize(as: candidate.reading) }) {
                sizes.append(candidate)
            }
            if sizes.count == 1 { return withDepth(first.reading, from: found.map(\.reading)) }
            return chosen(sizes, selection: listing.selection)
        }
        return nil
    }

    /// The middle of `FurnitureKind.wallArt.typicalSize`'s depth, 0.035 m: the depth proposed when a page gives none.
    public static let typicalDepth: Double = {
        let depth = FurnitureKind.wallArt.typicalSize.depth
        return (depth.lowerBound + depth.upperBound) / 2
    }()

    /// The longest line read: 120 characters, as a listed size's.
    static let maximumLineLength = 120

    // MARK: Lines

    /// The details lines first, then the page's own visible text, each a label alone on its line joined to the line
    /// after it.
    static func lines(of listing: ProductListing) -> [String] {
        let raw =
            (listing.detailLines ?? [])
            + ListingParser.ownText(listing.visibleText).components(separatedBy: .newlines)
        let trimmed = raw.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        var joined: [String] = []
        var index = 0
        while index < trimmed.count {
            let line = trimmed[index]
            if index + 1 < trimmed.count, isLabelAlone(line), trimmed[index + 1].first?.isNumber == true {
                joined.append("\(line) \(trimmed[index + 1])")
                index += 2
            } else {
                joined.append(line)
                index += 1
            }
        }
        return joined.filter { $0.count <= maximumLineLength }
    }

    /// A known label, perhaps with more words before its colon, with nothing after it: "Art Print Size:".
    static func isLabelAlone(_ line: String) -> Bool {
        guard let (_, value) = labeled(line) else { return false }
        return value.allSatisfy { $0 == ":" || $0.isWhitespace }
    }

    /// The most characters of words read between a label and its colon: "Print Size" in "Art Print Size:".
    static let maximumLabelWordsLength = 40

    /// A line that starts with a known label: the label, and what follows it. More words between the label and a
    /// colon are part of the label ("Art Print Size: 24 x 36 in", "Outer Frame: …", "Overall Size (Framed): …"),
    /// when they hold no digit; a frame or an overall size they name makes a print's label that one.
    static func labeled(_ line: String) -> (label: ArtSizeReading.Label, value: Substring)? {
        guard let match = line.prefixMatch(of: labelPattern) else { return nil }
        var label = self.label(String(match.output.label))
        let rest = line[match.range.upperBound...]
        let start = rest.drop { $0.isWhitespace || $0 == ":" || $0 == "-" || $0 == "–" }
        guard start.first?.isNumber != true, rest.first?.isWhitespace == true || rest.first == ":",
            let colon = rest.firstIndex(of: ":")
        else { return (label, rest) }
        let words = rest[..<colon]
        guard words.count <= maximumLabelWordsLength, !words.contains(where: \.isNumber) else { return (label, rest) }
        if label == .print, let named = words.firstMatch(of: namedFrame) {
            let word = named.output.word.lowercased()
            label = word == "framed" || word == "with frame" ? .framed : .overall
        }
        return (label, rest[colon...])
    }

    /// A frame or an overall size named among a label's further words.
    nonisolated(unsafe) static let namedFrame = /(?i)\b(?<word>framed|with frame|overall|outer|outside)\b/

    /// One line's size: its label, then a lettered run naming width and height, else an unlettered run of two or
    /// three. The line's own leading word before a colon is kept as its name, which a selection may name ("Medium").
    static func reading(ofLine line: String) -> (reading: ArtSizeReading, name: String?)? {
        var label: ArtSizeReading.Label?
        var rest = Substring(line)
        if let found = labeled(line) {
            label = found.label
            rest = found.value
        }
        let value = rest.trimmingCharacters(in: CharacterSet(charactersIn: ":-–\t ").union(.whitespaces))
        guard value.first?.isNumber == true || label == nil else { return nil }
        let quote = String(line.prefix(200))
        let lettered = ProductDimensions.overall(value)
        if let width = lettered.width, let height = lettered.height {
            return (
                ArtSizeReading(
                    width: ReadValue(value: width, quote: quote), height: ReadValue(value: height, quote: quote),
                    depth: lettered.depth.map { ReadValue(value: $0, quote: quote) }, label: label ?? .lettered),
                nil
            )
        }
        guard let run = ProductDimensions.unletteredRun(value) else { return nil }
        let name = label == nil ? leadingName(value) : nil
        return (
            ArtSizeReading(
                width: ReadValue(value: run[0], quote: quote), height: ReadValue(value: run[1], quote: quote),
                depth: run.count > 2 ? ReadValue(value: run[2], quote: quote) : nil, label: label ?? .unlabeled),
            name
        )
    }

    /// The words before a line's colon, as a size's name: "Medium" in "Medium: 18 x 24 in".
    static func leadingName(_ line: String) -> String? {
        guard let colon = line.firstIndex(of: ":") else { return nil }
        let name = line[..<colon].trimmingCharacters(in: .whitespaces)
        return name.isEmpty || name.contains(where: \.isNumber) ? nil : name
    }

    /// The listing's lettered width and height, under the label its quote carries, else as lettered: the parser read
    /// them from a line or from the product record's own width and height.
    static func structuredReading(_ dimensions: StructuredDimensions) -> (reading: ArtSizeReading, name: String?)? {
        guard let width = dimensions.width, let height = dimensions.height else { return nil }
        let label = labeled(width.quote)?.label ?? .lettered
        return (ArtSizeReading(width: width, height: height, depth: dimensions.depth, label: label), nil)
    }

    /// The labels matched at the start of a line or a property's name, case ignored.
    nonisolated(unsafe) static let labelPattern =
        /(?i)(?<label>framed|frame size|size with frame|overall|outer|outside|print|image|artwork|art|paper)\b(?:\s+(?:size|dimensions?|measurements?|area))?/

    static func label(_ word: String) -> ArtSizeReading.Label {
        switch word.lowercased() {
        case "framed", "frame size", "size with frame": .framed
        case "overall", "outer", "outside": .overall
        default: .print
        }
    }

    // MARK: Choosing among several

    /// The one of several sizes under one label a selection names: an option whose value is the size's name or the
    /// same size; nil when it names none.
    static func chosen(_ sizes: [(reading: ArtSizeReading, name: String?)], selection: ProductSelection?)
        -> ArtSizeReading?
    {
        for option in selection?.options ?? [] {
            let value = option.value.trimmingCharacters(in: .whitespaces)
            if let named = sizes.first(where: { $0.name?.caseInsensitiveCompare(value) == .orderedSame }) {
                return named.reading
            }
            if let run = ProductDimensions.unletteredRun(value),
                let same = sizes.first(where: {
                    abs($0.reading.width.value - run[0]) < 0.001 && abs($0.reading.height.value - run[1]) < 0.001
                })
            {
                return same.reading
            }
        }
        return nil
    }

    /// `reading`, with a depth from another reading of the same size when it has none.
    static func withDepth(_ reading: ArtSizeReading, from others: [ArtSizeReading]) -> ArtSizeReading {
        guard reading.depth == nil, let depth = others.first(where: { $0.depth != nil })?.depth else { return reading }
        var completed = reading
        completed.depth = depth
        return completed
    }

    /// How many different sizes the variants give.
    static func distinctCount(_ variants: [ListedVariantSize]) -> Int {
        var sizes: [ArtSizeReading] = []
        for variant in variants {
            guard let size = reading(of: variant) else { continue }
            if !sizes.contains(where: { $0.isSameSize(as: size) }) { sizes.append(size) }
        }
        return sizes.count
    }

    /// The variant the selection chose: the one at its address, else the one whose name holds every option's value.
    static func chosenVariant(_ variants: [ListedVariantSize], selection: ProductSelection?) -> ListedVariantSize? {
        guard let selection else { return nil }
        if let address = selection.variantURL, let variant = variants.first(where: { $0.url == address }) {
            return variant
        }
        let values = selection.options.map { words($0.value) }.filter { !$0.isEmpty }
        guard !values.isEmpty else { return nil }
        // A name, or a whole part of one between separators ("Large" in "Large / Black"), that is each value.
        if let whole = variants.first(where: { variant in
            let parts = nameParts(variant.name)
            return values.allSatisfy { parts.contains($0) }
        }) {
            return whole
        }
        // Else each value's words, whole and in order, in one variant's name alone: "Large" in two names is no choice.
        let worded = variants.filter { variant in
            let name = words(variant.name ?? "")
            return values.allSatisfy { contains(name, $0) }
        }
        return worded.count == 1 ? worded[0] : nil
    }

    /// A name's lowercased words, split at anything but a letter or a digit.
    static func words(_ text: String) -> [String] {
        text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
    }

    /// A variant's name and each part of it between separators (`/`, `,`, `|`, ` - `, parentheses), as words.
    static func nameParts(_ name: String?) -> [[String]] {
        guard let name else { return [] }
        let parts = name.replacingOccurrences(of: " - ", with: "/").split { "/,|()–".contains($0) }.map(String.init)
        return ([name] + parts).map(words).filter { !$0.isEmpty }
    }

    /// Whether `words` holds `run` whole and in order.
    static func contains(_ words: [String], _ run: [String]) -> Bool {
        guard run.count <= words.count else { return false }
        return (0...(words.count - run.count)).contains { Array(words[$0..<($0 + run.count)]) == run }
    }

    /// A variant's size: its lettered width and height, its depth the thickness, else the plan size in its name as
    /// width × height.
    static func reading(of variant: ListedVariantSize) -> ArtSizeReading? {
        let quote = String((variant.name ?? "The chosen variant").prefix(200))
        if let width = variant.width, let height = variant.height {
            return ArtSizeReading(
                width: ReadValue(value: width, quote: quote), height: ReadValue(value: height, quote: quote),
                depth: variant.depth.map { ReadValue(value: $0, quote: quote) }, label: .lettered)
        }
        guard let plan = variant.plan else { return nil }
        return ArtSizeReading(
            width: ReadValue(value: plan.first, quote: plan.quote),
            height: ReadValue(value: plan.second, quote: plan.quote),
            depth: nil, label: .unlabeled)
    }
}
