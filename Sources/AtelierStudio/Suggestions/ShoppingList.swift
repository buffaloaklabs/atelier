import AtelierCore
import Foundation

/// A layout's shopping list (decision 1229): what is decided (placed pieces), what is only proposed (the plan's
/// products) and what is still to find, written as Markdown and CSV for the owner. Links are the plain page, never an
/// affiliate link; a product whose source may not be shown never appears, its items listed still to find; an expired
/// product is listed "as last seen" and left out of the total (decisions 913 and 952). The file is the owner's own,
/// which counts as display to the owner under each source's terms.
public struct ShoppingList: Sendable, Equatable {
    public enum Section: String, Sendable {
        case decided, proposed
        case toFind = "to find"
    }
    public enum PriceStatus: String, Sendable {
        case current
        case asLastSeen = "as last seen"
        /// A piece the owner has already: its price is what it cost, and counts in the total (decision 1226).
        case owned
        case none
    }

    /// One row of the plan: an item or a group of items.
    public struct Line: Sendable, Equatable {
        public var section: Section
        public var itemIDs: [String]
        public var kind: FurnitureKind
        public var name: String?
        public var maker: String?
        public var size: String?
        public var count: Int
        public var unitPrice: Money?
        public var priceStatus: PriceStatus
        public var priceSeen: Date?
        /// The product's `pageURL` or the piece's `productURL`; never an affiliate link.
        public var page: String?
        /// The credits of the sources whose data the line shows (`SuggestionAttribution.credits`), joined with ` · `.
        public var credit: String?
        /// Why a line still to find has no proposal, in `ProductPlanText.gap`'s words; nil on every other line.
        public var note: String?

        public init(
            section: Section, itemIDs: [String], kind: FurnitureKind, name: String? = nil, maker: String? = nil,
            size: String? = nil, count: Int, unitPrice: Money? = nil, priceStatus: PriceStatus = .none,
            priceSeen: Date? = nil, page: String? = nil, credit: String? = nil, note: String? = nil
        ) {
            self.section = section
            self.itemIDs = itemIDs
            self.kind = kind
            self.name = name
            self.maker = maker
            self.size = size
            self.count = count
            self.unitPrice = unitPrice
            self.priceStatus = priceStatus
            self.priceSeen = priceSeen
            self.page = page
            self.credit = credit
            self.note = note
        }
    }

    public var roomSlug: String
    public var variant: String
    public var madeAt: Date
    /// In the plan's row order.
    public var lines: [Line]
    /// The plan's total over the rows listed: a product hidden for its source is not counted, its items counted as
    /// without a proposal.
    public var total: ProductPlanTotal

    public init(roomSlug: String, variant: String, madeAt: Date, lines: [Line], total: ProductPlanTotal) {
        self.roomSlug = roomSlug
        self.variant = variant
        self.madeAt = madeAt
        self.lines = lines
        self.total = total
    }

    /// The list for `plan`: one line per row; a proposal whose product has no source entry `registry` shows (expired
    /// within its grace included) is listed still to find with no word of the product, counted as an item without a
    /// proposal, and the total is taken again over the other rows.
    public static func make(
        plan: ProductPlan, roomSlug: String, variant: String, registry: SourceRegistry, now: Date
    ) -> ShoppingList {
        var rows: [ProductPlanRow] = []
        var lines: [Line] = []
        var hiddenItems = 0
        func isShown(_ product: SuggestionProduct) -> Bool {
            !SuggestionSources.showable([product], registry: registry, now: now, includeExpired: true).isEmpty
        }
        func hidden(_ row: ProductPlanRow) -> Line {
            Line(
                section: .toFind, itemIDs: row.itemIDs, kind: row.kind, count: row.count,
                note: row.count == 1
                    ? "No product can be shown for this item." : "No product can be shown for these items.")
        }
        for row in plan.rows {
            switch row.content {
            case .piece(let pieceID, let piece):
                lines.append(pieceLine(row: row, pieceID: pieceID, piece: piece))
            case .proposal(let proposal):
                let product = proposal.chosen.product
                guard isShown(product) else {
                    // Listed still to find, with no word of the product, and counted without a proposal.
                    lines.append(hidden(row))
                    hiddenItems += row.count
                    continue
                }
                let credit = SuggestionAttribution.creditLine(
                    for: product, registry: registry, now: now, includeExpired: true
                )
                let sighting = product.latestPrice
                lines.append(
                    Line(
                        section: .proposed, itemIDs: row.itemIDs, kind: row.kind, name: product.name,
                        maker: product.maker, size: SuggestionText.size(proposal.chosen), count: row.count,
                        unitPrice: sighting?.price,
                        priceStatus: sighting == nil ? .none : (proposal.isExpired ? .asLastSeen : .current),
                        priceSeen: sighting?.seenAt, page: product.pageURL, credit: credit))
            case .gap(.noneWithinTolerance(let nearest)) where !isShown(nearest.product):
                lines.append(hidden(row))
            case .gap(let gap):
                var note = ProductPlanText.gap(gap, row: row)
                // The nearest product is named, so its source is credited beside it, as a proposal's is.
                if case .noneWithinTolerance(let nearest) = gap,
                    let credit = SuggestionAttribution.creditLine(
                        for: nearest.product, registry: registry, now: now, includeExpired: true
                    )
                {
                    note += " \(credit)"
                }
                lines.append(
                    Line(
                        section: .toFind, itemIDs: row.itemIDs, kind: row.kind, count: row.count, note: note))
            }
            rows.append(row)
        }
        var total = ProductPlanBuilder.total(of: rows, budget: plan.total.budget)
        total.itemsWithoutProposal += hiddenItems
        return ShoppingList(roomSlug: roomSlug, variant: variant, madeAt: now, lines: lines, total: total)
    }

    private static func pieceLine(row: ProductPlanRow, pieceID: String, piece: Piece?) -> Line {
        guard let piece else {
            return Line(
                section: .decided, itemIDs: row.itemIDs, kind: row.kind,
                name: "\(pieceID) (no longer in the catalog)", count: row.count)
        }
        return Line(
            section: .decided, itemIDs: row.itemIDs, kind: row.kind, name: piece.name, maker: piece.maker,
            size: SuggestionText.size(piece.size), count: row.count, unitPrice: piece.price,
            priceStatus: piece.status == .owned ? .owned : (piece.price == nil ? .none : .current),
            page: piece.productURL)
    }

    // MARK: Markdown

    static let columns = ["Items", "Product", "Maker", "Size", "Count", "Price", "Seen", "Page", "Credit"]

    /// The list as Markdown: a title, a line on prices, Decided and Proposed as tables, Still to find as a list, then
    /// the total and what it leaves out.
    public func markdown(timeZone: TimeZone = .current) -> String {
        var out: [String] = [
            "# Shopping list: \(Self.cell(roomSlug)) / \(Self.cell(variant))", "",
            "Made \(Self.date(madeAt, format: "MMMM d, yyyy", timeZone: timeZone)). Prices are as seen on the dates "
                + "given; check each page before buying.",
            "",
        ]
        for (section, heading) in [(Section.decided, "Decided"), (.proposed, "Proposed")] {
            out += ["## \(heading)", ""]
            let rows = lines.filter { $0.section == section }
            if rows.isEmpty {
                out += ["None.", ""]
                continue
            }
            out.append(Self.tableRow(Self.columns))
            out.append(Self.tableRow(Self.columns.map { _ in "---" }))
            for line in rows {
                out.append(
                    Self.tableRow(
                        [
                            line.itemIDs.joined(separator: ", "), line.name ?? "", line.maker ?? "", line.size ?? "",
                            String(line.count), Self.priceWords(line),
                            line.priceSeen.map { Self.date($0, format: "MMM d, yyyy", timeZone: timeZone) } ?? "",
                            line.page ?? "", line.credit ?? "",
                        ].map(Self.cell)))
            }
            out.append("")
        }
        out += ["## Still to find", ""]
        let toFind = lines.filter { $0.section == .toFind }
        out +=
            toFind.isEmpty
            ? ["None."]
            : toFind.map { line in
                let kind = ItemFactory.words(line.kind).lowercased()
                let note = line.note.map { ": \(Self.inline($0))" } ?? ""
                return "- \(line.itemIDs.joined(separator: ", ")) (\(kind))\(note)"
            }
        out.append("")
        out.append(
            "**Total: \(ProductPlanText.money(total.amount))** (proposed \(ProductPlanText.money(total.proposed)), "
                + "decided \(ProductPlanText.money(total.pieces))).")
        let notes = ProductPlanText.totalNotes(total)
        if !notes.isEmpty {
            out.append("")
            out += notes.map { "- \($0)" }
        }
        return out.joined(separator: "\n") + "\n"
    }

    static func priceWords(_ line: Line) -> String {
        let price = line.unitPrice.map(ProductPlanText.money)
        return switch line.priceStatus {
        case .owned: "Owned, \(price ?? "no price")"
        case .asLastSeen: price.map { "\($0), as last seen" } ?? "No price"
        case .current, .none: price ?? "No price"
        }
    }

    static func tableRow(_ cells: [String]) -> String { "| " + cells.joined(separator: " | ") + " |" }

    /// A table cell's text: on one line, its pipes escaped.
    static func cell(_ text: String) -> String {
        inline(text).replacingOccurrences(of: "|", with: "\\|")
    }

    static func inline(_ text: String) -> String {
        text.replacingOccurrences(of: "\r\n", with: " ").replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
    }

    // MARK: CSV

    static let csvHeader = [
        "section", "items", "kind", "product", "maker", "size", "count", "unit_price", "currency", "price_status",
        "price_seen", "page", "credit",
    ]

    /// The list as CSV under RFC 4180: CRLF line ends, a field holding a comma, a quote or a line end quoted, its
    /// quotes doubled; items joined with a space and `price_seen` as `yyyy-MM-dd`. A text field a spreadsheet would
    /// read as a formula starts with an apostrophe; the count and the amounts are written as they are.
    public func csv(timeZone: TimeZone = .current) -> String {
        var records = [Self.csvHeader]
        for line in lines {
            let numbers = [String(line.count), line.unitPrice.map(Self.plainAmount) ?? ""]
            let before = [
                line.section.rawValue, line.itemIDs.joined(separator: " "), line.kind.rawValue, line.name ?? "",
                line.maker ?? "", line.size ?? "",
            ]
            let after = [
                line.unitPrice?.currency ?? "", line.priceStatus.rawValue,
                line.priceSeen.map { Self.date($0, format: "yyyy-MM-dd", timeZone: timeZone) } ?? "", line.page ?? "",
                line.credit ?? "",
            ]
            records.append(before.map(Self.plainText) + numbers + after.map(Self.plainText))
        }
        return records.map { $0.map(Self.csvField).joined(separator: ",") + "\r\n" }.joined()
    }

    /// `text` with an apostrophe before it when it starts as a formula does.
    static func plainText(_ text: String) -> String {
        guard let first = text.first, "=+-@".contains(first) else { return text }
        return "'" + text
    }

    static func csvField(_ text: String) -> String {
        guard text.contains(where: { $0 == "," || $0 == "\"" || $0 == "\n" || $0 == "\r" }) else { return text }
        return "\"" + text.replacingOccurrences(of: "\"", with: "\"\"") + "\""
    }

    /// An amount to the cent, with a point and no grouping: "1899.00".
    static func plainAmount(_ money: Money) -> String {
        var rounded = Decimal()
        var amount = money.amount
        NSDecimalRound(&rounded, &amount, 2, .plain)
        let cents = NSDecimalNumber(decimal: rounded * 100).int64Value
        let sign = cents < 0 ? "-" : ""
        return "\(sign)\(abs(cents) / 100).\(String(format: "%02lld", abs(cents) % 100))"
    }

    static func date(_ date: Date, format: String, timeZone: TimeZone) -> String {
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.timeZone = timeZone
        formatter.dateFormat = format
        return formatter.string(from: date)
    }

    // MARK: Files

    /// `<dataDirectory>/exports/shopping/<room>-<variant>.md` and `.csv`.
    public static func fileURLs(dataDirectory: URL, roomSlug: String, variant: String) -> (markdown: URL, csv: URL) {
        let folder = dataDirectory.appending(path: "exports", directoryHint: .isDirectory)
            .appending(path: "shopping", directoryHint: .isDirectory)
        let stem = "\(roomSlug)-\(variant)"
        return (folder.appending(path: "\(stem).md"), folder.appending(path: "\(stem).csv"))
    }

    /// Both files, each through a temporary file and a rename; the folder made as needed.
    public func write(markdown: URL, csv: URL, timeZone: TimeZone = .current) throws {
        for (url, text) in [(markdown, self.markdown(timeZone: timeZone)), (csv, self.csv(timeZone: timeZone))] {
            try FileManager.default.createDirectory(
                at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            try Data(text.utf8).write(to: url, options: .atomic)
        }
    }
}
