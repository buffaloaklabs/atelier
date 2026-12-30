import AtelierCore
import Foundation

/// The thumb each piece has now: `ATELIER_DATA_DIR/taste/thumbs.json` (decision 2121). The log keeps every thumb ever
/// given; this file answers which is lit, and what suggestions lean toward. It holds no product's name or address.
public struct TasteThumbs: Codable, Sendable, Equatable {
    public static let currentSchemaVersion = 1

    /// A product a thumb down hid, under one style, which taking the thumb back shows again.
    public struct Dismissal: Codable, Sendable, Equatable {
        public var productID: String
        public var profileID: String?

        public init(productID: String, profileID: String?) {
            self.productID = productID
            self.profileID = profileID
        }
    }

    public struct Entry: Codable, Sendable, Equatable {
        public var isUp: Bool
        public var kind: FurnitureKind
        public var maker: String?
        public var givenAt: Date
        /// What this thumb hid; nil when it hid nothing, as when the owner had dismissed the product already.
        public var dismissal: Dismissal?

        public init(isUp: Bool, kind: FurnitureKind, maker: String?, givenAt: Date, dismissal: Dismissal? = nil) {
            self.isUp = isUp
            self.kind = kind
            self.maker = maker
            self.givenAt = givenAt
            self.dismissal = dismissal
        }
    }

    public var schemaVersion: Int
    /// By `key(of:house:)`.
    public var thumbs: [String: Entry]

    public init(thumbs: [String: Entry] = [:]) {
        schemaVersion = Self.currentSchemaVersion
        self.thumbs = thumbs
    }

    /// The piece's product by a digest of its page's address, so that a proposal's thumb is the kept piece's too; the
    /// house and the piece's ID for a piece with no page. The address keeps its query, which some stores name the
    /// product or its variant in.
    public static func key(of piece: Piece, house: String) -> String {
        guard let page = piece.productURL, !page.isEmpty else { return "\(piecePrefix)\(house)/\(piece.id)" }
        var address = page
        if case .canonicalURL(let plain)? = ProductIdentifier.canonicalURL(page) {
            address = plain + (URLComponents(string: page)?.percentEncodedQuery.map { "?" + $0 } ?? "")
        }
        return "product/" + SHA256Digest.hex(of: Data(address.utf8))
    }

    private static let piecePrefix = "piece/"

    public mutating func renameHouse(from old: String, to new: String) {
        guard old != new else { return }
        let prefix = "\(Self.piecePrefix)\(old)/"
        for (key, entry) in thumbs where key.hasPrefix(prefix) {
            thumbs[key] = nil
            thumbs["\(Self.piecePrefix)\(new)/\(key.dropFirst(prefix.count))"] = entry
        }
    }

    /// What a suggestion of a maker liked in the headset is said to be like, when no piece of the house is.
    static let likedID = "one you liked"

    /// The pieces suggestions lean toward: `pieces` without those with a thumb down, those with a thumb up counted
    /// whatever their status, and a stand-in for each maker liked that none of them is by.
    public func tastePieces(_ pieces: [Piece], house: String) -> [Piece] {
        guard !thumbs.isEmpty else { return pieces }
        var made: [Piece] = []
        for var piece in pieces {
            switch thumbs[Self.key(of: piece, house: house)]?.isUp {
            case false?: continue
            case true?: if piece.status == .considering { piece.status = .chosen }
            case nil: break
            }
            made.append(piece)
        }
        var makers = Set(
            made.filter { $0.status != .considering }.compactMap { $0.maker.map(DatasetText.makerKey) })
        for entry in thumbs.values.sorted(by: { $0.givenAt < $1.givenAt }) where entry.isUp {
            guard let maker = entry.maker, makers.insert(DatasetText.makerKey(maker)).inserted else { continue }
            made.append(
                Piece(
                    id: Self.likedID, name: Self.likedID, maker: maker, kind: entry.kind,
                    size: ItemSize(width: 1, depth: 1, height: 1), status: .chosen))
        }
        return made
    }
}

extension TasteThumbs {
    /// The thumb is kept, and the product it is for is still suggested.
    public struct NotHidden: Error, CustomStringConvertible {
        public var reason: String

        public var description: String {
            "Your thumb down was kept, but Drawing Room could not hide the product: \(reason)"
        }
    }

    /// Gives `piece` a thumb, or takes it back with nil, and tells the log. A thumb down hides the product it came from
    /// under `profileID`, unless the owner had; what a thumb hid is shown again once it is not down. Runs in the taste
    /// log's turn, off the main actor.
    ///
    /// The order is what a failed write leaves right: a thumb is not taken back before its product is shown again, and
    /// none claims to have hidden a product that it did not. A product that cannot be found or hidden loses no opinion;
    /// that failure is thrown last.
    public static func give(
        _ isUp: Bool?, to piece: Piece, productID: String?, profileID: String?, key: String, event: TasteEvent,
        in taste: any TasteRecording, suggestions: SuggestionStore?
    ) throws {
        let before = try taste.thumbs().thumbs[key]
        guard before?.isUp != isUp else { return }
        if let hid = before?.dismissal {
            try suggestions?.showAgain(productID: hid.productID, profileID: hid.profileID, date: event.date)
        }
        var entry = isUp.map { Entry(isUp: $0, kind: piece.kind, maker: piece.maker, givenAt: event.date) }
        var problem: (any Error)?
        if isUp == false, let suggestions {
            do {
                if let id = try productID ?? self.productID(of: piece, in: suggestions),
                    try !suggestions.dismissed(profileID: profileID).contains(id)
                {
                    entry?.dismissal = Dismissal(productID: id, profileID: profileID)
                }
            } catch {
                problem = error
            }
        }
        try taste.setThumb(entry, forKey: key)
        if let dismissal = entry?.dismissal {
            do {
                try suggestions?.dismiss(productID: dismissal.productID, profileID: profileID, date: event.date)
            } catch {
                problem = error
                entry?.dismissal = nil
                try taste.setThumb(entry, forKey: key)
            }
        }
        try taste.append(event)
        if let problem { throw NotHidden(reason: String(describing: problem)) }
    }

    /// The indexed product a piece imported from a suggestion came from.
    static func productID(of piece: Piece, in store: SuggestionStore) throws -> String? {
        guard let origin = piece.suggestedFrom else { return nil }
        let page = piece.productURL.map(ProductIdentifier.fromWebAddress) ?? []
        let products = try store.products().filter { $0.sources.contains { $0.source == origin.source } }
        let byEntry = products.first { product in
            origin.itemID.map { id in
                product.sources.contains { $0.source == origin.source && $0.itemID == id }
            } ?? false
        }
        return
            (byEntry
            ?? products.first { ProductIdentifier.sameProduct($0.identifiers, page) })?.id
    }
}
