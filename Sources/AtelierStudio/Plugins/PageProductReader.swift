import AtelierCore
import Foundation

/// Reads a product page's JSON-LD into a catalog product (decision 943), as `ListingParser` reads a loaded page's: the
/// page's own `Product`, else a `ProductGroup`, through the parser's own helpers. It names no network and runs nothing.
enum PageProductReader {
    /// What a page gave: the product with only what the record says, or why there is none.
    enum Reading {
        case product(CatalogProduct)
        case none(String)
    }

    static func read(html: String, pageURL: URL, source: String, fetchedAt: Date, gate: URLGate) -> Reading {
        read(
            blocks: JSONLDExtractor.blocks(in: html), pageURL: pageURL, source: source, fetchedAt: fetchedAt, gate: gate
        )
    }

    /// The JSON-LD node a page's blocks describe its product with: its `Product`, else a `ProductGroup`.
    static func productNode(blocks: [String], pageURL: URL) -> [String: Any]? {
        var nodes: [[String: Any]] = []
        for block in blocks {
            guard let data = block.data(using: .utf8),
                let object = try? JSONSerialization.jsonObject(with: data, options: [.fragmentsAllowed])
            else { continue }
            nodes.append(contentsOf: ListingParser.flatten(object))
        }
        let canonical = Optional(pageURL.absoluteString).flatMap(ProductIdentifier.canonicalURL)
        return ListingParser.chooseProductNode(
            nodes: nodes, canonical: canonical, address: pageURL.absoluteString)
    }

    /// `read(html:…)` over the page's JSON-LD blocks already extracted, as a captured page holds them (decision 999).
    /// `address`, when given, is the product's own address (decision 1031): its page address and, with no SKU, product
    /// ID or part number, its item ID; `pageURL` still chooses the node and resolves its photos.
    static func read(
        blocks: [String], pageURL: URL, address: URL? = nil, source: String, fetchedAt: Date, gate: URLGate
    ) -> Reading {
        guard let product = productNode(blocks: blocks, pageURL: pageURL) else {
            return .none("the page has no product record")
        }
        let variants = ListingParser.flatten(product["hasVariant"] ?? [Any]())
        func clean(_ value: Any?) -> String? {
            ListingParser.text(value).map(ListingParser.clean).flatMap { $0.isEmpty ? nil : $0 }
        }
        guard let name = clean(product["name"]) else { return .none("the product record has no name") }
        let maker = ListingParser.brandName(product["brand"]) ?? ListingParser.brandName(product["manufacturer"])
        var identifiers: [CatalogIdentifier] = []
        for key in ["gtin14", "gtin13", "gtin12", "gtin8", "gtin"] {
            if let text = ListingParser.text(product[key]), ProductIdentifier.gtin(text) != nil {
                identifiers.append(CatalogIdentifier(kind: .gtin, value: text))
                break
            }
        }
        if let mpn = clean(product["mpn"]) { identifiers.append(CatalogIdentifier(kind: .mpn, value: mpn)) }
        let sku = clean(product["sku"])
        if let sku { identifiers.append(CatalogIdentifier(kind: .sku, value: sku)) }
        let page = address ?? pageURL
        let itemID = sku ?? clean(product["productID"]) ?? clean(product["mpn"]) ?? page.absoluteString

        func size(_ key: String) -> String? {
            ListingParser.length(product[key]).map { Self.meters($0.value) }
        }
        let dimensions = FeedDimensionsText(width: size("width"), depth: size("depth"), height: size("height"))

        var offers: [CatalogOffer] = []
        let price =
            ListingParser.recordPrice(product, address: pageURL.absoluteString)
            ?? ListingParser.lowestPrice(variants.map { $0["offers"] })
        if let money = price?.value, Money.isCurrencyCode(money.currency) {
            offers.append(
                CatalogOffer(
                    amount: NSDecimalNumber(decimal: money.amount).stringValue, currency: money.currency,
                    seenAt: fetchedAt))
        }
        var photos: [CatalogMedia] = []
        for text in ListingParser.imageURLs(product["image"]) {
            guard let address = ListingParser.absolute(text, base: pageURL.absoluteString),
                let url = URL(string: address), gate.verdict(forMedia: url).isAllowed
            else { continue }
            if !photos.contains(where: { $0.url == address }) { photos.append(CatalogMedia(url: address)) }
        }
        return .product(
            CatalogProduct(
                source: source, itemID: itemID, name: name, pageURL: page.absoluteString, identifiers: identifiers,
                maker: maker.map(ListingParser.clean).flatMap { $0.isEmpty ? nil : $0 },
                category: clean(product["category"]), description: clean(product["description"]),
                dimensions: dimensions.isEmpty ? nil : dimensions, offers: offers, photos: photos))
    }

    /// A length in meters as the catalog writes one, with its unit.
    private static func meters(_ value: Double) -> String {
        var text = String(format: "%.4f", value)
        while text.hasSuffix("0") { text.removeLast() }
        if text.hasSuffix(".") { text.removeLast() }
        return "\(text) m"
    }

    /// `stub`'s fields over `page`'s: what the feed mapped wins, and the page fills the rest.
    static func merged(feed stub: CatalogProduct, page: CatalogProduct) -> CatalogProduct {
        var product = page
        product.pageURL = stub.pageURL
        product.affiliateURL = stub.affiliateURL
        if !stub.itemID.isEmpty { product.itemID = stub.itemID }
        if !stub.name.isEmpty { product.name = stub.name }
        product.maker = stub.maker ?? page.maker
        product.category = stub.category ?? page.category
        product.description = stub.description ?? page.description
        var dimensions = page.dimensions ?? FeedDimensionsText()
        dimensions.width = stub.dimensions?.width ?? dimensions.width
        dimensions.depth = stub.dimensions?.depth ?? dimensions.depth
        dimensions.height = stub.dimensions?.height ?? dimensions.height
        product.dimensions = dimensions.isEmpty ? nil : dimensions
        let stubKinds = Set(stub.identifiers.map(\.kind))
        product.identifiers = stub.identifiers + page.identifiers.filter { !stubKinds.contains($0.kind) }
        if !stub.offers.isEmpty { product.offers = stub.offers }
        if !stub.photos.isEmpty { product.photos = stub.photos }
        product.evidence = page.evidence.merging(stub.evidence) { _, mapped in mapped }
        return product
    }
}
