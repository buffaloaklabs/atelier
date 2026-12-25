#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation
    import Testing

    @testable import AtelierStudioUI

    @MainActor
    struct RoomCommandsTests {
        @Test func theRoomCommandsFollowTheRowsMenu() async throws {
            let model = StudioModel(house: try smallFixtureHouse(), playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            await model.waitForBuiltInsProblems()
            #expect(model.canFindBuiltInsInSelectedRoom == model.canFindBuiltIns(inRoom: "living-rect"))
            // Not from MagicPlan, so its row does not offer the closet either.
            #expect(!model.canAttachSelectedRoom)
        }
    }
#endif
