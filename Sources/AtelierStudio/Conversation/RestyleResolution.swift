import AtelierCore
import Foundation

/// A restyle resolved into proposals (decision 1208), over the house's pieces only, the planner's call, changeable: the
/// profile alone, and the profile with each unlocked item whose piece reads `off` under it given the best house piece of
/// its kind that reads `typical` and fits there with nothing else moved. The owner keeps either. The instruction is the owner's words; Core reads none
/// of it.
enum RestyleResolution {
    static func proposals(profileID: String, instruction: String, base: Layout, in context: EditResolverContext)
        -> EditResolution
    {
        guard let profile = context.profiles.first(where: { $0.id == profileID }) else {
            return .refusal("\(profileID) is not a style I know.")
        }
        let requested = EditOperation.restyle(instruction: instruction)
        let setProfile = EditOperation.setProfile(profileID: profileID)
        let styled = EditApplier.apply(
            [setProfile], to: base, in: context.room, profile: profile, placesInClosets: true)
        guard var current = styled.layout, styled.refused.isEmpty else {
            if let refused = styled.refused.first {
                return .refusal(ConversationText.refusal(refused, of: setProfile, in: base, room: context.room))
            }
            return .refusal(ConversationText.invalid(styled.issues))
        }

        var operations = [setProfile]
        var titles = [ConversationText.restyleTitle(PieceStyleText.title(of: profile, starts: false))]
        var notes: [String] = []
        var used = Set(base.items.compactMap(\.pieceID))
        for item in base.items where !item.locked {
            guard let pieceID = item.pieceID, let piece = context.pieces.first(where: { $0.id == pieceID }),
                piece.style?.verdict(for: profileID) == .off,
                ConversationText.locked(item.id, in: current, room: context.room) == nil,
                let placed = current.item(item.id)
            else { continue }
            let replacement: Piece
            switch bestTypical(for: placed, profile: profile, excluding: used, in: current, context: context) {
            case .success(let piece): replacement = piece
            case .failure(let reason):
                notes.append(reason.text)
                continue
            }
            let added = SuggestionUse.operations(item: placed, piece: replacement)
            let applied = EditApplier.apply(
                operations + added, to: base, in: context.room, profile: profile, placesInClosets: true)
            guard let next = applied.layout, applied.refused.isEmpty else {
                notes.append(
                    applied.refused.first.map {
                        ConversationText.refusal(
                            $0, of: (operations + added)[$0.index], in: current, room: context.room)
                    } ?? ConversationText.invalid(applied.issues))
                continue
            }
            operations += added
            current = next
            used.insert(replacement.id)
            titles.append(ConversationText.putPiece(replacement.name, on: item.id))
        }

        let over = EditResolver.context(context, over: base)
        let alreadyStyled = base.provenance.profileID == profileID
        var proposals: [EditProposal] = []
        if !alreadyStyled,
            case .success(let alone) = EditResolver.proposal(
                [setProfile], title: titles[0], stepName: EditResolver.stepName([setProfile]), notes: [],
                requested: requested, in: over)
        {
            proposals.append(alone)
        }
        if operations.count > 1 {
            // A layout already under the profile needs no `setProfile`, only the pieces.
            let pieces = alreadyStyled ? Array(operations.dropFirst()) : operations
            switch EditResolver.proposal(
                pieces, title: titles.joined(separator: "; "), stepName: EditResolver.stepName(pieces), notes: [],
                requested: requested, in: over)
            {
            case .success(let withPieces): proposals.append(withPieces)
            case .failure(let refusal): notes.append(refusal.text)
            }
        }
        guard !proposals.isEmpty else {
            let words =
                (alreadyStyled
                    ? [ConversationText.alreadyStyled(PieceStyleText.title(of: profile, starts: false))] : []) + notes
            return .refusal(words.joined(separator: " "))
        }
        proposals[proposals.count - 1].notes += notes
        return .proposals(proposals)
    }

    /// The house piece of `item`'s kind, not in `excluding`, that reads `typical` under `profile` and fits on `item` in
    /// `layout` as it is, the highest plain score first, then name and ID; or why there is none. A piece that fits only
    /// after repair moves others is passed over, since a restyle moves nothing and would fail a hard rule with it.
    private static func bestTypical(
        for item: PlacedItem, profile: DesignProfile, excluding: Set<String>, in layout: Layout,
        context: EditResolverContext
    ) -> Result<Piece, EditResolver.Refusal> {
        let typical = context.pieces.filter {
            $0.kind == item.kind && $0.style?.verdict(for: profile.id) == .typical
        }
        guard !typical.isEmpty else { return .failure(.init(text: ConversationText.noTypicalPiece(item))) }
        let free = typical.filter { !excluding.contains($0.id) }
        guard !free.isEmpty else { return .failure(.init(text: ConversationText.typicalPiecesTaken(item))) }
        let fitting: [(piece: Piece, score: Double)] = free.compactMap { piece in
            let cell = PieceFit.check(
                piece, in: layout, variant: context.variant, room: context.room, profile: profile,
                preferring: item.id)
            guard case .fits(let score) = cell.verdict else { return nil }
            return (piece, score)
        }
        let best = fitting.min { a, b in
            if abs(a.score - b.score) > 1e-12 { return a.score > b.score }
            if a.piece.name != b.piece.name { return a.piece.name < b.piece.name }
            return a.piece.id < b.piece.id
        }
        guard let best else { return .failure(.init(text: ConversationText.noTypicalPieceFits(item))) }
        return .success(best.piece)
    }
}
