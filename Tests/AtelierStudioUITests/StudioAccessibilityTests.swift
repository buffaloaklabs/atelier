#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation
    import Testing

    @testable import AtelierStudioUI

    /// The studio without a mouse and with VoiceOver (decisions 1700 to 1702), over `living-rect/good`.
    @MainActor
    struct StudioAccessibilityTests {
        private func openLivingRect() async throws -> StudioModel {
            let model = StudioModel(house: try smallFixtureHouse(), playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            return model
        }

        @Test func theCommandsStepThroughTheItemsAndGiveThePlanTheKeys() async throws {
            let model = try await openLivingRect()
            let ids = try #require(model.session?.layout.items.map(\.id))
            #expect(model.planItems.map(\.id) == ids)
            #expect(model.canStepItems)
            let words = model.selectAdjacentItem(1)
            #expect(model.selectedItemID == ids.first)
            #expect(model.canvasFocusCount == 1)
            #expect(words == model.planItems.first.map { "\($0.name), \($0.place)" })
            model.selectAdjacentItem(-1)
            #expect(model.selectedItemID == ids.last)
            model.selectAdjacentItem(1)
            #expect(model.selectedItemID == ids.first)
            // Off under a sheet, where the plan is not what the keys reach.
            model.showsStyleGallery = true
            #expect(!model.canStepItems)
            #expect(model.selectAdjacentItem(1) == nil)
            #expect(model.selectedItemID == ids.first)
        }

        @Test func anAddedItemTakesTheKeysUnlessWordsAreTyped() async throws {
            let model = try await openLivingRect()
            await model.add(.armchair)
            #expect(model.canvasFocusCount == 1)
            model.isEditingText = true
            await model.add(.armchair)
            #expect(model.canvasFocusCount == 1)
        }

        @Test func thePlanIsNamedForItsRoom() async throws {
            let model = try await openLivingRect()
            #expect(model.selectedRoomName == model.rooms.first { $0.id == "living-rect" }?.name)
            #expect(model.spokenSummary.contains("feet") && !model.spokenSummary.contains("′"))
        }
    }
#endif
