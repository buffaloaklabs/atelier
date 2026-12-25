#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation
    import Testing

    @testable import AtelierStudioUI

    /// Which layout the room's manifest calls active: the one the window shows, so a room's first layout can be deleted
    /// and a new launch and the phone open the layout last on screen (decisions 1640 and 1641).
    @MainActor
    struct StudioActiveLayoutTests {
        private let house: House

        init() throws {
            house = try smallFixtureHouse()
        }

        private func open(_ variant: String = "good") async -> StudioModel {
            let model = StudioModel(house: house, playbook: nil)
            model.recordsActiveLayout = true
            model.selectRoom("living-rect")
            await model.waitForVariants()
            if variant != "good" { model.selectVariant(variant) }
            return model
        }

        private func manifest(_ room: String = "living-rect") throws -> ProjectManifest {
            try house.store(forRoom: room).manifest()
        }

        /// The room's manifest names its first layout until another is made active, and the store never deletes the
        /// active one.
        @Test func aRoomsFirstLayoutCanBeDeletedOnceAnotherIsShown() async throws {
            let model = await open("no-lamps")
            await model.deleteVariant("good")
            #expect(model.notice == nil)
            #expect(!model.variants.contains { $0.id == "good" })
            #expect(try manifest().activeVariant == "no-lamps")
            #expect(!(try manifest().variants.contains { $0.name == "good" }))
        }

        @Test func leavingARoomRecordsTheLayoutThatWasShown() async throws {
            let model = await open("no-lamps")
            model.selectRoom("bedroom-rect")
            await model.waitForActiveLayoutRecord()
            #expect(try manifest().activeVariant == "no-lamps")
            // A new launch opens on it.
            let next = StudioModel(house: house, playbook: nil)
            next.selectRoom("living-rect")
            #expect(next.activeVariant == "no-lamps")
        }

        @Test func aLayoutOnScreenForAWhileIsRecorded() async throws {
            let model = await open()
            model.activeLayoutDelay = .milliseconds(1)
            model.selectVariant("no-lamps")
            await model.activeLayoutTimer?.value
            await model.waitForActiveLayoutRecord()
            #expect(try manifest().activeVariant == "no-lamps")
        }

        /// Only the layout the clicking ends on is written, and the room's first one shown again is not.
        @Test func clickingThroughTheLayoutsWritesNothing() async throws {
            let model = await open()
            #expect(model.unrecordedLayout == nil)
            for variant in ["no-lamps", "chair-in-door-swing", "walkway-20-inches", "no-lamps"] {
                model.selectVariant(variant)
                #expect(model.activeLayoutRecord == nil)
            }
            #expect(try manifest().activeVariant == "good")
            #expect(model.unrecordedLayout?.variant == "no-lamps")
        }

        /// A launch that is not the owner's own, such as a screenshot of their house, writes nothing in it.
        @Test func aLaunchThatRecordsNothingLeavesTheHouseAlone() async throws {
            let model = StudioModel(house: house, playbook: nil)
            model.activeLayoutDelay = .milliseconds(1)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.selectVariant("no-lamps")
            #expect(model.unrecordedLayout == nil && model.activeLayoutTimer == nil)
            model.recordActiveLayoutBeforeQuitting()
            model.selectRoom("bedroom-rect")
            await model.waitForActiveLayoutRecord()
            #expect(try manifest().activeVariant == "good")
        }

        @Test func onlyTheOwnersOwnLaunchRecords() {
            func records(_ arguments: [String]) -> Bool {
                StudioApp.servicesForLaunch(StudioServices(), arguments: ["app"] + arguments).recordsActiveLayout
            }
            #expect(!StudioServices().recordsActiveLayout)
            #expect(records([]))
            #expect(records(["--house", "/tmp/h", "--room", "living-rect"]))
            #expect(!records(["--house", "/tmp/h", "--room", "living-rect", "--screenshot", "/tmp/a.png"]))
            #expect(!records(["--house", "/tmp/h", "--move", "sofa-1@1,1"]))
            #expect(!records(["--fixture-house", "/tmp/h"]))
        }

        @Test func theImportModeRecordsTheLayoutLeft() async throws {
            let model = await open("no-lamps")
            model.annotateRoom("bedroom-rect")
            await model.waitForActiveLayoutRecord()
            #expect(try manifest().activeVariant == "no-lamps")
        }

        @Test func quittingRecordsTheLayoutShown() async throws {
            let model = await open("no-lamps")
            model.recordActiveLayoutBeforeQuitting()
            #expect(try manifest().activeVariant == "no-lamps")
        }

        @Test func deletingTheLayoutShownIsOffWithTheReason() async throws {
            let model = await open()
            #expect(model.deletionBlock(ofVariant: "good")?.contains("open") == true)
            #expect(model.deletionBlock(ofVariant: "no-lamps") == nil)
        }

        /// Next Room and Previous Room follow the sidebar's order and wrap around (decision 1646).
        @Test func theRoomsAreChosenInTheSidebarsOrder() async throws {
            let model = await open()
            let order = model.rooms.map(\.id)
            #expect(order.count > 1)
            let start = try #require(order.firstIndex(of: "living-rect"))
            for step in 1...order.count {
                model.selectAdjacentRoom(1)
                #expect(model.selectedRoom == order[(start + step) % order.count])
            }
            model.selectAdjacentRoom(-1)
            #expect(model.selectedRoom == order[(start + order.count - 1) % order.count])
            // From the import mode, the room after the one whose details are filled in.
            model.annotateRoom(order[0])
            model.selectAdjacentRoom(1)
            #expect(model.mode == .edit)
            #expect(model.selectedRoom == order[1])
        }
    }
#endif
