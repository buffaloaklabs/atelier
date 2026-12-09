import Foundation

/// One way to name a product, normalized so that two pages naming the same product give the same key (decision 430).
///
/// Strongest first: a GTIN (UPC or EAN, as GTIN-14), the maker with the maker's part number, a retailer's own stable
/// product ID (Amazon's ASIN), and the retailer's canonical URL. An identifier encodes as its `key`.
///
/// The static functions `gtin(_:)`, `makerPart(maker:mpn:)` and `canonicalURL(_:)` normalize and check text and return
/// `nil` for anything that is not one; the cases of the same names hold values already normalized.
public enum ProductIdentifier: Sendable, Hashable {
    /// 14 digits with a valid GS1 check digit.
    case gtin(String)
    /// The maker lowercased and the part number uppercased, letters and digits only.
    case makerPart(maker: String, mpn: String)
    /// A retailer's own product ID: `amazon` and the ASIN.
    case retailerID(retailer: String, id: String)
    /// An `http` or `https` URL, its scheme and host lowercased, without query, fragment or trailing slash.
    case canonicalURL(String)

    /// `gtin:<14 digits>`, `mpn:<maker>:<MPN>`, `asin:<ASIN>` or `url:<url>`.
    public var key: String {
        switch self {
        case .gtin(let digits): "gtin:\(digits)"
        case .makerPart(let maker, let mpn): "mpn:\(maker):\(mpn)"
        case .retailerID(let retailer, let id): retailer == "amazon" ? "asin:\(id)" : "retailer:\(retailer):\(id)"
        case .canonicalURL(let url): "url:\(url)"
        }
    }

    /// The identifier a `key` names, or `nil` when the key is not one this type writes.
    public init?(key: String) {
        guard let colon = key.firstIndex(of: ":") else { return nil }
        let scheme = key[..<colon]
        let rest = String(key[key.index(after: colon)...])
        switch scheme {
        case "gtin":
            guard let identifier = ProductIdentifier.gtin(rest), identifier.key == key else { return nil }
            self = identifier
        case "mpn":
            let parts = rest.split(separator: ":", omittingEmptySubsequences: false)
            guard parts.count == 2,
                let identifier = ProductIdentifier.makerPart(maker: String(parts[0]), mpn: String(parts[1])),
                identifier.key == key
            else { return nil }
            self = identifier
        case "asin":
            guard ProductIdentifier.isASIN(rest) else { return nil }
            self = .retailerID(retailer: "amazon", id: rest)
        case "retailer":
            let parts = rest.split(separator: ":", maxSplits: 1, omittingEmptySubsequences: false)
            guard parts.count == 2, !parts[0].isEmpty, !parts[1].isEmpty else { return nil }
            self = .retailerID(retailer: String(parts[0]), id: String(parts[1]))
        case "url":
            guard let identifier = ProductIdentifier.canonicalURL(rest), identifier.key == key else { return nil }
            self = identifier
        default:
            return nil
        }
    }

    /// 0 for a GTIN, the strongest, to 3 for a canonical URL.
    public var strength: Int {
        switch self {
        case .gtin: 0
        case .makerPart: 1
        case .retailerID: 2
        case .canonicalURL: 3
        }
    }
}

extension ProductIdentifier: Comparable {
    /// Strongest first, then by key.
    public static func < (lhs: ProductIdentifier, rhs: ProductIdentifier) -> Bool {
        lhs.strength != rhs.strength ? lhs.strength < rhs.strength : lhs.key < rhs.key
    }
}

extension ProductIdentifier: Codable {
    public init(from decoder: any Decoder) throws {
        let container = try decoder.singleValueContainer()
        let key = try container.decode(String.self)
        guard let identifier = ProductIdentifier(key: key) else {
            throw DecodingError.dataCorruptedError(
                in: container, debugDescription: "'\(key)' is not a product identifier's key")
        }
        self = identifier
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(key)
    }
}

extension ProductIdentifier {
    /// A GTIN from `text`: its digits after dropping spaces and hyphens, 8, 12, 13 or 14 of them with a valid GS1
    /// check digit, padded on the left with zeros to 14. `nil` for anything else.
    public static func gtin(_ text: String) -> ProductIdentifier? {
        let kept = text.filter { $0 != " " && $0 != "-" }
        guard [8, 12, 13, 14].contains(kept.count), kept.allSatisfy({ $0.isASCII && $0.isNumber }) else {
            return nil
        }
        let digits = kept.compactMap(\.wholeNumberValue)
        // Weights 3 and 1 alternate leftward from the rightmost data digit.
        var sum = 0
        for (offset, digit) in digits.dropLast().reversed().enumerated() {
            sum += digit * (offset.isMultiple(of: 2) ? 3 : 1)
        }
        guard (10 - sum % 10) % 10 == digits.last else { return nil }
        let identifier: ProductIdentifier = .gtin(String(repeating: "0", count: 14 - kept.count) + kept)
        return identifier
    }

    /// The maker and part number, the maker lowercased and the part number uppercased, each kept to ASCII letters and
    /// digits; `nil` when either is left empty.
    public static func makerPart(maker: String, mpn: String) -> ProductIdentifier? {
        let maker = String(maker.lowercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) })
        let mpn = String(mpn.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber) })
        guard !maker.isEmpty, !mpn.isEmpty else { return nil }
        let identifier: ProductIdentifier = .makerPart(maker: maker, mpn: mpn)
        return identifier
    }

    /// The ASIN in an Amazon product URL: a host `amazon.<tld>` or `amazon.co.<tld>` (with any subdomain) and a path
    /// `/dp/<ASIN>`, `/gp/product/<ASIN>` or `/<slug>/dp/<ASIN>`, the ASIN 10 uppercase letters or digits.
    public static func amazonASIN(from url: URL) -> ProductIdentifier? {
        guard let host = url.host?.lowercased() else { return nil }
        let labels = host.split(separator: ".")
        guard let amazon = labels.lastIndex(of: "amazon") else { return nil }
        let after = labels[(amazon + 1)...]
        guard after.count == 1 || (after.count == 2 && after.first == "co") else { return nil }
        let parts = url.path.split(separator: "/").map(String.init)
        var candidate: String?
        if parts.count >= 2, parts[0] == "dp" {
            candidate = parts[1]
        } else if parts.count >= 3, parts[0] == "gp", parts[1] == "product" {
            candidate = parts[2]
        } else if parts.count >= 3, parts[1] == "dp" {
            candidate = parts[2]
        }
        guard let candidate, isASIN(candidate) else { return nil }
        return .retailerID(retailer: "amazon", id: candidate)
    }

    /// `text` as a canonical URL: `http` or `https` with a host, scheme and host lowercased, query and fragment
    /// dropped, and a trailing `/` dropped unless the path is `/`.
    public static func canonicalURL(_ text: String) -> ProductIdentifier? {
        guard var components = URLComponents(string: text.trimmingCharacters(in: .whitespacesAndNewlines)),
            let scheme = components.scheme?.lowercased(), scheme == "http" || scheme == "https",
            let host = components.host?.lowercased(), !host.isEmpty
        else { return nil }
        components.scheme = scheme
        components.host = host
        components.query = nil
        components.fragment = nil
        components.user = nil
        components.password = nil
        var path = components.percentEncodedPath
        if path.isEmpty { path = "/" }
        while path.count > 1 && path.hasSuffix("/") { path.removeLast() }
        components.percentEncodedPath = path
        guard let string = components.string else { return nil }
        let identifier: ProductIdentifier = .canonicalURL(string)
        return identifier
    }

    static func isASIN(_ text: String) -> Bool {
        text.count == 10 && text.allSatisfy { $0.isASCII && ($0.isUppercase || $0.isNumber) }
    }
}

// MARK: Matching (decision 453)

extension ProductIdentifier {
    /// A GTIN, a maker's part number or a retailer's product ID: one product, not a page that may show several.
    public var isStrong: Bool {
        if case .canonicalURL = self { return false }
        return true
    }

    /// The kind two identifiers must share to be compared: GTINs, one maker's part numbers, or one retailer's IDs.
    private var comparableKind: String? {
        switch self {
        case .gtin: "gtin"
        case .makerPart(let maker, _): "mpn:\(maker)"
        case .retailerID(let retailer, _): "retailer:\(retailer)"
        case .canonicalURL: nil
        }
    }

    /// Whether `a` and `b` name different products: both hold an identifier of one kind (GTINs, one maker's part
    /// numbers, one retailer's IDs) and share none of that kind, as two sizes of one sofa do.
    public static func conflict(_ a: [ProductIdentifier], _ b: [ProductIdentifier]) -> Bool {
        func kinds(_ identifiers: [ProductIdentifier]) -> [String: Set<String>] {
            var result: [String: Set<String>] = [:]
            for identifier in identifiers {
                if let kind = identifier.comparableKind { result[kind, default: []].insert(identifier.key) }
            }
            return result
        }
        let left = kinds(a)
        for (kind, right) in kinds(b) {
            if let keys = left[kind], keys.isDisjoint(with: right) { return true }
        }
        return false
    }

    /// Whether `a` and `b` name one product: they share a strong identifier and hold no conflicting one. A canonical
    /// URL alone is never enough, since one page may show several variants.
    public static func sameProduct(_ a: [ProductIdentifier], _ b: [ProductIdentifier]) -> Bool {
        let strong = Set(a.filter(\.isStrong))
        return !strong.isDisjoint(with: b.filter(\.isStrong)) && !conflict(a, b)
    }

    /// Whether `a` and `b` share a page, a canonical URL, without conflicting identifiers: maybe the same product,
    /// maybe a variant, for the owner to judge and never to match by.
    public static func samePage(_ a: [ProductIdentifier], _ b: [ProductIdentifier]) -> Bool {
        let pages = Set(a.filter { !$0.isStrong })
        return !pages.isDisjoint(with: b.filter { !$0.isStrong }) && !conflict(a, b)
    }

    /// The identifiers a web address gives: its ASIN on Amazon, and its canonical URL.
    public static func fromWebAddress(_ text: String) -> [ProductIdentifier] {
        let asin = URL(string: text).flatMap(amazonASIN(from:))
        return [asin, canonicalURL(text)].compactMap { $0 }
    }
}
