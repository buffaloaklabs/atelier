#if os(macOS) && canImport(SpatialPreview)
    import AtelierCore
    import Foundation
    import Testing
    import USDKit

    @testable import AtelierUSD

    /// `USDVisionPreview` without a device: only what is decided before anything reaches the network (decision 392).
    struct USDVisionPreviewTests {
        private func preview(room: Room, layout: Layout) -> USDVisionPreview {
            USDVisionPreview(
                room: room, layout: layout, options: USDExportOptions(includeCeiling: true),
                fileAt: URL(fileURLWithPath: "/nonexistent/living-rect.usdz"), name: "living-rect")
        }

        @Test func aRoomThatCannotBeStagedThrowsBeforeAnyConnection() throws {
            var room = try catalog.room("living-rect")
            room.ceilingHeight = -1
            let layout = try catalog.layout(room: "living-rect", variant: "good")
            #expect {
                _ = try preview(room: room, layout: layout).makeStage()
            } throws: { error in
                guard case .notStaged(let reason)? = error as? USDVisionPreviewError else { return false }
                return reason.contains("ceilingHeight")
            }
        }

        @Test func aLayoutThatDoesNotFitTheRoomIsNotStaged() throws {
            let room = try catalog.room("living-rect")
            var layout = try catalog.layout(room: "living-rect", variant: "good")
            layout.roomID = "some-other-room"
            #expect(throws: USDVisionPreviewError.self) {
                _ = try preview(room: room, layout: layout).makeStage()
            }
        }

        @Test func aValidRoomIsStagedWithItsCeiling() throws {
            let room = try catalog.room("living-rect")
            let layout = try catalog.layout(room: "living-rect", variant: "good")
            let stage = try preview(room: room, layout: layout).makeStage()
            #expect(stage.prim(at: USDLayer.Path("/Room/Ceiling")).isValid)
            #expect(stage.prim(at: USDLayer.Path("/Room/Items/sofa_1")).isValid)
            #expect(preview(room: room, layout: layout).state == nil)
        }
    }
#endif
