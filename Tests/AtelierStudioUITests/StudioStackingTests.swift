#if os(macOS)
    import AppKit
    import AtelierCore
    import Foundation
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// Standing items on others in the window (decisions 1830 to 1838), in `living-rect/good`: the plant and the coffee
    /// table at (1.8, 3.2).
    @MainActor
    struct StudioStackingTests {
        private let house: House
        private let table = Vec2(x: 1.8, z: 3.2)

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

        private func plant(_ model: StudioModel) throws -> PlacedItem {
            try #require(model.session?.layout.item("plant-1"))
        }

        @Test func theMenuStandsAnItemAndPutsItBack() async throws {
            let model = try await openGood()
            let menu = try #require(model.standingMenu(for: "plant-1"))
            #expect(menu.isOnFloor && menu.offersFloor && menu.held == nil && menu.supportID == nil)
            #expect(InspectorText.standsOn(menu) == "Floor")
            #expect(menu.choices.contains { $0.supportID == "coffee-table-1" && $0.refusal == nil })
            #expect(!menu.choices.contains { $0.supportID == "sofa-1" })
            await model.stand("plant-1", on: "coffee-table-1")
            #expect(try plant(model).position == table && model.selectedItemID == "plant-1")
            let stood = try #require(model.standingMenu(for: "plant-1"))
            #expect(!stood.isOnFloor && InspectorText.standsOn(stood) == "coffee-table-1")
            #expect(InspectorText.topHeight(try plant(model)) == "\(Length.feetAndInches(1.43)) high")
            #expect(model.session?.undoName == "Stand plant-1 on coffee-table-1")
            await model.stand("plant-1", on: nil)
            #expect(try plant(model).mount == .floor && plant(model).position == table)
            await model.undo()
            #expect(try plant(model).elevation == 0.43)
        }

        @Test func aLampHasNoFloorARugNoMenuAndALockedItemSaysWhy() async throws {
            let model = try await openGood()
            #expect(model.standingMenu(for: "table-lamp-1")?.offersFloor == false)
            #expect(model.standingMenu(for: "rug-1") == nil && model.standingMenu(for: "ceiling-light-1") == nil)
            await model.apply(.lock(itemID: "table-lamp-1"))
            #expect(model.standingMenu(for: "table-lamp-1")?.held?.contains("locked") == true)
            let carrying = try #require(model.standingMenu(for: "side-table-1"))
            #expect(carrying.held?.contains("table-lamp-1") == true && carrying.choices.isEmpty)
        }

        @Test func anOptionDragShowsTheSupportAndStandsTheItemThere() async throws {
            let model = try await openGood()
            let start = try plant(model).position
            model.beginDrag(itemID: "plant-1", at: start)
            let over = table + Vec2(x: 0.2, z: 0.1)
            model.drag(to: over)
            #expect(model.standingHover == nil && model.displayedLayout?.item("plant-1")?.mount == .floor)
            // Option pressed with the pointer still.
            model.setDragStanding(true)
            #expect(model.standingHover?.supportID == "coffee-table-1")
            #expect(model.displayedLayout?.item("plant-1")?.elevation == 0.43)
            model.setDragStanding(false)
            #expect(model.standingHover == nil && model.displayedLayout?.item("plant-1")?.mount == .floor)
            model.setDragStanding(true)
            await model.endDrag()
            #expect(model.standingHover == nil)
            #expect(try plant(model).mount == .surface && (plant(model).position - over).length < 1e-9)
            #expect(model.session?.undoName == "Stand plant-1 on coffee-table-1")
        }

        @Test func anOptionDragOverASofaSaysWhyAndMovesAsUsual() async throws {
            let model = try await openGood()
            let start = try plant(model).position
            model.beginDrag(itemID: "plant-1", at: start)
            model.drag(to: Vec2(x: 1.8, z: 4.4), standing: true)
            #expect(model.standingHover == .init(supportID: nil, message: "Nothing stands on sofa-1."))
            await model.endDrag()
            #expect(try plant(model).mount == .floor)
        }

        @Test func anOptionDragOntoALockedPieceIsRefused() async throws {
            let model = try await openGood()
            await model.apply(.lock(itemID: "coffee-table-1"))
            let before = model.session?.layout
            model.beginDrag(itemID: "plant-1", at: try plant(model).position)
            model.drag(to: table, standing: true)
            #expect(model.standingHover?.supportID == nil)
            #expect(model.standingHover?.message.contains("coffee-table-1 is locked") == true)
            await model.endDrag()
            #expect(model.session?.layout == before)
            #expect(model.notice?.message.contains("coffee-table-1 is locked") == true)
        }

        @Test func aStackedItemDraggedOrNudgedOffComesDown() async throws {
            let model = try await openGood()
            await model.stand("plant-1", on: "coffee-table-1")
            model.beginDrag(itemID: "plant-1", at: table)
            model.drag(to: table + Vec2(x: 0.3, z: 0))
            #expect(model.displayedLayout?.item("plant-1")?.mount == .surface)
            model.drag(to: table + Vec2(x: 0.8, z: 0))
            #expect(model.displayedLayout?.item("plant-1")?.mount == .floor)
            model.drag(to: table + Vec2(x: 0.5, z: 0))
            await model.endDrag()
            #expect(try plant(model).mount == .surface)
            await model.nudgeSelected(by: Vec2(x: 0.05, z: 0))
            #expect(try plant(model).mount == .surface)
            await model.nudgeSelected(by: Vec2(x: 0.1, z: 0))
            #expect(try plant(model).mount == .floor && plant(model).elevation == 0)
        }

        @Test func aPieceDroppedWithOptionOrAddedFromItsMenuStands() async throws {
            let model = try await openGood()
            let lamp = "paper-shade-lamp"
            model.beginPieceDrag(lamp)
            model.pieceHovered(at: table, standing: true)
            guard case .standing(let supportID, _, _) = model.pieceDropHover?.preview else {
                Issue.record("\(String(describing: model.pieceDropHover))")
                return
            }
            #expect(supportID == "coffee-table-1")
            await model.dropPiece(lamp, at: table, standing: true)
            await model.waitForQueuedCommits()
            let dropped = try #require(model.session?.layout.item("table-lamp-2"))
            #expect(dropped.elevation == 0.43 && dropped.pieceID == lamp)
            #expect(model.session?.undoName == "Add table-lamp-2")
            // With Option a lamp over another lamp's table is a second one, never that lamp's piece.
            #expect(model.standingChoices(forPiece: lamp).contains("side-table-1"))
            await model.standPiece(lamp, on: "side-table-1")
            await model.waitForQueuedCommits()
            #expect(model.session?.layout.item("table-lamp-3")?.elevation == 0.6)
            #expect(model.session?.layout.item("table-lamp-1")?.pieceID == nil)
        }

        @Test func onlyOptionStands() {
            #expect(CanvasKeys.stands(.option) && CanvasKeys.stands([.option, .shift]))
            #expect(!CanvasKeys.stands(.command) && !CanvasKeys.stands([]))
        }

        @Test func theLaunchOptionsParse() throws {
            let options = try StudioLaunchOptions.parse([
                "app", "--fixture-house", "/tmp/house", "--room", "living-rect", "--layout", "good", "--stand",
                "plant-1=coffee-table-1", "--stand", "side-table-1=floor",
            ])
            #expect(options.stands.map(\.itemID) == ["plant-1", "side-table-1"])
            #expect(options.stands.map(\.supportID) == ["coffee-table-1", nil])
            #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--stand", "plant-1")) {
                try StudioLaunchOptions.parse(["app", "--stand", "plant-1"])
            }
            #expect(try StudioLaunchOptions.parse(["app", "--drag", "plant-1@1.8,3.2", "--option-key"]).holdsOption)
            #expect(throws: StudioLaunchOptions.ParseError.self) {
                try StudioLaunchOptions.parse(["app", "--option-key"])
            }
        }
    }
#endif
