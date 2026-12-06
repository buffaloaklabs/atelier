#if os(macOS)
    import AtelierCore
    import Foundation
    import Synchronization
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// A stand-in for the piece extraction: a fixed proposal, its calls counted. No model is called.
    final class StandInExtractor: PieceExtracting {
        let proposal: PieceFormProposal
        private let count = Mutex(0)
        var calls: Int { count.withLock { $0 } }
        var modelNames: [String] { ["stand-in"] }

        init(proposal: PieceFormProposal) {
            self.proposal = proposal
        }

        func propose(from description: String, modelName: String) async throws(PieceExtractionError)
            -> PieceFormProposal
        {
            count.withLock { $0 += 1 }
            return proposal
        }
    }

    /// The PIECES section and the piece sheet (Task 35 of phase 5; decisions 307 and 308).
    @MainActor
    struct StudioPiecesTests {
        private let house: House

        init() throws {
            house = try smallFixtureHouse()
        }

        private let loveseat = PieceFormProposal(
            name: "Harbor Loveseat", maker: "Made-up Maker", kind: .loveseat,
            width: .init(meters: 1.6256, quote: "64\"W"), depth: .init(meters: 0.9144, quote: "36\"D"),
            height: .init(meters: 0.8382, quote: "33\"H"),
            dropped: ["The product address it gave is not in the description."])

        @Test func thePiecesSectionListsTheFixturePieces() async throws {
            let model = StudioModel(house: house, playbook: nil)
            #expect(model.pieces.count == 5)
            #expect(model.pieceGroups.map(\.status) == [.owned, .chosen, .considering])
            model.piecesFilter = .chosen
            #expect(model.pieceGroups.flatMap(\.pieces).map(\.id) == ["reading-lounge-chair", "paper-shade-lamp"])
            await model.waitForPlacements()
            #expect(model.piecePlacements.isEmpty)
        }

        @Test func aNewPieceIsSavedToTheCatalog() async throws {
            let model = StudioModel(house: house, playbook: nil)
            model.openNewPiece()
            model.updateForm { form in
                form.set(.name, to: "Quiet Ottoman")
                form.setKind(.ottoman)
                form.setUnit(.inches)
                form.set(.width, to: "24")
                form.set(.depth, to: "24")
                form.set(.height, to: "17")
            }
            try model.savePiece()
            #expect(model.pieceSheet == nil)
            #expect(model.pieces.count == 6)
            #expect(try PieceCatalog(house: house).piece("quiet-ottoman")?.kind == .ottoman)
        }

        @Test func aProposalMarksTheFormAndSavingWaits() async throws {
            let extractor = StandInExtractor(proposal: loveseat)
            let model = StudioModel(house: house, playbook: nil, pieceExtractor: extractor)
            #expect(model.canExtract && model.extractionModelNames == ["stand-in"])
            model.openNewPiece()
            await model.proposeFromDescription("Harbor Loveseat, 64\"W x 36\"D x 33\"H", modelName: "stand-in")
            #expect(extractor.calls == 1)
            let state = try #require(model.pieceSheet)
            #expect(!state.form.proposed.isEmpty)
            #expect(state.extractionNotes == loveseat.dropped)
            #expect(throws: (any Error).self) { try model.savePiece() }
            #expect(model.pieces.count == 5)
            for field in PieceForm.Field.allCases { model.updateForm { $0.confirm(field) } }
            try model.savePiece()
            #expect(model.pieces.contains { $0.id == "harbor-loveseat" && $0.size.width == 1.6256 })
        }

        @Test func withoutAnExtractorThereIsNoPasteArea() async throws {
            let model = StudioModel(house: house, playbook: nil)
            #expect(!model.canExtract)
            #expect(model.extractionModelNames.isEmpty)
        }

        @Test func attachingAModelChecksIt() async throws {
            let model = StudioModel(house: house, playbook: nil)
            model.openPiece("harbor-sofa")
            let file = try temporaryDirectory().appending(path: "made-up.usdz")
            try (Data([0x50, 0x4B, 0x03, 0x04]) + Data(repeating: 1, count: 60)).write(to: file)
            await model.attachModel(from: file, to: "harbor-sofa")
            #expect(model.pieceSheet?.modelProblem != nil)
            #expect(model.pieces.first { $0.id == "harbor-sofa" }?.modelFile == "harbor-sofa.usdz")
            if case .failure = model.modelChecks["harbor-sofa"] {
            } else {
                Issue.record("no failed check for the made-up model")
            }
        }

        @Test func editingAPieceKeepsItsID() async throws {
            let model = StudioModel(house: house, playbook: nil)
            model.openPiece("harbor-sofa")
            #expect(model.pieceSheet?.form.name == "Harbor Sofa")
            model.updateForm { $0.set(.name, to: "Harbor Sofa, Linen") }
            try model.savePiece()
            #expect(model.pieces.first { $0.id == "harbor-sofa" }?.name == "Harbor Sofa, Linen")
        }
    }
#endif
