import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// A restyle resolved into the profile alone and the profile with the house's typical pieces (decision 1208), in
/// `living-rect/good` under two made-up profiles.
struct RestyleResolutionTests {
    private static let now = Date(timeIntervalSince1970: 1_800_000_000)
    private static let profiles = [
        SuggestionMatcherTests.profile(id: "japandi"), SuggestionMatcherTests.profile(id: "mid-century-modern"),
    ]

    private static func chosen(typical: [String]) -> PieceStyle {
        PieceStyle(choice: PieceStyle.Choice(typical: typical, date: now))
    }

    private static func judged(_ verdicts: [String: StyleVerdict]) -> PieceStyle {
        PieceStyle(
            judged: PieceStyle.Judged(
                origin: .photo,
                judgment: StyleJudgment(
                    verdicts: verdicts, kind: .sofa, notFurniture: false, materials: ["linen"],
                    visualWeight: .medium, legs: .exposed, ornament: .none, droppedMaterials: 0),
                model: "made-up", promptVersion: 2, sourceSHA256: String(repeating: "a", count: 64), date: now))
    }

    /// Harbor Sofa from the fixture catalog, with `style`.
    private static func harbor(_ style: PieceStyle?) throws -> Piece {
        var piece = try #require(try fixtureCatalog.pieces().pieces.first { $0.id == "harbor-sofa" })
        piece.style = style
        return piece
    }

    private static func lowSofa(_ style: PieceStyle?) -> Piece {
        Piece(
            id: "made-up-low-sofa", name: "Made-Up Low Sofa", kind: .sofa,
            size: ItemSize(width: 2.15, depth: 0.92, height: 0.72), status: .considering, style: style)
    }

    /// `living-rect/good` with `piece` on `sofa-1`, under the context's pieces `pieces`.
    private func context(sofaPiece piece: Piece?, pieces: [Piece]) throws -> EditResolverContext {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        if let piece {
            layout = try #require(
                EditApplier.apply([.setPiece(itemID: "sofa-1", piece: PieceAssignment(piece))], to: layout, in: room)
                    .layout)
        }
        return EditResolverContext(
            room: room, layout: layout, report: RuleCatalog.standard.evaluate(prepared: room, layout: layout),
            roomSlug: "living-rect", variant: "good", profile: nil, profiles: Self.profiles, pieces: pieces,
            now: Self.now)
    }

    private func proposals(_ context: EditResolverContext, to profileID: String = "japandi") async throws
        -> [EditProposal]
    {
        let resolution = await EditResolver.resolve(
            [.restyle(profileID: profileID, instruction: "make it calmer")], in: context)
        guard case .proposals(let proposals) = resolution else {
            Issue.record("Expected proposals, got \(resolution)")
            return []
        }
        return proposals
    }

    @Test func restyleProposesTheProfileAlone() async throws {
        let proposals = try await proposals(try context(sofaPiece: nil, pieces: [Self.lowSofa(nil)]))
        #expect(proposals.count == 1)
        #expect(proposals.first?.action == .apply([.setProfile(profileID: "japandi")]))
        #expect(proposals.first?.title == "Use Made-Up japandi")
        #expect(proposals.first?.layout.provenance.profileID == "japandi")
        #expect(proposals.first?.requested == .restyle(instruction: "make it calmer"))
    }

    /// The owner's personal profile is "your taste" on the card (decision 1496).
    @Test func thePersonalProfileIsYourTaste() async throws {
        var context = try context(sofaPiece: nil, pieces: [])
        let index = try #require(context.profiles.firstIndex { $0.id == "japandi" })
        context.profiles[index].kind = .personal
        #expect(try await proposals(context).first?.title == "Use your taste")
    }

    @Test func offPiecesGetASecondProposal() async throws {
        let harbor = try Self.harbor(Self.judged(["japandi": .off]))
        let low = Self.lowSofa(Self.chosen(typical: ["japandi"]))
        let context = try context(sofaPiece: harbor, pieces: [harbor, low])
        let proposals = try await proposals(context)
        #expect(proposals.count == 2)
        #expect(proposals[0].action == .apply([.setProfile(profileID: "japandi")]))
        #expect(
            proposals[1].action
                == .apply([
                    .setProfile(profileID: "japandi"), .setPiece(itemID: "sofa-1", piece: PieceAssignment(low)),
                ]))
        #expect(proposals[1].title == "Use Made-Up japandi; put Made-Up Low Sofa on sofa-1")
        #expect(proposals[1].layout.item("sofa-1")?.pieceID == low.id)
    }

    @Test func anOwnerChoiceOutranksTheJudge() async throws {
        // The owner chose Harbor Sofa as typical of japandi; the judge's off does not replace it.
        var style = Self.judged(["japandi": .off])
        style.choice = PieceStyle.Choice(typical: ["japandi"], date: Self.now)
        let harbor = try Self.harbor(style)
        let low = Self.lowSofa(Self.chosen(typical: ["japandi"]))
        let kept = try await proposals(try context(sofaPiece: harbor, pieces: [harbor, low]))
        #expect(kept.count == 1)

        // A candidate the judge calls typical but the owner chose as typical of nothing is never used.
        let off = try Self.harbor(Self.judged(["japandi": .off]))
        var refused = Self.lowSofa(Self.judged(["japandi": .typical]))
        refused.style?.choice = PieceStyle.Choice(typical: [], date: Self.now)
        let none = try await proposals(try context(sofaPiece: off, pieces: [off, refused]))
        #expect(none.count == 1)
        #expect(none.first?.notes == ["No typical sofa in the house for sofa-1; Suggest… may find one."])
    }

    @Test func noTypicalPieceIsNamedInANote() async throws {
        let harbor = try Self.harbor(Self.chosen(typical: ["mid-century-modern"]))
        let proposals = try await proposals(try context(sofaPiece: harbor, pieces: [harbor]))
        #expect(proposals.count == 1)
        #expect(proposals[0].action == .apply([.setProfile(profileID: "japandi")]))
        #expect(proposals[0].notes == ["No typical sofa in the house for sofa-1; Suggest… may find one."])
    }

    @Test func aLockedItemKeepsItsPiece() async throws {
        let harbor = try Self.harbor(Self.judged(["japandi": .off]))
        let low = Self.lowSofa(Self.chosen(typical: ["japandi"]))
        var context = try context(sofaPiece: harbor, pieces: [harbor, low])
        let index = try #require(context.layout.items.firstIndex { $0.id == "sofa-1" })
        context.layout.items[index].locked = true
        context.report = RuleCatalog.standard.evaluate(prepared: context.room, layout: context.layout)
        let proposals = try await proposals(context)
        #expect(proposals.count == 1)
        #expect(proposals[0].notes.isEmpty)
    }

    @Test func anUnknownProfileIsRefused() async throws {
        let resolution = await EditResolver.resolve(
            [.restyle(profileID: "made-up-baroque", instruction: "")], in: try context(sofaPiece: nil, pieces: []))
        #expect(resolution == .refusal("made-up-baroque is not a style I know."))
    }

    /// Every typical sofa is on another item, or none fits as it stands: the note says which.
    @Test func theNoteGivesTheTrueReason() async throws {
        let harbor = try Self.harbor(Self.judged(["japandi": .off]))
        let low = Self.lowSofa(Self.chosen(typical: ["japandi"]))
        var taken = try context(sofaPiece: harbor, pieces: [harbor, low])
        let shelf = try #require(taken.layout.items.firstIndex { $0.id == "bookshelf-1" })
        taken.layout.items[shelf].pieceID = low.id
        taken.report = RuleCatalog.standard.evaluate(prepared: taken.room, layout: taken.layout)
        #expect(
            try await proposals(taken).first?.notes
                == ["Every typical sofa in the house is already on another item, so sofa-1 stays as it is."])

        // Grand Sofa fits sofa-1 only after repair moves side-table-1, which a restyle does not do.
        var grand = try #require(try fixtureCatalog.pieces().pieces.first { $0.id == "grand-sofa" })
        grand.style = Self.chosen(typical: ["japandi"])
        let context = try context(sofaPiece: harbor, pieces: [harbor, grand])
        let proposals = try await proposals(context)
        #expect(proposals.count == 1)
        #expect(proposals[0].notes == ["No typical sofa in the house fits as it is in sofa-1's place."])
    }
}
