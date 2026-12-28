import AtelierCore
import Foundation

/// An `add` resolved into a proposal through Add to Room's placer (decision 1209), the planner's calls, changeable. The
/// item takes the named house piece's size, else the middle of its kind's `typicalSize`; it goes in the request's
/// zone, else the `beside` item's, else the layout's first; `PiecePlacing.findRoom` finds its place, preferring one
/// near the `beside` item, or near the items of a zone the request itself names, a rug under them; and the proposal is a
/// `place` of it, under an ID no item of the session's layout has, so it is never read as an item the request removes
/// (decision 1500), requested as an `add` of fixed ranges at that size, or as the `place` when the layout has no zone.
enum AddResolution {
    /// The proposals of an add: one, or two when the model chose a piece of the house's that the owner's words do not
    /// name, "choose a bookshelf" read as the one the owner has. Then a plain item of the kind asked for comes first, for
    /// which products can be looked for, and the piece second (decision 1890).
    static func proposals(
        _ request: AddRequest, base: Layout, in context: EditResolverContext, shouldStop: @Sendable () -> Bool
    ) -> EditResolution {
        let asked = resolution(request, base: base, in: context, shouldStop: shouldStop)
        guard let words = context.words, let pieceID = request.pieceID,
            let piece = context.pieces.first(where: { $0.id == pieceID }), !names(words, piece)
        else { return asked }
        var plain = request
        plain.pieceID = nil
        let first = resolution(plain, base: base, in: context, shouldStop: shouldStop)
        switch (first, asked) {
        case (.proposals(let plain), .proposals(let piece)): return .proposals(plain + piece)
        case (.proposals, _): return first
        default: return asked
        }
    }

    /// Whether `words` name `piece`: they hold its ID, or a word of its name or its maker's that is not only the word for
    /// its kind.
    static func names(_ words: String, _ piece: Piece) -> Bool {
        if words.localizedCaseInsensitiveContains(piece.id) { return true }
        let said = distinctWords(words)
        let kind = distinctWords(ItemFactory.words(piece.kind))
        return !distinctWords("\(piece.name) \(piece.maker ?? "")").subtracting(kind).isDisjoint(with: said)
    }

    /// The words of three letters or more in lower case, a plural as its singular, without those that name nothing.
    private static func distinctWords(_ text: String) -> Set<String> {
        let words = text.lowercased().split { !$0.isLetter && !$0.isNumber }.map(String.init)
        let long = words.filter { $0.count >= 3 && !emptyWords.contains($0) }
        return Set(long.map { $0.count > 3 && $0.hasSuffix("s") && !$0.hasSuffix("ss") ? String($0.dropLast()) : $0 })
    }

    private static let emptyWords: Set<String> = [
        "add", "and", "are", "for", "from", "has", "near", "next", "not", "one", "our", "put", "some", "that", "the",
        "this", "with", "you",
    ]

    private static func resolution(
        _ request: AddRequest, base: Layout, in context: EditResolverContext, shouldStop: @Sendable () -> Bool
    ) -> EditResolution {
        var piece: Piece?
        if let pieceID = request.pieceID {
            guard let named = context.pieces.first(where: { $0.id == pieceID }) else {
                return .refusal(ConversationText.notAHousePiece(pieceID))
            }
            if let holder = base.items.first(where: { $0.pieceID == pieceID }) {
                return .refusal(ConversationText.pieceAlreadyOn(named.name, itemID: holder.id))
            }
            guard PiecePlacing.hasUsableSize(named) else {
                return .refusal(PiecePlacing.Refusal.badSize(pieceID: pieceID).description)
            }
            piece = named
        }
        let kind = piece?.kind ?? request.kind
        var beside: PlacedItem?
        if let besideID = request.besideItemID {
            guard let item = base.item(besideID) else { return .refusal(ConversationText.notInLayout(besideID)) }
            if let closet = EditResolver.closet(of: item, in: context.room) {
                return .refusal(ConversationText.addsOnlyToTheRoom(besideID, closet: closet))
            }
            beside = item
        }
        if let zoneID = request.zoneID, base.zone(zoneID) == nil {
            return .refusal(ConversationText.notAZone(zoneID))
        }
        let zoneID = request.zoneID ?? beside?.zoneID ?? base.zones.first?.id ?? ""
        let size = piece?.size ?? typicalSize(of: kind, in: base)

        // A zone taken by default ranks nothing.
        var place: (near: [String], under: [String]) = ([], [])
        if let beside {
            place.near = [beside.id]
        } else if let named = request.zoneID {
            place = near(kind, inZone: named, in: base)
        }

        let over = EditResolver.context(context, over: base)
        let found = PiecePlacing.findRoom(
            kind: kind, size: size, pieceID: piece?.id, zoneID: zoneID, nearAny: place.near,
            under: place.under, pieceName: piece?.name, in: base, room: context.room, profile: over.profile,
            avoiding: Set(context.layout.items.map(\.id)), shouldStop: { shouldStop() })
        switch found {
        case .stopped:
            return .proposals([])
        case .noRoom(let words):
            return .refusal(words)
        case .placed(let item, _):
            let fixed = { (value: Double) in LengthRange(min: value, max: value) }
            let operations = [EditOperation.place(item: item)]
            // An `add` names a zone, so an item in none is recorded as the `place` it is.
            let requested =
                zoneID.isEmpty
                ? operations[0]
                : EditOperation.add(
                    item: ItemIntent(
                        id: item.id, kind: item.kind, zoneID: zoneID, widthRange: fixed(item.size.width),
                        depthRange: fixed(item.size.depth), heightRange: fixed(item.size.height), required: true,
                        isAnchor: false, mount: item.mount))
            let tolerance = context.room.constants.restingTolerance
            let isOn = beside.map { rests(item, on: $0.id, in: base, tolerance: tolerance) } ?? false
            let isBeside = beside.map { self.isBeside(item, $0, in: base, tolerance: tolerance) } ?? false
            var notes: [String] = []
            if let beside, !isBeside, !isOn {
                notes.append(ConversationText.nothingFitBeside(beside.id, gap: gap(item, beside)))
            }
            switch EditResolver.proposal(
                operations,
                title: ConversationText.addTitle(
                    item.id, piece: piece?.name, beside: isBeside ? beside?.id : nil, on: isOn ? beside?.id : nil),
                stepName: EditResolver.stepName(operations), notes: notes, requested: requested, in: over)
            {
            case .success(let proposal): return .proposals([proposal])
            case .failure(let refusal): return .refusal(refusal.text)
            }
        }
    }

    /// The size of an added item no piece gives one: the middle of its kind's `typicalSize`.
    static func typicalSize(of kind: FurnitureKind, in layout: Layout) -> ItemSize {
        ItemFactory.item(kind: kind, at: .zero, in: layout).size
    }

    /// The zone's items a new item is placed near: those on the floor, rugs excluded, in layout order.
    static func floorItems(ofZone zoneID: String, in layout: Layout) -> [String] {
        layout.items.filter { $0.zoneID == zoneID && $0.mount == .floor && $0.kind != .rug }.map(\.id)
    }

    /// What an item added to a named zone goes near, or a rug under: the zone's seats, beds, and dining and coffee
    /// tables, else its floor items.
    static func near(
        _ kind: FurnitureKind, inZone zoneID: String, in layout: Layout
    ) -> (near: [String], under: [String]) {
        let items = floorItems(ofZone: zoneID, in: layout)
        guard kind == .rug else { return (items, []) }
        let served = items.filter { id in
            guard let kind = layout.item(id)?.kind else { return false }
            return kind.isSeating || [.bed, .diningTable, .coffeeTable].contains(kind)
        }
        return ([], served.isEmpty ? items : served)
    }

    /// Whether `item`, new to `layout`, rests on `targetID`, directly or through others.
    static func rests(_ item: PlacedItem, on targetID: String, in layout: Layout, tolerance: Double) -> Bool {
        let supports = Resting.supports(of: layout.items + [item], tolerance: tolerance)
        var next = supports[item.id]
        var seen: Set<String> = [item.id]
        while let id = next, seen.insert(id).inserted {
            if id == targetID { return true }
            next = supports[id]
        }
        return false
    }

    /// Whether `item`, new to `layout`, stands within `ConversationConstants.besideReach` of `target`, or rests on a
    /// piece that does, directly or through others: a lamp on the side table beside a sofa is beside the sofa.
    static func isBeside(_ item: PlacedItem, _ target: PlacedItem, in layout: Layout, tolerance: Double) -> Bool {
        let items = layout.items + [item]
        let supports = Resting.supports(of: items, tolerance: tolerance)
        var next: PlacedItem? = item
        var seen: Set<String> = [target.id]
        while let current = next, seen.insert(current.id).inserted {
            if gap(current, target) <= ConversationConstants.besideReach + 1e-6 { return true }
            next = supports[current.id].flatMap { id in items.first { $0.id == id } }
        }
        return false
    }

    /// The gap between two items' footprints, in meters.
    private static func gap(_ item: PlacedItem, _ other: PlacedItem) -> Double {
        item.footprint.shape.distance(to: other.footprint.shape)
    }
}
