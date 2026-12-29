#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation
    import Testing

    @testable import AtelierStudioUI

    /// A layout added by hand (decision 1863).
    @MainActor
    struct StudioNewLayoutTests {
        private let house: House

        init() throws {
            house = try smallFixtureHouse()
        }

        private func openLivingRect() async throws -> StudioModel {
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom("living-rect")
            model.selectVariant("good")
            await model.waitForVariants()
            return model
        }

        @Test func aCopyHoldsTheLastEditAndOpens() async throws {
            let model = try await openLivingRect()
            let edit = Task.immediate {
                await model.apply(.move(itemID: "plant-1", position: Vec2(x: 3.9, z: 4.4)))
            }
            #expect(model.queuedCommitCount == 1)
            model.openNewLayout()
            #expect(model.newLayout?.source == "good")
            #expect(!model.canAddLayout)
            #expect(await model.addLayout(named: " Reading corner ", copying: "good"))
            _ = await edit.value
            #expect(model.newLayout == nil)
            #expect(model.activeVariant == "Reading corner")
            #expect(model.variants.contains { $0.id == "Reading corner" })
            let store = try house.store(forRoom: "living-rect")
            let copy = try store.layout(variant: "Reading corner")
            #expect(copy.items == (try store.layout(variant: "good")).items)
            #expect(copy.item("plant-1")?.position == Vec2(x: 3.9, z: 4.4))
            // The two are apart from here on.
            await model.apply(.move(itemID: "plant-1", position: Vec2(x: 3.8, z: 4.4)))
            #expect(try store.layout(variant: "good").item("plant-1")?.position == Vec2(x: 3.9, z: 4.4))
        }

        @Test func anEmptyLayoutHasNoItems() async throws {
            let model = try await openLivingRect()
            model.openNewLayout()
            #expect(await model.addLayout(named: "new layout", copying: nil))
            #expect(model.session?.layout.items.isEmpty == true)
        }

        @Test func aTakenNameKeepsTheSheetUp() async throws {
            let model = try await openLivingRect()
            let count = model.variants.count
            model.openNewLayout()
            #expect(await !model.addLayout(named: "GOOD", copying: "good"))
            #expect(model.newLayout?.error != nil)
            #expect(model.activeVariant == "good")
            #expect(model.variants.count == count)
            model.dismissNewLayout()
            #expect(model.newLayout == nil)
        }

        @Test func aRenamedLayoutKeepsEverythingUnderItsFirstName() async throws {
            let model = try await openLivingRect()
            await model.apply(.move(itemID: "plant-1", position: Vec2(x: 3.9, z: 4.4)))
            model.openRenameLayout()
            #expect(model.layoutRename?.layout == "good")
            #expect(!model.canAddLayout)
            #expect(await model.renameLayout(to: " Reading corner "))
            #expect(model.layoutRename == nil)
            #expect(model.activeVariant == "good")
            #expect(model.layoutName("good") == "Reading corner")
            // Undo is still there, and an edit still saves.
            #expect(model.session?.canUndo == true)
            await model.apply(.move(itemID: "plant-1", position: Vec2(x: 3.8, z: 4.4)))
            let store = try house.store(forRoom: "living-rect")
            #expect(try store.layout(variant: "good").item("plant-1")?.position == Vec2(x: 3.8, z: 4.4))
            #expect(try store.manifest().displayName(of: "good") == "Reading corner")
            // Read again from its files.
            let again = try await openLivingRect()
            #expect(again.layoutName("good") == "Reading corner")
            #expect(NewLayoutSheet.proposal(again, copying: "good") == "Reading corner copy")
        }

        /// Decision 1998: the Designer sheet names the layout as the rest of the window does.
        @Test func theDesignerSheetCallsARenamedLayoutByItsNewName() async throws {
            let model = StudioModel(
                house: house, playbook: nil, designer: StandIn([:]), calls: StandInLedger(remaining: 5))
            model.selectRoom("living-rect")
            model.selectVariant("good")
            await model.waitForVariants()
            model.openRenameLayout()
            #expect(await model.renameLayout(to: "Evening"))
            await model.apply(.lock(itemID: "sofa-1"))
            model.openDesigner()
            #expect(model.designerSheet?.layoutName == "Evening")
        }

        @Test func neitherALayoutsNameNorItsFirstNameIsGivenTwice() async throws {
            let model = try await openLivingRect()
            let other = try #require(model.variants.first { $0.id != "good" }).id
            model.openRenameLayout(other)
            #expect(await !model.renameLayout(to: "GOOD"))
            #expect(model.layoutRename?.error != nil)
            model.dismissRenameLayout()
            model.openRenameLayout("good")
            #expect(await model.renameLayout(to: "Cozy"))
            #expect(model.layoutNameProblem("cozy") != nil)
            #expect(model.layoutNameProblem("good") == "“Cozy” was first named “good”. Choose another name.")
            #expect(model.layoutNameProblem("good", renaming: "good") == nil)
        }

        @Test func anotherMacsRenameIsShownWithoutReadingTheRoomAgain() async throws {
            let changes = StandInHouseWatcher()
            let model = StudioModel(house: house, playbook: nil)
            model.watchHouse(with: changes)
            model.selectRoom("living-rect")
            model.selectVariant("good")
            await model.waitForVariants()
            try house.store(forRoom: "living-rect").renameVariant("good", to: "Cozy")
            changes.post(.room(slug: "living-rect"))
            await Task.yield()
            await model.waitForHouseChanges()
            #expect(model.layoutName("good") == "Cozy")
            #expect(model.notice == nil)
        }
    }
#endif
