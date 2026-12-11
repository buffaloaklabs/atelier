#if os(macOS)
    import AtelierCore
    import Foundation
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// Delete Piece… (decisions 660 to 665): the open layout's clearing is one undoable step, the layouts not open are
    /// cleared on disk, and deleting waits while the piece sheet reads or attaches, or a piece is dragged.
    @MainActor
    struct StudioPieceDeletionTests {
        private let house: House

        init() throws {
            house = try smallFixtureHouse()
        }

        private func openGoodWithHarborSofa() async throws -> StudioModel {
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.selectVariant("good")
            model.selectedItemID = "sofa-1"
            await model.usePiece("harbor-sofa")
            await model.waitForQueuedCommits()
            await model.waitForPlacements()
            return model
        }

        @Test func deletingAPlacedPieceClearsTheOpenLayoutAsOneUndoableStep() async throws {
            // A layout not open names it too.
            let store = try house.store(forRoom: "living-rect")
            var other = try EditSession.open(
                store: store, variant: "no-lamps", room: try PreparedRoom(store.room()), profiles: [])
            let piece = try #require(try PieceCatalog(house: house).piece("harbor-sofa"))
            _ = try other.apply(.setPiece(itemID: "sofa-1", piece: PieceAssignment(piece)))
            let model = try await openGoodWithHarborSofa()
            #expect(model.canDeletePiece("harbor-sofa"))
            model.requestPieceDeletion("harbor-sofa")
            #expect(model.pieceDeletionText?.question == "Delete the piece “Harbor Sofa”?")
            await model.deletePiece("harbor-sofa")
            #expect(model.pendingPieceDeletion == nil)
            #expect(!model.pieces.contains { $0.id == "harbor-sofa" })
            let sofa = try #require(model.session?.layout.item("sofa-1"))
            #expect(sofa.pieceID == nil)
            #expect(model.session?.undoName == "Clear Harbor Sofa")
            #expect(try store.layout(variant: "no-lamps").item("sofa-1")?.pieceID == nil)
            await model.waitForPlacements()
            #expect(model.piecePlacements["harbor-sofa"] == nil)
            // Undo brings back the item's piece ID, not the piece, which the inspector then reads as unknown.
            await model.undo()
            await model.waitForQueuedCommits()
            #expect(model.session?.layout.item("sofa-1")?.pieceID == "harbor-sofa")
            #expect(try PieceCatalog(house: house).piece("harbor-sofa") == nil)
        }

        @Test func deletingAPieceNotPlacedLeavesTheLayoutsAlone() async throws {
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.selectVariant("good")
            let layout = model.session?.layout
            await model.deletePiece("grand-sofa")
            #expect(!model.pieces.contains { $0.id == "grand-sofa" })
            #expect(model.session?.layout == layout)
            #expect(model.session?.canUndo == false)
            #expect(model.notice == nil)
        }

        @Test func thePieceSheetDeletesItsOwnPieceAndCloses() async throws {
            let model = StudioModel(house: house, playbook: nil)
            model.openPiece("grand-sofa")
            #expect(model.canDeletePiece("grand-sofa"))
            // Not another piece while this one's sheet is up.
            #expect(!model.canDeletePiece("harbor-sofa"))
            model.requestPieceDeletion("grand-sofa")
            #expect(model.pendingPieceDeletion == "grand-sofa")
            await model.deletePiece("grand-sofa")
            #expect(model.pieceSheet == nil)
            #expect(!model.pieces.contains { $0.id == "grand-sofa" })
        }

        @Test func deletingWaitsWhileTheSheetReadsOrAttachesOrThePieceIsDragged() async throws {
            let model = StudioModel(house: house, playbook: nil)
            model.openPiece("grand-sofa")
            model.pieceSheet?.isAttaching = true
            #expect(!model.canDeletePiece("grand-sofa"))
            model.requestPieceDeletion("grand-sofa")
            #expect(model.pendingPieceDeletion == nil)
            await model.deletePiece("grand-sofa")
            #expect(model.pieces.contains { $0.id == "grand-sofa" })
            model.pieceSheet?.isAttaching = false
            model.pieceSheet?.isExtracting = true
            #expect(!model.canDeletePiece("grand-sofa"))
            model.dismissPieceSheet()
            #expect(model.canDeletePiece("grand-sofa"))
            model.draggedPieceID = "grand-sofa"
            #expect(!model.canDeletePiece("grand-sofa"))
            model.draggedPieceID = nil
            #expect(!model.canDeletePiece("no-such-piece"))
        }
    }
#endif
