#if os(macOS)
    import AtelierCore
    import Foundation
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// Standing items on built-ins in the window (decisions 1843 to 1846), in the made-up `dining-cabinets/good`.
    @MainActor
    struct StudioBuiltInStandingTests {
        private let house: House

        init() throws {
            house = try fixtureHouse()
        }

        private func openGood() async throws -> StudioModel {
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom("dining-cabinets")
            await model.waitForVariants()
            model.selectVariant("good")
            return model
        }

        private func plant(_ model: StudioModel) throws -> PlacedItem {
            try #require(model.session?.layout.item("plant-1"))
        }

        @Test func aPieceTooTallForTheCabinetAboveSaysByHowMuch() async throws {
            let model = try await openGood()
            let room = try #require(model.session?.room.room)
            let cabinet = try #require(room.fixedFeature("wallCabinet-1"))
            var item = try plant(model)
            item.position = cabinet.footprint.center
            item.elevation = 0.914
            item.mount = .surface
            item.size.height = 0.6
            #expect(
                InspectorText.tooTall(item, in: room)
                    == "0′ 5½″ too tall to fit under wallCabinet-1, whose bottom is 4′ 6″ high.")
            item.size.height = 0.4
            #expect(InspectorText.tooTall(item, in: room) == nil)
        }

        @Test func theMenuListsBuiltInsAfterThePiecesAndStandsTheItem() async throws {
            let model = try await openGood()
            let menu = try #require(model.standingMenu(for: "plant-1"))
            let kinds = menu.choices.map(\.isBuiltIn)
            #expect(kinds == kinds.sorted { !$0 && $1 })
            #expect(menu.choices.contains { $0.supportID == "island-1" && $0.isBuiltIn && $0.refusal == nil })
            #expect(!menu.choices.contains { $0.supportID.hasPrefix("wallCabinet") })
            await model.stand("plant-1", on: "island-1")
            let stood = try #require(model.standingMenu(for: "plant-1"))
            #expect(!stood.isOnFloor && InspectorText.standsOn(stood) == "island-1")
            await model.stand("plant-1", on: nil)
            #expect(try plant(model).mount == .floor)
        }

        @Test func anOptionDragMarksTheCabinetAndADragAlongTheRunStaysUp() async throws {
            let model = try await openGood()
            model.beginDrag(itemID: "plant-1", at: try plant(model).position)
            model.drag(to: Vec2(x: 0.3, z: 2.1), standing: true)
            #expect(model.standingHover?.supportID == "baseCabinet-4")
            #expect(model.standingOutline.count == 4)
            await model.endDrag()
            #expect(try plant(model).elevation == 0.914)
            await model.nudgeSelected(by: Vec2(x: 0, z: -0.6))
            #expect(try plant(model).mount == .surface)
            await model.nudgeSelected(by: Vec2(x: 0.7, z: 0))
            #expect(try plant(model).mount == .floor)
        }

        @Test func aSidebarPieceStandsOnACabinet() async throws {
            let model = try await openGood()
            #expect(model.builtInChoices(forPiece: "paper-shade-lamp").contains("baseCabinet-4"))
            #expect(!model.builtInChoices(forPiece: "paper-shade-lamp").contains("wallCabinet-1"))
            await model.standPiece("paper-shade-lamp", on: "baseCabinet-4")
            let item = try #require(model.session?.layout.items.first { $0.pieceID == "paper-shade-lamp" })
            #expect(item.mount == .surface && item.elevation == 0.914 && item.position == Vec2(x: 0.305, z: 2.1))
        }
    }
#endif
