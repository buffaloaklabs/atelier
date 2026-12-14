#if os(macOS)
    import AtelierCore
    import AtelierUSD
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

    /// A stand-in extraction that holds its answer until released or canceled, and says whether it saw the cancel.
    final class HeldExtractor: PieceExtracting {
        let proposal: PieceFormProposal
        private let state = Mutex((released: false, canceled: false, started: false))
        var sawCancel: Bool { state.withLock { $0.canceled } }
        var started: Bool { state.withLock { $0.started } }
        var modelNames: [String] { ["held"] }

        init(proposal: PieceFormProposal) {
            self.proposal = proposal
        }

        func release() { state.withLock { $0.released = true } }

        func propose(from description: String, modelName: String) async throws(PieceExtractionError)
            -> PieceFormProposal
        {
            state.withLock { $0.started = true }
            for _ in 0..<500 where !state.withLock({ $0.released }) {
                if Task.isCancelled {
                    state.withLock { $0.canceled = true }
                    throw .failed("canceled")
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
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
            #expect(model.pieceGroups.map(\.kind) == [.armchair, .sofa, .tableLamp])
            #expect(model.pieceGroups.map(\.title) == ["Armchair (1)", "Sofa (3)", "Table lamp (1)"])
            #expect(model.pieceGroups[1].pieces.map(\.id) == ["grand-sofa", "harbor-sofa", "long-haul-sofa"])
            #expect(model.floorGroups.isEmpty)
            #expect(model.isKindGroupExpanded(.sofa))
            #expect(model.isFloorGroupExpanded("Made-up Upstairs"))
            model.piecesFilter = .chosen
            #expect(model.pieceGroups.map(\.kind) == [.armchair, .tableLamp])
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

        /// A kept measurement is compared with the piece's size as it is now, so a flag follows a size edit (the
        /// review's I2). The made-up file cannot be measured, so the test puts a measurement in the cache for it.
        @Test func aModelsFlagFollowsAnEditOfThePiecesSize() async throws {
            let model = StudioModel(house: house, playbook: nil)
            let file = try temporaryDirectory().appending(path: "made-up.usdz")
            try (Data([0x50, 0x4B, 0x03, 0x04]) + Data(repeating: 1, count: 60)).write(to: file)
            await model.attachModel(from: file, to: "harbor-sofa")
            let piece = try #require(model.pieces.first { $0.id == "harbor-sofa" })
            let stored = try #require(try? model.pieceCatalog.modelURL(for: piece).get())
            let attributes = try FileManager.default.attributesOfItem(atPath: stored.path)
            model.modelCheckCache["harbor-sofa"] = (
                (attributes[.size] as? Int) ?? -1, (attributes[.modificationDate] as? Date) ?? .distantPast,
                .success(PieceModelMeasurement(bounds: piece.size, convertedFromZUp: false))
            )
            model.refreshModelChecks()
            await model.waitForModelChecks()
            #expect((try? model.modelChecks["harbor-sofa"]?.get())?.isFlagged == false)

            model.openPiece("harbor-sofa")
            model.updateForm { $0.set(.width, to: "96 in") }
            try model.savePiece()
            await model.waitForModelChecks()
            let check = try #require(try? model.modelChecks["harbor-sofa"]?.get())
            #expect(check.differences.count == 1 && check.differences[0].hasPrefix("width"))
        }

        /// Cancel stops the call, and an answer for a sheet since closed never fills another (the review's I3).
        @Test func cancelStopsTheCallAndAnOldAnswerIsDropped() async throws {
            let extractor = HeldExtractor(proposal: loveseat)
            let model = StudioModel(house: house, playbook: nil, pieceExtractor: extractor)
            model.openNewPiece()
            let call = Task { await model.proposeFromDescription("Harbor Loveseat, 64\"W", modelName: "held") }
            for _ in 0..<200 where !extractor.started { try await Task.sleep(for: .milliseconds(10)) }
            model.dismissPieceSheet()
            model.openPiece("grand-sofa")
            for _ in 0..<200 where !extractor.sawCancel { try await Task.sleep(for: .milliseconds(10)) }
            extractor.release()
            await call.value
            #expect(extractor.sawCancel)
            let sheet = try #require(model.pieceSheet)
            #expect(sheet.form.name == "Grand Sofa" && sheet.form.proposed.isEmpty)
            #expect(!sheet.isExtracting)
        }

        /// An answer that lands for a sheet replaced in the meantime, not canceled, is dropped by the sheet's
        /// identity.
        @Test func anAnswerForAReplacedSheetIsDropped() async throws {
            let extractor = HeldExtractor(proposal: loveseat)
            let model = StudioModel(house: house, playbook: nil, pieceExtractor: extractor)
            model.openNewPiece()
            let call = Task { await model.proposeFromDescription("Harbor Loveseat, 64\"W", modelName: "held") }
            for _ in 0..<200 where !extractor.started { try await Task.sleep(for: .milliseconds(10)) }
            model.openPiece("grand-sofa")
            extractor.release()
            await call.value
            #expect(!extractor.sawCancel)
            let sheet = try #require(model.pieceSheet)
            #expect(sheet.form.name == "Grand Sofa" && sheet.form.proposed.isEmpty)
        }
    }
#endif
