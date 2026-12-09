#if os(macOS)
    import AtelierCore
    import Foundation
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// A piece dragged from the sidebar onto the plan, or added by Add to Room (decisions 490 to 494).
    @MainActor
    struct StudioPlacePiecesTests {
        private let house: House

        init() throws {
            house = try smallFixtureHouse()
        }

        private func openGood() async throws -> StudioModel {
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.selectVariant("good")
            return model
        }

        @Test func aDropOnOpenFloorAddsTheItemAsOneUndoableStep() async throws {
            let model = try await openGood()
            let original = try #require(model.session?.layout)
            model.beginPieceDrag("reading-lounge-chair")
            await model.dropPiece("reading-lounge-chair", at: Vec2(x: 3.4, z: 1.4))
            await model.waitForQueuedCommits()
            let item = try #require(model.session?.layout.item("armchair-2"))
            #expect(item.pieceID == "reading-lounge-chair" && item.yawDegrees == 270)
            #expect(model.selectedItemID == "armchair-2")
            #expect(model.session?.undoName == "Add armchair-2")
            #expect(model.session?.report.findings.contains { $0.itemIDs.contains("armchair-2") } == true)
            #expect(model.draggedPieceID == nil && model.pieceDropHover == nil)
            await model.waitForPlacements()
            #expect(model.piecePlacements["reading-lounge-chair"]?.contains { $0.itemID == "armchair-2" } == true)
            await model.undo()
            await model.waitForQueuedCommits()
            #expect(model.session?.layout == original)
        }

        @Test func aDropOnAnItemOfTheKindSetsThePiece() async throws {
            let model = try await openGood()
            await model.dropPiece("harbor-sofa", at: Vec2(x: 1.8, z: 4.4))
            await model.waitForQueuedCommits()
            #expect(model.session?.layout.item("sofa-1")?.pieceID == "harbor-sofa")
            #expect(model.session?.layout.items.filter { $0.kind == .sofa }.count == 1)
            #expect(model.session?.undoName == "Choose Piece for sofa-1")
            #expect(model.selectedItemID == "sofa-1")
        }

        @Test func aDropOnALockedItemChangesNothingAndSaysWhy() async throws {
            let model = try await openGood()
            model.selectedItemID = "sofa-1"
            await model.setSelectedLocked(true)
            await model.waitForQueuedCommits()
            let before = try #require(model.session?.layout)
            await model.dropPiece("harbor-sofa", at: Vec2(x: 1.8, z: 4.4))
            await model.waitForQueuedCommits()
            #expect(model.session?.layout == before)
            #expect(model.notice?.message == "sofa-1 is locked. Unlock it in the inspector to put a piece on it.")
        }

        @Test func hoveringShowsTheTargetOrTheFootprintAndLeavingClearsIt() async throws {
            let model = try await openGood()
            model.pieceHovered(at: Vec2(x: 1.8, z: 4.4))
            #expect(model.pieceDropHover == nil)
            model.beginPieceDrag("harbor-sofa")
            model.pieceHovered(at: Vec2(x: 1.8, z: 4.4))
            guard case .target(let itemID, _) = model.pieceDropHover?.preview else {
                Issue.record("\(String(describing: model.pieceDropHover))")
                return
            }
            #expect(itemID == "sofa-1")
            model.pieceHovered(at: Vec2(x: 2, z: 1.6))
            guard case .newItem = model.pieceDropHover?.preview else {
                Issue.record("\(String(describing: model.pieceDropHover))")
                return
            }
            model.pieceHovered(at: nil)
            #expect(model.pieceDropHover == nil)
        }

        @Test func nothingIsPlacedWhileAPieceSheetIsUp() async throws {
            let model = try await openGood()
            #expect(model.canPlacePiece)
            model.openPiece("harbor-sofa")
            #expect(!model.canPlacePiece)
            let before = model.session?.layout
            await model.dropPiece("reading-lounge-chair", at: Vec2(x: 3.4, z: 1.4))
            #expect(model.session?.layout == before)
        }

        @Test func addToRoomPlacesThePieceWhereTheRulesFindRoom() async throws {
            let model = try await openGood()
            await model.addPieceToRoom("reading-lounge-chair")
            await model.waitForQueuedCommits()
            let id = try #require(model.selectedItemID)
            #expect(model.session?.layout.item(id)?.pieceID == "reading-lounge-chair")
            #expect(model.session?.report.isValid == true)
            #expect(model.session?.undoName == "Add \(id)")
            #expect(!model.isFindingRoom)
        }

        @Test func theDragTextNamesOnlyAPiece() {
            #expect(StudioModel.pieceID(fromDragText: "atelier-piece:harbor-sofa") == "harbor-sofa")
            #expect(StudioModel.pieceID(fromDragText: "harbor-sofa") == nil)
            #expect(StudioModel.pieceID(fromDragText: "atelier-piece:Not An ID") == nil)
        }

        @Test func theLaunchOptionsParse() throws {
            let options = try StudioLaunchOptions.parse([
                "app", "--drop-piece", "harbor-sofa@1.8,4.4", "--hover-piece", "reading-lounge-chair@3.4,1.4",
                "--add-to-room", "paper-shade-lamp",
            ])
            #expect(options.dropPiece?.pieceID == "harbor-sofa")
            #expect(options.dropPiece?.position == Vec2(x: 1.8, z: 4.4))
            #expect(options.hoverPiece?.pieceID == "reading-lounge-chair")
            #expect(options.addToRoom == "paper-shade-lamp")
            #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--drop-piece", "Sofa@1,2")) {
                try StudioLaunchOptions.parse(["app", "--drop-piece", "Sofa@1,2"])
            }
        }
    }
#endif
