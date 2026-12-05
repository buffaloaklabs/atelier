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

        /// The canvas and the reference pane fit one region that holds both plans' drawings and leaves out the
        /// canvas's empty margin (decision 298).
        @Test func theCanvasFitsThePlansBothPanesDraw() async throws {
            let model = try await openLivingRect()
            let edited = try #require(model.planScene(for: "good"))
            let alone = try #require(model.canvasRegion)
            #expect(alone.contains(try #require(edited.contentBounds(leavingOut: PlanPainter.cornerStyles))))
            // Smaller than the canvas: the empty band above the plan, where the title would go, is left out.
            #expect((alone.maxX - alone.minX) * (alone.maxY - alone.minY) < edited.bounds.width * edited.bounds.height)
            model.referenceVariant = "walkway-20-inches"
            let reference = try #require(model.planScene(for: "walkway-20-inches"))
            let both = try #require(model.canvasRegion)
            #expect(both.contains(alone))
            #expect(both.contains(try #require(reference.contentBounds(leavingOut: PlanPainter.cornerStyles))))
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
            let edit = Task { await model.apply(.move(itemID: "armchair-1", position: Vec2(x: 3.0, z: 2.6))) }
            // Let the edit start, so it has taken `living-rect/good` as its variant, then switch rooms at once.
            await Task.yield()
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
            #expect(model.notice?.offersReload == true)
            model.reloadActiveVariant()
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
            let edit = Task { await model.apply(.move(itemID: "plant-1", position: Vec2(x: 3.9, z: 4.4))) }
            await Task.yield()
            model.selectVariant("good")
            await model.deleteVariant("chair-in-door-swing")
            _ = await edit.value
            let store = try house.store(forRoom: "living-rect")
            #expect(!(try store.manifest().variants.contains { $0.name == "chair-in-door-swing" }))
            #expect(throws: (any Error).self) { try store.layout(variant: "chair-in-door-swing") }
            #expect(model.openedSession("chair-in-door-swing") == nil)
            #expect(!model.variants.contains { $0.id == "chair-in-door-swing" })
        }

        @Test func theVariantShownCannotBeDeleted() async throws {
            let model = try await openLivingRect()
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
