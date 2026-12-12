#if os(macOS)
    import AtelierCore
    import Foundation
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// A double-click on the edited plan opens the item's piece, or the piece picker for it (decision 833).
    @MainActor
    struct StudioDoubleClickPieceTests {
        private let house: House

        /// A point on `sofa-1` that `rug-1` lies under too, in `living-rect/good`.
        private let sofaOverRug = Vec2(x: 1.0, z: 4.1)
        /// The middle of `coffee-table-1`, which names no piece.
        private let coffeeTable = Vec2(x: 1.8, z: 3.2)
        /// Empty floor.
        private let emptyFloor = Vec2(x: 1.0, z: 1.6)

        init() throws {
            house = try smallFixtureHouse()
        }

        private func openGood() async throws -> StudioModel {
            let model = StudioModel(house: house, playbook: nil)
            let gate = CheckerGate()
            gate.open()
            model.pieceFitChecker = gate.checker(holding: false)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.selectVariant("good")
            return model
        }

        /// `good` with `sofa-1` naming `harbor-sofa`, the step that did it the last undo step.
        private func openWithSofaPiece() async throws -> StudioModel {
            let model = try await openGood()
            model.selectedItemID = "sofa-1"
            await model.usePiece("harbor-sofa")
            await model.waitForQueuedCommits()
            model.selectedItemID = nil
            return model
        }

        @Test func anItemWithAPieceOpensItsSheet() async throws {
            let model = try await openWithSofaPiece()
            let layout = try #require(model.session?.layout)
            let undoName = model.session?.undoName
            // The sofa wins over the rug under it, as a click's hit test has it.
            model.editPiece(at: sofaOverRug)
            #expect(model.selectedItemID == "sofa-1")
            #expect(model.pieceSheet?.pieceID == "harbor-sofa")
            #expect(model.piecePicker == nil)
            await model.waitForQueuedCommits()
            #expect(model.session?.layout == layout)
            #expect(model.session?.undoName == undoName)
            #expect(model.session?.canRedo == false)
        }

        @Test func anItemWithoutAPieceOpensThePicker() async throws {
            let model = try await openGood()
            let layout = try #require(model.session?.layout)
            model.editPiece(at: coffeeTable)
            #expect(model.selectedItemID == "coffee-table-1")
            #expect(model.piecePicker?.itemID == "coffee-table-1")
            #expect(model.pieceSheet == nil)
            await model.waitForPiecePicker()
            await model.waitForQueuedCommits()
            #expect(model.session?.layout == layout)
            #expect(model.session?.canUndo == false)
            model.closePiecePicker()
        }

        @Test func emptyFloorDoesNothing() async throws {
            let model = try await openWithSofaPiece()
            model.selectedItemID = "armchair-1"
            model.editPiece(at: emptyFloor)
            #expect(model.selectedItemID == "armchair-1")
            #expect(model.pieceSheet == nil && model.piecePicker == nil)
        }

        @Test func nothingWhileASheetIsUp() async throws {
            let model = try await openWithSofaPiece()
            model.openNewPiece()
            model.editPiece(at: sofaOverRug)
            #expect(model.pieceSheet?.pieceID == nil)
            #expect(model.selectedItemID == nil)
            model.pieceSheet = nil
            model.openPiece("harbor-sofa")
            model.editPiece(at: coffeeTable)
            #expect(model.piecePicker == nil)
        }

        @Test func nothingWhileEditsAreRefused() async throws {
            let model = try await openWithSofaPiece()
            model.mode = .compareAll
            #expect(model.editsAreOff)
            model.editPiece(at: sofaOverRug)
            #expect(model.pieceSheet == nil && model.selectedItemID == nil)
            model.mode = .edit

            // During a drag.
            model.beginDrag(itemID: "armchair-1", at: Vec2(x: 3.325, z: 3.425))
            #expect(model.isDragging)
            model.editPiece(at: sofaOverRug)
            #expect(model.pieceSheet == nil && model.piecePicker == nil)
            model.cancelDrag()

            // While a mounted item waits to be placed.
            model.pendingMountedKind = .wallArt
            model.editPiece(at: coffeeTable)
            #expect(model.pieceSheet == nil && model.piecePicker == nil)
        }
    }
#endif
