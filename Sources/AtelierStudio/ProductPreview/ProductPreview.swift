import AtelierCore
import Foundation

/// "See the Room with These" (decisions 1891 to 1896): the products Products proposes for a layout, each with the look
/// it is drawn with in 3D, and the one question asked before anything is paid for. A value the window keeps while the
/// preview is up; nothing in it is stored, and the layout is not changed until the owner clicks Keep.
public struct ProductPreview: Sendable, Equatable, Identifiable {
    /// What the preview is doing.
    public enum Phase: Sendable, Equatable {
        /// The sheet is up: each product's model is looked for, then the owner is asked once.
        case asking
        /// The room is shown in 3D with the products in it.
        case showing
        /// Keep is writing the pieces.
        case keeping
    }

    public let id: UUID
    public let roomSlug: String
    public let variant: String
    public var phase = Phase.asking
    public var items: [Item]
    /// The month's spend and its cap, as last read with an offer; `nil` before any.
    public var month: Month?

    public struct Month: Sendable, Equatable {
        public var spent: Money
        public var cap: Money

        public init(spent: Money, cap: Money) {
            self.spent = spent
            self.cap = cap
        }

        /// What may still be spent this month, never below zero.
        public var left: Money {
            Money(amount: max(0, cap.amount - spent.amount), currency: cap.currency)
        }
    }

    /// A generation offered for a product: its photos, the one it would be made from, and its price.
    public struct Offer: Sendable, Equatable {
        public var photos: [URL]
        /// The photo used, an index of `photos`.
        public var photo: Int
        public var price: Money
        /// Whether one of the page's photos shows the product alone, so the model is likely to come out right.
        public var isSure: Bool

        public init(photos: [URL], photo: Int, price: Money, isSure: Bool) {
            self.photos = photos
            self.photo = photo
            self.price = price
            self.isSure = isSure
        }
    }

    /// Where a model came from, for the words beside it.
    public enum Source: Sendable, Equatable {
        /// Saved on this Mac by an earlier import or preview.
        case saved
        /// Saved from the same page, perhaps for another size or color.
        case samePage
        /// The product page's own.
        case page
        /// Made from a photo just now.
        case generated
    }

    /// How a product is drawn.
    public enum Look: Sendable, Equatable {
        /// A plain box at the product's size, and why, when there is a reason to give.
        case box(String?)
        /// The model of a catalog entry, written at the product's size and turned by `turn`.
        case model(entryID: String, source: Source, turn: Double, file: URL)
        /// A picture on a rug's top or wall art's face.
        case picture(PreparedSurfaceImage, quarterTurns: Int, file: URL)
    }

    public enum State: Sendable, Equatable {
        case waiting
        case reading
        case offered(Offer)
        /// Another job is making this product's model, or downloading one paid for: it is waited for, never paid for
        /// again (decision 1900).
        case madeElsewhere
        /// Confirmed and waiting for a place among the generations.
        case inLine
        case generating(GenerationProgress)
        case ready(Look)
    }

    /// What Try Again does for a product shown as a box (decision 1904).
    public enum Retry: Sendable, Equatable {
        /// Nothing was charged: the model is made from the offer's photo at its price, asked for by that press.
        case make(Offer)
        /// It is paid for and was not downloaded: it is downloaded, for nothing.
        case download(PendingGeneration)
    }

    /// One product and the items it goes on.
    public struct Item: Sendable, Equatable, Identifiable {
        public var rowID: String
        public var itemIDs: [String]
        public var candidate: SuggestionCandidate
        /// The product as the piece it would be, at its size, never saved (`SuggestionMatcher.transientPiece`).
        public var piece: Piece
        public var state = State.waiting
        /// Whether it stays as it is until the owner or another job acts, for a picture: its model shown, its box, its
        /// generation begun, or being made elsewhere.
        public var isSettled: Bool {
            switch state {
            case .ready, .madeElsewhere: true
            case .generating(let progress): progress.fraction > 0
            case .waiting, .reading, .offered, .inLine: false
            }
        }
        /// What Try Again does while it is a box; `nil` when nothing can be tried.
        public var retry: Retry?
        /// Why a free model found for it is not used, said beside the offer it led to (decision 1903).
        public var misfit: String?
        /// In the question, whether to pay for its model; it changes nothing for a product that has a look.
        public var isChecked = false
        /// In the 3D view, whether the product is in the room and Keep keeps it.
        public var isIncluded = true

        public var id: String { rowID }
        public var name: String { candidate.product.name }

        public init(rowID: String, itemIDs: [String], candidate: SuggestionCandidate, piece: Piece) {
            self.rowID = rowID
            self.itemIDs = itemIDs
            self.candidate = candidate
            self.piece = piece
        }

        /// Whether its look is a picture of it, never a generated model: a rug or wall art, which are flat (decision
        /// 1893).
        public var isFlat: Bool { Piece.imageKinds.contains(piece.kind) }

        public var look: Look? {
            if case .ready(let look) = state { return look }
            return nil
        }

        public var offer: Offer? {
            if case .offered(let offer) = state { return offer }
            return nil
        }
    }

    public init(id: UUID = UUID(), roomSlug: String, variant: String, items: [Item]) {
        self.id = id
        self.roomSlug = roomSlug
        self.variant = variant
        self.items = items
    }

    /// The products of `rows` on `layout`'s items. A product proposed for several rows in one size is one item, so its
    /// model is made once and Keep adds one piece.
    public static func items(
        of rows: [(itemIDs: [String], candidate: SuggestionCandidate)], in layout: Layout
    ) -> [Item] {
        var items: [Item] = []
        for (itemIDs, candidate) in rows {
            guard let rowID = itemIDs.first, let first = layout.item(rowID) else { continue }
            if let same = items.firstIndex(where: {
                $0.candidate.product.id == candidate.product.id
                    && $0.candidate.sizeChoice?.variant == candidate.sizeChoice?.variant
            }) {
                items[same].itemIDs += itemIDs
                continue
            }
            items.append(
                Item(
                    rowID: rowID, itemIDs: itemIDs, candidate: candidate,
                    piece: withID(
                        "preview-\(rowID)", SuggestionMatcher.transientPiece(for: candidate, item: first))))
        }
        return items
    }

    private static func withID(_ id: String, _ piece: Piece) -> Piece {
        var piece = piece
        piece.id = id
        return piece
    }

    public func item(_ rowID: String) -> Item? { items.first { $0.rowID == rowID } }

    /// Changes the item of row `rowID`, when it is there.
    public mutating func update(_ rowID: String, _ change: (inout Item) -> Void) {
        guard let index = items.firstIndex(where: { $0.rowID == rowID }) else { return }
        change(&items[index])
    }

    /// Takes an offer: checked when one of its photos shows the product alone (decision 1892). Once the room is shown
    /// the question is over, so the product is a box whose Try Again asks for that price (decision 1904).
    public mutating func offer(_ offer: Offer, for rowID: String, month: Month, misfit: String? = nil) {
        self.month = month
        let isAsking = phase == .asking
        update(rowID) {
            $0.misfit = misfit
            guard isAsking else {
                $0.state = .ready(.box(ProductPreviewText.notMade))
                $0.retry = .make(offer)
                return
            }
            $0.state = .offered(offer)
            $0.isChecked = offer.isSure
        }
    }

    /// The next of the offer's photos, back to the first after the last. A photo the owner chose is one to pay for.
    public mutating func useNextPhoto(of rowID: String) {
        update(rowID) {
            guard case .offered(var offer) = $0.state, offer.photos.count > 1 else { return }
            offer.photo = (offer.photo + 1) % offer.photos.count
            $0.state = .offered(offer)
            $0.isChecked = true
        }
    }

    // MARK: The question

    /// The products still being looked up.
    public var findingCount: Int {
        items.count {
            switch $0.state {
            case .waiting, .reading: true
            default: false
            }
        }
    }

    public var isFinding: Bool { findingCount > 0 }

    /// The products with a model or a picture already, which cost nothing.
    public var readyCount: Int {
        items.count {
            switch $0.look {
            case .model, .picture: true
            case .box, nil: false
            }
        }
    }

    /// The offers the owner has checked, in order.
    public var checked: [Item] { items.filter { $0.offer != nil && $0.isChecked } }

    /// What the checked offers cost together; `nil` when none is checked.
    public var price: Money? {
        guard let first = checked.first?.offer?.price else { return nil }
        return Money(
            amount: checked.reduce(Decimal(0)) { $0 + ($1.offer?.price.amount ?? 0) }, currency: first.currency)
    }

    /// Whether the checked offers cost more than what is left of the month's cap, so none may start.
    public var isOverCap: Bool {
        guard let price, let month else { return false }
        return price.amount > month.left.amount
    }

    /// Whether the sheet's button may be pressed: every product looked up, and the month's cap holds the price.
    public var canShow: Bool { phase == .asking && !isFinding && !isOverCap }

    /// The owner answered: checked offers wait to be generated, and every other product without a look is a box. Returns
    /// the rows to generate, in order.
    public mutating func startShowing() -> [String] {
        var generated: [String] = []
        for index in items.indices {
            guard items[index].offer != nil else { continue }
            if items[index].isChecked {
                generated.append(items[index].rowID)
                items[index].state = .inLine
            } else {
                items[index].state = .ready(.box(nil))
            }
        }
        phase = .showing
        return generated
    }

    // MARK: The room

    /// Takes the row's Try Again, so a second press finds nothing to do; `nil` when it has none now. A product to make
    /// waits in line, and one to download starts at once.
    public mutating func takeRetry(of rowID: String) -> Retry? {
        guard phase == .showing, let retry = item(rowID)?.retry else { return nil }
        update(rowID) {
            $0.retry = nil
            switch retry {
            case .make: $0.state = .inLine
            case .download: $0.state = .generating(GenerationProgress(fraction: 0, status: "Downloading"))
            }
        }
        return retry
    }

    /// The products whose models are being made or wait to be, those another job makes included.
    public var makingCount: Int {
        items.count {
            switch $0.state {
            case .inLine, .generating, .madeElsewhere: true
            default: false
            }
        }
    }

    /// Whether Keep may be pressed: the room is shown, nothing is being made or looked up, and a product is in it.
    public var canKeep: Bool {
        phase == .showing && makingCount == 0 && !isFinding && items.contains(where: \.isIncluded)
    }

    /// The rows whose items are among `selected`, for the panel to mark (decision 1905).
    public func rows(selected: [String]) -> Set<String> {
        let selected = Set(selected)
        return Set(items.filter { !selected.isDisjoint(with: $0.itemIDs) }.map(\.rowID))
    }
}

/// The room with the preview's products on its items (decision 1894), worked out from the layout as it stands.
public struct ProductPreviewRoom: Sendable, Equatable {
    /// The layout it was worked out from; Keep refuses when the open one is another.
    public var basis: Layout
    /// `basis` with each product on its items, and repair's moves when they were needed.
    public var layout: Layout
    /// The products as pieces, each named by its items in `layout`.
    public var pieces: [Piece]
    /// The rows in `layout`; one left out could not be put on any of its items.
    public var placedRows: [String]
    /// The items repair moved to make room, in layout order.
    public var movedItemIDs: [String]
    /// The hard rules the room fails with the products in it that it did not fail before, named for people; empty when
    /// it passes.
    public var problems: [String]

    /// Puts `items`, those included, on `layout`'s items that are still there, unlocked, of the product's kind and with
    /// no piece, or with one too when `replacing` (decision 2109). A room that passed the hard rules and fails them with the products is repaired once, as Choose Piece's
    /// check is, moving furniture the least it can; when that finds nothing the products stand where they are and
    /// `problems` says why.
    public static func make(
        placing items: [ProductPreview.Item], in layout: Layout, room: PreparedRoom, profile: DesignProfile?,
        replacing: Bool = false, options: PieceFitOptions = .standard
    ) -> ProductPreviewRoom {
        var placed = layout
        var pieces: [Piece] = []
        var rows: [String] = []
        for item in items where item.isIncluded {
            let targets = item.itemIDs.compactMap { placed.item($0) }.filter {
                !$0.locked && (replacing || $0.pieceID == nil) && $0.kind == item.piece.kind
            }
            guard !targets.isEmpty else { continue }
            let applied = EditApplier.apply(
                SuggestionUse.operations(items: targets, piece: item.piece), to: placed, in: room, profile: profile)
            guard let next = applied.layout, applied.refused.isEmpty else { continue }
            placed = next
            pieces.append(item.piece)
            rows.append(item.rowID)
        }
        func failing(_ layout: Layout) -> [RuleID] {
            let report = RuleCatalog.standard.evaluate(
                prepared: room, layout: layout, mode: .hardOnly, profile: profile)
            var rules: [RuleID] = []
            for finding in report.findings where finding.severity == .hard && finding.status == .fail {
                if !rules.contains(finding.ruleID) { rules.append(finding.ruleID) }
            }
            return rules
        }
        func result(_ shown: Layout, moved: [String], failing: [RuleID]) -> ProductPreviewRoom {
            ProductPreviewRoom(
                basis: layout, layout: shown, pieces: pieces, placedRows: rows, movedItemIDs: moved,
                problems: failing.map(RuleCatalog.displayName(of:)))
        }
        guard !rows.isEmpty else { return result(layout, moved: [], failing: []) }
        let after = failing(placed)
        guard !after.isEmpty else { return result(placed, moved: [], failing: []) }
        let before = failing(layout)
        guard before.isEmpty else {
            return result(placed, moved: [], failing: after.filter { !before.contains($0) })
        }
        let (repair, _) = LayoutRepairer.repairCounting(
            placed, in: room,
            options: RepairOptions(
                batchSize: options.batchSize, snapsRugs: profile?.allowsRugsOffDirections != true,
                extraYaws: profile?.allowsAngledFurniture == true),
            evaluationCap: options.evaluationCap, profile: profile)
        guard let repaired = repair.layout, repair.rejection == nil else {
            return result(placed, moved: [], failing: after)
        }
        let moved = PieceFit.movedItems(repair.log, in: placed, tolerance: room.constants.restingTolerance)
        return result(repaired, moved: moved, failing: [])
    }

    /// `layout` with each previewed piece's ID replaced by the saved piece's: what Keep commits.
    public func kept(as saved: [String: String]) -> Layout {
        var kept = layout
        for index in kept.items.indices {
            if let id = kept.items[index].pieceID, let piece = saved[id] { kept.items[index].pieceID = piece }
        }
        return kept
    }
}

/// Choosing the photo that shows a rug or wall art flat (decision 1893).
public enum ProductPreviewPicture {
    /// How far a rug's picture may be from its size's shape: a store photographs one size of a rug it sells in many,
    /// and a pattern stretched this little still reads as itself.
    public static let rugTolerance = 0.35

    /// The candidate to draw on a piece of `kind`, `width` across and `height` up its face (a rug's depth), and the
    /// quarter turns that lay it along the piece; `nil` when none shows it flat, since a photo of a whole room must
    /// not be laid on the floor: the picture is found against a plain margin, or fills the photo to its edges.
    public static func choose(
        _ candidates: [ArtCandidate], kind: FurnitureKind, width: Double, height: Double
    ) -> (candidate: ArtCandidate, quarterTurns: Int)? {
        guard width > 0, height > 0 else { return nil }
        let tolerance = kind == .rug ? rugTolerance : ArtAspect.tolerance
        var best: (candidate: ArtCandidate, quarterTurns: Int, miss: Double)?
        for candidate in candidates {
            switch candidate.finding.whole {
            case nil, .alreadyTheArt: break
            default: continue
            }
            // Only a rug may lie either way; a picture turned on its side is not the picture sold.
            for turns in kind == .rug ? [0, 1] : [0] {
                guard
                    let miss = ArtAspect.disagreement(
                        pixelWidth: candidate.finding.crop.width, pixelHeight: candidate.finding.crop.height,
                        quarterTurns: turns, width: width, height: height
                    ).map(abs), miss <= tolerance
                else { continue }
                if best.map({ miss < $0.miss - 1e-9 }) ?? true { best = (candidate, turns, miss) }
            }
        }
        return best.map { ($0.candidate, $0.quarterTurns) }
    }
}
