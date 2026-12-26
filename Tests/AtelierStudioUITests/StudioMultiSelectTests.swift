#if os(macOS)
    import AtelierCore
    import Foundation
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// Several items selected on the edited plan and moved, nudged and removed together (decisions 620 to 623), in
    /// `living-rect/good` of a fixture house.
    @MainActor
    struct StudioMultiSelectTests {
        private let house: House

        init() throws {
            house = try smallFixtureHouse()
        }

        private func openLivingRect() async throws -> StudioModel {
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            return model
        }

        private func history() throws -> [HistoryEntry] {
            try house.store(forRoom: "living-rect").history()
        }

        private func position(_ id: String, in layout: Layout?) throws -> Vec2 {
            try #require(layout?.item(id)).position
        }

        private func isClose(_ a: Vec2, _ b: Vec2) -> Bool {
            (a - b).length < 1e-6
        }

        @Test func shiftClickAddsAndTakesOut() async throws {
            let model = try await openLivingRect()
            let layout = try #require(model.session?.layout)
            let sofa = try position("sofa-1", in: layout)
            let plant = try position("plant-1", in: layout)
            model.select(at: sofa)
            #expect(model.selectedItemID == "sofa-1")
            model.select(at: plant, extending: true)
            #expect(model.selection.itemIDs == ["sofa-1", "plant-1"])
            // Several selected: no one item for the inspector and the single-item commands.
            #expect(model.selectedItemID == nil)
            model.select(at: Vec2(x: -10, z: -10), extending: true)
            #expect(model.selection.itemIDs == ["sofa-1", "plant-1"])
            model.select(at: sofa, extending: true)
            #expect(model.selection.itemIDs == ["plant-1"])
            #expect(model.selectedItemID == "plant-1")
            // A plain click selects one item; a click on empty floor clears the selection.
            model.select(at: sofa, extending: true)
            model.select(at: sofa)
            #expect(model.selection.itemIDs == ["sofa-1"])
            model.select(at: Vec2(x: -10, z: -10))
            #expect(model.selection.isEmpty)
        }

        /// A drag from empty floor selects what its rectangle overlaps, as it is drawn (decision 1862).
        @Test func aDragFromEmptyFloorSelectsWhatItOverlaps() async throws {
            let model = try await openLivingRect()
            let layout = try #require(model.session?.layout)
            let outside = Vec2(x: -1, z: -1)
            let far = Vec2(x: 30, z: 30)
            model.gestureMoved(outside, from: outside, to: Vec2(x: -0.5, z: -0.5))
            #expect(model.selectionRectangle != nil)
            #expect(model.selection.isEmpty)
            model.gestureMoved(outside, from: outside, to: far)
            #expect(model.selection.itemIDs == layout.items.map(\.id))
            #expect(!model.isDragging)
            // Drawn back, it lets go of what it no longer overlaps; the smallest corner is enough.
            let sofa = try #require(layout.item("sofa-1")).footprint.shape.boundingBox
            model.gestureMoved(outside, from: outside, to: Vec2(x: sofa.min.x + 0.01, z: sofa.min.z + 0.01))
            #expect(model.selection.contains("sofa-1"))
            #expect(model.selection.count < layout.items.count)
            let chosen = model.selection
            #expect(model.gestureEnded() == nil)
            #expect(model.selectionRectangle == nil)
            #expect(model.selection == chosen)
            #expect(model.session?.layout == layout)
        }

        /// Shift or ⌘ adds to the selection, and Escape puts back what was selected.
        @Test func aRectangleAddsWithShiftAndEscapePutsTheSelectionBack() async throws {
            let model = try await openLivingRect()
            let outside = Vec2(x: -1, z: -1)
            model.selection = ItemSelection(["plant-1"])
            model.gestureMoved(outside, from: outside, to: Vec2(x: -0.5, z: -0.5), extending: true)
            #expect(model.selection.itemIDs == ["plant-1"])
            model.gestureMoved(outside, from: outside, to: Vec2(x: 30, z: 30), extending: true)
            #expect(model.selection.itemIDs.first == "plant-1")
            #expect(model.selection.count > 1)
            #expect(model.escapePressed())
            #expect(model.selection.itemIDs == ["plant-1"])
            #expect(model.selectionRectangle == nil)
            // The rest of the canceled gesture selects nothing.
            model.gestureMoved(outside, from: outside, to: Vec2(x: 30, z: 30))
            #expect(model.selection.itemIDs == ["plant-1"])
            #expect(model.gestureEnded() == nil)
            // Without Shift, a new rectangle replaces the selection.
            model.gestureMoved(outside, from: outside, to: Vec2(x: -0.5, z: -0.5))
            #expect(model.selection.isEmpty)
        }

        @Test func aDragFromAnItemStillMovesIt() async throws {
            let model = try await openLivingRect()
            let grab = try position("armchair-1", in: model.session?.layout)
            model.gestureMoved(grab, from: grab, to: grab + Vec2(x: -0.1, z: 0))
            #expect(model.isDragging)
            #expect(model.selectionRectangle == nil)
            _ = model.escapePressed()
        }

        @Test func aDragMovesTheSelectionTogetherAndUndoesInOneStep() async throws {
            let model = try await openLivingRect()
            let before = try #require(model.session?.layout)
            model.selection = ItemSelection(["armchair-1", "side-table-1"])
            let grab = try position("armchair-1", in: before)
            let offset = Vec2(x: -0.1, z: -0.4)
            model.beginDrag(itemID: "armchair-1", at: grab)
            #expect(model.draggedItemIDs == ["armchair-1", "side-table-1"])
            model.drag(to: grab + offset)
            let drag = try #require(model.canvasDrag)
            #expect(drag.itemIDs.isSuperset(of: ["armchair-1", "side-table-1", "table-lamp-1"]))
            #expect(isClose(drag.translation, offset))
            await model.endDrag()
            let after = try #require(model.session?.layout)
            // The lamp rides on the side table.
            for id in ["armchair-1", "side-table-1", "table-lamp-1"] {
                #expect(isClose(try position(id, in: after), try position(id, in: before) + offset))
            }
            #expect(try history().count == 2)
            #expect(model.session?.undoName == "Move 2 items")
            #expect(model.selection.itemIDs == ["armchair-1", "side-table-1"])
            await model.undo()
            #expect(model.session?.layout == before)
        }

        /// A support and its rider both selected: the rider moves once, with its support (decision 626).
        @Test func aSupportAndItsRiderBothSelectedMoveOnce() async throws {
            let model = try await openLivingRect()
            let before = try #require(model.session?.layout)
            model.selection = ItemSelection(["table-lamp-1", "side-table-1"])
            let grab = try position("table-lamp-1", in: before)
            let offset = Vec2(x: -0.3, z: -0.2)
            model.beginDrag(itemID: "table-lamp-1", at: grab)
            #expect(model.draggedItemIDs == ["side-table-1"])
            model.drag(to: grab + offset)
            await model.endDrag()
            let dragged = try #require(model.session?.layout)
            for id in ["side-table-1", "table-lamp-1"] {
                #expect(isClose(try position(id, in: dragged), try position(id, in: before) + offset))
            }
            let step = Vec2(x: Length.metersPerInch, z: 0)
            await model.nudgeSelected(by: step)
            let nudged = try #require(model.session?.layout)
            for id in ["side-table-1", "table-lamp-1"] {
                #expect(isClose(try position(id, in: nudged), try position(id, in: before) + offset + step))
            }
        }

        @Test func grabbingAnUnselectedItemSelectsItAlone() async throws {
            let model = try await openLivingRect()
            model.selection = ItemSelection(["armchair-1", "side-table-1"])
            let sofa = try position("sofa-1", in: model.session?.layout)
            model.beginDrag(itemID: "sofa-1", at: sofa)
            #expect(model.selection.itemIDs == ["sofa-1"])
            #expect(model.draggedItemIDs == ["sofa-1"])
            model.cancelDrag()
            model.selection = ItemSelection(["armchair-1", "side-table-1"])
            model.beginDrag(itemID: "sofa-1", at: sofa, extending: true)
            #expect(model.selection.itemIDs == ["armchair-1", "side-table-1", "sofa-1"])
            #expect(model.draggedItemIDs == ["armchair-1", "side-table-1", "sofa-1"])
            model.cancelDrag()
        }

        @Test func aLockedItemStaysAndDoesNotHoldTheOthersBack() async throws {
            let model = try await openLivingRect()
            model.selectedItemID = "armchair-1"
            await model.setSelectedLocked(true)
            let before = try #require(model.session?.layout)
            model.selection = ItemSelection(["armchair-1", "plant-1"])
            let grab = try position("armchair-1", in: before)
            let offset = Vec2(x: -0.2, z: 0)
            // Grabbing the locked one moves the rest.
            model.beginDrag(itemID: "armchair-1", at: grab)
            #expect(model.draggedItemIDs == ["plant-1"])
            model.drag(to: grab + offset)
            await model.endDrag()
            let after = try #require(model.session?.layout)
            #expect(try position("armchair-1", in: after) == grab)
            #expect(isClose(try position("plant-1", in: after), try position("plant-1", in: before) + offset))
        }

        @Test func aSelectionOfLockedItemsDoesNotDrag() async throws {
            let model = try await openLivingRect()
            for id in ["armchair-1", "plant-1"] {
                model.selectedItemID = id
                await model.setSelectedLocked(true)
            }
            let count = try history().count
            model.selection = ItemSelection(["armchair-1", "plant-1"])
            model.beginDrag(itemID: "plant-1", at: try position("plant-1", in: model.session?.layout))
            #expect(!model.isDragging)
            #expect(model.notice != nil)
            #expect(try history().count == count)
        }

        @Test func aRefusedPositionRefusesTheWholeGroup() async throws {
            let model = try await openLivingRect()
            let before = try #require(model.session?.layout)
            model.selection = ItemSelection(["sofa-1", "plant-1"])
            let grab = try position("sofa-1", in: before)
            model.beginDrag(itemID: "sofa-1", at: grab)
            model.drag(to: grab + Vec2(x: -0.05, z: 0))
            let accepted = try #require(model.displayedLayout)
            // The plant leaves the room long before the sofa does.
            model.drag(to: grab + Vec2(x: 1.5, z: 0))
            #expect(model.displayedLayout == accepted)
            await model.endDrag()
            #expect(model.session?.layout == before)
            #expect(try history().isEmpty)
            #expect(model.notice != nil)
        }

        @Test func escapeCancelsTheWholeDrag() async throws {
            let model = try await openLivingRect()
            let before = try #require(model.session?.layout)
            model.selection = ItemSelection(["sofa-1", "armchair-1"])
            let grab = try position("sofa-1", in: before)
            let gesture = Vec2(x: 10, z: 10)
            #expect(model.gestureMoved(gesture, from: grab, to: grab + Vec2(x: 0, z: -0.1)))
            #expect(model.draggedItemIDs.count == 2)
            #expect(model.escapePressed())
            #expect(!model.isDragging)
            model.gestureMoved(gesture, from: grab, to: grab + Vec2(x: 0, z: -0.2))
            #expect(!model.isDragging)
            #expect(model.gestureEnded() == nil)
            #expect(model.displayedLayout == before)
            #expect(try history().isEmpty)
        }

        @Test func theArrowsNudgeTheGroupAsOneStep() async throws {
            let model = try await openLivingRect()
            let before = try #require(model.session?.layout)
            model.selection = ItemSelection(["sofa-1", "armchair-1"])
            let step = Vec2(x: 0, z: -Length.metersPerInch)
            await model.nudgeSelected(by: step)
            await model.nudgeSelected(by: step)
            let after = try #require(model.session?.layout)
            for id in ["sofa-1", "armchair-1"] {
                #expect(isClose(try position(id, in: after), try position(id, in: before) + step + step))
            }
            #expect(model.session?.undoName == "Move 2 items")
            await model.undo()
            for id in ["sofa-1", "armchair-1"] {
                #expect(isClose(try position(id, in: model.session?.layout), try position(id, in: before) + step))
            }
        }

        @Test func deleteRemovesTheSelectionAsOneStep() async throws {
            let model = try await openLivingRect()
            let before = try #require(model.session?.layout)
            model.selectedItemID = "armchair-1"
            await model.setSelectedLocked(true)
            let locked = try #require(model.session?.layout)
            model.selection = ItemSelection(["side-table-1", "table-lamp-1", "plant-1", "armchair-1"])
            #expect(model.canRemoveSelection)
            await model.removeSelected()
            let after = try #require(model.session?.layout)
            for id in ["side-table-1", "table-lamp-1", "plant-1"] { #expect(after.item(id) == nil) }
            #expect(after.item("armchair-1") != nil)
            #expect(model.session?.undoName == "Remove 2 items")
            #expect(model.selection.itemIDs == ["armchair-1"])
            #expect(model.notice?.message.contains("armchair-1") == true)
            await model.undo()
            #expect(model.session?.layout == locked)
            #expect(locked.items.count == before.items.count)
        }

        /// Decision 1535: one step for the items whose lock changes, one undo, one line per item sharing a time.
        @Test func lockingAndUnlockingTheSelectionIsOneStep() async throws {
            let model = try await openLivingRect()
            await model.apply(.lock(itemID: "plant-1"))
            model.selection = ItemSelection(["armchair-1", "side-table-1", "plant-1"])
            let lines = try history().count
            await model.setSelectedLocked(true)
            let locked = try #require(model.session?.layout)
            for id in ["armchair-1", "side-table-1", "plant-1"] { #expect(locked.item(id)?.locked == true) }
            // What rests on a locked item is not locked with it.
            #expect(locked.item("table-lamp-1")?.locked == false)
            #expect(model.session?.undoName == "Lock 2 items")
            #expect(model.selection.count == 3)
            let added = try history().dropFirst(lines)
            #expect(added.count == 2)
            #expect(Set(added.map(\.timestamp)).count == 1)
            await model.undo()
            #expect(model.session?.layout.item("armchair-1")?.locked == false)
            #expect(model.session?.layout.item("side-table-1")?.locked == false)
            #expect(model.session?.layout.item("plant-1")?.locked == true)
            await model.redo()
            await model.setSelectedLocked(false)
            #expect(model.session?.undoName == "Unlock 3 items")
            #expect(model.session?.layout.items.contains { $0.locked } == false)
        }

        @Test func lockingASelectionAlreadyLockedWritesNothing() async throws {
            let model = try await openLivingRect()
            model.selection = ItemSelection(["armchair-1", "side-table-1"])
            await model.setSelectedLocked(true)
            let lines = try history().count
            let name = model.session?.undoName
            await model.setSelectedLocked(true)
            #expect(try history().count == lines)
            #expect(model.session?.undoName == name)
            #expect(model.notice == nil)
        }

        @Test func singleItemCommandsAreOffForSeveral() async throws {
            let model = try await openLivingRect()
            let before = try #require(model.session?.layout)
            model.selection = ItemSelection(["sofa-1", "armchair-1"])
            await model.rotateSelected(counterclockwise: true)
            await model.rotateSelected(counterclockwise: false, byFineStep: true)
            #expect(!(await model.setSelectedYaw("45")))
            await model.resizeSelected(width: "3′", depth: nil, height: nil)
            #expect(model.session?.layout == before)
            #expect(try history().isEmpty)
        }

        /// Reading the variant again after it changed on disk drops selected items the file no longer holds
        /// (decision 627).
        @Test func readingTheVariantAgainPrunesTheSelection() async throws {
            let model = try await openLivingRect()
            let store = try house.store(forRoom: "living-rect")
            var changed = try store.layout(variant: "good")
            changed.items.removeAll { $0.id == "plant-1" }
            try store.save(layout: changed, variant: "good")
            model.selection = ItemSelection(["sofa-1", "plant-1", "armchair-1"])
            model.reloadActiveVariant()
            #expect(model.session?.layout.item("plant-1") == nil)
            #expect(model.selection.itemIDs == ["sofa-1", "armchair-1"])
        }

        /// Removing several items picks them from the layout as it stands when the commit runs: an item locked by an
        /// edit queued just before is kept (decision 627).
        @Test func aRemovalPicksItsItemsWhenItsCommitRuns() async throws {
            let model = try await openLivingRect()
            model.selection = ItemSelection(["sofa-1", "plant-1"])
            // Runs at once to where it waits for its commit, which has not landed when the removal is asked for.
            let lock = Task.immediate { await model.apply(.lock(itemID: "plant-1")) }
            #expect(model.queuedCommitCount == 1)
            await model.removeSelected()
            await lock.value
            let after = try #require(model.session?.layout)
            #expect(after.item("sofa-1") == nil)
            #expect(after.item("plant-1")?.locked == true)
            #expect(model.selection.itemIDs == ["plant-1"])
            #expect(model.notice?.message.contains("plant-1") == true)
        }

        @Test func anUndoneAddLeavesTheSelection() async throws {
            let model = try await openLivingRect()
            await model.add(.plant)
            let added = try #require(model.selectedItemID)
            model.select(at: try position("sofa-1", in: model.session?.layout), extending: true)
            #expect(model.selection.itemIDs == [added, "sofa-1"])
            await model.undo()
            #expect(model.selection.itemIDs == ["sofa-1"])
        }
    }
#endif
