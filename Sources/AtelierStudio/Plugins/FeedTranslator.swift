import AtelierCore
import Foundation

/// What translating a feed made: its products in file order, and what it skipped or dropped, with why.
public struct TranslationResult: Sendable, Equatable {
    public var products: [CatalogProduct]
    /// One line per skipped row or dropped field, each naming its line and free of every secret.
    public var problems: [String]
    /// The data rows read, valid or not.
    public var rows: Int
    /// The rows skipped: ragged, lacking a required field, or with a page link the host refuses.
    public var invalidRows: Int
    /// The feed's columns no mapping reads, as the feed names them.
    public var unmappedColumns: [String]
    /// Whether `maxRecords` was reached before the end of the feed.
    public var stoppedAtMaximum: Bool
    /// Whether every row of the feed was read: false when the reading stopped at `maxRecords`, at a quote never closed
    /// or for any other reason before the end. Only a feed read to its end may stand as a complete snapshot.
    public var reachedEnd: Bool

    public init(
        products: [CatalogProduct] = [], problems: [String] = [], rows: Int = 0, invalidRows: Int = 0,
        unmappedColumns: [String] = [], stoppedAtMaximum: Bool = false, reachedEnd: Bool = false
    ) {
        self.products = products
        self.problems = problems
        self.rows = rows
        self.invalidRows = invalidRows
        self.unmappedColumns = unmappedColumns
        self.stoppedAtMaximum = stoppedAtMaximum
        self.reachedEnd = reachedEnd
    }
}

/// Translates a CSV or TSV feed into catalog products by a manifest's mappings (decision 917). The host forces
/// `source` and gives each offer its `seenAt`; a plugin supplies neither. Nothing here fetches or executes anything.
public enum FeedTranslator {
    /// The most problems kept; the rest are counted in one last line.
    public static let maximumProblems = 200

    public static func translate(
        _ data: Data, feed: PluginFeed, source: String, fetchedAt: Date, maxRecords: Int, gate: URLGate,
        redactor: SecretRedactor
    ) -> TranslationResult {
        var run = Run(feed: feed, source: source, fetchedAt: fetchedAt, gate: gate, redactor: redactor)
        run.translate(data, maxRecords: maxRecords)
        return run.finish()
    }

    // MARK: One translation

    private struct Run {
        let feed: PluginFeed
        let source: String
        let fetchedAt: Date
        let gate: URLGate
        let redactor: SecretRedactor
        var result = TranslationResult()
        var suppressed = 0
        var expressions: [String: NSRegularExpression] = [:]

        init(feed: PluginFeed, source: String, fetchedAt: Date, gate: URLGate, redactor: SecretRedactor) {
            self.feed = feed
            self.source = source
            self.fetchedAt = fetchedAt
            self.gate = gate
            self.redactor = redactor
        }

        mutating func problem(_ text: String) {
            guard result.problems.count < FeedTranslator.maximumProblems else {
                suppressed += 1
                return
            }
            result.problems.append(redactor.redact(text))
        }

        mutating func finish() -> TranslationResult {
            if suppressed > 0 { result.problems.append("\(suppressed) more problems are not listed.") }
            return result
        }

        mutating func translate(_ data: Data, maxRecords: Int) {
            guard var text = String(data: data, encoding: .utf8) else {
                problem("The feed is not UTF-8 text.")
                return
            }
            if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
            let delimiter = feed.delimiter?.unicodeScalars.first ?? (feed.format == .tsv ? "\t" : ",")
            let (rows, unterminated) = FeedCSV.rows(text, delimiter: delimiter)
            guard let header = rows.first else {
                problem("The feed has no header row.")
                return
            }
            var columns: [String: Int] = [:]
            for (index, name) in header.fields.enumerated() {
                let key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if columns[key] == nil { columns[key] = index }
            }
            let used = reportMappedColumns(columns)
            result.unmappedColumns = header.fields.enumerated().compactMap { index, name in
                let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                return used.contains(index) || trimmed.isEmpty ? nil : redactor.redact(trimmed)
            }
            var seen: Set<String> = []
            var stopped = false
            for row in rows.dropFirst() {
                if result.products.count >= maxRecords {
                    result.stoppedAtMaximum = true
                    stopped = true
                    break
                }
                result.rows += 1
                guard row.fields.count == header.fields.count else {
                    problem(
                        "Line \(row.line): \(row.fields.count) fields where the header has \(header.fields.count); skipped."
                    )
                    result.invalidRows += 1
                    continue
                }
                guard let product = product(from: row, columns: columns) else {
                    result.invalidRows += 1
                    continue
                }
                if let size = CatalogWriter.lineBytes(of: product), size > CatalogReader.maximumLineBytes {
                    problem(
                        "Line \(row.line): the product is \(size) bytes as a catalog line, over \(CatalogReader.maximumLineBytes); skipped."
                    )
                    result.invalidRows += 1
                    continue
                }
                guard seen.insert(product.itemID).inserted else {
                    problem("Line \(row.line): the item \(product.itemID) is listed twice; the first is kept.")
                    continue
                }
                result.products.append(product)
            }
            if case .unterminatedQuote(let line)? = unterminated {
                problem("Line \(line): a quote is never closed; the rest of the file is skipped.")
            }
            result.reachedEnd = !stopped && unterminated == nil
        }

        /// The columns the mappings read, found by name; one a mapping names and the feed lacks is a problem.
        private mutating func reportMappedColumns(_ columns: [String: Int]) -> Set<Int> {
            var used: Set<Int> = []
            var missing: Set<String> = []
            for mapping in feed.fields.values {
                for name in Self.columnNames(of: mapping) {
                    if let index = columns[Self.key(name)] { used.insert(index) } else { missing.insert(name) }
                }
            }
            for name in missing.sorted() { problem("The feed has no column named \(name).") }
            return used
        }

        private static func key(_ name: String) -> String {
            name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        }

        private static func columnNames(of mapping: FieldMapping) -> [String] {
            switch mapping {
            case .column(let name): [name]
            case .spec(let spec): (spec.column.map { [$0] } ?? []) + (spec.columns ?? [])
            }
        }

        // MARK: A row

        private mutating func product(from row: FeedCSV.Row, columns: [String: Int]) -> CatalogProduct? {
            let line = row.line
            func values(_ target: String) -> [String] {
                guard let mapping = feed.fields[target] else { return [] }
                return fieldValues(mapping, target: target, row: row, columns: columns)
            }
            func first(_ target: String) -> String? { values(target).first }

            guard let itemID = first("itemID"), let name = first("name"), let page = first("pageURL") else {
                problem("Line \(line): no item ID, name or page link; skipped.")
                return nil
            }
            guard let pageURL = URL(string: page), !redactor.contains(page) else {
                problem("Line \(line): the page link is not usable; skipped.")
                return nil
            }
            if case .refused(let why) = URLGate.verdict(forLink: pageURL) {
                problem("Line \(line): the page link is refused (\(why)); skipped.")
                return nil
            }
            var identifiers: [CatalogIdentifier] = []
            for kind in CatalogIdentifier.Kind.allCases {
                if let value = first("identifiers.\(kind.rawValue)") {
                    identifiers.append(CatalogIdentifier(kind: kind, value: value))
                }
            }
            let dimensions = FeedDimensionsText(
                width: first("dimensions.width"), depth: first("dimensions.depth"), height: first("dimensions.height"))
            var offers: [CatalogOffer] = []
            switch (first("offers.amount"), first("offers.currency")) {
            case (let amount?, let currency?):
                if Self.isPlainDecimal(amount) && Self.isCurrencyCode(currency) {
                    offers.append(CatalogOffer(amount: amount, currency: currency, seenAt: fetchedAt))
                } else {
                    problem("Line \(line): the price does not read as an amount and a currency code; unpriced.")
                }
            case (nil, nil): break
            default: problem("Line \(line): the price has an amount or a currency but not both; unpriced.")
            }
            var photos: [CatalogMedia] = []
            for text in values("photos") {
                guard let url = URL(string: text), !redactor.contains(text) else {
                    problem("Line \(line): a photo address is not usable; dropped.")
                    continue
                }
                if case .refused(let why) = gate.verdict(forMedia: url) {
                    problem("Line \(line): a photo is refused (\(why)); dropped.")
                    continue
                }
                photos.append(CatalogMedia(url: text))
            }
            var evidence: [String: String] = [:]
            for target in feed.fields.keys where target.hasPrefix("evidence.") {
                if let text = first(target) { evidence[String(target.dropFirst("evidence.".count))] = text }
            }
            return CatalogProduct(
                source: source, itemID: itemID, name: name, pageURL: page, identifiers: identifiers,
                maker: first("maker"), category: first("category"), description: first("description"),
                dimensions: dimensions.isEmpty ? nil : dimensions, offers: offers, photos: photos, evidence: evidence)
        }

        /// The values a mapping reads from `row`, trimmed, with empties dropped; a dimension's bare number takes its
        /// unit, and a pattern keeps its group.
        private mutating func fieldValues(
            _ mapping: FieldMapping, target: String, row: FeedCSV.Row, columns: [String: Int]
        ) -> [String] {
            let spec: FieldSpec
            switch mapping {
            case .column(let name): spec = FieldSpec(column: name)
            case .spec(let value): spec = value
            }
            var raw: [String] = []
            if let constant = spec.constant {
                raw = [constant]
            } else {
                for name in (spec.column.map { [$0] } ?? []) + (spec.columns ?? []) {
                    if let index = columns[Self.key(name)], index < row.fields.count { raw.append(row.fields[index]) }
                }
            }
            var values: [String] = []
            for cell in raw {
                let pieces = spec.split.map { cell.components(separatedBy: $0) } ?? [cell]
                for piece in pieces {
                    let trimmed = piece.trimmingCharacters(in: .whitespacesAndNewlines)
                    if !trimmed.isEmpty { values.append(trimmed) }
                }
            }
            if let pattern = spec.pattern {
                values = values.compactMap { matching($0, pattern: pattern, group: spec.group, line: row.line) }
            }
            if target.hasPrefix("dimensions.") {
                let unit = spec.unit ?? feed.defaultUnit
                values = values.compactMap { withUnit($0, unit: unit, line: row.line) }
            }
            return values
        }

        private mutating func matching(_ value: String, pattern: String, group: Int?, line: Int) -> String? {
            guard value.count <= PluginCeilings.patternInputLimit else {
                problem(
                    "Line \(line): a value is longer than \(PluginCeilings.patternInputLimit) characters; its pattern is not run."
                )
                return nil
            }
            let expression: NSRegularExpression
            if let known = expressions[pattern] {
                expression = known
            } else if let built = try? NSRegularExpression(pattern: pattern) {
                expressions[pattern] = built
                expression = built
            } else {
                problem("Line \(line): a pattern does not compile; the field is left out.")
                return nil
            }
            let range = NSRange(value.startIndex..., in: value)
            guard let match = expression.firstMatch(in: value, range: range) else {
                problem("Line \(line): a value does not match its pattern; the field is left out.")
                return nil
            }
            let index = group ?? (expression.numberOfCaptureGroups > 0 ? 1 : 0)
            guard index <= expression.numberOfCaptureGroups, let found = Range(match.range(at: index), in: value) else {
                return nil
            }
            let text = String(value[found]).trimmingCharacters(in: .whitespacesAndNewlines)
            return text.isEmpty ? nil : text
        }

        /// `84` with an `in` unit is `84 in`; a value that already carries a unit keeps it, and a bare number with no
        /// unit to give it is dropped, since a catalog file refuses one.
        private mutating func withUnit(_ value: String, unit: PluginFeed.LengthUnit?, line: Int) -> String? {
            let hasUnit = value.contains { $0.isLetter || "\"'″′".contains($0) }
            if hasUnit { return value }
            guard let unit else {
                problem("Line \(line): the size \"\(value)\" has no unit and the feed names none; dropped.")
                return nil
            }
            return "\(value) \(unit.rawValue)"
        }

        private static func isPlainDecimal(_ text: String) -> Bool {
            let parts = text.split(separator: ".", omittingEmptySubsequences: false)
            guard parts.count <= 2, !text.isEmpty, text.count <= 24 else { return false }
            return parts.allSatisfy { !$0.isEmpty && $0.allSatisfy { $0.isASCII && $0.isNumber } }
        }

        private static func isCurrencyCode(_ text: String) -> Bool {
            text.count == 3 && text.allSatisfy { $0.isASCII && $0.isUppercase }
        }
    }
}
