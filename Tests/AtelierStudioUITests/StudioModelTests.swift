#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation
    import Testing

    @testable import AtelierStudioUI

    @MainActor
    struct StudioModelTests {
        private func openLivingRect() async throws -> StudioModel {
            let model = StudioModel(house: try fixtureHouse(), playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            return model
        }

        @Test func opensTheHouseAndARoom() async throws {
            let model = StudioModel(house: try fixtureHouse(), playbook: nil)
            #expect(model.rooms.map(\.id) == fixtureCatalog.rooms())
            #expect(model.rooms.allSatisfy { $0.problem == nil })
            model.selectRoom("living-rect")
            await model.waitForVariants()
            #expect(model.selectedRoom == "living-rect")
            #expect(model.activeVariant == "good")
            #expect(model.variants.map(\.id).sorted() == fixtureCatalog.layouts(forRoom: "living-rect").sorted())
            #expect(model.variants.first { $0.id == "walkway-20-inches" }?.isValid == false)
            #expect(model.variants.first { $0.id == "good" }?.isValid == true)
            #expect(model.session?.layout == (try fixtureCatalog.layout(room: "living-rect", variant: "good")))
            #expect(model.mode == .edit)
            #expect(model.notice == nil)
        }

        /// The canvas and the reference pane fit one region: the room's own drawing, grown for the layouts' items and
        /// hard failures, measured again only when a layout shown changes (decisions 298 and 303).
        @Test func theCanvasFitsTheRoomsDrawingAndTheLayoutsShown() async throws {
            let model = try await openLivingRect()
            let edited = try #require(model.planScene(for: "good"))
            let region = try #require(model.canvasRegion)
            // Smaller than the canvas: the empty band above the plan, where the title would go, is left out.
            #expect(
                (region.maxX - region.minX) * (region.maxY - region.minY) < edited.bounds.width * edited.bounds.height)
            let floor = try #require(PlanPainter(scene: edited, detail: .full, theme: .light, drag: nil).floorBounds)
            #expect(region.contains(floor))
            #expect(model.canvasRegion == region)
            model.referenceVariant = "walkway-20-inches"
            let both = try #require(model.canvasRegion)
            #expect(both.contains(region))
            let reference = try #require(model.planScene(for: "walkway-20-inches"))
            for box in StudioModelTests.failureBoxes(reference) { #expect(both.contains(box), "\(box)") }
        }

        /// Every tag of the reference layout lies inside the fitted region (decisions 303 and 411).
        @Test func theCanvasRegionHoldsEveryTag() async throws {
            let model = try await openLivingRect()
            model.referenceVariant = "chair-in-door-swing"
            let scene = try #require(model.planScene(for: "chair-in-door-swing"))
            let region = try #require(model.canvasRegion)
            let tags = scene.elements.filter { [.violationTag, .softViolationTag].contains($0.style) }
            #expect(!tags.isEmpty)
            for tag in tags {
                let alone = PlanScene(bounds: scene.bounds, elements: [tag], look: scene.look)
                let box = try #require(alone.contentBounds())
                #expect(region.contains(box), "\(tag)")
            }
        }

        @Test func theImportCanvasIsBlueprint() {
            #expect(StudioModel.annotationPlanOptions.look == .blueprint)
            #expect(StudioModel.planOptions.look == .blueprint)
            #expect(StudioModel.compareOptions.look == .blueprint)
            #expect(StudioModel.thumbnailOptions.look == .blueprint)
        }

        /// The boxes of a scene's hard failures: their shapes and their tags.
        static func failureBoxes(_ scene: PlanScene) -> [PlanScene.Rect] {
            let others = Set(PlanScene.StyleClass.allCases).subtracting([.violation, .violationTag])
            var boxes = scene.contentBounds(leavingOut: others).map { [$0] } ?? []
            for element in scene.elements where element.style == .violation {
                if case .text(let lines, let position, let anchor, let size, _) = element.shape {
                    boxes.append(PlanScene.textBox(lines: lines, at: position, anchor: anchor, fontSize: size))
                }
            }
            return boxes
        }

        /// An item standing outside the room fails `containment`, and the region holds it and its tag, so the red
        /// marking is never cut off at the pane's edge (decision 303).
        @Test func theRegionHoldsAFailureOutsideTheRoom() async throws {
            let model = StudioModel(house: try fixtureHouse(), playbook: nil)
            model.selectRoom("living-l-shaped")
            await model.waitForVariants()
            model.selectVariant("armchair-in-notch")
            let scene = try #require(model.planScene(for: "armchair-in-notch"))
            let region = try #require(model.canvasRegion)
            let boxes = StudioModelTests.failureBoxes(scene)
            #expect(!boxes.isEmpty)
            for box in boxes { #expect(region.contains(box), "\(box) outside \(region)") }
        }

        /// A room changed on disk and opened again is measured again, not read from the region of the room it was.
        @Test func aRoomChangedOnDiskAndOpenedAgainGetsItsNewRegion() async throws {
            let house = try fixtureHouse()
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            let before = try #require(model.canvasRegion)
            // Move the room's right wall 1 m out.
            let store = try house.store(forRoom: "living-rect")
            var room = try store.room()
            let right = room.outline.map(\.x).max() ?? 0
            func moved(_ point: Vec2) -> Vec2 { point.x == right ? Vec2(x: point.x + 1, z: point.z) : point }
            room.outline = room.outline.map(moved)
            for index in room.walls.indices {
                room.walls[index].start = moved(room.walls[index].start)
                room.walls[index].end = moved(room.walls[index].end)
            }
            try ContractCoding.encoder.encode(room).write(to: store.url.appending(path: "room.json"))
            model.selectRoom("bedroom-rect")
            await model.waitForVariants()
            model.selectRoom("living-rect")
            await model.waitForVariants()
            let after = try #require(model.canvasRegion)
            #expect(after.maxX - after.minX > before.maxX - before.minX + 30)
        }

        @Test func theSidebarCollapsesAndExpands() async throws {
            let model = StudioModel(house: try fixtureHouse(), playbook: nil)
            #expect(model.showsSidebar)
            model.toggleSidebar()
            #expect(!model.showsSidebar)
            model.toggleSidebar()
            #expect(model.showsSidebar)
        }

        @Test func nextAndPreviousLayoutWrapAround() async throws {
            let model = try await openLivingRect()
            let names = model.variants.map(\.id)
            #expect(names.count > 2)
            model.selectVariant(names[0])
            model.selectAdjacentVariant(1)
            #expect(model.activeVariant == names[1])
            model.selectAdjacentVariant(-1)
            #expect(model.activeVariant == names[0])
            model.selectAdjacentVariant(-1)
            #expect(model.activeVariant == names.last)
            model.selectAdjacentVariant(1)
            #expect(model.activeVariant == names[0])
        }

        /// Compare All chooses what it shows from its own table, so Next and Previous Layout do nothing there.
        @Test func nextLayoutDoesNothingInCompareAll() async throws {
            let model = try await openLivingRect()
            let active = model.activeVariant
            model.mode = .compareAll
            model.selectAdjacentVariant(1)
            #expect(model.activeVariant == active)
        }

        @Test func variantScoresAreTheCatalogsOwn() async throws {
            let model = try await openLivingRect()
            let room = try PreparedRoom(try fixtureCatalog.room("living-rect"))
            let layout = try fixtureCatalog.layout(room: "living-rect", variant: "no-lamps")
            let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: .scores)
            let entry = try #require(model.variants.first { $0.id == "no-lamps" })
            #expect(entry.softScore == report.softScore)
            #expect(entry.isValid == report.isValid)
        }

        @Test func eachVariantKeepsItsOwnUndo() async throws {
            let model = try await openLivingRect()
            let outcome = await model.apply(.move(itemID: "armchair-1", position: Vec2(x: 3.0, z: 2.6)))
            guard case .applied = outcome else {
                Issue.record("expected the move to apply, got \(String(describing: outcome))")
                return
            }
            #expect(model.lastDelta != nil)
            model.selectVariant("no-lamps")
            #expect(model.activeVariant == "no-lamps")
            #expect(model.session?.variant == "no-lamps")
            #expect(model.session?.canUndo == false)
            model.selectVariant("good")
            #expect(model.session?.canUndo == true)
            await model.undo()
            #expect(model.session?.layout == (try fixtureCatalog.layout(room: "living-rect", variant: "good")))
            #expect(model.session?.canRedo == true)
            await model.redo()
            #expect(model.session?.layout.items.first { $0.id == "armchair-1" }?.position == Vec2(x: 3.0, z: 2.6))
        }

        @Test func anotherRoomKeepsTheFirstRoomsSessions() async throws {
            let model = try await openLivingRect()
            await model.apply(.move(itemID: "armchair-1", position: Vec2(x: 3.0, z: 2.6)))
            model.selectRoom("living-narrow")
            await model.waitForVariants()
            #expect(model.session?.canUndo == false)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            #expect(model.activeVariant == "good")
            #expect(model.session?.canUndo == true)
        }

        /// A commit that finishes after another room is selected keeps its session, but sets no delta and no badge
        /// in the room now shown, even though that room has a variant of the same name.
        @Test func aCommitFinishingAfterARoomChangeLeavesTheNewRoomAlone() async throws {
            let model = try await openLivingRect()
            // Runs at once to where it waits for its commit, so it has taken `living-rect/good` as its variant and has
            // not landed when the room changes.
            let edit = Task.immediate {
                await model.apply(.move(itemID: "armchair-1", position: Vec2(x: 3.0, z: 2.6)))
            }
            #expect(model.queuedCommitCount == 1)
            model.selectRoom("living-narrow")
            let outcome = await edit.value
            guard case .applied = outcome else {
                Issue.record("expected the move to apply, got \(String(describing: outcome))")
                return
            }
            await model.waitForVariants()
            #expect(model.lastDelta == nil)
            let room = try PreparedRoom(try fixtureCatalog.room("living-narrow"))
            let layout = try fixtureCatalog.layout(room: "living-narrow", variant: "good")
            let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: .scores)
            let entry = try #require(model.variants.first { $0.id == "good" })
            #expect(entry.softScore == report.softScore)
            #expect(entry.isValid == report.isValid)
            // The edit is kept in its own variant's session.
            model.selectRoom("living-rect")
            #expect(model.session?.canUndo == true)
            #expect(model.session?.layout.items.first { $0.id == "armchair-1" }?.position == Vec2(x: 3.0, z: 2.6))
        }

        /// Commits run one at a time in the order they were called, so two edits started together and an undo leave
        /// one edit applied and one step to undo.
        @Test func concurrentEditsAndAnUndoCommitInOrder() async throws {
            let model = try await openLivingRect()
            let first = Vec2(x: 3.0, z: 2.6)
            let second = Vec2(x: 3.1, z: 2.5)
            async let a = model.apply(.move(itemID: "armchair-1", position: first))
            async let b = model.apply(.move(itemID: "armchair-1", position: second))
            let outcomes = await (a, b)
            for outcome in [outcomes.0, outcomes.1] {
                guard case .applied = outcome else {
                    Issue.record("expected both moves to apply, got \(String(describing: outcome))")
                    return
                }
            }
            await model.undo()
            let position = try #require(model.session?.layout.items.first { $0.id == "armchair-1" }?.position)
            #expect(position == first || position == second)
            #expect(model.session?.canUndo == true)
            #expect(model.session?.canRedo == true)
            await model.undo()
            #expect(model.session?.layout == (try fixtureCatalog.layout(room: "living-rect", variant: "good")))
            #expect(model.session?.canUndo == false)
        }

        @Test func aRefusedEditPostsANotice() async throws {
            let model = try await openLivingRect()
            let before = model.session?.layout
            let outcome = await model.apply(.move(itemID: "sofa-1", position: Vec2(x: -5, z: -5)))
            guard case .refused = outcome else {
                Issue.record("expected a refusal, got \(String(describing: outcome))")
                return
            }
            #expect(model.session?.layout == before)
            #expect(model.notice?.offersReload == false)
            #expect(model.notice?.message.isEmpty == false)
        }

        @Test func aChangeOnDiskOffersAReload() async throws {
            let house = try fixtureHouse()
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            let store = try house.store(forRoom: "living-rect")
            let elsewhere = try fixtureCatalog.layout(room: "living-rect", variant: "no-lamps")
            try store.save(layout: elsewhere, variant: "good")
            await model.apply(.move(itemID: "armchair-1", position: Vec2(x: 3.0, z: 2.6)))
            let notice = try #require(model.notice)
            #expect(notice.offersReload)
            #expect(notice.reloads == model.activeTarget)
            model.openAgain(notice)
            #expect(model.session?.layout == elsewhere)
            #expect(model.session?.canUndo == false)
            #expect(model.notice == nil)
        }

        /// A variant deleted while an edit of it is still landing waits for that edit, so its save cannot put the
        /// variant back, and its session goes (decision 266).
        @Test func aVariantDeletedWhileItsEditLandsStaysDeleted() async throws {
            let house = try fixtureHouse()
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom("living-rect")
            model.selectVariant("chair-in-door-swing")
            await model.waitForVariants()
            // Runs at once to where it waits for its commit.
            let edit = Task.immediate {
                await model.apply(.move(itemID: "plant-1", position: Vec2(x: 3.9, z: 4.4)))
            }
            #expect(model.queuedCommitCount == 1)
            model.selectVariant("good")
            model.roomTrash = try temporaryTrash()
            await model.deleteVariant("chair-in-door-swing")
            // The deletion waited: an edit that lands after it finds no session, and applies nothing.
            let outcome = await edit.value
            guard case .applied = outcome else {
                Issue.record("expected the move to land first, got \(String(describing: outcome))")
                return
            }
            let store = try house.store(forRoom: "living-rect")
            #expect(!(try store.manifest().variants.contains { $0.name == "chair-in-door-swing" }))
            #expect(throws: (any Error).self) { try store.layout(variant: "chair-in-door-swing") }
            #expect(model.openedSession("chair-in-door-swing") == nil)
            #expect(!model.variants.contains { $0.id == "chair-in-door-swing" })
        }

        /// The strip's ring follows an edit: the entry's counts are the session's report's after the commit lands
        /// (decision 412).
        @Test func anEditUpdatesTheStripsRing() async throws {
            let model = StudioModel(house: try fixtureHouse(), playbook: nil)
            model.selectRoom("living-rect")
            model.selectVariant("chair-in-door-swing")
            await model.waitForVariants()
            let before = try #require(model.variants.first { $0.id == "chair-in-door-swing" })
            #expect(before.counts.hard == 1)
            // Where the armchair stands in `good`, out of the door's swing.
            await model.apply(.move(itemID: "armchair-1", position: Vec2(x: 3.325, z: 3.425)))
            let after = try #require(model.variants.first { $0.id == "chair-in-door-swing" })
            let session = try #require(model.openedSession("chair-in-door-swing"))
            #expect(after.counts.hard == 0)
            #expect(after.counts == FindingCounts(report: session.report))
        }

        @Test func theVariantShownCannotBeDeleted() async throws {
            let model = try await openLivingRect()
            model.roomTrash = try temporaryTrash()
            await model.deleteVariant("good")
            #expect(model.notice != nil)
            #expect(model.openedSession("good") != nil)
        }

        @Test func gapCountsComeFromTheRoom() throws {
            let model = StudioModel(house: try fixtureHouse(), playbook: nil)
            for entry in model.rooms {
                #expect(entry.gapCount == (try fixtureCatalog.room(entry.id)).annotationGaps.count, "\(entry.id)")
            }
        }

        @Test func aLayoutsProfileComesFromThePlaybook() throws {
            let shipped = try #require(Playbook.locateShipped(startingAt: repoRoot))
            let playbook = try Playbook.load(from: shipped)
            let model = StudioModel(house: try fixtureHouse(), playbook: playbook)
            var layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
            #expect(model.profile(for: layout) == nil)
            let id = try #require(playbook.profiles.first).id
            layout.provenance.profileID = id
            #expect(model.profile(for: layout)?.id == id)
            layout.provenance.profileID = "no-such-profile"
            #expect(model.profile(for: layout) == nil)
            #expect(StudioModel(house: try fixtureHouse(), playbook: nil).profile(for: layout) == nil)
        }
    }
#endif

#if os(macOS)
    struct StudioPlaybookTests {
        /// The test runner's bundle holds no playbook, so it is found by walking up from the repo, and an empty data
        /// directory adds no override or personal profile.
        @Test func theShippedPlaybookLoadsWithoutTheBundle() throws {
            let environment = ["ATELIER_DATA_DIR": try temporaryDirectory().path]
            let result = try #require(StudioPlaybook.load(environment: environment))
            let playbook = try result.get()
            #expect(!playbook.profiles.isEmpty)
            #expect(playbook.personal == nil)
        }

        @Test func aPlaybookThatCannotLoadIsTheError() throws {
            let missing = try temporaryDirectory().appending(path: "no-playbook")
            let environment = ["ATELIER_DATA_DIR": try temporaryDirectory().path, "ATELIER_PLAYBOOK_DIR": missing.path]
            let result = try #require(StudioPlaybook.load(environment: environment))
            #expect((try? result.get()) == nil)
        }
    }
#endif
