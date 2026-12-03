#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation
    import Testing

    @testable import AtelierStudioUI

    /// Editing by hand in the window: drags, keys and the inspector's controls, in `living-rect/good` of a fixture
    /// house. The model's edits commit off the main actor and post a notice rather than throwing (decision 255).
    @MainActor
    struct StudioEditingTests {
        private let house: House

        init() throws {
            house = try fixtureHouse()
        }

        private func openLivingRect() async throws -> StudioModel {
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            return model
        }

        private func historyCount() throws -> Int {
            try house.store(forRoom: "living-rect").history().count
        }

        private func isClose(_ a: Vec2, _ b: Vec2) -> Bool {
            (a - b).length < 1e-6
        }

        @Test func aDragMovesTheItemAndCommitsOnce() async throws {
            let model = try await openLivingRect()
            let start = try #require(model.session?.layout.item("armchair-1")).position
            model.beginDrag(itemID: "armchair-1", at: start)
            for step in 1...10 { model.drag(to: start + Vec2(x: 0.01 * Double(step), z: 0)) }
            #expect(model.isDragging)
            #expect(
                isClose(try #require(model.displayedLayout?.item("armchair-1")).position, start + Vec2(x: 0.1, z: 0)))
            #expect(model.session?.layout.item("armchair-1")?.position == start)
            await model.endDrag()
            #expect(!model.isDragging)
            #expect(
                isClose(try #require(model.session?.layout.item("armchair-1")).position, start + Vec2(x: 0.1, z: 0)))
            #expect(try historyCount() == 1)
            #expect(model.lastDelta != nil)
            await model.undo()
            #expect(model.session?.layout.item("armchair-1")?.position == start)
        }

        @Test func releasingARefusedDragRestoresTheItem() async throws {
            let model = try await openLivingRect()
            let before = try #require(model.session?.layout)
            let start = try #require(before.item("sofa-1")).position
            let expected = try #require(
                model.session?.preview(.move(itemID: "sofa-1", position: Vec2(x: -5, z: -5))).refused.first)
            #expect(expected.reason == .outsideRoom)
            model.beginDrag(itemID: "sofa-1", at: start)
            model.drag(to: start + Vec2(x: 0.05, z: 0))
            let accepted = try #require(model.displayedLayout)
            model.drag(to: Vec2(x: -5, z: -5))
            #expect(model.displayedLayout == accepted)
            await model.endDrag()
            #expect(model.session?.layout == before)
            #expect(model.displayedLayout == before)
            #expect(try historyCount() == 0)
            #expect(model.notice?.message == expected.message)
        }

        @Test func aLockedItemDoesNotDrag() async throws {
            let model = try await openLivingRect()
            model.selectedItemID = "armchair-1"
            await model.setSelectedLocked(true)
            let locked = try #require(model.session?.layout)
            #expect(locked.item("armchair-1")?.locked == true)
            let start = try #require(locked.item("armchair-1")).position
            model.beginDrag(itemID: "armchair-1", at: start)
            model.drag(to: start + Vec2(x: 0.2, z: 0))
            await model.endDrag()
            #expect(model.session?.layout == locked)
            #expect(model.notice?.message.contains("locked") == true)
            #expect(try historyCount() == 1)
        }

        @Test func cancelingADragChangesNothing() async throws {
            let model = try await openLivingRect()
            let before = try #require(model.session?.layout)
            let start = try #require(before.item("armchair-1")).position
            model.beginDrag(itemID: "armchair-1", at: start)
            model.drag(to: start + Vec2(x: 0.2, z: 0))
            model.cancelDrag()
            #expect(!model.isDragging)
            #expect(model.displayedLayout == before)
            #expect(try historyCount() == 0)
        }

        @Test func resizeParsesFeetAndInches() async throws {
            let model = try await openLivingRect()
            model.selectedItemID = "sofa-1"
            await model.resizeSelected(width: "6' 6\"", depth: nil, height: nil)
            let sofa = try #require(model.session?.layout.item("sofa-1"))
            #expect(abs(sofa.size.width - 1.9812) < 1e-9)
            await model.resizeSelected(width: "wide", depth: nil, height: nil)
            #expect(model.session?.layout.item("sofa-1") == sofa)
            #expect(model.notice?.message.contains("wide") == true)
        }

        @Test func addPlacesAFloorItemAtTheCenter() async throws {
            let model = try await openLivingRect()
            let centroid = try #require(model.session?.room.room.outlinePolygon.centroid)
            await model.add(.plant)
            let plant = try #require(model.session?.layout.item("plant-2"))
            #expect(isClose(plant.position, centroid))
            #expect(plant.placedBy == .user)
            #expect(model.selectedItemID == "plant-2")
        }

        @Test func clickingSelectsTheTopmostItem() async throws {
            let model = try await openLivingRect()
            let tv = try #require(model.session?.layout.item("tv-1"))
            model.select(at: tv.position)
            #expect(model.selectedItemID == "tv-1")
            model.select(at: Vec2(x: -3, z: -3))
            #expect(model.selectedItemID == nil)
        }

        @Test func rotateRemoveAndNudgeAreOneStepEach() async throws {
            let model = try await openLivingRect()
            model.selectedItemID = "armchair-1"
            let start = try #require(model.session?.layout.item("armchair-1"))
            await model.nudgeSelected(by: Vec2(x: 0, z: -Length.metersPerInch))
            #expect(
                isClose(
                    try #require(model.session?.layout.item("armchair-1")).position,
                    start.position + Vec2(x: 0, z: -Length.metersPerInch)))
            await model.rotateSelected(counterclockwise: true)
            #expect(model.session?.layout.item("armchair-1")?.yawDegrees == 0)
            #expect(model.session?.undoName == "Rotate armchair-1")
            await model.removeSelected()
            #expect(model.session?.layout.item("armchair-1") == nil)
            #expect(model.selectedItemID == nil)
            #expect(try historyCount() == 3)
        }
    }
#endif
