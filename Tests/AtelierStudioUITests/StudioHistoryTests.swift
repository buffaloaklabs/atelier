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
            #expect(await shown(model)?.first == ["Unlocked sofa-1"])
            await model.redo()
            #expect(await shown(model) == [["Locked sofa-1"], ["Unlocked sofa-1"], ["Locked sofa-1"]])
            await model.setRoomType(.bedroom)
            #expect(await shown(model)?.first == ["Changed the room type from Living room to Bedroom"])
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
