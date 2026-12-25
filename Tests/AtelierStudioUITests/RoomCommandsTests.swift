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
            // Not from MagicPlan, so its row offers neither. `RoomUpdateModelTests` and `StudioClosetsTests` hold rooms
            // that did come from it, for which both are on.
            #expect(!model.canFindBuiltInsInSelectedRoom && !model.canAttachSelectedRoom)
            model.findBuiltInsInSelectedRoom()
            await model.requestSelectedRoomClosetAttach()
            #expect(model.roomUpdate == nil && model.closetAttachRequest == nil)
        }
    }
#endif
