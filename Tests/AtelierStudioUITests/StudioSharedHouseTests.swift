#if os(macOS)
    import AtelierCore
    import Foundation
    import Observation
    import Synchronization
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

        private func openLivingRect(recordsActiveLayout: Bool = false) async throws -> StudioModel {
            let model = StudioModel(house: house, playbook: nil)
            // Before any layout shows, as the app sets it.
            model.recordsActiveLayout = recordsActiveLayout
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

        /// Each Mac records the layout it shows, and neither switches the other's window, says anything or takes its undo
        /// (decision 1641).
        @Test func twoMacsShowingDifferentLayoutsLeaveEachOtherAlone() async throws {
            let model = try await openLivingRect(recordsActiveLayout: true)
            // This window's own choice is written before the other Mac makes its own.
            model.recordActiveLayout()
            await model.waitForActiveLayoutRecord()
            model.activeLayoutDelay = .milliseconds(1)
            await model.apply(.rotate(itemID: "armchair-1", yawDegrees: 45))
            try otherMac().setActiveVariant("no-lamps")
            watcher.post(.room(slug: "living-rect"))
            await Task.yield()
            await model.waitForHouseChanges()
            #expect(model.activeVariant == "good")
            #expect(model.notice == nil)
            #expect(model.session?.canUndo == true)
            // Read again for a change of the other Mac's, the layout shown is not recorded over the other's.
            try otherMac().addVariant(named: "third", copying: "good")
            watcher.post(.room(slug: "living-rect"))
            await Task.yield()
            await model.waitForHouseChanges()
            await model.waitForVariants()
            #expect(model.variants.contains { $0.id == "third" })
            #expect(model.activeVariant == "good")
            try await Task.sleep(for: .milliseconds(100))
            await model.waitForActiveLayoutRecord()
            #expect(try otherMac().manifest().activeVariant == "no-lamps")
        }

        /// The room left is told of by the watcher when its layout is recorded: its undo stays.
        @Test func recordingTheLayoutOfARoomLeftKeepsItsUndo() async throws {
            let model = try await openLivingRect(recordsActiveLayout: true)
            model.selectVariant("no-lamps")
            await model.apply(.rotate(itemID: "armchair-1", yawDegrees: 45))
            model.selectRoom("bedroom-rect")
            await model.waitForActiveLayoutRecord()
            #expect(try otherMac().manifest().activeVariant == "no-lamps")
            watcher.post(.room(slug: "living-rect"))
            await Task.yield()
            await model.waitForHouseChanges()
            model.selectRoom("living-rect")
            #expect(model.activeVariant == "no-lamps")
            #expect(model.session?.canUndo == true)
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

        /// Moves the armchair of the layout shown a little, as the person would, and returns where it stood.
        @discardableResult
        private func moveArmchair(in model: StudioModel) async throws -> Vec2 {
            let start = try #require(model.session?.layout.item("armchair-1")).position
            await model.apply(.move(itemID: "armchair-1", position: start + Vec2(x: 0.1, z: 0)))
            #expect(model.session?.canUndo == true)
            return start
        }

        private func post(_ changes: HouseChange..., to model: StudioModel) async {
            for change in changes { watcher.post(change) }
            await Task.yield()
            await model.waitForHouseChanges()
        }

        /// The window's own answer comes back from the watcher while the checklist is up; the room's sessions stay
        /// (decision 1560).
        @Test func anAnswerInTheChecklistKeepsTheRoomsUndo() async throws {
            let model = try await openLivingRect()
            let start = try await moveArmchair(in: model)
            let ceiling = try #require(model.session?.room.room.ceilingHeight) + 0.1
            model.annotateRoom("living-rect")
            await model.answer(.ceilingHeight(ceiling))
            await post(.room(slug: "living-rect"), to: model)
            model.endImport()
            #expect(model.mode == .edit)
            #expect(model.session?.room.room.ceilingHeight == ceiling)
            #expect(model.session?.canUndo == true)
            await model.undo()
            #expect(model.session?.layout.item("armchair-1")?.position == start)
        }

        /// So does leaving the checklist once the answer is in its file and not yet in the window (decision 1560).
        @Test func doneWhileAnAnswerIsLandingKeepsTheRoomsUndo() async throws {
            let model = try await openLivingRect()
            let start = try await moveArmchair(in: model)
            let ceiling = try #require(model.session?.room.room.ceilingHeight) + 0.1
            let store = try house.store(forRoom: "living-rect")
            model.annotateRoom("living-rect")
            // The answer waits for the move's commit, which needs the main actor held below.
            await model.waitForQueuedCommits()
            let answer = Task.immediate { await model.answer(.ceilingHeight(ceiling)) }
            // The main actor is held here, so the window cannot take the answer before Done.
            for _ in 0..<2000 where (try? store.room().ceilingHeight) != ceiling { usleep(5000) }
            #expect(try store.room().ceilingHeight == ceiling)
            #expect(model.openRoom?.room.room.ceilingHeight != ceiling)
            model.endImport()
            await answer.value
            await model.waitForHouseChanges()
            #expect(model.session?.room.room.ceilingHeight == ceiling)
            #expect(model.session?.canUndo == true)
            #expect(model.notice == nil)
            await model.undo()
            #expect(model.session?.layout.item("armchair-1")?.position == start)
        }

        /// Another Mac's changes to the annotated room are taken when the checklist is left, on the layout it was on
        /// (decision 1560).
        @Test func anotherMacsChangeDuringTheChecklistIsTakenAtItsEnd() async throws {
            let model = try await openLivingRect()
            model.annotateRoom("living-rect")
            let other = try otherMac()
            try other.addVariant(named: "from-other-mac", copying: "good")
            let room = try other.room()
            let answer = RoomAnswer.ceilingHeight(room.ceilingHeight + 0.1)
            try other.replaceRoom(
                with: try room.answering(answer), expecting: room,
                recording: HistoryEntry(timestamp: Date(), variant: "good", roomAnswer: answer, actor: .user))
            let saved = try otherMacRemovesThePlant()
            await post(
                .room(slug: "living-rect"), .variant(slug: "living-rect", variant: "good"), to: model)
            model.endImport()
            await model.waitForVariants()
            #expect(model.activeVariant == "good")
            #expect(model.session?.layout == saved)
            #expect(model.session?.room.room.ceilingHeight == room.ceilingHeight + 0.1)
            #expect(model.openRoom?.room.room == model.session?.room.room)
            #expect(model.variants.contains { $0.id == "from-other-mac" })
        }

        /// Writes `room.json` of `living-rect` as a newer build would, at a version this one refuses, and returns the file
        /// and what it held.
        private func otherMacWritesANewerRoom() throws -> (file: URL, before: Data) {
            let file = try otherMac().url.appending(path: "room.json")
            let before = try Data(contentsOf: file)
            var object = try #require(try JSONSerialization.jsonObject(with: before) as? [String: Any])
            object["schemaVersion"] = 99
            try JSONSerialization.data(withJSONObject: object).write(to: file)
            return (file, before)
        }

        /// A room file this Mac cannot read leaves the open room, its layout and its undo as they were, and the notice
        /// says why (decision 1966).
        @Test func aRoomThatCannotBeReadKeepsTheOpenOne() async throws {
            let model = try await openLivingRect()
            try await moveArmchair(in: model)
            let shown = try #require(model.session?.layout)
            let (file, before) = try otherMacWritesANewerRoom()
            await post(.room(slug: "living-rect"), to: model)
            #expect(model.session?.layout == shown)
            #expect(model.session?.canUndo == true)
            let notice = try #require(model.notice)
            #expect(notice.message.hasPrefix(StudioModel.unreadRoomOpening("living-rect")))
            #expect(notice.message.contains("Update Drawing Room"))
            #expect(model.rooms.first { $0.id == "living-rect" }?.problem != nil)
            // Readable again, and unchanged: nothing says otherwise any more.
            try before.write(to: file)
            await post(.room(slug: "living-rect"), to: model)
            #expect(model.session?.canUndo == true)
            #expect(model.notice == nil)
            #expect(model.rooms.first { $0.id == "living-rect" }?.problem == nil)
        }

        /// So does Done, when the file changed while the room's checklist was up.
        @Test func aRoomThatCannotBeReadDuringTheChecklistKeepsTheOpenOne() async throws {
            let model = try await openLivingRect()
            try await moveArmchair(in: model)
            model.annotateRoom("living-rect")
            _ = try otherMacWritesANewerRoom()
            await post(.room(slug: "living-rect"), to: model)
            model.endImport()
            #expect(model.mode == .edit && model.activeVariant == "good")
            #expect(model.session?.canUndo == true)
            #expect(model.notice?.message.hasPrefix(StudioModel.unreadRoomOpening("living-rect")) == true)
        }

        /// Only Done leaves the import mode: Compare All would show the room from before another Mac's change, and
        /// leave no layout open (decision 1967).
        @Test func compareAllWaitsForTheImportToEnd() async throws {
            let model = try await openLivingRect()
            #expect(model.canCompareAll)
            model.annotateRoom("living-rect")
            #expect(!model.canCompareAll)
            let saved = try otherMacRemovesThePlant()
            await post(
                .room(slug: "living-rect"), .variant(slug: "living-rect", variant: "good"), to: model)
            await model.enterCompareAll()
            #expect(model.mode == .importing && model.comparison == nil)
            model.endImport()
            #expect(model.canCompareAll)
            #expect(model.session?.layout == saved)
        }

        /// Returns once `condition` holds, or after 10 s.
        private func wait(until condition: () -> Bool) async throws {
            for _ in 0..<1000 where !condition() { try await Task.sleep(for: .milliseconds(10)) }
        }

        /// An answer still being written when Compare All opens left it at "Checking every layout…" (decision 1967).
        @Test func anAnswerLandingInCompareAllBuildsTheTableAgain() async throws {
            let model = try await openLivingRect()
            let ceiling = try #require(model.session?.room.room.ceilingHeight) + 0.1
            let store = try house.store(forRoom: "living-rect")
            model.annotateRoom("living-rect")
            await model.waitForQueuedCommits()
            let answer = Task.immediate { await model.answer(.ceilingHeight(ceiling)) }
            // The main actor is held here, so the window cannot take the answer before Done and Compare All.
            for _ in 0..<2000 where (try? store.room().ceilingHeight) != ceiling { usleep(5000) }
            model.endImport()
            await model.enterCompareAll()
            await answer.value
            await model.waitForHouseChanges()
            try await wait { model.comparison != nil }
            #expect(model.mode == .compareAll && model.comparison != nil)
            #expect(model.openRoom?.room.room.ceilingHeight == ceiling)
        }

        /// The same answer landing once the table is up, the order the test above cannot promise (decision 1967).
        @Test func aRoomChangedUnderCompareAllsTableBuildsItAgain() async throws {
            let model = try await openLivingRect()
            await model.enterCompareAll()
            #expect(model.comparison != nil)
            let room = try #require(model.openRoom?.room.room)
            let ceiling = room.ceilingHeight + 0.1
            await model.roomChanged(
                to: try PreparedRoom(try room.answering(.ceilingHeight(ceiling))), slug: "living-rect")
            try await wait { model.comparison != nil }
            #expect(model.mode == .compareAll && model.comparison != nil)
            #expect(model.openRoom?.room.room.ceilingHeight == ceiling)
        }

        /// Compare All's table takes a layout another Mac changed, the pins as they were (decision 1969).
        @Test func anotherMacsChangeReachesCompareAll() async throws {
            let model = try await openLivingRect()
            await model.enterCompareAll()
            let kept = try #require(model.comparison?.columns.map(\.id).last { $0 != "good" })
            model.pinnedVariants = [kept, "good"]
            let saved = try otherMacRemovesThePlant()
            #expect(model.comparisonLayouts["good"] != saved)
            await post(.variant(slug: "living-rect", variant: "good"), to: model)
            try await wait { model.comparison != nil && model.comparisonLayouts["good"] == saved }
            #expect(model.comparisonLayouts["good"] == saved)
            try await wait { model.pinnedVariants == [kept, "good"] }
            #expect(model.pinnedVariants == [kept, "good"])
            #expect(model.mode == .compareAll && model.session?.layout == saved)
        }

        /// The save of a room left meanwhile comes back from the watcher as the window's own (decision 1561).
        @Test func leavingARoomSoonAfterAnEditKeepsItsUndo() async throws {
            let model = try await openLivingRect()
            let start = try await moveArmchair(in: model)
            model.selectRoom("bedroom-rect")
            await post(
                .variant(slug: "living-rect", variant: "good"), .room(slug: "living-rect"), to: model)
            model.selectRoom("living-rect")
            #expect(model.activeVariant == "good")
            #expect(model.session?.canUndo == true)
            await model.undo()
            #expect(model.session?.layout.item("armchair-1")?.position == start)
        }

        /// A layout another Mac did change in a room not shown is read again when opened, whichever notice came.
        @Test(arguments: [HouseChange.variant(slug: "living-rect", variant: "good"), .room(slug: "living-rect")])
        func anotherMacsChangeToARoomNotShownIsTaken(change: HouseChange) async throws {
            let model = try await openLivingRect()
            try await moveArmchair(in: model)
            model.selectRoom("bedroom-rect")
            let saved = try otherMacRemovesThePlant()
            await post(change, to: model)
            model.selectRoom("living-rect")
            #expect(model.session?.layout == saved)
            #expect(model.session?.canUndo == false)
        }

        /// A layout another Mac adds to the room shown reads the room again, and the layouts it did not touch keep
        /// their undo (decision 1561).
        @Test func aLayoutAddedOnAnotherMacKeepsTheUndoOfTheOthers() async throws {
            let model = try await openLivingRect()
            try await moveArmchair(in: model)
            try otherMac().addVariant(named: "from-other-mac", copying: "good")
            await post(.room(slug: "living-rect"), to: model)
            await model.waitForVariants()
            #expect(model.variants.contains { $0.id == "from-other-mac" })
            #expect(model.session?.canUndo == true)
        }

        /// Another Mac's new name for the room shown reaches the sidebar, and the layout keeps its undo (decision 2076).
        @Test func anotherMacsNameForTheOpenRoomIsTaken() async throws {
            let model = try await openLivingRect()
            try await moveArmchair(in: model)
            let file = house.url.appending(path: "living-rect.atelier/project.json")
            var manifest = try ContractCoding.decoder.decode(ProjectManifest.self, from: Data(contentsOf: file))
            manifest.name = "Made-up Parlor"
            try ContractCoding.encoder.encode(manifest).write(to: file, options: .atomic)
            await post(.room(slug: "living-rect"), to: model)
            #expect(model.roomName("living-rect") == "Made-up Parlor")
            #expect(model.session?.canUndo == true)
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
            // The next window says what to do on another Mac and what stayed behind (decision 1939).
            let said = try #require(model.nextWindowNotice?.message)
            #expect(said == StudioModel.houseMoved(to: destination))
            #expect(said.contains("On another Mac, choose File > Open House Folder…"))
            #expect(said.contains("stay on this Mac"))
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

        /// A house location and a recent list in one defaults suite of their own, and a closure that removes it.
        private func madeUpRecents() throws -> (HouseLocation, RecentHouses, () -> Void) {
            let suite = "StudioSharedHouseTests-\(UUID().uuidString)"
            let defaults = try #require(UserDefaults(suiteName: suite))
            return (
                HouseLocation(defaults: defaults), RecentHouses(defaults: defaults),
                { defaults.removePersistentDomain(forName: suite) }
            )
        }

        /// File > Open Recent House opens a folder as Open House Folder… does: downloaded first, then remembered and
        /// switched to (decision 812).
        @Test func aRecentHouseOpensThroughTheSameSwitch() async throws {
            let (location, recent, cleanup) = try madeUpRecents()
            defer { cleanup() }
            let otherURL = house.url.deletingLastPathComponent().appending(path: "Other House")
            _ = try House.openOrCreate(at: otherURL, name: "The Other House")
            try recent.add(otherURL, name: "The Other House")
            let model = try await openLivingRect()
            model.houseLocation = location
            model.recentHouses = recent
            let cloud = StandInCloudFiles()
            model.houseCloud = cloud
            var switched: House?
            model.switchHouse = { switched = $0 }
            model.rememberRecentHouse()
            #expect(model.recentHouseEntries.map(\.name) == [model.houseName, "The Other House"])
            let entry = try #require(model.recentHouseEntries.last)
            #expect(model.isCurrentHouse(try #require(model.recentHouseEntries.first)))
            #expect(!model.isCurrentHouse(entry))
            await model.openRecentHouse(entry)
            #expect(model.notice == nil)
            // The bookmark resolves to the folder's real path, `/private/var` for the temporary directory's `/var`.
            let other = RecentHouses.canonicalPath(otherURL)
            #expect(cloud.downloaded.map(RecentHouses.canonicalPath) == [other])
            #expect(switched.map { RecentHouses.canonicalPath($0.url) } == other)
            #expect(location.chosenURL.map(RecentHouses.canonicalPath) == other)
            #expect(!watcher.isStarted)
        }

        @Test func aRecentHouseWaitsForTheWindowToBeIdle() async throws {
            let (_, recent, cleanup) = try madeUpRecents()
            defer { cleanup() }
            let otherURL = house.url.deletingLastPathComponent().appending(path: "Other House")
            _ = try House.openOrCreate(at: otherURL, name: "The Other House")
            try recent.add(otherURL, name: "The Other House")
            let model = try await openLivingRect()
            model.recentHouses = recent
            model.refreshRecentHouses()
            var switched: House?
            model.switchHouse = { switched = $0 }
            let start = try #require(model.session?.layout.item("armchair-1")).position
            model.beginDrag(itemID: "armchair-1", at: start)
            await model.openRecentHouse(try #require(model.recentHouseEntries.first))
            #expect(model.notice?.message == StudioModel.houseBusy)
            #expect(switched == nil)
            model.cancelDrag()
        }

        @Test func aMissingRecentHouseIsANotice() async throws {
            let (_, recent, cleanup) = try madeUpRecents()
            defer { cleanup() }
            let goneURL = house.url.deletingLastPathComponent().appending(path: "Gone House")
            _ = try House.openOrCreate(at: goneURL, name: "Gone")
            try recent.add(goneURL, name: "Gone")
            try FileManager.default.removeItem(at: goneURL)
            let model = try await openLivingRect()
            model.recentHouses = recent
            model.refreshRecentHouses()
            var switched: House?
            model.switchHouse = { switched = $0 }
            let entry = try #require(model.recentHouseEntries.first)
            #expect(!entry.isAvailable)
            await model.openRecentHouse(entry)
            #expect(model.notice?.message.contains(RecentHouse.folderMissing) == true)
            #expect(switched == nil)
        }

        /// The menu says the house on this Mac is another one, not the shared house as this Mac has it (decision 1939).
        @Test func theHouseOnThisMacIsSaidToBeSeparate() async throws {
            let model = try await openLivingRect()
            let local = house.url.deletingLastPathComponent().appending(path: "This Mac")
            model.thisMacsHouseURL = local
            #expect(StudioModel.thisMacsHouseTitle == "The House Kept Only on This Mac")
            #expect(model.thisMacsHouseHelp == StudioModel.separateHouse(at: local))
            #expect(model.thisMacsHouseHelp.contains("a separate one, in \(StudioModel.shortPath(local))"))
            #expect(model.thisMacsHouseHelp.contains("the old copy, or an empty house if you deleted that"))
            model.thisMacsHouseURL = house.url
            #expect(model.thisMacsHouseHelp == StudioModel.shortPath(house.url))
        }

        /// "The House Kept Only on This Mac" opens the house on this Mac, made when missing, forgets the chosen folder, and is never
        /// listed as recent.
        @Test func thisMacsHouseIsOpenedAndTheChoiceForgotten() async throws {
            let (location, recent, cleanup) = try madeUpRecents()
            defer { cleanup() }
            let model = try await openLivingRect()
            try location.choose(house.url)
            model.houseLocation = location
            model.recentHouses = recent
            let local = house.url.deletingLastPathComponent().appending(path: "This Mac")
            model.thisMacsHouseURL = local
            var switched: House?
            model.switchHouse = { switched = $0 }
            await model.openThisMacsHouse()
            #expect(model.notice == nil)
            #expect(switched?.url == local)
            #expect(!location.hasChoice)
            let window = StudioModel(house: try #require(switched), playbook: nil)
            window.recentHouses = recent
            window.thisMacsHouseURL = local
            #expect(window.showsThisMacsHouse)
            window.rememberRecentHouse()
            #expect(window.recentHouseEntries.isEmpty)
        }

        @Test func clearMenuKeepsTheHouseShown() async throws {
            let (location, recent, cleanup) = try madeUpRecents()
            defer { cleanup() }
            let model = try await openLivingRect()
            try location.choose(house.url)
            model.houseLocation = location
            model.recentHouses = recent
            model.rememberRecentHouse()
            #expect(model.recentHouseEntries.count == 1)
            model.clearRecentHouses()
            #expect(model.recentHouseEntries.isEmpty)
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

        /// What is still being written into the house's pieces would land in the folder left (decision 1935).
        @Test func switchingWaitsForThePiecesBeingWritten() async throws {
            let model = try await openLivingRect()
            model.attachesUnderWay = 1
            #expect(!model.canSwitchHouse)
            await model.moveHouse(to: house.url.deletingLastPathComponent().appending(path: "Elsewhere"))
            #expect(model.notice?.message == StudioModel.houseBusy)
            model.attachesUnderWay = 0
            #expect(model.canSwitchHouse)
            model.rugImagesUnderWay = 1
            #expect(!model.canSwitchHouse)
            model.rugImagesUnderWay = 0
            model.isDeletingPiece = true
            #expect(!model.canSwitchHouse)
            model.isDeletingPiece = false
            #expect(model.canSwitchHouse)
        }

        /// File > Move House to Folder… comes back on when the attach ends, so its end must be observed.
        @Test func theMenuHearsThatAnAttachEnded() async throws {
            let model = try await openLivingRect()
            model.attachesUnderWay = 1
            let changes = Mutex(0)
            withObservationTracking {
                _ = model.canSwitchHouse
            } onChange: {
                changes.withLock { $0 += 1 }
            }
            model.attachesUnderWay = 0
            #expect(changes.withLock { $0 } == 1)
        }

        /// Nothing that writes into the house starts while it moves, and each says why (decision 1935).
        @Test func nothingWritesIntoTheHouseWhileItMoves() async throws {
            let model = try await openLivingRect()
            let room = try otherMac().room()
            let pieces = try PieceCatalog(house: house).pieces()
            let piece = try #require(pieces.first)
            let source = house.url.deletingLastPathComponent().appending(path: "dropped.usdz")
            try (Data([0x50, 0x4B, 0x03, 0x04]) + Data(repeating: 1, count: 60)).write(to: source)
            #expect(model.canOpenNewPiece && model.canImportCapture && model.canImport)
            model.isMovingHouse = true
            #expect(!model.canOpenNewPiece && !model.canImportCapture && !model.canImport)
            #expect(model.sheetBlock(besides: nil) == StudioModel.houseMoving)
            #expect(!model.canSend)

            func refused(_ name: String) {
                #expect(model.notice?.message == StudioModel.houseMoving, "\(name)")
                model.notice = nil
            }
            try model.setStatus(piece.status == .owned ? .considering : .owned, of: piece.id)
            refused("setStatus")
            await model.attachModel(from: source, to: piece.id)
            refused("attachModel")
            try model.detachModel(from: piece.id)
            refused("detachModel")
            model.roomTrash = try temporaryTrash()
            await model.deleteVariant("no-lamps")
            refused("deleteVariant")
            await model.addImportFurniture()
            refused("addImportFurniture")
            #expect(model.startListing(url: URL(string: "https://example.com/chair")!) == nil)
            refused("startListing")
            #expect(model.listingRows.isEmpty)

            #expect(try PieceCatalog(house: house).pieces() == pieces)
            #expect(try otherMac().manifest().variants.contains { $0.name == "no-lamps" })
            #expect(try otherMac().room() == room)
        }

        /// A sheet up when the move began keeps what was typed and says why Save did nothing.
        @Test func aPieceIsNotSavedWhileTheHouseMoves() async throws {
            let model = try await openLivingRect()
            let pieces = try PieceCatalog(house: house).pieces()
            model.openPiece(try #require(pieces.first).id)
            model.pieceSheet?.form.name = "Renamed Meanwhile"
            model.isMovingHouse = true
            await model.savePieceSheet()
            #expect(model.pieceSheet?.saveProblem == StudioModel.houseMoving)
            #expect(model.pieceSheet?.form.name == "Renamed Meanwhile")
            #expect(try PieceCatalog(house: house).pieces() == pieces)
            model.isMovingHouse = false
            await model.savePieceSheet()
            #expect(try PieceCatalog(house: house).pieces().first?.name == "Renamed Meanwhile")
        }

        /// An answer on a room's checklist is refused as well.
        @Test func noAnswerIsWrittenWhileTheHouseMoves() async throws {
            let model = try await openLivingRect()
            let before = try otherMac().room()
            model.annotateRoom("living-rect")
            model.isMovingHouse = true
            await model.answer(.ceilingHeight(before.ceilingHeight + 0.1))
            #expect(model.notice?.message == StudioModel.houseMoving)
            #expect(try otherMac().room() == before)
        }

        // MARK: Choices of products kept by the house's folder name (decision 1937)

        private func dollars(_ amount: Double) -> Money { Money(amount: Decimal(amount), currency: "USD") }

        /// The pins and budgets are keyed by the folder's name, so they follow the house to its new one.
        @Test func pinsAndBudgetsFollowAMovedHouse() async throws {
            let (location, cleanup) = try madeUpLocation()
            defer { cleanup() }
            let store = SuggestionStore(dataDirectory: try temporaryDirectory())
            let old = SuggestionLayoutKey(house: "house", room: "living-rect", variant: "good")
            #expect(house.url.lastPathComponent == old.house)
            try store.setPin("MU-0001", for: old.item("sofa-1"), keepingItems: ["sofa-1"])
            try store.setBudget(dollars(900), for: old.item("rug-1"))
            try store.setRoomBudget(dollars(6000), for: old)
            let model = try await openLivingRect()
            model.houseLocation = location
            model.suggestionStore = store
            var switched: House?
            var pinsAtSwitch: [String: String]?
            let new = SuggestionLayoutKey(house: "House", room: "living-rect", variant: "good")
            model.switchHouse = {
                switched = $0
                pinsAtSwitch = try? store.pins(for: new)
            }
            let destination = house.url.deletingLastPathComponent().appending(path: "Shared/House")
            await model.moveHouse(to: destination)
            #expect(switched?.url == destination)
            #expect(model.notice == nil)
            // In place before the new window reads them.
            #expect(pinsAtSwitch == ["sofa-1": "MU-0001"])
            #expect(try store.budget(for: new.item("rug-1")) == dollars(900))
            #expect(try store.roomBudget(for: new) == dollars(6000))
            #expect(try store.pins(for: old).isEmpty)
        }

        /// Pins that could not be kept with the house are said in the next window, and the house has moved.
        @Test func pinsThatCannotFollowAreSaid() async throws {
            let store = SuggestionStore(dataDirectory: try temporaryDirectory())
            let old = SuggestionLayoutKey(house: "house", room: "living-rect", variant: "good")
            try store.setPin("MU-0001", for: old.item("sofa-1"), keepingItems: ["sofa-1"])
            try Data("not JSON".utf8).write(to: store.pinsFile)
            let model = try await openLivingRect()
            model.suggestionStore = store
            var switched: House?
            model.switchHouse = { switched = $0 }
            await model.moveHouse(to: house.url.deletingLastPathComponent().appending(path: "Our House"))
            #expect(switched?.url.lastPathComponent == "Our House")
            let said = try #require(model.nextWindowNotice?.message)
            #expect(said.contains("Some pinned products and budgets couldn't be kept"))
        }

        /// A move that is refused leaves them where they are.
        @Test func pinsStayWhenTheMoveIsRefused() async throws {
            let store = SuggestionStore(dataDirectory: try temporaryDirectory())
            let old = SuggestionLayoutKey(house: "house", room: "living-rect", variant: "good")
            try store.setPin("MU-0001", for: old.item("sofa-1"), keepingItems: ["sofa-1"])
            let model = try await openLivingRect()
            model.suggestionStore = store
            let destination = house.url.deletingLastPathComponent().appending(path: "Full")
            try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
            try Data("keep".utf8).write(to: destination.appending(path: "notes.txt"))
            await model.moveHouse(to: destination)
            #expect(try store.pins(for: old) == ["sofa-1": "MU-0001"])
        }

        /// A piece saved after the house's folder was renamed in Finder says so and stays in the sheet, and nothing is
        /// made at the old place (decision 1936).
        @Test func aPieceSavedAfterTheFolderWasRenamedSaysSo() async throws {
            let model = try await openLivingRect()
            let id = try #require(model.pieces.first).id
            model.openPiece(id)
            try FileManager.default.moveItem(
                at: house.url, to: house.url.deletingLastPathComponent().appending(path: "Renamed"))
            await model.savePieceSheet()
            #expect(model.pieceSheet?.pieceID == id)
            #expect(model.pieceSheet?.saveProblem == HouseError.folderMoved(path: house.url.path).description)
            #expect(!FileManager.default.fileExists(atPath: house.url.path))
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
