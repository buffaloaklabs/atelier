import AtelierCore
import Foundation

extension CatalogOffer {
    /// This offer as money: a plain decimal amount above zero in a valid currency code; `nil` for anything else, such as
    /// `12,x0`. The amount is read as a `Decimal`, never a floating-point number.
    public var money: Money? {
        guard Money.isCurrencyCode(currency), !amount.isEmpty, amount.count <= 24,
            amount.allSatisfy({ $0.isASCII && ($0.isNumber || $0 == ".") }),
            amount.filter({ $0 == "." }).count <= 1, !amount.hasPrefix("."), !amount.hasSuffix("."),
            let value = Decimal(string: amount, locale: Locale(identifier: "en_US_POSIX")), value > 0
        else { return nil }
        return Money(amount: value, currency: currency)
    }
}

extension CatalogProduct {
    /// The newest US dollar offer as money: the latest `seenAt`, an offer with none losing to one with it, the first
    /// of equals winning. `nil` with no readable US dollar offer. Only US dollars are read as the price (decision 868).
    public var newestUSDOffer: Money? {
        var best: (money: Money, seenAt: Date?)?
        for offer in offers {
            guard offer.currency == "USD", let money = offer.money else { continue }
            if let current = best {
                guard let seen = offer.seenAt, current.seenAt.map({ seen > $0 }) ?? true else { continue }
            }
            best = (money, offer.seenAt)
        }
        return best?.money
    }

    /// The identifiers the product gives, read through `ProductIdentifier`, then its page's canonical address.
    public var productIdentifiers: [ProductIdentifier] {
        var found: [ProductIdentifier] = []
        for identifier in identifiers {
            let read: ProductIdentifier?
            switch identifier.kind {
            case .gtin: read = ProductIdentifier.gtin(identifier.value)
            case .mpn: read = maker.flatMap { ProductIdentifier.makerPart(maker: $0, mpn: identifier.value) }
            case .asin: read = ProductIdentifier(key: "asin:\(identifier.value)")
            case .sku: read = ProductIdentifier(key: "retailer:\(source):\(identifier.value)")
            }
            if let read, !found.contains(read) { found.append(read) }
        }
        if let page = ProductIdentifier.canonicalURL(pageURL), !found.contains(page) { found.append(page) }
        return found
    }
}

extension FeedRecord {
    /// The base record of a catalog product (decision 910): variants, options, models and `extra` are not read, so the
    /// index, normalization and matching see the one shape they always did.
    public init(_ product: CatalogProduct) {
        let size = product.dimensions
        self.init(
            source: product.source, itemID: product.itemID, identifiers: product.productIdentifiers,
            name: product.name, maker: product.maker, category: product.category,
            dimensionFields: FeedDimensions(width: size?.width, depth: size?.depth, height: size?.height),
            description: product.description ?? "", price: product.newestUSDOffer, pageURL: product.pageURL,
            photoURLs: product.photos.map(\.url).filter { Piece.isWebAddress($0) }, evidence: product.evidence,
            affiliateURL: product.affiliateURL.flatMap { $0.lowercased().hasPrefix("https://") ? $0 : nil })
    }
}
