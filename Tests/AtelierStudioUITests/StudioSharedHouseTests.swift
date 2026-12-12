#if os(macOS)
    import AtelierCore
    import Foundation
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// Another Mac's changes to a shared house (decision 754), posted through a stand-in watcher over a temporary house;
    /// "the other Mac" is a second store on the same files.
    @MainActor
    struct StudioSharedHouseTests {
        private let house: House
        private let watcher = StandInHouseWatcher()

        init() throws {
            house = try smallFixtureHouse()
        }

        private func openLivingRect() async throws -> StudioModel {
            let model = StudioModel(house: house, playbook: nil)
            model.watchHouse(with: watcher)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.selectVariant("good")
            return model
        }

        /// The other Mac's store on the same package.
        private func otherMac() throws -> ProjectStore {
            ProjectStore(url: try house.store(forRoom: "living-rect").url)
        }

        /// Saves `good` with `plant-1` removed, as the other Mac would, and returns what it saved.
        @discardableResult
        private func otherMacRemovesThePlant() throws -> Layout {
            let other = try otherMac()
            var layout = try other.layout(variant: "good")
            layout.items.removeAll { $0.id == "plant-1" }
            try other.save(layout: layout, variant: "good")
            return try other.layout(variant: "good")
        }

        @Test func moveHousePanelStartsAsBeforeWithoutTheContainer() async {
            let model = StudioModel(house: house, playbook: nil)
            let start = await model.moveHousePanelStart()
            #expect(start.directory == nil)
            #expect(start.madeFolder == nil)
        }

        @Test func moveHousePanelStartsInTheAppsICloudFolder() async throws {
            let documents = FileManager.default.temporaryDirectory.appending(path: "container-\(UUID().uuidString)")
            try FileManager.default.createDirectory(at: documents, withIntermediateDirectories: true)
            defer { try? FileManager.default.removeItem(at: documents) }
            let model = StudioModel(house: house, playbook: nil)
            model.appCloudContainer = StandInAppCloudContainer(documents: documents)
            let start = await model.moveHousePanelStart()
            #expect(start.directory?.lastPathComponent == "House")
            #expect(start.directory?.deletingLastPathComponent().lastPathComponent == documents.lastPathComponent)
            start.finish(chosen: nil)
        }

        @Test func theModelNeverWatchesUntilItIsGivenAWatcher() {
            let model = StudioModel(house: house, playbook: nil)
            #expect(model.houseWatcher == nil)
            model.watchHouse(with: watcher)
            #expect(watcher.isStarted)
            model.stopWatchingHouse()
            #expect(!watcher.isStarted)
        }

        @Test func ownWriteIsNotAChangeFromAnotherMac() async throws {
            let model = try await openLivingRect()
            let start = try #require(model.session?.layout.item("armchair-1")).position
            await model.apply(.move(itemID: "armchair-1", position: start + Vec2(x: 0.1, z: 0)))
            #expect(model.session?.canUndo == true)
            watcher.post(.variant(slug: "living-rect", variant: "good"))
            watcher.post(.room(slug: "living-rect"))
            await Task.yield()
            await model.waitForHouseChanges()
            #expect(model.session?.canUndo == true)
            #expect(model.notice == nil)
        }

        @Test func anotherMacsChangeReloadsTheOpenVariant() async throws {
            let model = try await openLivingRect()
            let saved = try otherMacRemovesThePlant()
            watcher.post(.variant(slug: "living-rect", variant: "good"))
            await Task.yield()
            await model.waitForHouseChanges()
            #expect(model.session?.layout == saved)
            #expect(model.notice?.message == StudioModel.updatedFromAnotherMac)
        }

        @Test func aChangeDuringADragWaitsForTheDragToEnd() async throws {
            let model = try await openLivingRect()
            let before = try #require(model.session?.layout)
            let start = try #require(before.item("armchair-1")).position
            model.beginDrag(itemID: "armchair-1", at: start)
            model.drag(to: start + Vec2(x: 0.05, z: 0))
            let saved = try otherMacRemovesThePlant()
            watcher.post(.variant(slug: "living-rect", variant: "good"))
            await Task.yield()
            // Nothing is read again under the person's hand.
            #expect(model.isDragging)
            #expect(model.session?.layout == before)
            #expect(model.houseChangeTask != nil)
            // The drag's move is refused, since the other Mac saved first, and the layout is read again after it.
            await model.endDrag()
            await model.waitForHouseChanges()
            #expect(model.session?.layout == saved)
            #expect(
                model.notice?.message == "\(StudioModel.updatedFromAnotherMac) \(StudioModel.editNotSaved)")
            #expect(try otherMac().layout(variant: "good") == saved)
        }

        @Test func anotherVariantChangedIsReadAgainWhenOpened() async throws {
            let model = try await openLivingRect()
            model.selectVariant("no-lamps")
            model.selectVariant("good")
            let other = try otherMac()
            var layout = try other.layout(variant: "no-lamps")
            layout.items.removeAll { $0.id == "plant-1" }
            try other.save(layout: layout, variant: "no-lamps")
            watcher.post(.variant(slug: "living-rect", variant: "no-lamps"))
            await Task.yield()
            await model.waitForHouseChanges()
            #expect(model.sessions[StudioModel.key("living-rect", "no-lamps")] == nil)
            #expect(model.notice == nil)
            model.selectVariant("no-lamps")
            #expect(model.session?.layout == (try other.layout(variant: "no-lamps")))
        }

        @Test func roomListChangeReloadsTheSidebar() async throws {
            let model = try await openLivingRect()
            let otherHouse = try House.open(at: house.url)
            let added = try otherHouse.addRoom(try otherHouse.store(forRoom: "living-rect").room(), name: "Den")
            #expect(!model.rooms.contains { $0.id == added.slug })
            watcher.post(.roomList)
            await Task.yield()
            await model.waitForHouseChanges()
            #expect(model.rooms.contains { $0.id == added.slug })
            #expect(model.selectedRoom == "living-rect")
        }

        @Test func aRoomChangedOnAnotherMacIsReadAgain() async throws {
            let model = try await openLivingRect()
            let other = try otherMac()
            try other.addVariant(named: "from-other-mac", copying: "good")
            watcher.post(.room(slug: "living-rect"))
            await Task.yield()
            await model.waitForHouseChanges()
            await model.waitForVariants()
            #expect(model.variants.contains { $0.id == "from-other-mac" })
            #expect(model.activeVariant == "good")
            #expect(model.notice?.message == StudioModel.updatedFromAnotherMac)
        }

        /// A house location in a defaults suite of its own, and a closure that removes the suite.
        private func madeUpLocation() throws -> (HouseLocation, () -> Void) {
            let suite = "StudioSharedHouseTests-\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suite))
            return (HouseLocation(defaults: defaults), { defaults.removePersistentDomain(forName: suite) })
        }

        @Test func moveHouseSwitchesAndRemembersTheFolder() async throws {
            let (location, cleanup) = try madeUpLocation()
            defer { cleanup() }
            let model = try await openLivingRect()
            model.houseLocation = location
            var switched: House?
            model.switchHouse = { switched = $0 }
            let destination = house.url.deletingLastPathComponent().appending(path: "Shared/Our House")
            await model.moveHouse(to: destination)
            #expect(model.notice == nil)
            #expect(switched?.url == destination)
            #expect(try switched?.rooms().map(\.slug) == house.rooms().map(\.slug))
            #expect(location.chosenURL?.resolvingSymlinksInPath() == destination.resolvingSymlinksInPath())
            // The window that moved stops watching the old folder; the new window watches the new one.
            #expect(!watcher.isStarted)
            #expect(!model.isMovingHouse)
        }

        @Test func moveHouseRefusalIsANotice() async throws {
            let (location, cleanup) = try madeUpLocation()
            defer { cleanup() }
            let model = try await openLivingRect()
            model.houseLocation = location
            var switched: House?
            model.switchHouse = { switched = $0 }
            let destination = house.url.deletingLastPathComponent().appending(path: "Full")
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            try Data("keep".utf8).write(to: destination.appending(path: "notes.txt"))
            await model.moveHouse(to: destination)
            #expect(model.notice?.message == HouseMoveError.destinationNotEmpty(path: destination.path).description)
            #expect(switched == nil)
            #expect(location.chosenURL == nil)
            // Still watching the house it stayed on.
            #expect(watcher.isStarted)
        }

        @Test func openHouseFolderRefusesAFolderThatIsNotAHouse() async throws {
            let (location, cleanup) = try madeUpLocation()
            defer { cleanup() }
            let model = try await openLivingRect()
            model.houseLocation = location
            let cloud = StandInCloudFiles()
            model.houseCloud = cloud
            var switched: House?
            model.switchHouse = { switched = $0 }
            let folder = house.url.deletingLastPathComponent().appending(path: "Not a house")
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            await model.openHouseFolder(folder)
            #expect(model.notice?.message == HouseError.notAHouse(path: folder.path).description)
            // Refused before anything under it is downloaded (the review's I3).
            #expect(cloud.downloaded.isEmpty)
            #expect(switched == nil)
            #expect(location.chosenURL == nil)
            // A real house is opened, after its download.
            await model.openHouseFolder(house.url)
            #expect(switched?.url == house.url)
            #expect(cloud.downloaded == [house.url])
            #expect(location.chosenURL?.resolvingSymlinksInPath() == house.url.resolvingSymlinksInPath())
        }

        @Test func switchingWaitsForTheWindowToBeIdle() async throws {
            let model = try await openLivingRect()
            let start = try #require(model.session?.layout.item("armchair-1")).position
            model.beginDrag(itemID: "armchair-1", at: start)
            #expect(!model.canSwitchHouse)
            await model.moveHouse(to: house.url.deletingLastPathComponent().appending(path: "Elsewhere"))
            #expect(model.notice?.message == StudioModel.houseBusy)
            model.cancelDrag()
            #expect(model.canSwitchHouse)
        }

        /// No edit lands while the house is being moved, so none is left behind in the old folder (the review's I1).
        @Test func noEditLandsWhileTheHouseMoves() async throws {
            let model = try await openLivingRect()
            let before = try otherMac().layout(variant: "good")
            let start = try #require(before.item("armchair-1")).position
            model.isMovingHouse = true
            #expect(model.editsAreOff)
            await model.apply(.move(itemID: "armchair-1", position: start + Vec2(x: 0.1, z: 0)))
            model.beginDrag(itemID: "armchair-1", at: start)
            #expect(!model.isDragging)
            #expect(try otherMac().layout(variant: "good") == before)
            #expect(model.session?.layout == before)
            model.isMovingHouse = false
        }

        /// A change noticed while the window writes the house itself, or with a sheet up, waits for it (the review's
        /// I6), so the window's own answer is never taken for another Mac's.
        @Test func aChangeWaitsWhileTheWindowWritesTheHouse() async throws {
            let model = try await openLivingRect()
            let before = try #require(model.session?.layout)
            model.isRenamingHouse = true
            let saved = try otherMacRemovesThePlant()
            watcher.post(.variant(slug: "living-rect", variant: "good"))
            await Task.yield()
            try await Task.sleep(for: .milliseconds(250))
            #expect(model.session?.layout == before)
            model.isRenamingHouse = false
            await model.waitForHouseChanges()
            #expect(model.session?.layout == saved)
        }

        @Test func switchingWaitsForListingsCapturesAndTheHeadset() async throws {
            let model = try await openLivingRect()
            #expect(model.canSwitchHouse)
            model.listingRows = [
                StudioModel.ListingRow(
                    url: URL(string: "https://example.com/chair")!, name: "Chair", phase: .reading,
                    workFolder: FileManager.default.temporaryDirectory)
            ]
            #expect(!model.canSwitchHouse)
            model.listingRows = []
            #expect(model.canSwitchHouse)
        }

        /// Another Mac's piece is read again once the window is idle (decision 757).
        @Test func anotherMacsPieceIsReadAgain() async throws {
            let model = try await openLivingRect()
            let otherMac = PieceCatalog(house: try House.open(at: house.url))
            let added = try otherMac.add(
                PieceDraft(
                    name: "Made-up Stool", maker: "Made-up Maker", kind: .sideTable,
                    size: ItemSize(width: 0.4, depth: 0.4, height: 0.5)))
            #expect(!model.pieces.contains { $0.id == added.id })
            watcher.post(.pieces)
            await Task.yield()
            await model.waitForHouseChanges()
            #expect(model.pieces.contains { $0.id == added.id })
        }

        /// The house's and the catalog's own conflict copies are shown too (decision 757).
        @Test func theHousesAndThePiecesCopiesAreShown() async throws {
            let model = try await openLivingRect()
            #expect(model.houseConflictCopies.isEmpty && model.pieceConflictCopies.isEmpty)
            try FileManager.default.copyItem(
                at: house.url.appending(path: "house.json"), to: house.url.appending(path: "house 2.json"))
            let pieces = house.url.appending(path: "pieces")
            try FileManager.default.copyItem(
                at: pieces.appending(path: "catalog.json"), to: pieces.appending(path: "catalog 2.json"))
            watcher.post(.roomList)
            watcher.post(.pieces)
            await Task.yield()
            await model.waitForHouseChanges()
            #expect(model.houseConflictCopies.map(\.lastPathComponent) == ["house 2.json"])
            #expect(model.pieceConflictCopies.map(\.lastPathComponent) == ["catalog 2.json"])
        }

        @Test func conflictCopyIsShownUnderItsRoom() async throws {
            let model = try await openLivingRect()
            #expect(model.conflictCopies.isEmpty)
            let package = try house.store(forRoom: "living-rect").url
            try FileManager.default.copyItem(
                at: package.appending(path: "room.json"), to: package.appending(path: "room 2.json"))
            watcher.post(.room(slug: "living-rect"))
            await Task.yield()
            await model.waitForHouseChanges()
            #expect(model.conflictCopies["living-rect"]?.map(\.lastPathComponent) == ["room 2.json"])
            #expect(model.notice == nil)
            // A new window reads them with the rooms.
            #expect(StudioModel(house: house, playbook: nil).conflictCopies["living-rect"]?.count == 1)
        }
    }
#endif
