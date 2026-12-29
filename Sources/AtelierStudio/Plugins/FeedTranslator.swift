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
    /// The item IDs the feed flagged as deleted (`deleted` mapped to a true value), in file order; none is in `products`.
    public var deletes: [String]
    /// Whether more deletes came than `maxRecords` allows, which leaves the snapshot incomplete.
    public var deleteOverflow = false
    /// The mapped paths of a JSON or XML feed, which have no columns to report.
    public var mappedPaths: [String]
    /// The rows dropped because their item was already read. In a paged feed one means the pages overlapped, so some
    /// other item was likely skipped and the snapshot cannot stand as complete (decision 1008).
    public var duplicateRows = 0

    public init(
        products: [CatalogProduct] = [], problems: [String] = [], rows: Int = 0, invalidRows: Int = 0,
        unmappedColumns: [String] = [], stoppedAtMaximum: Bool = false, reachedEnd: Bool = false,
        deletes: [String] = [], mappedPaths: [String] = []
    ) {
        self.deletes = deletes
        self.mappedPaths = mappedPaths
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
        var run = Accumulator(feed: feed, source: source, fetchedAt: fetchedAt, gate: gate, redactor: redactor)
        run.add(data, maxRecords: maxRecords)
        return run.finish(paginationEnded: true)
    }

    // MARK: One translation, over one document or several

    /// What reading one page made of it.
    public struct PageOutcome: Sendable, Equatable {
        /// The records the page held, valid or not.
        public var records: Int
        /// Whether the page was read to its end: false when `maxRecords` came first, a quote was never closed, the
        /// document did not read or its `rowPath` reached nothing.
        public var readToEnd: Bool
    }

    /// Translates a feed that arrives in pages, or one page alone. Each `add` reads one response with the same
    /// mappings; a product listed on two pages keeps the first; `maxRecords` is shared. `finish` closes the result with
    /// whether pagination ended by its own sign. In `pageMode`, which the page crawler uses, only `pageURL` is
    /// required: an `itemID` or `name` that is not mapped stays empty for the page to fill.
    public struct Accumulator {
        let feed: PluginFeed
        let source: String
        let fetchedAt: Date
        let gate: URLGate
        let redactor: SecretRedactor
        let pageMode: Bool
        var result = TranslationResult()
        var suppressed = 0
        var expressions: [String: NSRegularExpression] = [:]
        var paths: [String: RecordPath] = [:]
        var seen: Set<String> = []
        var allRead = true
        var deleteSet: Set<String> = []
        var maximumDeletes = Int.max
        /// Whether the document was a sitemap index, whose records are sitemaps and not pages.
        public private(set) var sawSitemapIndex = false

        public init(
            feed: PluginFeed, source: String, fetchedAt: Date, gate: URLGate, redactor: SecretRedactor,
            pageMode: Bool = false
        ) {
            self.feed = feed
            self.source = source
            self.fetchedAt = fetchedAt
            self.gate = gate
            self.redactor = redactor
            self.pageMode = pageMode
        }

        /// Reads one response. A JSON or XML feed is parsed here unless `tree` already holds it.
        @discardableResult
        public mutating func add(_ data: Data, maxRecords: Int, tree: RecordTree? = nil) -> PageOutcome {
            let before = result.rows
            maximumDeletes = maxRecords
            let readToEnd: Bool
            switch feed.format {
            case .csv, .tsv: readToEnd = translateCSV(data, maxRecords: maxRecords)
            case .json, .xml: readToEnd = translateDocument(data, tree: tree, maxRecords: maxRecords)
            }
            allRead = allRead && readToEnd
            return PageOutcome(records: result.rows - before, readToEnd: readToEnd)
        }

        public mutating func finish(paginationEnded: Bool) -> TranslationResult {
            if suppressed > 0 { result.problems.append("\(suppressed) more problems are not listed.") }
            suppressed = 0
            // A delete reached on any page removes the item wherever it was listed (decision 947).
            if !deleteSet.isEmpty {
                let removed = Set(result.deletes)
                result.products.removeAll { removed.contains($0.itemID) }
            }
            result.reachedEnd = allRead && paginationEnded && !result.deleteOverflow
            return result
        }

        /// Notes a problem that is not a record's, such as a page that did not load.
        public mutating func note(_ text: String) { problem(text) }

        /// Counts one record a crawler could not use.
        public mutating func countInvalid() {
            result.rows += 1
            result.invalidRows += 1
        }

        mutating func problem(_ text: String) {
            guard result.problems.count < FeedTranslator.maximumProblems else {
                suppressed += 1
                return
            }
            result.problems.append(PlainText.oneLine(redactor.redact(text)))
        }

        /// Whether the CSV was read to its end.
        private mutating func translateCSV(_ data: Data, maxRecords: Int) -> Bool {
            guard var text = String(data: data, encoding: .utf8) else {
                problem("The feed is not UTF-8 text.")
                return false
            }
            if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
            let delimiter = feed.delimiter?.unicodeScalars.first ?? (feed.format == .tsv ? "\t" : ",")
            let (rows, unterminated) = FeedCSV.rows(text, delimiter: delimiter)
            guard let header = rows.first else {
                problem("The feed has no header row.")
                return false
            }
            var columns: [String: Int] = [:]
            for (index, name) in header.fields.enumerated() {
                let key = name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
                if columns[key] == nil { columns[key] = index }
            }
            let used = reportMappedColumns(columns)
            if result.unmappedColumns.isEmpty {
                result.unmappedColumns = header.fields.enumerated().compactMap { index, name in
                    let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
                    return used.contains(index) || trimmed.isEmpty ? nil : redactor.redact(trimmed)
                }
            }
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
                        "Line \(row.line): \(row.fields.count) \(row.fields.count == 1 ? "field" : "fields") where "
                            + "the header has \(header.fields.count); skipped."
                    )
                    result.invalidRows += 1
                    continue
                }
                let fields = row.fields
                take(at: "Line \(row.line)") { name in
                    columns[Self.key(name)].flatMap { $0 < fields.count ? [fields[$0]] : nil } ?? []
                }
            }
            if case .unterminatedQuote(let line)? = unterminated {
                problem("Line \(line): a quote is never closed; the rest of the file is skipped.")
            }
            return !stopped && unterminated == nil
        }

        /// Reads the records of a JSON or XML response at `rowPath`.
        private mutating func translateDocument(_ data: Data, tree: RecordTree?, maxRecords: Int) -> Bool {
            let document: RecordTree
            if let tree {
                document = tree
            } else {
                do { document = try RecordTree.document(data, format: feed.format) } catch {
                    problem("The feed could not be read: \(error)")
                    return false
                }
            }
            var rowPath = effectiveRowPath
            if feed.pages?.from == .sitemap, feed.rowPath == nil, case .object(let root) = document,
                root["sitemapindex"] != nil
            {
                rowPath = "sitemapindex.sitemap"
                sawSitemapIndex = true
            }
            guard let rowPath, let path = compiled(rowPath) else {
                problem("The feed's rowPath does not read as a path.")
                return false
            }
            // A path that reaches nothing at all is a change in the document, not an empty page.
            let holder = RecordPath(steps: Array(path.steps.reversed().drop { $0 == .all }.reversed()))
            if holder.nodes(in: document).isEmpty {
                // XML cannot write an empty list: with no record the parent element stands for an empty page.
                let names = holder.steps.filter { if case .name = $0 { true } else { false } }
                let parent = RecordPath(steps: Array(holder.steps.dropLast()))
                guard feed.format == .xml, names.count >= 2, case .name? = holder.steps.last,
                    !parent.nodes(in: document).isEmpty
                else {
                    problem("The feed has nothing at its rowPath \(rowPath).")
                    return false
                }
                return true
            }
            var records: [RecordTree] = []
            for node in path.nodes(in: document) {
                if case .array(let items) = node { records.append(contentsOf: items) } else { records.append(node) }
            }
            noteMappedPaths()
            for name in result.mappedPaths { _ = compiled(name) }
            let table = paths
            var stopped = false
            for record in records {
                if result.products.count >= maxRecords {
                    result.stoppedAtMaximum = true
                    stopped = true
                    break
                }
                result.rows += 1
                take(at: "Record \(result.rows)") { name in
                    table[name]?.strings(in: record) ?? []
                }
            }
            return !stopped
        }

        /// A sitemap's default records, else the manifest's.
        var effectiveRowPath: String? {
            feed.rowPath ?? (feed.pages?.from == .sitemap ? "urlset.url" : nil)
        }

        private mutating func compiled(_ text: String) -> RecordPath? {
            if let known = paths[text] { return known }
            guard let built = try? RecordPath(text) else { return nil }
            paths[text] = built
            return built
        }

        private mutating func noteMappedPaths() {
            guard result.mappedPaths.isEmpty else { return }
            var names: Set<String> = []
            for mapping in effectiveFields.values { names.formUnion(Self.columnNames(of: mapping)) }
            result.mappedPaths = names.sorted()
        }

        /// Makes one record into a product, a delete or an invalid row, and counts it.
        private mutating func take(at place: String, cells: (String) -> [String]) {
            switch product(at: place, cells: cells) {
            case .invalid:
                result.invalidRows += 1
            case .delete(let id):
                if deleteSet.insert(id).inserted {
                    if deleteSet.count > maximumDeletes {
                        problem("\(place): more deletes than maxRecords; the rest are not applied.")
                        result.deleteOverflow = true
                    } else {
                        result.deletes.append(id)
                    }
                }
            case .product(let product):
                if let size = CatalogWriter.lineBytes(of: product), size > CatalogReader.maximumLineBytes {
                    problem(
                        "\(place): the product is \(size) bytes as a catalog line, over \(CatalogReader.maximumLineBytes); skipped."
                    )
                    result.invalidRows += 1
                    return
                }
                let identity = product.itemID.isEmpty ? product.pageURL : product.itemID
                guard seen.insert(identity).inserted else {
                    problem("\(place): the item \(identity) is listed twice; the first is kept.")
                    result.duplicateRows += 1
                    return
                }
                result.products.append(product)
            }
        }

        private enum Taken {
            case product(CatalogProduct)
            case delete(String)
            case invalid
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
            case .spec(let spec):
                (spec.column.map { [$0] } ?? []) + (spec.columns ?? [])
                    + ((spec.template.flatMap { try? FieldTemplate($0) })?.placeholders ?? [])
            }
        }

        // MARK: A row

        private mutating func product(at line: String, cells: (String) -> [String]) -> Taken {
            func values(_ target: String) -> [String] {
                guard let mapping = effectiveFields[target] else { return [] }
                return fieldValues(mapping, target: target, at: line, cells: cells)
            }
            func first(_ target: String) -> String? { values(target).first }

            // Read once: a joined ID's problem is recorded as it is read (decision 1009).
            let readID = first("itemID")
            if !pageMode, let id = readID, let flag = first("deleted"), Self.isTrue(flag) {
                return .delete(id)
            }
            // A name and a maker are one line each, free of what a terminal would obey (decision 1980).
            func oneLine(_ target: String) -> String? {
                first(target).map(PlainText.oneLine).flatMap { $0.isEmpty ? nil : $0 }
            }
            let readName = oneLine("name")
            guard let page = first("pageURL"), pageMode || (readID != nil && readName != nil) else {
                problem(
                    pageMode ? "\(line): no page link; skipped." : "\(line): no item ID, name or page link; skipped.")
                return .invalid
            }
            let itemID = readID ?? ""
            let name = readName ?? ""
            guard let pageURL = URL(string: page), !redactor.contains(page) else {
                problem("\(line): the page link is not usable; skipped.")
                return .invalid
            }
            if case .refused(let why) = URLGate.verdict(forLink: pageURL) {
                problem("\(line): the page link is refused (\(why)); skipped.")
                return .invalid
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
                    problem("\(line): the price does not read as an amount and a currency code; unpriced.")
                }
            case (nil, nil): break
            default: problem("\(line): the price has an amount or a currency but not both; unpriced.")
            }
            var photos: [CatalogMedia] = []
            for text in values("photos") {
                guard let url = URL(string: text), !redactor.contains(text) else {
                    problem("\(line): a photo address is not usable; dropped.")
                    continue
                }
                if case .refused(let why) = gate.verdict(forMedia: url) {
                    problem("\(line): a photo is refused (\(why)); dropped.")
                    continue
                }
                photos.append(CatalogMedia(url: text))
            }
            var affiliate: String?
            if let text = first("affiliateURL") {
                if let url = URL(string: text), !redactor.contains(text), case .allowed = URLGate.verdict(forLink: url)
                {
                    affiliate = text
                } else {
                    problem("\(line): the affiliate link is not usable; dropped.")
                }
            }
            var evidence: [String: String] = [:]
            for target in effectiveFields.keys where target.hasPrefix("evidence.") {
                if let text = first(target) { evidence[String(target.dropFirst("evidence.".count))] = text }
            }
            return .product(
                CatalogProduct(
                    source: source, itemID: itemID, name: name, pageURL: page, identifiers: identifiers,
                    maker: oneLine("maker"), category: first("category"), description: first("description"),
                    dimensions: dimensions.isEmpty ? nil : dimensions, offers: offers, photos: photos,
                    evidence: evidence, affiliateURL: affiliate))
        }

        /// The mappings, with a sitemap's `loc` as its pages' address when none is given.
        private var effectiveFields: [String: FieldMapping] {
            var fields = feed.fields
            if feed.pages?.from == .sitemap, fields["pageURL"] == nil { fields["pageURL"] = .column("loc") }
            return fields
        }

        private static func isTrue(_ text: String) -> Bool {
            ["true", "1", "yes"].contains(text.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
        }

        /// The values a mapping reads from `row`, trimmed, with empties dropped; a joined mapping's one value is its
        /// columns' values joined, or nothing when one is missing or holds several; a template's one value is its text
        /// with each placeholder's one value, percent-encoded, or nothing on the same terms; a dimension's bare number
        /// takes its unit, and a pattern keeps its group.
        private mutating func fieldValues(
            _ mapping: FieldMapping, target: String, at line: String, cells: (String) -> [String]
        ) -> [String] {
            let spec: FieldSpec
            switch mapping {
            case .column(let name): spec = FieldSpec(column: name)
            case .spec(let value): spec = value
            }
            var raw: [String] = []
            if let constant = spec.constant {
                raw = [constant]
            } else if let join = spec.join, let names = spec.columns {
                // Every part or none, each exactly one value (decision 1009): a part with no value, or with several,
                // leaves the field out; several are a problem, since a guessed identity is worse than a skipped row.
                var parts: [String] = []
                for name in names {
                    let values = cells(name).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                    if values.count > 1 {
                        problem(
                            "\(line): the \(target) part \(name) holds \(values.count) values; it has no \(target).")
                        return []
                    }
                    guard let part = values.first else { return [] }
                    parts.append(part)
                }
                raw = [parts.joined(separator: join)]
            } else if let text = spec.template {
                // Each placeholder exactly one value, as a join's parts (decision 1100), percent-encoded.
                guard let template = try? FieldTemplate(text) else { return [] }
                var several: String?
                let filled = template.filled { name in
                    let values = cells(name).map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
                        .filter { !$0.isEmpty }
                    if values.count > 1 {
                        several = several ?? "\(name) holds \(values.count) values"
                        return nil
                    }
                    return values.first
                }
                if let several {
                    problem("\(line): the \(target) placeholder \(several); it has no \(target).")
                    return []
                }
                guard let filled else { return [] }
                raw = [filled]
            } else {
                for name in (spec.column.map { [$0] } ?? []) + (spec.columns ?? []) {
                    raw.append(contentsOf: cells(name))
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
                values = values.compactMap { matching($0, pattern: pattern, group: spec.group, at: line) }
            }
            if target.hasPrefix("dimensions.") {
                let unit = spec.unit ?? feed.defaultUnit
                values = values.compactMap { withUnit($0, unit: unit, at: line) }
            }
            return values
        }

        private mutating func matching(_ value: String, pattern: String, group: Int?, at line: String) -> String? {
            guard value.count <= PluginCeilings.patternInputLimit else {
                problem(
                    "\(line): a value is longer than \(PluginCeilings.patternInputLimit) characters; its pattern is not run."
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
                problem("\(line): a pattern does not compile; the field is left out.")
                return nil
            }
            let range = NSRange(value.startIndex..., in: value)
            guard let match = expression.firstMatch(in: value, range: range) else {
                problem("\(line): a value does not match its pattern; the field is left out.")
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
        private mutating func withUnit(_ value: String, unit: PluginFeed.LengthUnit?, at line: String) -> String? {
            let hasUnit = value.contains { $0.isLetter || "\"'″′".contains($0) }
            if hasUnit { return value }
            guard let unit else {
                problem("\(line): the size \"\(value)\" has no unit and the feed names none; dropped.")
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
