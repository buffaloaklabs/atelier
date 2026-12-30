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
            #expect(model.openedSession("no-lamps")?.roomSteps.count == 1)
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

        /// Two quick presses of ⌘Z over two type changes made in `good`: the first shows `good` before the second is
        /// asked for, so the second undoes there, and both redos stay reachable in `good`, newest first. Queued behind
        /// another commit, the presses are planned at their turn, with the same outcome (decision 330).
        @Test(arguments: [false, true])
        func twoQuickUndosOfTwoTypeChangesBothRedoInTheirLayout(queuedBehindACommit: Bool) async throws {
            let model = try await openGood()
            await model.setRoomType(.bedroom)
            await model.setRoomType(.homeOffice)
            model.selectVariant("no-lamps")
            // A redo with nothing to redo still queues a commit, so the presses after it wait their turn.
            let ahead = queuedBehindACommit ? model.requestRedo() : nil
            let first = model.requestUndo()
            let second = model.requestUndo()
            await ahead?.value
            await first.value
            await second.value
            #expect(model.activeVariant == "good")
            #expect(model.activeRoomType == .livingRoom)
            #expect(try house.store(forRoom: "living-rect").room().roomType == .livingRoom)
            #expect(model.openedSession("no-lamps")?.canRedo == false)
            #expect(model.notice == nil)
            await model.redo()
            #expect(model.activeRoomType == .bedroom)
            await model.redo()
            #expect(model.activeVariant == "good")
            #expect(model.activeRoomType == .homeOffice)
            #expect(model.notice == nil)
        }

        /// The review's I1: two quick presses in `no-lamps`, whose undo holds a move of its own under a type change
        /// made in `good`, never undo the move off screen: the second press acts on `good`, now shown (decision 330).
        @Test func aSecondQuickUndoNeverUndoesTheLayoutLeftBehind() async throws {
            let model = try await openGood()
            model.selectVariant("no-lamps")
            await model.apply(.move(itemID: "armchair-1", position: Vec2(x: 3.0, z: 2.6)))
            let moved = try #require(model.session?.layout)
            model.selectVariant("good")
            await model.setRoomType(.bedroom)
            model.selectVariant("no-lamps")
            let first = model.requestUndo()
            let second = model.requestUndo()
            await first.value
            await second.value
            #expect(model.activeVariant == "good")
            #expect(model.activeRoomType == .livingRoom)
            #expect(model.openedSession("no-lamps")?.layout == moved)
            #expect(model.openedSession("no-lamps")?.undoName != nil)
            #expect(model.openedSession("no-lamps")?.canRedo == false)
        }

        /// R1: an undo waiting its turn, with an edit of the layout shown asked for after it, leaves the view there, so
        /// the edit lands in view (decision 1537).
        @Test func anEditAskedForAfterAWaitingUndoLandsInView() async throws {
            let model = try await openGood()
            await model.setRoomType(.bedroom)
            model.selectVariant("no-lamps")
            let ahead = model.requestRedo()
            let undo = model.requestUndo()
            let edit = Task.immediate {
                await model.apply(.move(itemID: "armchair-1", position: Vec2(x: 3.0, z: 2.6)))
            }
            await ahead.value
            await undo.value
            _ = await edit.value
            #expect(model.activeVariant == "no-lamps")
            #expect(model.activeRoomType == .livingRoom)
            #expect(model.session?.layout.item("armchair-1")?.position == Vec2(x: 3.0, z: 2.6))
            #expect(model.session?.undoName == "Move armchair-1")
            // The edit it was kept for does not clear the notice, which alone says what the undo did.
            #expect(model.notice?.message.contains("“good”") == true)
            await model.apply(.move(itemID: "armchair-1", position: Vec2(x: 3.0, z: 2.7)))
            #expect(model.notice == nil)
        }

        /// R2: two undos asked for in one layout both undo there, whatever layout is chosen before their turn
        /// (decision 1537).
        @Test func twoWaitingUndosStayInTheLayoutTheyWereAskedForIn() async throws {
            let model = try await openGood()
            let good = try #require(model.session?.layout)
            await model.apply(.move(itemID: "armchair-1", position: Vec2(x: 3.0, z: 2.6)))
            let movedInGood = try #require(model.session?.layout)
            model.selectVariant("no-lamps")
            let start = try #require(model.session?.layout)
            await model.apply(.move(itemID: "armchair-1", position: Vec2(x: 3.0, z: 2.6)))
            await model.apply(.move(itemID: "armchair-1", position: Vec2(x: 3.0, z: 2.7)))
            let ahead = model.requestRedo()
            let first = model.requestUndo()
            let second = model.requestUndo()
            model.selectVariant("good")
            await ahead.value
            await first.value
            await second.value
            #expect(model.openedSession("no-lamps")?.layout.items == start.items)
            #expect(model.session?.layout == movedInGood)
            #expect(movedInGood != good)
        }

        /// An undo asked for after another layout was chosen is that layout's, though an earlier one still waits.
        @Test func anUndoAskedForInALayoutChosenMeanwhileIsThatLayouts() async throws {
            let model = try await openGood()
            let good = try #require(model.session?.layout)
            await model.apply(.move(itemID: "armchair-1", position: Vec2(x: 3.0, z: 2.6)))
            model.selectVariant("no-lamps")
            let start = try #require(model.session?.layout)
            await model.apply(.move(itemID: "armchair-1", position: Vec2(x: 3.0, z: 2.6)))
            let ahead = model.requestRedo()
            let first = model.requestUndo()
            model.selectVariant("good")
            let second = model.requestUndo()
            await ahead.value
            await first.value
            await second.value
            #expect(model.openedSession("no-lamps")?.layout.items == start.items)
            #expect(model.session?.layout.items == good.items)
        }

        /// R3: Open Again reads the layout whose edit failed, not the one an undo showed in its place (decision 1537).
        @Test func openAgainReadsTheLayoutWhoseEditFailed() async throws {
            let model = try await openGood()
            model.selectVariant("no-lamps")
            let target = try #require(model.activeTarget)
            let store = try house.store(forRoom: "living-rect")
            var changed = try store.layout(variant: "no-lamps")
            changed.items.removeAll { $0.id == "plant-1" }
            try store.save(layout: changed, variant: "no-lamps")
            // As an undo of a step made in `good` that shows `good` and then fails to save `no-lamps` ends.
            let session = try #require(model.session)
            model.selectVariant("good")
            model.finish(
                .failure(.changedOnDisk(variant: "no-lamps")), before: session, after: session, target: target)
            let notice = try #require(model.notice)
            #expect(notice.reloads == target)
            #expect(model.activeVariant == "good")
            model.openAgain(notice)
            #expect(model.activeVariant == "no-lamps")
            #expect(model.session?.layout.item("plant-1") == nil)
            #expect(model.notice == nil)
        }

        /// The review's I2: during a drag the view stays where it is, the undo lands, and a notice names the layout that
        /// made the change; its redo stays here, and Redo, once the drag is over, shows that layout (decision 330).
        @Test func anUndoDuringADragKeepsTheViewAndNamesTheLayout() async throws {
            let model = try await openGood()
            await model.setRoomType(.bedroom)
            model.selectVariant("no-lamps")
            let start = try #require(model.session?.layout.item("armchair-1")).position
            model.beginDrag(itemID: "armchair-1", at: start)
            model.drag(to: start + Vec2(x: 0.05, z: 0))
            await model.undo()
            #expect(model.activeVariant == "no-lamps")
            #expect(model.isDragging)
            #expect(model.activeRoomType == .livingRoom)
            #expect(model.notice?.message.contains("“good”") == true)
            #expect(model.notice?.message.contains("Living room") == true)
            #expect(model.session?.redoName == "Change Room Type")
            #expect(model.openedSession("good")?.canRedo == false)
            model.cancelDrag()
            await model.redo()
            #expect(model.activeVariant == "good")
            #expect(model.activeRoomType == .bedroom)
        }

        /// The review's M2: when the layout that made the change has been deleted, the undo stays where it is, with its
        /// redo (decision 330).
        @Test func anUndoOfAChangeFromADeletedLayoutStaysWhereItIs() async throws {
            let model = try await openGood()
            // `good` is the project's active layout, which the store keeps, so the change is made in another.
            model.selectVariant("walkway-20-inches")
            await model.setRoomType(.bedroom)
            model.selectVariant("no-lamps")
            model.roomTrash = try temporaryTrash()
            await model.deleteVariant("walkway-20-inches")
            #expect(model.notice?.undoes != nil)
            #expect(model.openedSession("walkway-20-inches") == nil)
            await model.undo()
            #expect(model.activeVariant == "no-lamps")
            #expect(model.activeRoomType == .livingRoom)
            #expect(model.session?.redoName == "Change Room Type")
            await model.redo()
            #expect(model.activeVariant == "no-lamps")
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
            #expect(model.session?.roomSteps.count == 1)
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
