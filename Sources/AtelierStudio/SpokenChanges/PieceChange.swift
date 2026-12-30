import AtelierCore
import Foundation

/// One change asked for in the headset, gathered by the caller (decision 2110).
public struct PieceChangeInput: Sendable {
    public var words: String
    /// The item, or the matching set that changes together, in layout order.
    public var itemIDs: [String]
    /// The layout as the headset shows it, other changes not kept included, and everything the resolver reads.
    public var context: EditResolverContext
    /// The products this change has shown, which "another" passes over.
    public var shown: Set<String>
    /// The name of the piece as it is, for the matcher.
    public var currentName: String
    /// The model the owner chose for the conversation.
    public var chosenModel: String?
    /// Whether only products whose look costs nothing are shown.
    public var freeOnly: Bool
    /// The photos the suggestion index keeps, by product.
    public var photos: [String: URL]

    public init(
        words: String, itemIDs: [String], context: EditResolverContext, shown: Set<String> = [], currentName: String,
        chosenModel: String? = nil, freeOnly: Bool = false, photos: [String: URL] = [:]
    ) {
        self.words = words
        self.itemIDs = itemIDs
        self.context = context
        self.shown = shown
        self.currentName = currentName
        self.chosenModel = chosenModel
        self.freeOnly = freeOnly
        self.photos = photos
    }
}

/// A product shown in place of a piece, not kept.
public struct ChangedPiece: Sendable, Equatable {
    /// The product, its look ready.
    public var item: ProductPreview.Item
    /// The catalog entry of its model; nil for a picture.
    public var entry: CatalogEntry?
    public var match: LookMatch
    /// The layout with it in place, what moved, and any hard rule it breaks.
    public var room: ProductPreviewRoom
}

/// A model that has to be made before its product can be shown, waiting for the owner or for the allowance.
public struct PieceChangeOffer: Sendable {
    public var item: ProductPreview.Item
    public var match: LookMatch
    public var room: ProductPreviewRoom
    public var offer: ProductPreview.Offer
    public var job: ListingJob
}

public enum PieceChangeOutcome: Sendable {
    case shown(ChangedPiece)
    /// A move, a turn or a removal of the piece itself, worked out as the conversation does.
    case edited(EditProposal)
    /// None of the best match's photos shows it alone: the owner picks one.
    case asksPhoto(PieceChangeOffer)
    /// The best match's model costs more than the allowance has left.
    case asksMoney(PieceChangeOffer)
    case question(String)
    /// Nothing changes, and why.
    case nothing(String)
    /// The best match's model is paid for and not here yet, so no other is paid for in its place; why, for the owner.
    case waits(productID: String, String)
    case canceled
}

/// What a change is doing, for its line in the headset.
public enum PieceChangeStep: Sendable, Equatable {
    case reading
    case looking(FurnitureKind)
    case fetchingModel
    case makingModel
}

/// How making a model ended.
public enum MadeModel: Sendable {
    case made(CatalogEntry)
    /// The allowance, or the month's cap, has too little left; nothing was charged.
    case overAllowance
    /// Why, in words; what was charged is settled by whoever makes models.
    case failed(String)
    case canceled
}

/// The seam that pays for a model: it takes the price from the allowance before anything is sent, waits for a place in
/// the window's line, and settles what was charged.
public protocol ChangeModelMaking: Sendable {
    func make(_ offer: PieceChangeOffer, photo: Int) async -> MadeModel
}

/// Works out one change: reads the words, finds products that suit the piece, has their looks matched, checks each in
/// the room and gets its model, the free ones first among the good matches (decision 2110). It writes nothing to the
/// house, and pays only through `maker`.
public struct PieceChanger: Sendable {
    /// The most product pages one change reads. The coordinator's, changeable.
    public static let maximumPages = 4
    /// The most products one change checks in the room.
    public static let maximumChecks = SuggestionConstants.shortlist

    public var parser: any EditParsing
    public var matcher: (any LookMatching)?
    public var finder: ProductLookFinder
    public var maker: any ChangeModelMaking
    /// Whether a page after the first may be read: its store's `robots.txt` allows it (decision 1131). The first is read
    /// on the owner's request, as a click reads one.
    public var mayReadLaterPage: @Sendable (URL) async -> Bool
    public var folder: URL
    public var fitOptions: PieceFitOptions

    public init(
        parser: any EditParsing, matcher: (any LookMatching)?, finder: ProductLookFinder,
        maker: any ChangeModelMaking, mayReadLaterPage: @escaping @Sendable (URL) async -> Bool, folder: URL,
        fitOptions: PieceFitOptions = .standard
    ) {
        self.parser = parser
        self.matcher = matcher
        self.finder = finder
        self.maker = maker
        self.mayReadLaterPage = mayReadLaterPage
        self.folder = folder
        self.fitOptions = fitOptions
    }

    public func change(
        _ input: PieceChangeInput, step: @escaping @Sendable (PieceChangeStep) async -> Void
    ) async -> PieceChangeOutcome {
        let layout = input.context.layout
        let items = input.itemIDs.compactMap { layout.item($0) }
        guard let first = items.first else { return .nothing(ChangeText.gone) }
        for item in items {
            if let locked = ConversationText.locked(item.id, in: layout, room: input.context.room) {
                return .nothing(locked)
            }
        }
        await step(.reading)
        let read = await parser.parse(
            EditParseRequest(
                room: input.context.room, layout: layout, selectedItemID: first.id, profiles: input.context.profiles,
                housePieces: input.context.pieces, turns: [], words: input.words), chosen: input.chosenModel)
        if Task.isCancelled { return .canceled }
        let edits: [RequestedEdit]
        switch read.parsed {
        case .edits(let parsed, _): edits = parsed
        case .question(let question): return .question(question)
        case nil: return .nothing(read.failure ?? ChangeText.notRead)
        }
        let ids = Set(input.itemIDs)
        let own = edits.filter { $0.changedItemID.map(ids.contains) == true }
        guard !own.isEmpty else { return .nothing(ChangeText.onlyThisPiece) }
        guard let wanted = own.lazy.compactMap({ Self.wanted($0, first: first) }).first else {
            return await edited(own, items: items, in: input.context)
        }
        return await swapped(input, items: items, wanted: wanted, step: step)
    }

    /// Makes the model the owner was asked about, from `photo`, and shows its product.
    public func make(_ offer: PieceChangeOffer, photo: Int) async -> PieceChangeOutcome {
        switch await maker.make(offer, photo: photo) {
        case .overAllowance: return .asksMoney(offer)
        case .failed(let reason): return .nothing(ChangeText.notMade(offer.item.name, reason))
        case .canceled: return .canceled
        case .made(let entry):
            guard
                let placed = await finder.place(
                    entry, size: offer.item.piece.size, name: offer.item.piece.id, in: folder)
            else {
                return .nothing(ChangeText.notMade(offer.item.name, ProductPreviewText.paidAnotherShape))
            }
            if Task.isCancelled { return .canceled }
            var item = offer.item
            item.state = .ready(
                .model(entryID: entry.id, source: .generated, turn: placed.turn, file: placed.file))
            return .shown(ChangedPiece(item: item, entry: entry, match: offer.match, room: offer.room))
        }
    }

    // MARK: Reading

    /// What a replacement must be.
    struct Wanted {
        var constraint: SwapConstraint
        /// The size to look near, when the owner gave a length.
        var size: ItemSize?
    }

    /// The replacement `edit` asks for; nil when it is no swap. A product cannot be stretched, so another size is another
    /// product.
    static func wanted(_ edit: RequestedEdit, first: PlacedItem) -> Wanted? {
        func words(_ words: [SwapConstraint.SizeWord]) -> SwapConstraint {
            SwapConstraint(sizeWords: words, priceCeiling: nil, profileID: nil, otherWords: [], words: "")
        }
        switch edit {
        case .swap(_, let constraint): return Wanted(constraint: constraint)
        case .resize(_, .smaller): return Wanted(constraint: words([.smaller]))
        case .resize(_, .larger): return Wanted(constraint: words([.larger]))
        case .resize(_, .size(let width, let depth, let height)):
            return Wanted(
                constraint: words([]),
                size: ItemSize(
                    width: width ?? first.size.width, depth: depth ?? first.size.depth,
                    height: height ?? first.size.height))
        case .resize(_, .by(let width, let depth, let height)):
            return Wanted(
                constraint: words([]),
                size: ItemSize(
                    width: first.size.width + (width ?? 0), depth: first.size.depth + (depth ?? 0),
                    height: first.size.height + (height ?? 0)))
        default: return nil
        }
    }

    /// Moves, turns and removals, made on every piece of a matching set.
    private func edited(
        _ edits: [RequestedEdit], items: [PlacedItem], in context: EditResolverContext
    ) async -> PieceChangeOutcome {
        let each = edits.flatMap { edit in items.map { edit.changing($0.id) } }
        switch await EditResolver.resolve(each, in: context) {
        case .proposals(let proposals): return proposals.first.map { .edited($0) } ?? .nothing(ChangeText.notRead)
        case .question(let question): return .question(question)
        case .refusal(let reason): return .nothing(reason)
        }
    }

    // MARK: Finding

    /// The products of the piece's kind that suit its size, the size words and the price, best first; off-style ones too
    /// when the words ask for a look, since they outrank the layout's style.
    static func candidates(
        _ input: PieceChangeInput, item: PlacedItem, wanted: Wanted, ceiling: Money?
    ) -> [SuggestionCandidate] {
        guard let snapshot = input.context.suggestions else { return [] }
        var target = SwapResolution.constrainedItem(item, wanted.constraint.sizeWords)
        if let size = wanted.size { target.size = size }
        let profile =
            wanted.constraint.profileID.flatMap { id in input.context.profiles.first { $0.id == id } }
            ?? input.context.profile
        let list = SuggestionMatcher.candidates(
            SuggestionQuery(
                item: target, profile: profile, budget: ceiling ?? snapshot.itemBudgets[item.id] ?? snapshot.budget,
                dismissed: snapshot.dismissed, tastePieces: input.context.pieces,
                showOffStyle: !wanted.constraint.otherWords.isEmpty),
            products: snapshot.products, judgments: snapshot.judgments, pageSizes: snapshot.pageSizes)
        return list.candidates.filter { candidate in
            let size = candidate.orientedSize
            return !input.shown.contains(candidate.product.id)
                && SwapResolution.withinSize(
                    ItemSize(width: size.width ?? .nan, depth: size.depth ?? .nan, height: size.height ?? .nan),
                    item: item.size, constrained: target.size, words: wanted.constraint.sizeWords)
        }
    }

    /// Counts a change's page reads: the first is the owner's request, each later one needs its store's leave.
    private actor PageReads {
        private var count = 0

        func take(_ url: URL, mayReadLater: @Sendable (URL) async -> Bool) async -> Bool {
            guard count < PieceChanger.maximumPages else { return false }
            if count > 0 {
                guard await mayReadLater(url), count < PieceChanger.maximumPages else { return false }
            }
            count += 1
            return true
        }
    }

    private func swapped(
        _ input: PieceChangeInput, items: [PlacedItem], wanted: Wanted,
        step: @escaping @Sendable (PieceChangeStep) async -> Void
    ) async -> PieceChangeOutcome {
        let first = items[0]
        // Its picture cannot be sent to the headset yet, and its photo would come out as a board (decision 2110).
        guard first.kind != .wallArt else { return .nothing(ChangeText.noWallArt) }
        guard input.context.suggestions != nil else { return .nothing(ChangeText.noCatalogs) }
        var ceiling: Money?
        if let text = wanted.constraint.priceCeiling?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty {
            guard let amount = DollarWords.amount(in: text) else {
                return .question(ConversationText.unreadablePrice)
            }
            ceiling = Money(amount: amount, currency: "USD")
        }
        await step(.looking(first.kind))
        let candidates = Self.candidates(input, item: first, wanted: wanted, ceiling: ceiling)
        guard !candidates.isEmpty else {
            return .nothing(ChangeText.noneFound(first.kind, another: !input.shown.isEmpty))
        }
        let matches = await matched(candidates, input: input, item: first, wanted: wanted)
        if Task.isCancelled { return .canceled }
        guard !matches.isEmpty else {
            return .nothing(ChangeText.noneFound(first.kind, another: !input.shown.isEmpty))
        }
        let reads = PageReads()
        var finder = finder
        let page = finder.page
        finder.page = { [mayReadLaterPage] product in
            let found = await page(product)
            guard case .success(let url) = found else { return found }
            guard await reads.take(url, mayReadLater: mayReadLaterPage) else {
                return .failure(ProductLookRefusal(reason: ProductPreviewText.pagesNotRead))
            }
            return found
        }
        let byID = Dictionary(candidates.map { ($0.product.id, $0) }, uniquingKeysWith: { first, _ in first })
        var checks = Self.maximumChecks
        var passedOverPaid = false
        // Every good match before any close one, whatever its model costs.
        for quality in LookMatch.Quality.allCases {
            var fitting: [PieceChangeCandidate] = []
            var failing: [PieceChangeCandidate] = []
            for match in matches where match.quality == quality && checks > 0 {
                guard let candidate = byID[match.productID] else { continue }
                checks -= 1
                if Task.isCancelled { return .canceled }
                guard let placed = placed(candidate, match: match, items: items, in: input.context) else { continue }
                if placed.room.problems.isEmpty { fitting.append(placed) } else { failing.append(placed) }
            }
            var offers: [PieceChangeOffer] = []
            var paidFor: PieceChangeOutcome?
            for one in fitting + failing {
                await step(.fetchingModel)
                guard
                    let found = await finder.find(
                        one.item.candidate, as: one.item.piece, name: one.item.piece.id, in: folder)
                else { return .canceled }
                var item = one.item
                let product = item.candidate.product
                switch found {
                case .model(let entry, let source, let placed):
                    item.state = .ready(
                        .model(entryID: entry.id, source: source, turn: placed.turn, file: placed.file))
                    return .shown(ChangedPiece(item: item, entry: entry, match: one.match, room: one.room))
                case .picture(let picture, let quarterTurns, let file):
                    item.state = .ready(.picture(picture, quarterTurns: quarterTurns, file: file))
                    return .shown(ChangedPiece(item: item, entry: nil, match: one.match, room: one.room))
                case .offered(let offer, _, _, let job):
                    offers.append(
                        PieceChangeOffer(item: item, match: one.match, room: one.room, offer: offer, job: job))
                case .paidEarlier:
                    paidFor = paidFor ?? .waits(productID: product.id, ChangeText.paidEarlier(product.name))
                case .madeElsewhere:
                    paidFor = paidFor ?? .waits(productID: product.id, ChangeText.madeElsewhere(product.name))
                case .none: continue
                }
            }
            // Free now, with only a wait.
            if let paidFor { return paidFor }
            if input.freeOnly {
                passedOverPaid = passedOverPaid || !offers.isEmpty
                continue
            }
            // One whose photo shows it alone needs no question.
            if let sure = offers.first(where: \.offer.isSure) {
                await step(.makingModel)
                return await make(sure, photo: sure.offer.photo)
            }
            if let unsure = offers.first { return .asksPhoto(unsure) }
        }
        return .nothing(passedOverPaid ? ChangeText.noneFree(first.kind) : ChangeText.noneUsable(first.kind))
    }

    /// A product standing in the room in the piece's place.
    struct PieceChangeCandidate {
        var item: ProductPreview.Item
        var match: LookMatch
        var room: ProductPreviewRoom
    }

    private func placed(
        _ candidate: SuggestionCandidate, match: LookMatch, items: [PlacedItem], in context: EditResolverContext
    ) -> PieceChangeCandidate? {
        guard
            var item = ProductPreview.items(of: [(items.map(\.id), candidate)], in: context.layout).first
        else { return nil }
        // Its own ID, so the headset never takes one result's model for another's.
        item.piece.id = "change-\(UUID().uuidString.lowercased())"
        let room = ProductPreviewRoom.make(
            placing: [item], in: context.layout, room: context.room, profile: context.profile, replacing: true,
            options: fitOptions)
        guard !room.placedRows.isEmpty else { return nil }
        return PieceChangeCandidate(item: item, match: match, room: room)
    }

    /// The candidates in the order their looks suit the words. With words of size or price alone nothing is asked, and
    /// each is a good match.
    private func matched(
        _ candidates: [SuggestionCandidate], input: PieceChangeInput, item: PlacedItem, wanted: Wanted
    ) async -> [LookMatch] {
        let asksLook = !wanted.constraint.otherWords.isEmpty || wanted.constraint.profileID != nil
        let asksSize =
            !wanted.constraint.sizeWords.isEmpty || wanted.size != nil || wanted.constraint.priceCeiling != nil
        if !asksLook, asksSize { return candidates.map { LookMatch(productID: $0.product.id, quality: .good) } }
        let request = LookMatchRequest(
            words: input.words, current: ChangeText.current(input.currentName, item: item), candidates: candidates,
            photos: input.photos, chosenModel: input.chosenModel)
        guard let matcher, let answer = await matcher.match(request) else { return TextLookMatch.match(request) }
        // The answer names only what it was shown, each once.
        let shown = Set(request.candidates.map(\.product.id))
        var seen: Set<String> = []
        return answer.filter { shown.contains($0.productID) && seen.insert($0.productID).inserted }
    }
}

extension RequestedEdit {
    /// The one item the edit changes, named by ID; nil for an edit of anything else.
    var changedItemID: String? {
        switch self {
        case .move(let id, _, _), .rotate(let id, _), .resize(let id, _), .remove(let id), .lock(let id),
            .unlock(let id), .swap(let id, _), .tryAlternative(.item(let id)):
            id
        case .add, .restyle, .changeZoneIntent, .tryAlternative: nil
        }
    }

    /// The same edit of another item.
    func changing(_ id: String) -> RequestedEdit {
        switch self {
        case .move(_, let direction, let distance): .move(itemID: id, direction: direction, distance: distance)
        case .rotate(_, let target): .rotate(itemID: id, target: target)
        case .resize(_, let request): .resize(itemID: id, request: request)
        case .remove: .remove(itemID: id)
        case .lock: .lock(itemID: id)
        case .unlock: .unlock(itemID: id)
        case .swap(_, let constraint): .swap(itemID: id, constraint: constraint)
        case .tryAlternative(.item): .tryAlternative(scope: .item(id: id))
        case .add, .restyle, .changeZoneIntent, .tryAlternative: self
        }
    }
}
