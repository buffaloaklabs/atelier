import AtelierCore
import Foundation

/// What a catalog file held: its header, its products, the item IDs it deletes, and each line that did not read, with
/// why (decision 910).
public struct CatalogReadResult: Sendable, Equatable {
    public var header: CatalogHeader?
    public var products: [CatalogProduct]
    /// The item IDs of the file's `delete` lines.
    public var deletes: [String]
    public var problems: [String]

    public init(
        header: CatalogHeader? = nil, products: [CatalogProduct] = [], deletes: [String] = [],
        problems: [String] = []
    ) {
        self.header = header
        self.products = products
        self.deletes = deletes
        self.problems = problems
    }
}

/// Reads a catalog file (JSON Lines) one line at a time, so one bad line costs one line and never the file
/// (decision 910).
public enum CatalogReader {
    /// A line longer than this many bytes is skipped.
    public static let maximumLineBytes = 1_048_576

    /// The products and deletes of `data`, whose first non-blank line must be a version 1 header. A product or delete
    /// naming another source than `expectedSource` is forced to it and counted as a problem; the host, not the file,
    /// says which source a file belongs to.
    public static func read(_ data: Data, expectedSource: String) -> CatalogReadResult {
        var result = CatalogReadResult()
        var bytes = data[...]
        if bytes.starts(with: [0xEF, 0xBB, 0xBF]) { bytes = bytes.dropFirst(3) }
        var seen: Set<String> = []
        var lineNumber = 0
        for rawLine in bytes.split(separator: 0x0A, omittingEmptySubsequences: false) {
            lineNumber += 1
            var line = rawLine
            if line.last == 0x0D { line = line.dropLast() }
            guard line.contains(where: { $0 != 0x20 && $0 != 0x09 }) else { continue }
            func problem(_ text: String) {
                result.problems.append("Line \(lineNumber): \(PlainText.oneLine(text))")
            }
            guard line.count <= maximumLineBytes else {
                problem("longer than \(maximumLineBytes) bytes; skipped.")
                continue
            }
            guard let object = (try? JSONSerialization.jsonObject(with: Data(line))) as? [String: Any] else {
                problem("is not a JSON object; skipped.")
                continue
            }
            let type = object["type"] as? String
            if result.header == nil {
                guard type == "header" else {
                    problem("the file's first line must be a header; nothing read.")
                    return result
                }
                guard readHeader(object, line: Data(line), into: &result, lineNumber: lineNumber) else {
                    return result
                }
                continue
            }
            switch type {
            case "header":
                problem("a second header is ignored.")
            case "product":
                var product: CatalogProduct
                switch parseProduct(object, line: Data(line)) {
                case .refused(let why):
                    problem(why)
                    continue
                case .read(let read):
                    product = read
                }
                if product.source != expectedSource {
                    problem("the product names the source \(product.source), not \(expectedSource); forced to it.")
                    product.source = expectedSource
                }
                guard seen.insert(product.itemID).inserted else {
                    problem("the item \(product.itemID) is listed twice; the first is kept.")
                    continue
                }
                result.products.append(product)
            case "delete":
                guard let itemID = object["itemID"] as? String, !itemID.isEmpty else {
                    problem("a delete with no itemID; skipped.")
                    continue
                }
                if let source = object["source"] as? String, source != expectedSource {
                    problem("the delete names the source \(source), not \(expectedSource); forced to it.")
                }
                result.deletes.append(itemID)
            default:
                problem("has the type \(type.map { "\"\($0)\"" } ?? "none"); skipped.")
            }
        }
        if result.header == nil && result.problems.isEmpty {
            result.problems.append("The file has no header.")
        }
        return result
    }

    private static func readHeader(
        _ object: [String: Any], line: Data, into result: inout CatalogReadResult, lineNumber: Int
    ) -> Bool {
        if let version = object["formatVersion"] as? Int, version != CatalogHeader.currentFormatVersion {
            result.problems.append(
                "Line \(lineNumber): the file is format version \(version); this build reads version "
                    + "\(CatalogHeader.currentFormatVersion). Nothing read.")
            return false
        }
        do {
            guard case .header(let header) = try ContractCoding.decoder.decode(CatalogLine.self, from: line) else {
                result.problems.append("Line \(lineNumber): the header does not read. Nothing read.")
                return false
            }
            result.header = try header.validated()
            return true
        } catch let error as CatalogFormatError {
            result.problems.append("Line \(lineNumber): the header is invalid (\(error)). Nothing read.")
        } catch {
            result.problems.append("Line \(lineNumber): the header does not read. Nothing read.")
        }
        return false
    }

    /// The product one line holds, read exactly as a file's lines are, or why it is refused (a program's `product`
    /// message, decision 961).
    static func readProduct(_ line: Data) -> Result<CatalogProduct, ProductRefusal> {
        guard let object = (try? JSONSerialization.jsonObject(with: line)) as? [String: Any] else {
            return .failure(ProductRefusal(reason: "is not a JSON object"))
        }
        switch parseProduct(object, line: line) {
        case .read(let product): return .success(product)
        case .refused(let why): return .failure(ProductRefusal(reason: why))
        }
    }

    struct ProductRefusal: Error, Equatable { var reason: String }

    private enum ProductParse {
        case read(CatalogProduct)
        case refused(String)
    }

    /// The product a line holds, or why it is refused.
    private static func parseProduct(_ object: [String: Any], line: Data) -> ProductParse {
        let unknown = Set(object.keys).subtracting(CatalogProduct.knownKeys).subtracting(["type"])
        if !unknown.isEmpty {
            return .refused("the product has unknown fields (\(unknown.sorted().joined(separator: ", "))); skipped.")
        }
        let decoded: CatalogLine
        do {
            decoded = try ContractCoding.decoder.decode(CatalogLine.self, from: line)
        } catch {
            return .refused("the product does not read (\(describe(error))); skipped.")
        }
        guard case .product(var product) = decoded else { return .refused("does not read; skipped.") }
        // One line each, free of what a terminal would obey, whoever wrote the file or sent the message (decision 1980).
        product.name = PlainText.oneLine(product.name)
        product.maker = product.maker.map(PlainText.oneLine)
        for text in dimensionTexts(of: product) where !hasUnit(text) {
            return .refused("the size \"\(text)\" has no unit; skipped.")
        }
        if product.itemID.isEmpty || product.name.isEmpty || product.pageURL.isEmpty {
            return .refused("the product's itemID, name or pageURL is empty; skipped.")
        }
        return .read(product)
    }

    private static func dimensionTexts(of product: CatalogProduct) -> [String] {
        let all = [product.dimensions] + product.variants.map(\.dimensions)
        return all.compactMap { $0 }.flatMap { [$0.width, $0.depth, $0.height].compactMap { $0 } }
    }

    /// Whether `text` carries a unit: a letter or an inch or foot mark.
    private static func hasUnit(_ text: String) -> Bool {
        text.contains { $0.isLetter || $0 == "\"" || $0 == "'" || $0 == "″" || $0 == "′" }
    }

    private static func describe(_ error: any Error) -> String {
        if case DecodingError.keyNotFound(let key, _) = error { return "no \(key.stringValue)" }
        if case DecodingError.typeMismatch(_, let context) = error {
            return context.codingPath.map(\.stringValue).joined(separator: ".") + " has the wrong type"
        }
        return "unreadable"
    }
}
