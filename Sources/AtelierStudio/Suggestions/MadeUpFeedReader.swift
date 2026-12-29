import AtelierCore
import Foundation

/// The made-up store feed's reader (decision 867): a CSV in the shape affiliate networks and shopping feeds share,
/// with `id`, `title`, `description`, `link`, `image_link`, `additional_image_link`, `price` (`1899.00 USD`), `brand`,
/// `gtin`, `mpn`, `product_type` (a category path), `material`, `color`, `style`, and size columns
/// `product_width`, `product_depth` and `product_height` (`84 in`, `213 cm`) that some rows leave empty. Columns are
/// found by name, in any order; an unknown column is ignored. The real feed gets its own reader in Phase 4, once its
/// format and terms are seen.
public enum MadeUpFeedReader {
    /// The source's name.
    public static let source = "made-up"

    /// The columns a row needs.
    public static let requiredColumns = ["id", "title", "link"]

    /// The records of a feed file: a row whose required fields are empty, whose link is no web address, or whose
    /// field count differs from the header's is skipped and named in `problems`, as is an unreadable price, which
    /// leaves the record unpriced.
    public static func read(_ data: Data) -> FeedReadResult {
        guard var text = String(data: data, encoding: .utf8) else {
            return FeedReadResult(records: [], problems: ["The feed is not UTF-8 text."])
        }
        if text.hasPrefix("\u{FEFF}") { text.removeFirst() }
        let (rows, problem) = FeedCSV.rows(text)
        var problems: [String] = []
        guard let header = rows.first else {
            return FeedReadResult(records: [], problems: ["The feed has no header row."])
        }
        let columns = Dictionary(
            header.fields.enumerated().map {
                ($0.element.trimmingCharacters(in: .whitespaces).lowercased(), $0.offset)
            },
            uniquingKeysWith: { first, _ in first })
        let missing = requiredColumns.filter { columns[$0] == nil }
        guard missing.isEmpty else {
            return FeedReadResult(
                records: [], problems: ["The feed's header lacks \(missing.joined(separator: ", "))."])
        }
        var records: [FeedRecord] = []
        var seen: Set<String> = []
        for row in rows.dropFirst() {
            guard row.fields.count == header.fields.count else {
                problems.append(
                    "Line \(row.line): \(row.fields.count) \(row.fields.count == 1 ? "field" : "fields") where "
                        + "the header has \(header.fields.count); skipped."
                )
                continue
            }
            func value(_ column: String) -> String? {
                guard let index = columns[column] else { return nil }
                let text = row.fields[index].trimmingCharacters(in: .whitespacesAndNewlines)
                return text.isEmpty ? nil : text
            }
            guard let itemID = value("id"), let name = value("title"), let link = value("link") else {
                problems.append("Line \(row.line): no id, title or link; skipped.")
                continue
            }
            guard Piece.isWebAddress(link) else {
                problems.append("Line \(row.line): the link is not a web address; skipped.")
                continue
            }
            guard seen.insert(itemID).inserted else {
                problems.append("Line \(row.line): the id \(itemID) is listed twice; the first is kept.")
                continue
            }
            let maker = value("brand")
            var identifiers: [ProductIdentifier] = []
            if let gtin = value("gtin").flatMap(ProductIdentifier.gtin) { identifiers.append(gtin) }
            if let maker, let mpn = value("mpn"), let part = ProductIdentifier.makerPart(maker: maker, mpn: mpn) {
                identifiers.append(part)
            }
            if let page = ProductIdentifier.canonicalURL(link) { identifiers.append(page) }
            var price: Money?
            if let text = value("price") {
                price = ProductPrice.read(text, defaultCurrency: nil)
                if price == nil { problems.append("Line \(row.line): the price \"\(text)\" does not read; unpriced.") }
            }
            let photos =
                [value("image_link")].compactMap { $0 }
                + (value("additional_image_link")?.split(separator: ",").map {
                    $0.trimmingCharacters(in: .whitespaces)
                } ?? [])
            var evidence: [String: String] = [:]
            for field in ["material", "color", "style"] {
                if let text = value(field) { evidence[field] = text }
            }
            records.append(
                FeedRecord(
                    source: source, itemID: itemID, identifiers: identifiers, name: name, maker: maker,
                    category: value("product_type"),
                    dimensionFields: FeedDimensions(
                        width: value("product_width"), depth: value("product_depth"),
                        height: value("product_height")),
                    description: value("description") ?? "", price: price, pageURL: link,
                    photoURLs: photos.filter { Piece.isWebAddress($0) }, evidence: evidence))
        }
        if case .unterminatedQuote(let line) = problem {
            problems.append("Line \(line): a quote is never closed; the rest of the file is skipped.")
        }
        return FeedReadResult(records: records, problems: problems)
    }
}
