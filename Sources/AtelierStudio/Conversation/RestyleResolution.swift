import AtelierCore
import Foundation

/// A restyle resolved into proposals (decision 1208), over the house's pieces only, the planner's call, changeable: the
/// profile alone, and the profile with each unlocked item whose piece reads `off` under it given the best-fitting house
/// piece of its kind that reads `typical`. The owner keeps either. The instruction is the owner's words; Core reads none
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
        let styled = EditApplier.apply([setProfile], to: base, in: context.room, profile: profile)
        guard var current = styled.layout, styled.refused.isEmpty else {
            if let refused = styled.refused.first {
                return .refusal(ConversationText.refusal(refused, of: setProfile, in: base, room: context.room))
            }
            return .refusal(ConversationText.invalid(styled.issues))
        }

        var operations = [setProfile]
        var titles = [ConversationText.restyleTitle(profile.title)]
        var notes: [String] = []
        var used = Set(base.items.compactMap(\.pieceID))
        for item in base.items where !item.locked {
            guard let pieceID = item.pieceID, let piece = context.pieces.first(where: { $0.id == pieceID }),
                piece.style?.verdict(for: profileID) == .off,
                ConversationText.locked(item.id, in: current, room: context.room) == nil,
                let placed = current.item(item.id)
            else { continue }
            let replacement = bestTypical(
                for: placed, profile: profile, excluding: used, in: current, context: context)
            let added = replacement.map { SuggestionUse.operations(item: placed, piece: $0) } ?? []
            let applied = EditApplier.apply(operations + added, to: base, in: context.room, profile: profile)
            guard let replacement, let next = applied.layout, applied.refused.isEmpty else {
                notes.append(ConversationText.noTypicalPiece(item))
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
            let words = (alreadyStyled ? [ConversationText.alreadyStyled(profile.title)] : []) + notes
            return .refusal(words.joined(separator: " "))
        }
        proposals[proposals.count - 1].notes += notes
        return .proposals(proposals)
    }

    /// The house piece of `item`'s kind, not in `excluding`, that reads `typical` under `profile` and fits best on
    /// `item` in `layout`: one that fits as it is before one that fits after repair moves others, then the higher
    /// plain score, then name and ID. `nil` when none fits.
    private static func bestTypical(
        for item: PlacedItem, profile: DesignProfile, excluding: Set<String>, in layout: Layout,
        context: EditResolverContext
    ) -> Piece? {
        let ranked: [(piece: Piece, rank: Int, score: Double)] = context.pieces.compactMap { piece in
            guard piece.kind == item.kind, !excluding.contains(piece.id),
                piece.style?.verdict(for: profile.id) == .typical
            else { return nil }
            let cell = PieceFit.check(
                piece, in: layout, variant: context.variant, room: context.room, profile: profile,
                preferring: item.id)
            switch cell.verdict {
            case .fits(let score): return (piece, 0, score)
            case .fitsAfterMoving(_, let score): return (piece, 1, score)
            default: return nil
            }
        }
        return ranked.min { a, b in
            if a.rank != b.rank { return a.rank < b.rank }
            if abs(a.score - b.score) > 1e-12 { return a.score > b.score }
            if a.piece.name != b.piece.name { return a.piece.name < b.piece.name }
            return a.piece.id < b.piece.id
        }?.piece
    }
}
