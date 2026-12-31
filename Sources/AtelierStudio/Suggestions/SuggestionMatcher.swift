import AtelierCore
import Foundation

/// How a candidate stands with the layout's style.
public enum SuggestionStyle: Sendable, Equatable {
    case typical
    case compatible
    case off
    /// Judged before the profile's version changed, or before the profile existed: scored from the share of the
    /// profile's materials the judged product has (the suggestions design, 5.3).
    case fromMaterials(share: Double, shared: [String])
    /// Not judged yet.
    case unjudged
    /// The layout has no profile: style does not rank.
    case noProfile

    /// Style's term in the score, from 0 to 1.
    public var score: Double {
        switch self {
        case .typical: SuggestionConstants.typicalScore.value
        case .compatible: SuggestionConstants.compatibleScore.value
        case .fromMaterials(let share, _): share * SuggestionConstants.compatibleScore.value
        case .off, .unjudged, .noProfile: 0
        }
    }
}

/// What a suggestion is asked for: an item, the layout's profile, the item's budget, and the owner's filters and taste.
public struct SuggestionQuery: Sendable {
    public var item: PlacedItem
    public var profile: DesignProfile?
    /// In US dollars; nil when the item has none.
    public var budget: Money?
    /// The products dismissed under this profile.
    public var dismissed: Set<String>
    /// The house's pieces the owner has chosen or owns, whose makers and identifiers raise a product.
    public var tastePieces: [Piece]
    public var showOffStyle: Bool
    public var includeUnpriced: Bool
    /// The profile the layout's placed pieces are closest to, used only when `profile` is nil and only in the score's
    /// weak style term (decision 1067): it hides nothing, and leaves dismissals and the low tie-break alone.
    public var piecesProfile: DesignProfile?

    public init(
        item: PlacedItem, profile: DesignProfile?, budget: Money? = nil, dismissed: Set<String> = [],
        tastePieces: [Piece] = [], showOffStyle: Bool = false, includeUnpriced: Bool = false,
        piecesProfile: DesignProfile? = nil
    ) {
        self.piecesProfile = piecesProfile
        self.item = item
        self.profile = profile
        self.budget = budget
        self.dismissed = dismissed
        self.tastePieces = tastePieces.filter { $0.status == .chosen || $0.status == .owned }
        self.showOffStyle = showOffStyle
        self.includeUnpriced = includeUnpriced
    }
}

/// One suggested product, and why it ranks where it does.
public struct SuggestionCandidate: Sendable, Equatable, Identifiable {
    public var product: SuggestionProduct
    public var judgment: StyleJudgment?
    /// 1 at the item's size, falling linearly to 0 at the tolerance; 0 when the size is unknown.
    public var sizeCloseness: Double
    /// A rug matched with its width along the item's depth.
    public var swapped: Bool
    public var style: SuggestionStyle
    /// The pieces chosen or owned that share its maker or a strong identifier.
    public var tasteMatches: [String]
    public var score: Double
    /// The height's position in its kind's typical range, 0 the lowest, for a low profile's tie-break.
    public var heightPosition: Double?
    /// The rules' verdict, once checked (`SuggestionFitCheck`).
    public var fit: PieceFitCell?
    /// The size read from the product's page that this candidate is matched by, when it is (decision 984).
    public var pageSize: PageSizeRecord?
    /// For a product sold in several sizes, the one chosen as closest to the item, which `product` shows (decision
    /// 1141); `nil` for a product of one size.
    public var sizeChoice: SuggestionSizeChoice?

    public var id: String { product.id }

    /// The size as the item would carry it: width and depth swapped for a rug matched across.
    public var orientedSize: (width: Double?, depth: Double?, height: Double?) {
        let size = product.size
        return swapped ? (size?.depth, size?.width, size?.height) : (size?.width, size?.depth, size?.height)
    }
}

/// The size chosen of a product sold in several (decision 1141): the variant, and how many distinct sizes the product
/// offers.
public struct SuggestionSizeChoice: Sendable, Equatable {
    public var variant: ProductVariant
    /// The distinct plan sizes among the product's sized variants, the chosen one included.
    public var sizeCount: Int

    public init(variant: ProductVariant, sizeCount: Int) {
        self.variant = variant
        self.sizeCount = sizeCount
    }
}

/// What the filters hid, so an empty list can say why.
public struct SuggestionHiddenCounts: Sendable, Equatable {
    public var ofKind = 0
    public var sizeMismatch = 0
    /// Kept out of the sized list and listed apart, in `SuggestionList.sizeUnknown` (decision 980).
    public var sizeUnknown = 0
    public var offStyle = 0
    public var overBudget = 0
    public var unpriced = 0
    /// Dismissed, and hidden by nothing else (decision 2100).
    public var dismissed = 0

    public init() {}
}

/// The candidates for one query, best first, the products whose size is unknown apart, and what was hidden.
public struct SuggestionList: Sendable {
    public var candidates: [SuggestionCandidate]
    /// The products of the item's kind with no matchable size that pass every other filter, ranked by style and
    /// taste (decision 980); never fit-checked.
    public var sizeUnknown: [SuggestionCandidate]
    /// The dismissed products that pass every other filter, so that would be listed if they were shown again (decision
    /// 2100): `hidden.dismissed` of them, best first.
    public var dismissed: [SuggestionCandidate]
    public var hidden: SuggestionHiddenCounts

    public init(
        candidates: [SuggestionCandidate], sizeUnknown: [SuggestionCandidate] = [],
        dismissed: [SuggestionCandidate] = [], hidden: SuggestionHiddenCounts
    ) {
        self.dismissed = dismissed
        self.candidates = candidates
        self.sizeUnknown = sizeUnknown
        self.hidden = hidden
    }
}

/// Matches an item to the index's products (the suggestions design, 5.5; decision 870): exactly its kind; within the
/// size tolerances; style under the layout's profile, off hidden unless asked; dismissals hidden; the budget; then a
/// weighted score of size closeness, style and taste. A product whose size is unknown, after a size read from its page
/// is applied (decision 984), is ranked apart by the other terms (decision 980). No model call.
public enum SuggestionMatcher {
    public static func candidates(
        _ query: SuggestionQuery, products: [SuggestionProduct], judgments: [String: SuggestionJudgmentLine],
        pageSizes: SuggestionPageSizes = .none
    ) -> SuggestionList {
        var hidden = SuggestionHiddenCounts()
        var list: [SuggestionCandidate] = []
        var unknown: [SuggestionCandidate] = []
        var dismissed: [SuggestionCandidate] = []
        let item = query.item
        let taste = TastePieces(query.tastePieces)
        for stored in products where stored.kind == item.kind {
            hidden.ofKind += 1
            var (product, pageSize) = pageSizes.applied(to: stored)
            var closeness = 0.0
            var swapped = false
            var choice: SuggestionSizeChoice?
            let options = product.sizeVariants
            let sized = !options.isEmpty || product.size?.isMatchable(as: item.kind) == true
            if !options.isEmpty {
                // A product sold in several sizes is matched by the one closest to the item (decision 1141).
                guard let best = closestVariant(options, item: item) else {
                    hidden.sizeMismatch += 1
                    continue
                }
                (closeness, swapped) = (best.closeness, best.swapped)
                choice = SuggestionSizeChoice(
                    variant: best.variant, sizeCount: SuggestionProduct.distinctSizeCount(options))
                product = product.presenting(best.variant)
            } else if let size = product.size, sized {
                guard let fit = sizeFit(size, item: item) else {
                    hidden.sizeMismatch += 1
                    continue
                }
                (closeness, swapped) = fit
            }
            let judgment = judgments[product.id]
            let style: SuggestionStyle
            switch admission(product, judgment: judgment, query: query) {
            case .offStyle:
                hidden.offStyle += 1
                continue
            case .overBudget:
                hidden.overBudget += 1
                continue
            case .unpriced:
                hidden.unpriced += 1
                continue
            case .admitted(let admitted):
                style = admitted
            }
            let candidate = candidate(
                product, judgment: judgment, style: style, closeness: closeness, swapped: swapped, query: query,
                taste: taste, pageSize: pageSize, choice: choice)
            if query.dismissed.contains(stored.id) {
                hidden.dismissed += 1
                dismissed.append(candidate)
            } else if sized {
                list.append(candidate)
            } else {
                hidden.sizeUnknown += 1
                unknown.append(candidate)
            }
        }
        let low =
            query.profile?.selection.heightBias == .low && SuggestionConstants.lownessKinds.contains(item.kind)
        list.sort { order($0, $1, lowFirst: low) }
        unknown.sort { order($0, $1, lowFirst: false) }
        dismissed.sort { order($0, $1, lowFirst: low) }
        return SuggestionList(candidates: list, sizeUnknown: unknown, dismissed: dismissed, hidden: hidden)
    }

    /// Whether a product passes the filters after kind and size: off-style hidden unless shown, then the
    /// budget, an unpriced product hidden under one unless included.
    enum Admission: Equatable {
        case offStyle
        case overBudget
        case unpriced
        case admitted(SuggestionStyle)
    }

    static func admission(
        _ product: SuggestionProduct, judgment: SuggestionJudgmentLine?, query: SuggestionQuery
    ) -> Admission {
        let style = style(of: judgment, under: query.profile)
        if style == .off, !query.showOffStyle { return .offStyle }
        if let budget = query.budget {
            if let price = product.usdPrice {
                if price.amount > budget.amount { return .overBudget }
            } else if !query.includeUnpriced {
                return .unpriced
            }
        }
        return .admitted(style)
    }

    /// A candidate scored: size closeness, style and taste weighted.
    static func candidate(
        _ product: SuggestionProduct, judgment: SuggestionJudgmentLine?, style: SuggestionStyle, closeness: Double,
        swapped: Bool, query: SuggestionQuery, taste: TastePieces, pageSize: PageSizeRecord?,
        choice: SuggestionSizeChoice?
    ) -> SuggestionCandidate {
        let taste = taste.matches(product)
        // With no profile, the pieces' closest profile ranks as the same weak term (decision 1067).
        let ranking =
            query.profile == nil && query.piecesProfile != nil
            ? self.style(of: judgment, under: query.piecesProfile) : style
        let score =
            SuggestionConstants.sizeWeight.value * closeness + SuggestionConstants.styleWeight.value * ranking.score
            + SuggestionConstants.tasteWeight.value * (taste.isEmpty ? 0 : 1)
        return SuggestionCandidate(
            product: product, judgment: judgment?.judgment, sizeCloseness: closeness, swapped: swapped,
            style: style, tasteMatches: taste, score: score,
            heightPosition: heightPosition(product, kind: query.item.kind), pageSize: pageSize, sizeChoice: choice)
    }

    /// The best first: the higher score; on a tie under a low profile, the lower; then name and ID, so the order never
    /// depends on the file's.
    static func order(_ a: SuggestionCandidate, _ b: SuggestionCandidate, lowFirst: Bool) -> Bool {
        if abs(a.score - b.score) > 1e-9 { return a.score > b.score }
        if lowFirst, let left = a.heightPosition, let right = b.heightPosition, abs(left - right) > 1e-9 {
            return left < right
        }
        if a.product.name != b.product.name { return a.product.name < b.product.name }
        return a.product.id < b.product.id
    }

    /// The variant closest to `item` within the tolerances: the highest closeness; on a tie, the lower US dollar price,
    /// an unpriced one last; then the earlier (decision 1141). `nil` when none is within them.
    static func closestVariant(
        _ variants: [ProductVariant], item: PlacedItem
    ) -> (variant: ProductVariant, closeness: Double, swapped: Bool)? {
        var best: (variant: ProductVariant, closeness: Double, swapped: Bool)?
        for variant in variants {
            guard let size = variant.size, let fit = sizeFit(size, item: item) else { continue }
            guard let current = best else {
                best = (variant, fit.closeness, fit.swapped)
                continue
            }
            if fit.closeness > current.closeness + 1e-9
                || (abs(fit.closeness - current.closeness) <= 1e-9 && isCheaper(variant, than: current.variant))
            {
                best = (variant, fit.closeness, fit.swapped)
            }
        }
        return best
    }

    static func isCheaper(_ a: ProductVariant, than b: ProductVariant) -> Bool {
        func dollars(_ variant: ProductVariant) -> Decimal? {
            guard let price = variant.price?.price, price.currency == "USD" else { return nil }
            return price.amount
        }
        switch (dollars(a), dollars(b)) {
        case (let left?, let right?): return left < right
        case (.some, nil): return true
        default: return false
        }
    }

    /// Whether `size` would be listed for `item` by size: matchable and within the tolerances (decision 982).
    public static func isWithinTolerance(_ size: ProductSize, item: PlacedItem) -> Bool {
        size.isMatchable(as: item.kind) && sizeFit(size, item: item) != nil
    }

    /// Whether `size` is within tolerance of the item on every axis both know, and how close: the mean over those
    /// axes of 1 − difference / tolerance. A rug is tried both ways round, the closer kept.
    static func sizeFit(_ size: ProductSize, item: PlacedItem) -> (closeness: Double, swapped: Bool)? {
        let straight = closeness(width: size.width, depth: size.depth, height: size.height, item: item)
        guard item.kind == .rug else { return straight.map { ($0, false) } }
        let across = closeness(width: size.depth, depth: size.width, height: size.height, item: item)
        switch (straight, across) {
        case (let a?, let b?): return b > a + 1e-9 ? (b, true) : (a, false)
        case (let a?, nil): return (a, false)
        case (nil, let b?): return (b, true)
        default: return nil
        }
    }

    private static func closeness(width: Double?, depth: Double?, height: Double?, item: PlacedItem) -> Double? {
        var scores: [Double] = []
        for axis in axes(width: width, depth: depth, height: height, item: item) {
            guard axis.difference <= axis.tolerance + 1e-9 else { return nil }
            scores.append(max(0, 1 - axis.difference / axis.tolerance))
        }
        return scores.isEmpty ? nil : scores.reduce(0, +) / Double(scores.count)
    }

    /// Each axis the product gives, with its difference from the item and the item's tolerance on it.
    static func axes(
        width: Double?, depth: Double?, height: Double?, item: PlacedItem
    ) -> [(difference: Double, tolerance: Double)] {
        let axes: [(Double?, Double, SuggestionConstant, SuggestionConstant)] = [
            (width, item.size.width, SuggestionConstants.widthTolerance, SuggestionConstants.widthToleranceShare),
            (depth, item.size.depth, SuggestionConstants.depthTolerance, SuggestionConstants.depthToleranceShare),
            (height, item.size.height, SuggestionConstants.heightTolerance, SuggestionConstants.heightToleranceShare),
        ]
        return axes.compactMap { value, itemValue, length, share in
            guard let value else { return nil }
            return (abs(value - itemValue), SuggestionConstants.tolerance(length, share: share, itemValue: itemValue))
        }
    }

    /// The style under `profile`: its verdict when judged under the profile's current version; from the materials when
    /// judged before the version changed or before the profile existed; unjudged; or no profile.
    public static func style(of line: SuggestionJudgmentLine?, under profile: DesignProfile?) -> SuggestionStyle {
        guard let profile else { return .noProfile }
        guard let line else { return .unjudged }
        if line.profileVersions[profile.id] == profile.version, let verdict = line.judgment.verdicts[profile.id] {
            switch verdict {
            case .typical: return .typical
            case .compatible: return .compatible
            case .off: return .off
            }
        }
        let words = Set(profile.materials.map { $0.lowercased() })
        guard !words.isEmpty else { return .fromMaterials(share: 0, shared: []) }
        let shared = line.judgment.materials.filter { words.contains($0) }
        return .fromMaterials(share: Double(shared.count) / Double(words.count), shared: shared)
    }

    /// The pieces chosen or owned, each with its maker folded and its page's identifiers read once for a query rather
    /// than once for every product (decision 1978).
    struct TastePieces {
        private struct Known {
            var id: String
            var makerKey: String?
            var identifiers: [ProductIdentifier]
        }

        private let pieces: [Known]
        /// Every identifier of every piece: a product that shares none matches no piece by its page.
        private let identifiers: Set<ProductIdentifier>

        init(_ pieces: [Piece]) {
            self.pieces = pieces.map { piece in
                Known(
                    id: piece.id, makerKey: piece.maker.map(DatasetText.makerKey),
                    identifiers: piece.productURL.map(ProductIdentifier.fromWebAddress) ?? [])
            }
            identifiers = Set(self.pieces.flatMap(\.identifiers))
        }

        /// The pieces sharing `product`'s maker, folded, or its page.
        func matches(_ product: SuggestionProduct) -> [String] {
            let mayShare = product.identifiers.contains { identifiers.contains($0) }
            return pieces.filter { piece in
                if !product.makerKey.isEmpty, piece.makerKey == product.makerKey { return true }
                guard mayShare else { return false }
                return ProductIdentifier.sameProduct(piece.identifiers, product.identifiers)
                    || ProductIdentifier.samePage(piece.identifiers, product.identifiers)
            }.map(\.id)
        }
    }

    static func heightPosition(_ product: SuggestionProduct, kind: FurnitureKind) -> Double? {
        guard let height = product.size?.height else { return nil }
        let range = kind.typicalSize.height
        let span = range.upperBound - range.lowerBound
        guard span > 1e-12 else { return 0.5 }
        return min(max((height - range.lowerBound) / span, 0), 1)
    }

    /// A transient piece built from a candidate's measured size, for `PieceFit`, never saved: the item's own size
    /// on an axis the product does not give, and a rug matched across built with its axes swapped to the item's. A
    /// table or floor lamp sold by one of its width and depth is as deep as it is wide (decision 2146).
    public static func transientPiece(for candidate: SuggestionCandidate, item: PlacedItem) -> Piece {
        var size = candidate.orientedSize
        if item.kind == .tableLamp || item.kind == .floorLamp {
            (size.width, size.depth) = (size.width ?? size.depth, size.depth ?? size.width)
        }
        return Piece(
            id: "suggestion-\(candidate.product.id)", name: candidate.product.name, maker: candidate.product.maker,
            productURL: candidate.product.pageURL, kind: item.kind,
            size: ItemSize(
                width: size.width ?? item.size.width, depth: size.depth ?? item.size.depth,
                height: size.height ?? item.size.height),
            status: .considering)
    }
}
