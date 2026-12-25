#if os(macOS)
    import AtelierCore
    import Foundation
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// Editing by hand in the window: drags, keys and the inspector's controls, in `living-rect/good` of a fixture
    /// house. The model's edits commit off the main actor and post a notice rather than throwing (decision 255).
    @MainActor
    struct StudioEditingTests {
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

        /// Escape mid-drag with the pointer still moving: the gesture's later moves do not grab the item again, and its
        /// release commits nothing (decision 266).
        @Test func escapeCancelsTheRestOfTheGesture() async throws {
            let model = try await openLivingRect()
            let before = try #require(model.session?.layout)
            let start = try #require(before.item("armchair-1")).position
            let gesture = Vec2(x: 100, z: 200)
            #expect(model.gestureMoved(gesture, from: start, to: start + Vec2(x: 0.1, z: 0)))
            #expect(model.isDragging)
            #expect(model.escapePressed())
            #expect(!model.isDragging)
            #expect(!model.gestureMoved(gesture, from: start, to: start + Vec2(x: 0.2, z: 0)))
            #expect(!model.isDragging)
            #expect(model.displayedLayout == before)
            await model.gestureEnded()?.value
            #expect(model.session?.layout == before)
            #expect(model.displayedLayout == before)
            #expect(try historyCount() == 0)
            // The next gesture grabs the item again.
            #expect(model.gestureMoved(Vec2(x: 101, z: 200), from: start, to: start + Vec2(x: 0.1, z: 0)))
            #expect(model.isDragging)
            await model.gestureEnded()?.value
            #expect(try historyCount() == 1)
        }

        /// A press that grabs another item right after a release, before the release's task runs, does not cancel the
        /// released drag: the release is recorded when the gesture ends, and its move commits (decision 297).
        @Test func aGrabRightAfterAReleaseKeepsTheReleasedMove() async throws {
            let model = try await openLivingRect()
            let start = try #require(model.session?.layout.item("armchair-1")).position
            let target = start + Vec2(x: 0.1, z: 0)
            #expect(model.gestureMoved(Vec2(x: 100, z: 200), from: start, to: target))
            let release = model.gestureEnded()
            #expect(!model.isDragging)
            #expect(model.displayedLayout?.item("armchair-1").map { isClose($0.position, target) } == true)
            // The next press lands before the release's task has run.
            let sofa = try #require(model.session?.layout.item("sofa-1")).position
            #expect(model.gestureMoved(Vec2(x: 300, z: 200), from: sofa, to: sofa + Vec2(x: 0, z: 0.05)))
            #expect(model.isDragging)
            model.cancelDrag()
            await release?.value
            #expect(model.session?.layout.item("armchair-1").map { isClose($0.position, target) } == true)
            #expect(try historyCount() == 1)
        }

        /// A layout chosen right after a release, before the release's task runs, does not take the move: the commit
        /// goes to the layout the drag moved in (decision 302).
        @Test func aLayoutChosenRightAfterAReleaseDoesNotTakeItsMove() async throws {
            let model = try await openLivingRect()
            let start = try #require(model.session?.layout.item("armchair-1")).position
            let target = start + Vec2(x: 0.1, z: 0)
            #expect(model.gestureMoved(Vec2(x: 100, z: 200), from: start, to: target))
            let release = model.gestureEnded()
            model.selectAdjacentVariant(1)
            let next = try #require(model.activeVariant)
            #expect(next != "good")
            let nextBefore = try house.store(forRoom: "living-rect").layout(variant: next)
            await release?.value
            #expect(try house.store(forRoom: "living-rect").layout(variant: next) == nextBefore)
            let good = try house.store(forRoom: "living-rect").layout(variant: "good")
            #expect(good.item("armchair-1").map { isClose($0.position, target) } == true)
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

        /// A size typed for one item lands on it after another is selected, and in the layout it was typed in after
        /// another is opened (decision 1644).
        @Test func aSizeLandsOnTheItemAndLayoutItWasTypedFor() async throws {
            let model = try await openLivingRect()
            model.selectedItemID = "armchair-1"
            let chair = try #require(model.session?.layout.item("armchair-1"))
            await model.resize("sofa-1", width: "6' 6\"", depth: nil, height: nil)
            #expect(model.session?.layout.item("sofa-1").map { abs($0.size.width - 1.9812) < 1e-9 } == true)
            #expect(model.session?.layout.item("armchair-1") == chair)

            let typedIn = try #require(model.activeTarget)
            model.selectVariant("no-lamps")
            let other = try #require(model.session?.layout)
            #expect(other.item("sofa-1") != nil)
            await model.resize("sofa-1", width: "6'", depth: nil, height: nil, in: typedIn)
            await model.setYaw("45", forItem: "armchair-1", in: typedIn)
            #expect(model.session?.layout == other)
            let good = try house.store(forRoom: "living-rect").layout(variant: "good")
            #expect(good.item("sofa-1").map { abs($0.size.width - 1.8288) < 1e-9 } == true)
            #expect(good.item("armchair-1")?.yawDegrees == 45)
            #expect(try house.store(forRoom: "living-rect").layout(variant: "no-lamps") == other)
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

        @Test func quickNudgesAllLand() async throws {
            let model = try await openLivingRect()
            model.selectedItemID = "armchair-1"
            let start = try #require(model.session?.layout.item("armchair-1")).position
            let step = Vec2(x: 0, z: -Length.metersPerInch)
            let nudges = (0..<3).map { _ in Task { await model.nudgeSelected(by: step) } }
            for nudge in nudges { await nudge.value }
            let position = try #require(model.session?.layout.item("armchair-1")).position
            #expect(isClose(position, start + step * 3))
            #expect(try historyCount() == 3)
        }

        @Test func twoQuickTurnsTurnTwoSteps() async throws {
            let model = try await openLivingRect()
            model.selectedItemID = "armchair-1"
            #expect(model.session?.layout.item("armchair-1")?.yawDegrees == 270)
            let turns = (0..<2).map { _ in Task { await model.rotateSelected(counterclockwise: true) } }
            for turn in turns { await turn.value }
            #expect(model.session?.layout.item("armchair-1")?.yawDegrees == 90)
        }

        /// Option-R and Option-Shift-R turn by 15° from the item's yaw, one undoable step each, wrapping past 0 and
        /// 360 (decision 1398).
        @Test func aFineTurnStepsFifteenDegreesEitherWay() async throws {
            let model = try await openLivingRect()
            model.selectedItemID = "armchair-1"
            #expect(model.session?.layout.item("armchair-1")?.yawDegrees == 270)
            await model.rotateSelected(counterclockwise: true, byFineStep: true)
            #expect(model.session?.layout.item("armchair-1")?.yawDegrees == 285)
            #expect(model.session?.undoName == "Rotate armchair-1")
            await model.rotateSelected(counterclockwise: false, byFineStep: true)
            await model.rotateSelected(counterclockwise: false, byFineStep: true)
            #expect(model.session?.layout.item("armchair-1")?.yawDegrees == 255)
            #expect(try historyCount() == 3)
            await model.undo()
            #expect(model.session?.layout.item("armchair-1")?.yawDegrees == 270)
        }

        @Test func aFineTurnWrapsPastZero() async throws {
            let model = try await openLivingRect()
            model.selectedItemID = "armchair-1"
            #expect(await model.setSelectedYaw("5"))
            await model.rotateSelected(counterclockwise: false, byFineStep: true)
            #expect(model.session?.layout.item("armchair-1")?.yawDegrees == 350)
            await model.rotateSelected(counterclockwise: true, byFineStep: true)
            await model.rotateSelected(counterclockwise: true, byFineStep: true)
            #expect(model.session?.layout.item("armchair-1")?.yawDegrees == 20)
        }

        /// Quick fine turns each land, from the yaw as it stands when each commit runs.
        @Test func twoQuickFineTurnsTurnThirtyDegrees() async throws {
            let model = try await openLivingRect()
            model.selectedItemID = "armchair-1"
            let turns = (0..<2).map { _ in
                Task { await model.rotateSelected(counterclockwise: true, byFineStep: true) }
            }
            for turn in turns { await turn.value }
            #expect(model.session?.layout.item("armchair-1")?.yawDegrees == 300)
        }

        /// The inspector's typed yaw is normalized and committed as one undoable rotate (decision 1398).
        @Test func aTypedYawIsNormalizedAndUndoable() async throws {
            let model = try await openLivingRect()
            model.selectedItemID = "armchair-1"
            #expect(await model.setSelectedYaw("-15"))
            #expect(model.notice == nil)
            #expect(model.session?.layout.item("armchair-1")?.yawDegrees == 345)
            #expect(model.session?.undoName == "Rotate armchair-1")
            #expect(await model.setSelectedYaw("370°"))
            #expect(model.session?.layout.item("armchair-1")?.yawDegrees == 10)
            #expect(try historyCount() == 2)
            await model.undo()
            #expect(model.session?.layout.item("armchair-1")?.yawDegrees == 345)
            await model.undo()
            #expect(model.session?.layout.item("armchair-1")?.yawDegrees == 270)
        }

        /// Typing the yaw the item already has commits nothing.
        @Test func typingTheSameYawCommitsNothing() async throws {
            let model = try await openLivingRect()
            model.selectedItemID = "armchair-1"
            #expect(await model.setSelectedYaw("270"))
            #expect(await model.setSelectedYaw("-90"))
            #expect(try historyCount() == 0)
        }

        /// Text that is not a number is refused with a notice, and the field is restored from the item.
        @Test func aTypedYawThatIsNotANumberIsRefused() async throws {
            let model = try await openLivingRect()
            model.selectedItemID = "armchair-1"
            let before = try #require(model.session?.layout)
            #expect(!(await model.setSelectedYaw("left")))
            #expect(model.session?.layout == before)
            #expect(model.notice?.message.contains("not a yaw") == true)
            #expect(try historyCount() == 0)
        }

        /// The yaw typed is compared with the item's as a number, not as the text shown: "22.5" over an item at 22.53°
        /// commits 22.5°.
        @Test func aTypedYawIsComparedAsANumber() async throws {
            let model = try await openLivingRect()
            model.selectedItemID = "armchair-1"
            #expect(await model.setSelectedYaw("22.53"))
            #expect(InspectorText.yawField(22.53) == "22.5")
            #expect(await model.setSelectedYaw("22.5"))
            #expect(model.session?.layout.item("armchair-1")?.yawDegrees == 22.5)
            #expect(try historyCount() == 2)
        }

        /// A yaw typed for one item lands on that item though another is selected by the time it is sent, as when the
        /// owner types and then clicks another item.
        @Test func aTypedYawLandsOnTheItemItWasTypedFor() async throws {
            let model = try await openLivingRect()
            model.selectedItemID = "sofa-1"
            #expect(await model.setYaw("300", forItem: "armchair-1"))
            #expect(model.session?.layout.item("armchair-1")?.yawDegrees == 300)
            #expect(model.session?.layout.item("sofa-1")?.yawDegrees == 180)
            #expect(model.selectedItemID == "sofa-1")
        }

        /// Plain R from a free yaw turns to the next square yaw.
        @Test func plainRFromAFreeYawGoesToTheNextSquareYaw() async throws {
            let model = try await openLivingRect()
            model.selectedItemID = "armchair-1"
            await model.rotateSelected(counterclockwise: true, byFineStep: true)
            #expect(model.session?.layout.item("armchair-1")?.yawDegrees == 285)
            await model.rotateSelected(counterclockwise: true)
            #expect(model.session?.layout.item("armchair-1")?.yawDegrees == 0)
            await model.rotateSelected(counterclockwise: false, byFineStep: true)
            await model.rotateSelected(counterclockwise: false)
            #expect(model.session?.layout.item("armchair-1")?.yawDegrees == 270)
        }

        /// Art on a wall faces out from its wall: it takes no fine turn and no typed yaw, and R still turns it as
        /// before.
        @Test func aWallItemTakesNoFineTurnOrTypedYaw() async throws {
            let model = try await openLivingRect()
            await model.beginAdding(.wallArt)
            await model.placePending(at: Vec2(x: 1.8, z: 4.8))
            let id = try #require(model.selectedItemID)
            let before = try #require(model.session?.layout)
            let history = try historyCount()
            await model.rotateSelected(counterclockwise: true, byFineStep: true)
            #expect(model.notice?.message.contains("faces out from its wall") == true)
            model.notice = nil
            #expect(!(await model.setSelectedYaw("15")))
            #expect(model.notice?.message.contains("faces out from its wall") == true)
            #expect(model.session?.layout == before)
            #expect(try historyCount() == history)
            #expect(before.item(id)?.mount == .wall)
        }

        /// A locked item takes neither a fine turn nor a typed yaw.
        @Test func aLockedItemTakesNoFineTurnOrTypedYaw() async throws {
            let model = try await openLivingRect()
            model.selectedItemID = "armchair-1"
            await model.setSelectedLocked(true)
            let locked = try #require(model.session?.layout)
            await model.rotateSelected(counterclockwise: true, byFineStep: true)
            #expect(model.session?.layout == locked)
            #expect(model.notice?.message.contains("locked") == true)
            model.notice = nil
            _ = await model.setSelectedYaw("90")
            #expect(model.session?.layout == locked)
            #expect(model.notice?.message.contains("locked") == true)
            #expect(try historyCount() == 1)
        }

        /// Grabbing the item again before the first drag's commit lands starts from where the first drag left it.
        @Test func aDragBegunBeforeTheLastCommitLandsKeepsBoth() async throws {
            let model = try await openLivingRect()
            let start = try #require(model.session?.layout.item("armchair-1")).position
            let first = start + Vec2(x: 0.1, z: 0)
            model.beginDrag(itemID: "armchair-1", at: start)
            model.drag(to: first)
            // Runs at once to where it waits for its commit.
            let release = Task.immediate { await model.endDrag() }
            #expect(model.queuedCommitCount == 1)
            model.beginDrag(itemID: "armchair-1", at: first)
            #expect(model.isDragging)
            model.drag(to: first + Vec2(x: 0, z: -0.1))
            await model.endDrag()
            await release.value
            let position = try #require(model.session?.layout.item("armchair-1")).position
            #expect(isClose(position, start + Vec2(x: 0.1, z: -0.1)))
            #expect(try historyCount() == 2)
        }

        /// A second drag starts with no live check of its own, and its checks are shown, even when its generations
        /// are lower than the last drag's.
        @Test(.timeLimit(.minutes(1))) func aSecondDragShowsItsOwnChecks() async throws {
            let model = try await openLivingRect()
            let start = try #require(model.session?.layout.item("armchair-1")).position
            model.beginDrag(itemID: "armchair-1", at: start)
            for step in 1...10 { model.drag(to: start + Vec2(x: 0.01 * Double(step), z: 0)) }
            await model.waitForLiveCheck(generation: 10)
            #expect(model.liveCheck?.generation == 10)
            // Runs at once to where it waits for its commit.
            let release = Task.immediate { await model.endDrag() }
            #expect(model.queuedCommitCount == 1)
            let middle = start + Vec2(x: 0.1, z: 0)
            model.beginDrag(itemID: "armchair-1", at: middle)
            #expect(model.liveCheck == nil)
            #expect(model.dragScene == nil || model.dragSceneLayout == model.displayedLayout)
            model.drag(to: middle + Vec2(x: 0, z: -0.05))
            let shown = try #require(model.displayedLayout)
            await model.waitForLiveCheck(generation: try #require(model.drag).generation)
            #expect(model.liveCheck?.layout == shown)
            await model.endDrag()
            await release.value
        }

        /// Released where it breaks a hard rule, the invalid banner stays up from release until the commit lands.
        @Test(.timeLimit(.minutes(1))) func theBannerStaysUpBetweenReleaseAndCommit() async throws {
            let model = try await openLivingRect()
            let start = try #require(model.session?.layout.item("armchair-1")).position
            model.beginDrag(itemID: "armchair-1", at: start)
            model.drag(to: Vec2(x: 3.35, z: 0.75))
            _ = try #require(model.displayedLayout)
            await model.waitForLiveCheck(generation: try #require(model.drag).generation)
            #expect(model.displayedReport?.isValid == false)
            // Runs at once to where it waits for its commit.
            let release = Task.immediate { await model.endDrag() }
            #expect(model.queuedCommitCount == 1)
            #expect(!model.isDragging)
            #expect(model.displayedReport?.isValid == false)
            await release.value
            #expect(model.session?.report.isValid == false)
            #expect(model.displayedReport?.isValid == false)
        }

        /// A rebuild during a drag keeps the plan's frame and bounds, so the plan cannot rescale under the pointer.
        @Test(.timeLimit(.minutes(1))) func aDragKeepsThePlansFrame() async throws {
            let model = try await openLivingRect()
            let before = try #require(model.displayedScene)
            let start = try #require(model.session?.layout.item("armchair-1")).position
            model.beginDrag(itemID: "armchair-1", at: start)
            model.drag(to: Vec2(x: 3.35, z: 0.75))
            await model.waitForDragScene()
            let during = try #require(model.dragScene)
            #expect(during.bounds == before.bounds)
            #expect(during.frame == before.frame)
            model.cancelDrag()
        }

        /// A released before B is grabbed, B released before A lands: A's landing leaves B's drawing and banner up.
        @Test func anEarlierReleaseLandingKeepsTheLaterDrawing() async throws {
            let model = try await openLivingRect()
            let start = try #require(model.session?.layout.item("armchair-1")).position
            let first = start + Vec2(x: 0, z: -0.1)
            model.beginDrag(itemID: "armchair-1", at: start)
            model.drag(to: first)
            // Runs at once to where it waits for its commit.
            let releaseA = Task.immediate { await model.endDrag() }
            #expect(model.queuedCommitCount == 1)
            // B: into the door swing, so its banner is invalid while A's layout is valid.
            let second = Vec2(x: 3.35, z: 0.75)
            model.beginDrag(itemID: "armchair-1", at: first)
            model.drag(to: second)
            let releaseB = Task.immediate { await model.endDrag() }
            #expect(model.queuedCommitCount == 2)
            await releaseA.value
            #expect(model.dragPreview != nil)
            let shown = try #require(model.displayedLayout?.item("armchair-1")).position
            #expect(isClose(shown, second))
            #expect(model.displayedReport?.isValid == false)
            await releaseB.value
            #expect(model.dragPreview == nil)
            #expect(isClose(try #require(model.session?.layout.item("armchair-1")).position, second))
            #expect(model.session?.report.isValid == false)
            #expect(try historyCount() == 2)
        }

        /// A refused release, or Escape, while an earlier release is landing falls back to that release's drawing.
        @Test func aRefusedReleaseFallsBackToTheLandingOne() async throws {
            let model = try await openLivingRect()
            let start = try #require(model.session?.layout.item("armchair-1")).position
            let first = start + Vec2(x: 0, z: -0.1)
            model.beginDrag(itemID: "armchair-1", at: start)
            model.drag(to: first)
            // Runs at once to where it waits for its commit.
            let releaseA = Task.immediate { await model.endDrag() }
            #expect(model.queuedCommitCount == 1)
            model.beginDrag(itemID: "armchair-1", at: first)
            model.drag(to: Vec2(x: -5, z: -5))
            await model.endDrag()
            // A has not landed yet, since a refused release waits for nothing: its move is still drawn.
            #expect(model.session?.layout.item("armchair-1")?.position == start)
            #expect(model.dragPreview != nil)
            #expect(isClose(try #require(model.displayedLayout?.item("armchair-1")).position, first))
            await releaseA.value
            #expect(model.dragPreview == nil)
            #expect(isClose(try #require(model.session?.layout.item("armchair-1")).position, first))
        }

        /// A drag begun while a nudge is still landing moves on from the nudged layout once the nudge lands.
        @Test func aDragBegunDuringANudgeKeepsTheNudge() async throws {
            let model = try await openLivingRect()
            model.selectedItemID = "armchair-1"
            let start = try #require(model.session?.layout.item("armchair-1")).position
            let step = Vec2(x: 0, z: -Length.metersPerInch)
            let offset = Vec2(x: -0.1, z: 0)
            // Runs at once to where it waits for its commit.
            let nudge = Task.immediate { await model.nudgeSelected(by: step) }
            #expect(model.queuedCommitCount == 1)
            model.beginDrag(itemID: "armchair-1", at: start)
            model.drag(to: start + offset)
            await nudge.value
            let shown = try #require(model.displayedLayout?.item("armchair-1")).position
            #expect(isClose(shown, start + step + offset))
            await model.endDrag()
            let landed = try #require(model.session?.layout.item("armchair-1")).position
            #expect(isClose(landed, start + step + offset))
            #expect(try historyCount() == 2)
        }
        /// Holds a made-up release of `armchair-1` to `position` as still landing, with no commit behind it.
        private func holdRelease(of model: StudioModel, to position: Vec2) throws {
            let session = try #require(model.session)
            let layout = try #require(session.preview(.move(itemID: "armchair-1", position: position)).layout)
            let report = RuleCatalog.standard.evaluate(prepared: session.room, layout: layout, mode: .hardOnly)
            let scene = PlanSceneBuilder.build(
                room: session.room.room, layout: layout, report: report, options: StudioModel.planOptions)
            model.pendingReleases.append(
                StudioModel.PendingRelease(
                    token: 999, key: "living-rect/good", operations: [.move(itemID: "armchair-1", position: position)],
                    layout: layout, report: report, scene: scene))
            model.showLatestRelease()
        }

        /// A commit landing mid-drag while an earlier release is still landing redraws the scene from the new base, so
        /// the item the commit moved is not drawn shifted by the drag's offset.
        @Test func aCommitLandingMidDragRedrawsTheBase() async throws {
            let model = try await openLivingRect()
            let start = try #require(model.session?.layout.item("armchair-1")).position
            let first = start + Vec2(x: 0.1, z: 0)
            try holdRelease(of: model, to: first)
            let sofa = try #require(model.session?.layout.item("sofa-1")).position
            let step = Vec2(x: 0, z: -Length.metersPerInch)
            let nudge = Task { await model.apply(.move(itemID: "sofa-1", position: sofa + step)) }
            model.beginDrag(itemID: "armchair-1", at: first)
            model.drag(to: first + Vec2(x: 0, z: -0.05))
            _ = await nudge.value
            #expect(model.canvasDrag?.itemIDs == ["armchair-1"])
            #expect(isClose(try #require(model.dragSceneLayout?.item("sofa-1")).position, sofa + step))
            model.cancelDrag()
            model.pendingReleases.removeAll()
        }

        /// A commit landing mid-drag while a scene rebuild is waiting: the rebase starts the rebuild schedule over, so
        /// a later live check still rebuilds the scene with its hard-failure overlays (decision 266).
        @Test(.timeLimit(.minutes(1))) func aRebaseMidDragKeepsRebuildingTheScene() async throws {
            let model = try await openLivingRect()
            let start = try #require(model.session?.layout.item("armchair-1")).position
            let first = start + Vec2(x: 0.1, z: 0)
            try holdRelease(of: model, to: first)
            let sofa = try #require(model.session?.layout.item("sofa-1")).position
            let step = Vec2(x: 0, z: -Length.metersPerInch)
            let nudge = Task { await model.apply(.move(itemID: "sofa-1", position: sofa + step)) }
            model.beginDrag(itemID: "armchair-1", at: first)
            model.drag(to: first + Vec2(x: 0, z: -0.05))
            // A rebuild is waiting when the commit lands.
            let now = ProcessInfo.processInfo.systemUptime
            model.rebuildSchedule.rebuilt(at: now)
            let decision = model.rebuildSchedule.checkArrived(at: now)
            #expect(decision != .now)
            _ = await nudge.value
            #expect(isClose(try #require(model.dragSceneLayout?.item("sofa-1")).position, sofa + step))
            // Into the door swing, a hard failure.
            model.drag(to: Vec2(x: 3.35, z: 0.75))
            let shown = try #require(model.displayedLayout)
            await model.waitForLiveCheck(generation: try #require(model.drag).generation)
            #expect(model.liveCheck?.layout == shown)
            await model.waitForDragScene(showing: shown)
            #expect(model.dragSceneLayout == shown)
            #expect(model.dragScene?.elements.contains { $0.style == .violation } == true)
            model.cancelDrag()
            model.pendingReleases.removeAll()
        }

        /// A live check of the layout before a commit landed mid-drag, delivered after it, is not shown.
        @Test func aCheckFromBeforeARebaseIsRefused() async throws {
            let model = try await openLivingRect()
            let start = try #require(model.session?.layout.item("armchair-1")).position
            let sofa = try #require(model.session?.layout.item("sofa-1")).position
            let nudge = Task {
                await model.apply(.move(itemID: "sofa-1", position: sofa + Vec2(x: 0, z: -Length.metersPerInch)))
            }
            model.beginDrag(itemID: "armchair-1", at: start)
            model.drag(to: start + Vec2(x: 0.05, z: 0))
            let old = try #require(model.dragPreview)
            let state = try #require(model.drag)
            _ = await nudge.value
            let session = try #require(model.session)
            let hard = RuleCatalog.standard.evaluate(prepared: session.room, layout: old, mode: .hardOnly)
            model.receive(
                LiveChecker.Check(generation: state.generation, layout: old, hard: hard, soft: nil),
                from: state.checker)
            // A check of the new base may already have arrived; the old one never shows.
            #expect(model.liveCheck.map { $0.layout != old } ?? true)
            model.cancelDrag()
        }

        /// Grabbing an item again before its invalid release lands keeps the invalid banner and its marks up.
        @Test func aGrabBeforeAnInvalidReleaseLandsKeepsTheBanner() async throws {
            let model = try await openLivingRect()
            #expect(model.session?.report.isValid == true)
            let swing = Vec2(x: 3.35, z: 0.75)
            try holdRelease(of: model, to: swing)
            #expect(model.displayedReport?.isValid == false)
            model.beginDrag(itemID: "armchair-1", at: swing)
            #expect(model.isDragging)
            #expect(model.displayedReport?.isValid == false)
            #expect(model.dragScene?.elements.contains { $0.style == .violation } == true)
            model.cancelDrag()
            model.pendingReleases.removeAll()
        }

        /// Reading the variant again drops its releases still landing, so their drawing goes with the old session.
        @Test func reloadingDropsTheReleasesStillLanding() async throws {
            let model = try await openLivingRect()
            let start = try #require(model.session?.layout.item("armchair-1")).position
            try holdRelease(of: model, to: start + Vec2(x: 0.1, z: 0))
            #expect(model.dragPreview != nil)
            model.reloadActiveVariant()
            #expect(model.pendingReleases.isEmpty)
            #expect(model.dragPreview == nil)
            #expect(model.displayedLayout?.item("armchair-1")?.position == start)
        }

        // MARK: Adding mounted items (decision 314)

        @Test func addingALampWaitsForAClick() async throws {
            let model = try await openLivingRect()
            let original = try #require(model.session?.layout)
            await model.beginAdding(.tableLamp)
            #expect(model.pendingMountedKind == .tableLamp)
            #expect(model.session?.layout == original)
            await model.placePending(at: Vec2(x: 1.4, z: 3.2))
            await model.waitForQueuedCommits()
            #expect(model.selectedItemID == "table-lamp-2")
            #expect(model.session?.undoName == "Add table-lamp-2")
            #expect(model.pendingMountedKind == nil)
            await model.undo()
            await model.waitForQueuedCommits()
            #expect(model.session?.layout == original)
        }

        @Test func aRefusedPlacementKeepsWaiting() async throws {
            let model = try await openLivingRect()
            await model.beginAdding(.tableLamp)
            await model.placePending(at: Vec2(x: 2.0, z: 2.3))
            #expect(
                model.notice?.message == "Click on a table, shelf, counter or other piece to stand the table lamp on.")
            #expect(model.pendingMountedKind == .tableLamp)
            model.cancelAdding()
            #expect(model.pendingMountedKind == nil)
        }

        @Test func enteringCompareAllCancelsAdding() async throws {
            let model = try await openLivingRect()
            await model.beginAdding(.wallArt)
            await model.enterCompareAll()
            #expect(model.pendingMountedKind == nil)
            model.leaveCompareAll()
            await model.beginAdding(.mirror)
            #expect(model.escapePressed())
            #expect(model.pendingMountedKind == nil)
        }

        @Test func addingAFloorKindIsImmediate() async throws {
            let model = try await openLivingRect()
            await model.beginAdding(.plant)
            await model.waitForQueuedCommits()
            #expect(model.pendingMountedKind == nil)
            #expect(model.selectedItemID == "plant-2")
            #expect(model.session?.layout.item("plant-2") != nil)
        }

        // MARK: Edits beside a room's answer (decision 1563)

        /// Writes a higher ceiling to the room as an answer does, and returns the room as stored.
        private func writeAnswer() throws -> PreparedRoom {
            let store = try house.store(forRoom: "living-rect")
            let room = try store.room()
            let answer = RoomAnswer.ceilingHeight(room.ceilingHeight + 0.1)
            try store.replaceRoom(
                with: try room.answering(answer), expecting: room,
                recording: HistoryEntry(timestamp: Date(), variant: "good", roomAnswer: answer, actor: .user))
            return try PreparedRoom(try store.room())
        }

        /// An edit asked for as a room's answer lands, before or after it, stays on screen, on disk and on the undo
        /// stack, and the next edit is accepted.
        @Test(arguments: [true, false])
        func anEditWhileARoomAnswerLandsIsKept(editFirst: Bool) async throws {
            let model = try await openLivingRect()
            model.selectVariant("good")
            let start = try #require(model.session?.layout.item("armchair-1")).position
            let answered = try writeAnswer()
            let moved = start + Vec2(x: 0.1, z: 0)
            @MainActor func edit() async { await model.apply(.move(itemID: "armchair-1", position: moved)) }
            @MainActor func answer() async { await model.roomChanged(to: answered, slug: "living-rect") }
            let first = Task.immediate { if editFirst { await edit() } else { await answer() } }
            let second = Task.immediate { if editFirst { await answer() } else { await edit() } }
            await first.value
            await second.value
            let store = try house.store(forRoom: "living-rect")
            #expect(model.session?.layout.item("armchair-1")?.position == moved)
            #expect(model.session?.layout == (try store.layout(variant: "good")))
            #expect(model.session?.room.room == answered.room)
            #expect(model.session?.canUndo == true)
            await model.apply(.move(itemID: "armchair-1", position: start + Vec2(x: 0.15, z: 0)))
            #expect(model.notice == nil)
            #expect(model.session?.layout == (try store.layout(variant: "good")))
            #expect(try historyCount() == 3)
        }

        /// A change of the room's type that lands after the answer's room was read is not taken back by it.
        @Test func aRoomTypeChangedWhileAnAnswerLandsIsKept() async throws {
            let model = try await openLivingRect()
            let answered = try writeAnswer()
            let other: RoomType = answered.room.roomType == .bedroom ? .homeOffice : .bedroom
            await model.commit { session throws(EditSessionError) in
                _ = try session.setRoomType(other)
                return nil
            }
            await model.roomChanged(to: answered, slug: "living-rect")
            #expect(model.session?.room.room.roomType == other)
            #expect(model.openRoom?.room.room.roomType == other)
            #expect(model.session?.room.room.ceilingHeight == answered.room.ceilingHeight)
        }
    }
#endif
