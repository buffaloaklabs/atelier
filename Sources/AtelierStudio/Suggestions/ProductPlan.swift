import AtelierCore
import Foundation

/// One check of a piece on an item, in `PieceFit.check`'s shape: the piece, the layout as it is, the variant, the
/// room, the profile and the item the piece goes on.
public typealias ProductFitChecking =
    @Sendable (Piece, Layout, String, PreparedRoom, DesignProfile?, String?) -> PieceFitCell

/// What a product plan is built from: a layout, the house's pieces, and the suggestion index as the caller read it
/// (decision 1225). The builder reads no file.
public struct ProductPlanInput: Sendable {
    public var room: PreparedRoom
    public var layout: Layout
    public var variant: String
    public var pieces: [Piece]
    /// The pieces products are ranked toward (decision 2121); nil for `pieces`.
    public var tastePieces: [Piece]?
    /// The style products are ranked and dismissed under.
    public var profile: DesignProfile?
    /// The profile the rules check with: `profile`, or the profile of learned targets alone, which ranks nothing
    /// (decision 1242).
    public var fitProfile: DesignProfile?
    /// The profile the layout's placed pieces are closest to, the weak style term when `profile` is nil (decision
    /// 1067).
    public var piecesProfile: DesignProfile?
    /// The caller's `SuggestionSources.showable`; the builder filters again.
    public var products: [SuggestionProduct]
    public var judgments: [String: SuggestionJudgmentLine]
    public var pageSizes: SuggestionPageSizes
    public var dismissed: Set<String>
    /// In US dollars, by item ID.
    public var itemBudgets: [String: Money]
    /// In US dollars; marks the total's excess and filters nothing (decision 1220).
    public var roomBudget: Money?
    /// Item ID to product ID (decision 1221).
    public var pins: [String: String]
    /// Every product ID in the index, those `products` leaves out for their source's terms included, which tells a pin
    /// whose product is gone from one whose product is only hidden; nil for `products`' own.
    public var indexedIDs: Set<String>?
    public var registry: SourceRegistry
    public var now: Date

    public init(
        room: PreparedRoom, layout: Layout, variant: String, pieces: [Piece], tastePieces: [Piece]? = nil,
        profile: DesignProfile?,
        fitProfile: DesignProfile? = nil, piecesProfile: DesignProfile?, products: [SuggestionProduct],
        judgments: [String: SuggestionJudgmentLine],
        pageSizes: SuggestionPageSizes = .none, dismissed: Set<String> = [], itemBudgets: [String: Money] = [:],
        roomBudget: Money? = nil, pins: [String: String] = [:], indexedIDs: Set<String>? = nil,
        registry: SourceRegistry, now: Date
    ) {
        self.room = room
        self.layout = layout
        self.variant = variant
        self.pieces = pieces
        self.tastePieces = tastePieces
        self.profile = profile
        self.fitProfile = fitProfile ?? profile
        self.piecesProfile = piecesProfile
        self.products = products
        self.judgments = judgments
        self.pageSizes = pageSizes
        self.dismissed = dismissed
        self.itemBudgets = itemBudgets
        self.roomBudget = roomBudget
        self.pins = pins
        self.indexedIDs = indexedIDs
        self.registry = registry
        self.now = now
    }
}

/// The product proposed for a row's items, and the next that fit.
public struct ProductProposal: Sendable {
    /// Its `fit` holds the cell of the row's first item.
    public var chosen: SuggestionCandidate
    /// At most `ProductPlanBuilder.alternatesCount`, each fitting every item of the row.
    public var alternates: [SuggestionCandidate]
    public var isPinned: Bool
    /// Its catalog was not fetched lately; its price as last seen counts in the total (decision 1868).
    public var isOutOfDate: Bool
    /// Product ID to `SuggestionAttribution.credits`, for the chosen product and the alternates.
    public var credits: [String: [String]]

    public init(
        chosen: SuggestionCandidate, alternates: [SuggestionCandidate], isPinned: Bool, isOutOfDate: Bool,
        credits: [String: [String]]
    ) {
        self.chosen = chosen
        self.alternates = alternates
        self.isPinned = isPinned
        self.isOutOfDate = isOutOfDate
        self.credits = credits
    }
}

/// Why a row has no proposal, the first that holds in this order (decision 1225).
public enum ProductPlanGap: Sendable {
    /// No product of the kind in the index.
    case noneOfKind
    /// An item of the row is locked, so nothing may be put on it.
    case itemLocked
    /// Sized candidates were checked and none fits every item.
    case noneFits(checked: Int)
    /// Every candidate within the size tolerances that could be proposed is proposed for another row's items.
    case takenByOthers(count: Int)
    /// Sized products exist, none within the size tolerances; the nearest.
    case noneWithinTolerance(nearest: SuggestionCandidate)
    /// Products of the kind exist whose size is unknown.
    case sizesUnknown(count: Int)
    /// The filters hid the rest.
    case filteredOut(SuggestionHiddenCounts)
}

/// One item, or a group of items one product furnishes together.
public struct ProductPlanRow: Sendable, Identifiable {
    public enum Content: Sendable {
        /// The item names a piece; `piece` is nil when the catalog no longer holds it.
        case piece(pieceID: String, piece: Piece?)
        case proposal(ProductProposal)
        case gap(ProductPlanGap)
    }

    /// In layout order; the first names the row.
    public var itemIDs: [String]
    public var kind: FurnitureKind
    /// The first item's size.
    public var itemSize: ItemSize
    public var content: Content
    /// The matcher's products of the kind whose size is unknown, in its order (decision 980); empty for a piece row.
    public var sizeUnknown: [SuggestionCandidate]
    /// Resize to Fit It (decision 1228): set on every `.noneWithinTolerance` row, nil on every other row.
    public var resize: ProductResizeCheck?
    /// The pins of the row's items that have no effect now, in the items' order (decision 1487).
    public var inactivePins: [InactivePin]

    public var id: String { itemIDs[0] }
    public var count: Int { itemIDs.count }

    public init(
        itemIDs: [String], kind: FurnitureKind, itemSize: ItemSize, content: Content,
        sizeUnknown: [SuggestionCandidate] = [], resize: ProductResizeCheck? = nil,
        inactivePins: [InactivePin] = []
    ) {
        self.itemIDs = itemIDs
        self.kind = kind
        self.itemSize = itemSize
        self.content = content
        self.sizeUnknown = sizeUnknown
        self.resize = resize
        self.inactivePins = inactivePins
    }
}

/// A plan's sum in US dollars, and what it leaves out (decision 1226).
public struct ProductPlanTotal: Sendable, Equatable {
    /// `proposed` plus `pieces`.
    public var amount: Money
    /// Each proposal's US dollar price times its row's count.
    public var proposed: Money
    /// The US dollar price of each placed piece the owner does not have yet, once per item (decision 1420).
    public var pieces: Money
    /// Items, count-weighted, with no current price: no price or a missing piece.
    public var unpricedItems: Int
    /// Items, count-weighted, whose current price is in another currency, which is never converted (decision 1483).
    public var otherCurrencyItems: Int
    /// Items, count-weighted, in gap rows.
    public var itemsWithoutProposal: Int
    /// Items, count-weighted, whose proposal's price is in the total and is out of date (decision 1868).
    public var outOfDateItems: Int
    /// Items, count-weighted, whose piece the owner has already: in no sum and no other count (decision 1420).
    public var ownedItems: Int
    public var budget: Money?
    /// `amount` less `budget`, only when it is over.
    public var excess: Money?

    public init(
        amount: Money, proposed: Money, pieces: Money, unpricedItems: Int, otherCurrencyItems: Int = 0,
        itemsWithoutProposal: Int, outOfDateItems: Int = 0, ownedItems: Int = 0, budget: Money?, excess: Money?
    ) {
        self.amount = amount
        self.proposed = proposed
        self.pieces = pieces
        self.unpricedItems = unpricedItems
        self.otherCurrencyItems = otherCurrencyItems
        self.itemsWithoutProposal = itemsWithoutProposal
        self.outOfDateItems = outOfDateItems
        self.ownedItems = ownedItems
        self.budget = budget
        self.excess = excess
    }
}

/// A pin that has no effect in a plan, and why (decision 1487).
public struct InactivePin: Sendable, Equatable {
    public enum Reason: Sendable, Equatable {
        /// Its source's terms keep it from being shown.
        case notShown
        case dismissed
        case offStyle
        case overBudget
        /// The item has a budget, and the product no US dollar price to hold against it.
        case unpriced
        case sizeUnknown
        /// It is filed as another kind of product now, or as no furniture (decision 2148).
        case otherKind
        /// Another row's pin claimed it.
        case pinnedElsewhere
        /// The layout could not be checked with it, as one that fails a hard rule already.
        case notChecked
        case itemLocked
        /// The row shares one product, and the pin of its earlier item comes first.
        case behind(itemID: String)
    }

    /// The item it is pinned to.
    public var itemID: String
    public var productID: String
    /// The product's name; `nil` when the product may not be shown or is no longer in the index.
    public var name: String?
    public var reason: Reason

    public init(itemID: String, productID: String, name: String?, reason: Reason) {
        self.itemID = itemID
        self.productID = productID
        self.name = name
        self.reason = reason
    }
}

/// Real products proposed for a whole layout from the suggestion index, with no model call (decision 1225). Derived,
/// never stored.
public struct ProductPlan: Sendable {
    public var variant: String
    /// In layout order of each row's first item.
    public var rows: [ProductPlanRow]
    /// Items of kinds no catalog holds, without a piece, in layout order.
    public var notCovered: [String]
    /// Pins that no longer hold, item ID to product ID, for the caller to delete: the product is no longer in the
    /// index, or is listed, sized and does not fit the row's items (decision 1225).
    public var stalePins: [String: String]
    /// Pins ignored in this plan and kept, item ID to product ID, since the product may qualify again: its source is
    /// hidden, it is dismissed, off the style, over the item's budget or without a size now, another row's pin claimed
    /// it, or the layout could not be checked (decision 1225).
    public var dormantPins: [String: String]
    /// The dismissed products the rows would otherwise show, each once, in the rows' order (decision 2100).
    public var dismissed: [SuggestionCandidate]
    public var total: ProductPlanTotal

    /// Every item the rows hold.
    public var itemCount: Int { rows.reduce(0) { $0 + $1.count } }

    /// The items of piece and proposal rows.
    public var coveredItemCount: Int {
        rows.reduce(0) { sum, row in
            if case .gap = row.content { return sum }
            return sum + row.count
        }
    }

    public init(
        variant: String, rows: [ProductPlanRow], notCovered: [String], stalePins: [String: String],
        dormantPins: [String: String] = [:], dismissed: [SuggestionCandidate] = [], total: ProductPlanTotal
    ) {
        self.variant = variant
        self.rows = rows
        self.notCovered = notCovered
        self.stalePins = stalePins
        self.dormantPins = dormantPins
        self.dismissed = dismissed
        self.total = total
    }
}
