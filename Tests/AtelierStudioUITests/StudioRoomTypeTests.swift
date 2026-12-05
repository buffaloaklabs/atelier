#if os(macOS)
    import AtelierCore
    import Foundation
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// The room's type in the window: the sidebar's words, and a change as one undoable step that every open variant
    /// of the room takes (decision 287).
    @MainActor
    struct StudioRoomTypeTests {
        private let house: House

        init() throws {
            house = try smallFixtureHouse()
        }

        private func openGood() async throws -> StudioModel {
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            return model
        }

        @Test func theSidebarListsEachRoomsType() async throws {
            let model = try await openGood()
            let entry = try #require(model.rooms.first { $0.id == "living-rect" })
            #expect(entry.roomType == .livingRoom)
            #expect(model.rooms.allSatisfy { $0.roomType != nil })
            #expect(model.activeRoomType == .livingRoom)
        }

        @Test func changingTheTypeIsOneUndoableStepThatEveryVariantTakes() async throws {
            let model = try await openGood()
            model.referenceVariant = "no-lamps"
            await model.setRoomType(.unspecified)
            #expect(model.activeRoomType == .unspecified)
            #expect(model.session?.undoName == "Change Room Type")
            #expect(model.openedSession("no-lamps")?.room.room.roomType == .unspecified)
            let entry = try #require(model.rooms.first { $0.id == "living-rect" })
            #expect(entry.roomType == .unspecified)
            #expect(entry.gapCount == 1)
            #expect(try house.store(forRoom: "living-rect").room().roomType == .unspecified)

            // Another variant opened now reads the new type from the file.
            model.selectVariant("walkway-20-inches")
            #expect(model.activeRoomType == .unspecified)
            model.selectVariant("good")

            await model.undo()
            #expect(model.activeRoomType == .livingRoom)
            #expect(model.openedSession("no-lamps")?.room.room.roomType == .livingRoom)
            #expect(model.rooms.first { $0.id == "living-rect" }?.gapCount == 0)
            #expect(try house.store(forRoom: "living-rect").room().roomType == .livingRoom)

            await model.redo()
            #expect(model.activeRoomType == .unspecified)
            #expect(try house.store(forRoom: "living-rect").room().roomType == .unspecified)
        }

        @Test func anotherRoomKeepsItsOwnTypeAfterAChange() async throws {
            let model = try await openGood()
            await model.setRoomType(.homeOffice)
            #expect(model.activeRoomType == .homeOffice)
            model.selectRoom("bedroom-rect")
            await model.waitForVariants()
            #expect(model.activeRoomType == .bedroom)
            #expect(model.rooms.first { $0.id == "bedroom-rect" }?.roomType == .bedroom)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            #expect(model.activeRoomType == .homeOffice)
        }

        @Test func aTypeChangeLeavesTheScoresChangeAlone() async throws {
            let model = try await openGood()
            #expect(model.lastDelta == nil)
            await model.setRoomType(.bedroom)
            #expect(model.lastDelta == nil)
            await model.apply(.move(itemID: "armchair-1", position: Vec2(x: 3.0, z: 2.6)))
            let moved = try #require(model.lastDelta)
            await model.setRoomType(.homeOffice)
            #expect(model.lastDelta == moved)
        }

        /// A change made in one layout is undone from another, newest first, whichever layout made it (decision 291),
        /// and each undo shows the layout that made its change (decision 330).
        @Test func undoInAnyVariantReachesTheRoomsLatestChange() async throws {
            let model = try await openGood()
            await model.setRoomType(.bedroom)
            model.selectVariant("no-lamps")
            #expect(model.session?.undoName == "Change Room Type")
            await model.setRoomType(.homeOffice)
            model.selectVariant("good")
            #expect(model.activeRoomType == .homeOffice)
            await model.undo()
            #expect(model.notice == nil)
            #expect(model.activeVariant == "no-lamps")
            #expect(model.activeRoomType == .bedroom)
            #expect(try house.store(forRoom: "living-rect").room().roomType == .bedroom)
            #expect(model.openedSession("no-lamps")?.room.room.roomType == .bedroom)
            #expect(model.openedSession("no-lamps")?.roomTypeSteps.count == 1)
            await model.undo()
            #expect(model.activeVariant == "good")
            #expect(model.activeRoomType == .livingRoom)
            #expect(model.session?.canUndo == false)
            #expect(model.openedSession("no-lamps")?.canUndo == false)
        }

        /// Undo of a type change made in another layout shows the layout that made it, as a document editor reveals
        /// what it undoes, and its Redo is there (decision 330).
        @Test func undoingATypeChangeMadeInAnotherLayoutShowsThatLayout() async throws {
            let model = try await openGood()
            await model.setRoomType(.bedroom)
            model.selectVariant("no-lamps")
            await model.undo()
            #expect(model.activeVariant == "good")
            #expect(model.activeRoomType == .livingRoom)
            #expect(try house.store(forRoom: "living-rect").room().roomType == .livingRoom)
            #expect(model.session?.redoName == "Change Room Type")
            #expect(model.openedSession("no-lamps")?.canRedo == false)
            #expect(model.notice == nil)
            await model.redo()
            #expect(model.activeVariant == "good")
            #expect(model.activeRoomType == .bedroom)
            #expect(model.openedSession("no-lamps")?.undoName == "Change Room Type")
            await model.undo()
            #expect(model.activeVariant == "good")
            #expect(model.activeRoomType == .livingRoom)
        }

        /// An undo or redo of a change made in the layout shown stays there (decision 330).
        @Test func undoingATypeChangeMadeHereStaysHere() async throws {
            let model = try await openGood()
            model.referenceVariant = "no-lamps"
            await model.setRoomType(.bedroom)
            await model.undo()
            #expect(model.activeVariant == "good")
            #expect(model.session?.canRedo == true)
            await model.redo()
            #expect(model.activeVariant == "good")
            #expect(model.activeRoomType == .bedroom)
        }

        /// An undo that lands after the person has moved to a third layout leaves the view where it is and keeps its
        /// Redo with the layout that undid it; that Redo, later, shows the layout that made the change (decision 330).
        @Test func aRedoOfATypeChangeMadeInAnotherLayoutShowsThatLayout() async throws {
            let model = try await openGood()
            await model.setRoomType(.bedroom)
            model.selectVariant("no-lamps")
            let undo = Task { await model.undo() }
            await Task.yield()
            model.selectVariant("walkway-20-inches")
            await undo.value
            #expect(model.activeVariant == "walkway-20-inches")
            #expect(model.activeRoomType == .livingRoom)
            #expect(model.openedSession("no-lamps")?.canRedo == true)
            #expect(model.openedSession("good")?.canRedo == false)
            model.selectVariant("no-lamps")
            await model.redo()
            #expect(model.activeVariant == "good")
            #expect(model.activeRoomType == .bedroom)
        }

        /// A variant read again from disk keeps the room's type step, taken from another open session of the room
        /// (decision 291).
        @Test func aVariantReadAgainKeepsTheRoomsTypeStep() async throws {
            let model = try await openGood()
            model.referenceVariant = "no-lamps"
            await model.setRoomType(.bedroom)
            model.reloadActiveVariant()
            #expect(model.session?.undoName == "Change Room Type")
            #expect(model.session?.roomTypeSteps.count == 1)
            await model.undo()
            #expect(model.activeRoomType == .livingRoom)
            #expect(try house.store(forRoom: "living-rect").room().roomType == .livingRoom)
        }

        @Test func undoingATypeChangedOnDiskSaysSo() async throws {
            let model = try await openGood()
            await model.setRoomType(.bedroom)
            try house.store(forRoom: "living-rect").setRoomType(.homeOffice, expecting: .bedroom)
            await model.undo()
            #expect(model.notice?.message == EditSession.staleUndoNotice)
            #expect(model.activeRoomType == .homeOffice)
            #expect(try house.store(forRoom: "living-rect").room().roomType == .homeOffice)
            #expect(model.session?.canUndo == false)
        }

        @Test func undoingAndRedoingATypeChangeLeavesTheScoresChangeAlone() async throws {
            let model = try await openGood()
            await model.apply(.move(itemID: "armchair-1", position: Vec2(x: 3.0, z: 2.6)))
            let moved = try #require(model.lastDelta)
            await model.setRoomType(.bedroom)
            await model.undo()
            #expect(model.lastDelta == moved)
            await model.redo()
            #expect(model.lastDelta == moved)
            #expect(model.activeRoomType == .bedroom)
        }

        @Test func theTypeSurvivesReopeningTheHouse() async throws {
            let model = try await openGood()
            await model.setRoomType(.diningRoom)
            let reopened = StudioModel(house: try House.open(at: house.url), playbook: nil)
            reopened.selectRoom("living-rect")
            #expect(reopened.activeRoomType == .diningRoom)
            #expect(reopened.rooms.first { $0.id == "living-rect" }?.roomType == .diningRoom)
        }

        @Test func theTypeIsNotChangedInCompareAllOrDuringADrag() async throws {
            let model = try await openGood()
            #expect(model.canChangeRoomType)
            let start = try #require(model.session?.layout.item("armchair-1")).position
            model.beginDrag(itemID: "armchair-1", at: start)
            #expect(!model.canChangeRoomType)
            await model.setRoomType(.bedroom)
            #expect(model.activeRoomType == .livingRoom)
            model.cancelDrag()
            model.mode = .compareAll
            #expect(!model.canChangeRoomType)
        }

        @Test func aTypeChangedOnDiskBecomesANotice() async throws {
            let model = try await openGood()
            try house.store(forRoom: "living-rect").setRoomType(.bedroom, expecting: .livingRoom)
            await model.setRoomType(.homeOffice)
            #expect(model.notice?.message.contains("changed on disk") == true)
            #expect(model.activeRoomType == .livingRoom)
            #expect(try house.store(forRoom: "living-rect").room().roomType == .bedroom)
        }
    }
#endif
