#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation
    import Testing

    @testable import AtelierStudioUI

    /// The inspector's History group in a fixture house (decision 1527).
    @MainActor
    struct StudioHistoryTests {
        private let house: House

        init() throws {
            house = try smallFixtureHouse()
        }

        private func open(_ variant: String = "good") async -> StudioModel {
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom("living-rect")
            model.selectVariant(variant)
            await model.waitForVariants()
            return model
        }

        /// The steps shown once the last read lands.
        private func shown(_ model: StudioModel) async -> [[String]]? {
            await model.waitForHistory()
            return model.shownHistory?.history?.steps.map { HistoryText.lines($0) }
        }

        @Test func nothingIsReadWhileTheGroupIsClosed() async {
            let model = await open()
            await model.apply(.lock(itemID: "sofa-1"))
            #expect(model.historyTask == nil && model.shownHistory == nil)
            model.showsHistory = true
            #expect(await shown(model) == [["Locked sofa-1"]])
        }

        @Test func anEditAnUndoAndARedoEachAddAStep() async {
            let model = await open()
            model.showsHistory = true
            #expect(await shown(model) == [])
            await model.apply(.lock(itemID: "sofa-1"))
            #expect(await shown(model) == [["Locked sofa-1"]])
            await model.undo()
            #expect(await shown(model)?.first == ["Undid: Locked sofa-1"])
            await model.redo()
            #expect(await shown(model) == [["Redid: Locked sofa-1"], ["Undid: Locked sofa-1"], ["Locked sofa-1"]])
            await model.setRoomType(.bedroom)
            let changed = "Changed the room type from Living room to Bedroom"
            #expect(await shown(model)?.first == [changed])
            await model.undo()
            #expect(await shown(model)?.first == ["Undid: \(changed)"])
            await model.redo()
            #expect(await shown(model)?.first == ["Redid: \(changed)"])
        }

        /// Restore to Here is offered on a layout edit made since the layout was opened, puts it back as one step to
        /// undo, and says why when it cannot (decision 1772).
        @Test func aStepIsRestored() async throws {
            let model = await open()
            model.showsHistory = true
            let original = try #require(model.session?.layout)
            await model.apply(.lock(itemID: "sofa-1"))
            let locked = try #require(model.session?.layout)
            await model.setRoomType(.bedroom)
            await model.apply(.remove(itemID: "armchair-1"))
            _ = await shown(model)
            let steps = try #require(model.shownHistory?.history?.steps)
            // The newest is the layout as it is, and the second the room's.
            #expect(steps.map(model.offersRestore) == [false, false, true])
            #expect(!model.hasStepsNotRestorable(steps))
            await model.restoreHistory(to: steps[2])
            #expect(model.session?.layout == locked && model.notice == nil)
            #expect(model.session?.room.room.roomType == .bedroom)
            #expect(await shown(model)?.count == 4)
            #expect(await shown(model)?.first == ["Restored an earlier layout"])
            await model.undo()
            #expect(await shown(model)?.first == ["Undid: Restored an earlier layout"])
            #expect(model.session?.layout.item("armchair-1") == nil)
            await model.undo()
            #expect(model.session?.layout == locked && original != locked)
        }

        @Test func aStepOfAnEarlierLaunchIsNotOffered() async throws {
            let first = await open()
            await first.apply(.lock(itemID: "sofa-1"))
            await first.apply(.lock(itemID: "armchair-1"))
            let model = await open()
            model.showsHistory = true
            _ = await shown(model)
            let steps = try #require(model.shownHistory?.history?.steps)
            #expect(steps.count == 2 && !steps.contains(where: model.offersRestore))
            #expect(model.hasStepsNotRestorable(steps))
            let layout = model.session?.layout
            await model.restoreHistory(to: steps[1])
            #expect(model.session?.layout == layout)
            #expect(model.notice?.message == HistoryText.notRestorable)
        }

        @Test func aStepTheRoomNoLongerFitsSaysSo() async throws {
            let store = try house.store(forRoom: "living-rect")
            func glass(_ glazed: Bool) throws -> PreparedRoom {
                let room = try store.room()
                let answer = RoomAnswer.glazed(openingID: "door-1", glazed: glazed)
                try store.replaceRoom(
                    with: try room.answering(answer), expecting: room,
                    recording: HistoryEntry(timestamp: Date(), variant: "good", roomAnswer: answer, actor: .user))
                return try PreparedRoom(try store.room())
            }
            _ = try glass(true)
            let model = await open()
            let covering = OpeningCovering(
                openingID: "door-1", covering: WindowCovering(type: .roller, mount: .outside, source: .lab))
            await model.apply(.setCoverings([covering]))
            await model.apply(.setCoverings(nil))
            await model.roomChanged(to: try glass(false), slug: "living-rect")
            model.showsHistory = true
            _ = await shown(model)
            let step = try #require(model.shownHistory?.history?.steps.first(where: model.offersRestore))
            let layout = model.session?.layout
            await model.restoreHistory(to: step)
            #expect(model.session?.layout == layout)
            #expect(model.notice?.message == HistoryText.restoreNoLongerFits)
        }

        /// Another layout's steps are never shown for the one selected, not even until its own are read.
        @Test func anotherLayoutsHistoryIsNotShown() async {
            let model = await open()
            model.showsHistory = true
            await model.apply(.lock(itemID: "sofa-1"))
            #expect(await shown(model)?.count == 1)
            model.selectVariant("no-lamps")
            #expect(model.shownHistory == nil)
            #expect(await shown(model) == [])
        }

        /// iCloud may bring the lines after the layout, so the file's own change reads them, with no layout read again.
        @Test func anotherMacsLinesAreRead() async throws {
            let model = await open()
            let watcher = StandInHouseWatcher()
            model.watchHouse(with: watcher)
            model.showsHistory = true
            #expect(await shown(model) == [])
            let session = model.session?.layout
            try house.store(forRoom: "living-rect").append(
                HistoryEntry(timestamp: Date(), variant: "good", operation: .lock(itemID: "sofa-1"), actor: .user))
            model.houseChanged(.history(slug: "living-rect"))
            await model.waitForHouseChanges()
            #expect(await shown(model) == [["Locked sofa-1"]])
            #expect(model.session?.layout == session && model.notice == nil)
        }

        @Test func earlierStepsAreReadAPageAtATime() async throws {
            let model = await open()
            let start = Date()
            try house.store(forRoom: "living-rect").append(
                (0..<LayoutHistory.pageSize + 5).map {
                    HistoryEntry(
                        timestamp: start.addingTimeInterval(Double($0)), variant: "good",
                        operation: .lock(itemID: "a"), actor: .user)
                })
            model.showsHistory = true
            #expect(await shown(model)?.count == LayoutHistory.pageSize)
            #expect(model.canShowEarlierHistory)
            model.showEarlierHistory()
            #expect(await shown(model)?.count == LayoutHistory.pageSize + 5)
            #expect(!model.canShowEarlierHistory)
            // Another layout starts from one page again.
            model.selectVariant("no-lamps")
            #expect(model.historyLimit == LayoutHistory.pageSize)
        }

        @Test func aHistoryThatCannotBeReadSaysSo() async throws {
            let model = await open()
            try FileManager.default.removeItem(
                at: house.store(forRoom: "living-rect").url.appending(path: "history.jsonl"))
            model.showsHistory = true
            await model.waitForHistory()
            #expect(model.shownHistory?.history == nil && model.shownHistory?.problem != nil)
        }
    }
#endif
