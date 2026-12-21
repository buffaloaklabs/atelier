import AtelierCore
import Foundation

/// An `add` resolved into a proposal through Add to Room's placer (decision 1209), the planner's calls, changeable. The
/// item takes the named house piece's size, else the middle of its kind's `typicalSize`; it goes in the request's
/// zone, else the `beside` item's, else the layout's first; `PiecePlacing.findRoom` finds its place, preferring one
/// beside the named item, and the proposal is a `place` of it, requested as an `add` of fixed ranges at that size.
enum AddResolution {
    static func proposals(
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
            piece = named
        }
        let kind = piece?.kind ?? request.kind
        var beside: PlacedItem?
        if let besideID = request.besideItemID {
            guard let item = base.item(besideID) else { return .refusal(ConversationText.notInLayout(besideID)) }
            beside = item
        }
        if let zoneID = request.zoneID, base.zone(zoneID) == nil {
            return .refusal(ConversationText.notAZone(zoneID))
        }
        let zoneID = request.zoneID ?? beside?.zoneID ?? base.zones.first?.id ?? ""
        let size = piece?.size ?? ItemFactory.item(kind: kind, at: .zero, in: base).size

        let over = EditResolver.context(context, over: base)
        let found = PiecePlacing.findRoom(
            kind: kind, size: size, pieceID: piece?.id, zoneID: zoneID, near: beside?.id, in: base,
            room: context.room, profile: over.profile, shouldStop: { shouldStop() })
        switch found {
        case .stopped:
            return .proposals([])
        case .noRoom(let words):
            return .refusal(piece.map { PiecePlacing.noRoomWords($0.name) } ?? words)
        case .placed(let item, _):
            let fixed = { (value: Double) in LengthRange(min: value, max: value) }
            let requested = EditOperation.add(
                item: ItemIntent(
                    id: item.id, kind: item.kind, zoneID: zoneID, widthRange: fixed(item.size.width),
                    depthRange: fixed(item.size.depth), heightRange: fixed(item.size.height), required: true,
                    isAnchor: false, mount: item.mount))
            let operations = [EditOperation.place(item: item)]
            switch EditResolver.proposal(
                operations, title: ConversationText.addTitle(item.id, piece: piece?.name, beside: beside?.id),
                stepName: EditResolver.stepName(operations), notes: [], requested: requested, in: over)
            {
            case .success(let proposal): return .proposals([proposal])
            case .failure(let refusal): return .refusal(refusal.text)
            }
        }
    }
}
