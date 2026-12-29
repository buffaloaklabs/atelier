#if os(macOS)
    import AtelierCore
    import Foundation
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// The finish sheet and the covering sheet stay up until their write has succeeded, with what was typed (decisions
    /// 1848 to 1851).
    @MainActor
    struct StudioKeptSheetsTests {
        private let house: House

        init() throws {
            house = try smallFixtureHouse()
        }

        private let oak = SurfaceFinish(
            kind: .wood, color: LabColor(l: 62, a: 8, b: 28), name: "White oak", source: .lab)
        private let sage = SurfaceFinish(kind: .paint, name: "Sage", source: .hex)

        private func open(_ slug: String = "living-rect") async throws -> StudioModel {
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom(slug)
            await model.waitForVariants()
            return model
        }

        /// Another Mac's finishes, written to the room on disk.
        private func theyFinish(_ surfaces: RoomSurfaces?) throws {
            let store = try house.store(forRoom: "living-rect")
            let before = try store.room()
            try store.replaceRoom(
                with: try before.answering(.surfaces(surfaces)), expecting: before,
                recording: HistoryEntry(
                    timestamp: Date(), variant: "good", roomAnswer: .surfaces(surfaces), actor: .user))
        }

        /// Runs `body` while nothing can be written in the room's folder.
        private func unwritable(_ slug: String, _ body: () async throws -> Void) async throws {
            let path = try house.store(forRoom: slug).url.path
            try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: path)
            defer { try? FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: path) }
            try await body()
        }

        @Test func aRefusedFinishKeepsTheSheet() async throws {
            let model = try await open()
            model.openFinishSheet(.room, .walls)
            let id = try #require(model.finishSheet?.id)
            try await unwritable("living-rect") {
                await model.saveFinishSheet(RoomSurfaces(walls: sage))?.value
            }
            #expect(model.finishSheet?.id == id)
            #expect(model.notice == nil)
            await model.saveFinishSheet(RoomSurfaces(walls: sage))?.value
            #expect(model.finishSheet == nil)
            #expect(try house.store(forRoom: "living-rect").room().surfaces?.walls == sage)
        }

        @Test func aFinishOvertakenKeepsTheSheetOverTheFreshRoom() async throws {
            let model = try await open()
            model.openFinishSheet(.room, .walls)
            let theirs = RoomSurfaces(floor: oak)
            try theyFinish(theirs)
            await model.saveFinishSheet(RoomSurfaces(walls: sage))?.value
            #expect(model.finishSheet?.start == theirs)
            #expect(try house.store(forRoom: "living-rect").room().surfaces == theirs)
            #expect(model.notice == nil)
        }

        @Test func aRefusedBuiltInFinishKeepsTheSheet() async throws {
            let model = try await open("dining-cabinets")
            let room = try #require(model.session?.room.room)
            model.openBuiltInFinishSheet(row: try #require(BuiltInFinishes.rows(in: room).first))
            let scope = try #require(model.finishSheet?.scope(in: room))
            try await unwritable("dining-cabinets") { await model.saveBuiltInFinish(sage, scope: scope) }
            #expect(model.finishSheet != nil)
            #expect(model.notice == nil)
        }

        // MARK: The next Save

        /// Walls finished one by one on both Macs: only the wall both finished is replaced by the second Save, and it is
        /// named; the walls and the floor finished there alone stay (decision 1849).
        @Test func aSecondSaveReplacesOnlyTheRowsTheOwnerChanged() async throws {
            let model = try await open()
            await model.setRoomSurfaces(
                RoomSurfaces(wallFinishes: [WallFinish(wallID: "wall-1", finish: oak)]), replacing: nil)
            model.openFinishSheet(.room, .walls)
            var typed = FinishForm(nil)
            typed.name = "Typed"
            model.finishSheet?.draft.own["wall-1"] = typed
            model.finishSheet?.draft.own["wall-2"] = typed
            let theirs = RoomSurfaces(
                floor: oak,
                wallFinishes: [
                    WallFinish(wallID: "wall-1", finish: oak), WallFinish(wallID: "wall-2", finish: sage),
                    WallFinish(wallID: "wall-3", finish: sage),
                ])
            try theyFinish(theirs)
            await model.saveOpenFinishSheet()?.value
            #expect(try house.store(forRoom: "living-rect").room().surfaces == theirs)
            let sheet = try #require(model.finishSheet)
            #expect(sheet.draft.own["wall-1"] == typed && sheet.draft.own["wall-2"] == typed)
            #expect(sheet.draft.own["wall-3"] == FinishForm(sage) && !sheet.isSaving)
            #expect(
                sheet.refusal
                    == "Updated from another Mac. The finishes changed there while you were choosing, so nothing was "
                    + "saved yet. Save again to replace the finish of wall-2 with yours. Everything else stays as it "
                    + "is there.")
            await model.saveOpenFinishSheet()?.value
            #expect(model.finishSheet == nil && model.notice == nil)
            let saved = try #require(try house.store(forRoom: "living-rect").room().surfaces)
            #expect(saved.floor == oak)
            #expect(saved.wallFinishes.map(\.finish.name) == ["Typed", "Typed", "Sage"])
        }

        @Test func aRebaseDropsWallsThatAreGoneAndKeepsAClearedRow() throws {
            let start = RoomSurfaces(walls: oak, wallFinishes: [WallFinish(wallID: "wall-1", finish: oak)])
            var draft = SurfaceFinishDraft(start)
            draft.walls = nil
            draft.own["wall-4"] = FinishForm(sage)
            let fresh = RoomSurfaces(walls: sage)
            let rebase = draft.rebase(from: start, to: fresh, part: .walls, wallIDs: ["wall-1", "wall-2", "wall-3"])
            #expect(draft == SurfaceFinishDraft(nil))
            #expect(rebase == .init(keepsAny: true, replaced: ["all walls"], dropped: ["wall-4"]))
            #expect(KeptSheetText.finishes(rebase, changed: true).contains("wall-4 is no longer in this room"))
            // The same finish chosen on both is no conflict.
            var same = SurfaceFinishDraft(nil)
            same.floor = FinishForm(oak)
            #expect(
                same.rebase(from: nil, to: RoomSurfaces(floor: oak), part: .floor, wallIDs: [])
                    == SurfaceFinishDraft.Rebase())
        }

        /// A wall taken out of the room while its row is selected: nothing is selected, and nothing crashes.
        @Test func aGoneWallIsNoLongerSelected() async throws {
            let model = try await open()
            model.openFinishSheet(.room, .walls)
            model.finishSheet?.selectedWallID = "wall-9"
            model.finishSheet?.draft.own["wall-9"] = FinishForm(sage)
            await model.saveFinishSheet(
                RoomSurfaces(wallFinishes: [WallFinish(wallID: "wall-9", finish: sage)]))?.value
            let sheet = try #require(model.finishSheet)
            #expect(sheet.selectedWallID == nil && sheet.draft.own.isEmpty)
            #expect(sheet.refusal?.contains("wall-9 is no longer in this room") == true)
        }

        @Test func aProposalChangedOnDiskIsTakenAndSavedOver() async throws {
            let model = try await open()
            model.openFinishSheet(.layout, .walls)
            var typed = FinishForm(nil)
            typed.name = "Typed"
            model.finishSheet?.draft.walls = typed
            let store = try house.store(forRoom: "living-rect")
            var theirs = try store.layout(variant: "good")
            theirs.proposedSurfaces = RoomSurfaces(floor: oak)
            try store.save(layout: theirs, variant: "good")
            await model.saveOpenFinishSheet()?.value
            #expect(model.finishSheet?.start == RoomSurfaces(floor: oak) && model.finishSheet?.draft.walls == typed)
            #expect(model.finishSheet?.refusal?.contains("Save again to add yours") == true && model.notice == nil)
            await model.saveOpenFinishSheet()?.value
            #expect(model.finishSheet == nil && model.notice == nil)
            let saved = try store.layout(variant: "good").proposedSurfaces
            #expect(saved?.floor == oak && saved?.walls?.name == "Typed")
        }

        @Test func aBuiltInsSecondSaveFinishesWhatIsLeft() async throws {
            let model = try await open("dining-cabinets")
            let room = try #require(model.session?.room.room)
            let row = try #require(BuiltInFinishes.rows(in: room).first { $0.id.hasSuffix("/baseCabinet") })
            model.openBuiltInFinishSheet(row: row)
            var typed = FinishForm(nil)
            typed.name = "Typed"
            model.finishSheet?.builtIn?.form = typed
            let store = try house.store(forRoom: "dining-cabinets")
            var theirs = try store.room()
            theirs.fixedFeatures.removeAll { $0.id == "baseCabinet-4" }
            try store.replaceRoom(
                with: theirs, expecting: try store.room(),
                recording: HistoryEntry(
                    timestamp: Date(), variant: "good", roomAnswer: .ceilingHeight(theirs.ceilingHeight), actor: .user))
            await model.saveOpenFinishSheet()?.value
            #expect(model.finishSheet?.builtIn?.form == typed)
            #expect(model.finishSheet?.refusal?.contains("baseCabinet-4 is no longer in this room") == true)
            await model.saveOpenFinishSheet()?.value
            #expect(model.finishSheet == nil)
            #expect(try store.room().fixedFeature("baseCabinet-1")?.bodyFinish?.name == "Typed")
        }

        // MARK: While an image is stored

        /// Save writes nothing while an image is being stored for a form, and writes that image once it is (decision 1947).
        @Test func aSaveWaitsForTheImageBeingStored() async throws {
            let model = try await open()
            let earlier = SurfaceImage(digest: String(repeating: "1a", count: 32), fileExtension: .png)
            let corrected = SurfaceImage(digest: String(repeating: "2b", count: 32), fileExtension: .png)
            let store = try house.store(forRoom: "living-rect")
            let before = try store.room()
            model.openFinishSheet(.room, .walls)
            var form = FinishForm(sage)
            form.image = earlier
            model.finishSheet?.draft.walls = form
            let ticket = try #require(model.finishSheet?.ticket(row: nil))
            let begun = model.finishSheet?.beginImage(for: ticket)
            let work = try #require(begun)
            #expect(model.finishSheet?.isStoringImage == true)
            #expect(model.saveOpenFinishSheet() == nil)
            #expect(model.finishSheet?.isSaving == false)
            #expect(try store.room() == before)
            model.finishSheet?.draft.walls?.image = corrected
            model.finishSheet?.endImage(work)
            await model.saveOpenFinishSheet()?.value
            #expect(model.finishSheet == nil)
            #expect(try store.room().surfaces?.walls?.image == corrected)
        }

        /// The newest image begun for a row is the one it takes; another row's, a cleared form's and another sheet's are
        /// apart (decision 1947).
        @Test func onlyTheNewestImageOfARowIsTaken() async throws {
            let model = try await open()
            model.openFinishSheet(.room, .walls)
            var sheet = try #require(model.finishSheet)
            let (all, one) = (sheet.ticket(row: nil), sheet.ticket(row: "wall-1"))
            let begun = [sheet.beginImage(for: all), sheet.beginImage(for: one), sheet.beginImage(for: all)]
            let first = try #require(begun[0])
            let wall = try #require(begun[1])
            let second = try #require(begun[2])
            #expect(!sheet.takes(first) && sheet.takes(second) && sheet.takes(wall))
            sheet.endImage(second)
            #expect(!sheet.takes(first) && sheet.isStoringImage)
            sheet.noteCleared(row: "wall-1")
            let afterClearing = sheet.beginImage(for: one)
            #expect(!sheet.takes(wall) && afterClearing == nil)
            sheet.endImage(first)
            sheet.endImage(wall)
            #expect(!sheet.isStoringImage)
            var other = FinishSheetState(target: .room, surface: .walls)
            let elsewhere = other.beginImage(for: all)
            #expect(elsewhere == nil)
        }

        // MARK: While a save runs

        @Test func aSecondPressAndCancelDoNothingDuringASave() async throws {
            let model = try await open()
            let store = try house.store(forRoom: "living-rect")
            let lines = try store.history().count
            model.openFinishSheet(.room, .floor)
            model.finishSheet?.draft.floor = FinishForm(oak)
            let save = try #require(model.saveOpenFinishSheet())
            #expect(model.finishSheet?.isSaving == true && model.houseWriteUnderWay != nil)
            #expect(model.saveOpenFinishSheet() == nil)
            model.dismissFinishSheet()
            #expect(model.finishSheet != nil)
            await save.value
            #expect(model.finishSheet == nil)
            #expect(try store.history().count == lines + 1)
        }

        /// Another layout chosen while a save that fails runs: the sheet goes, and the notice says it.
        @Test func aFailedSaveWhoseSheetIsGoneIsANotice() async throws {
            let model = try await open()
            model.openFinishSheet(.room, .floor)
            try await unwritable("living-rect") {
                let save = model.saveFinishSheet(RoomSurfaces(floor: oak))
                model.selectVariant("no-lamps")
                #expect(model.finishSheet == nil)
                await save?.value
            }
            #expect(model.finishSheet == nil && model.notice?.message == BuiltInText.cannotReachRoom)
        }

        @Test func aQuitIsGivenUpWhenTheSaveWasNotWritten() async throws {
            let model = try await open()
            model.openFinishSheet(.room, .floor)
            try await unwritable("living-rect") {
                let save = model.saveFinishSheet(RoomSurfaces(floor: oak))
                #expect(await !model.finishHouseWrites(bound: .seconds(60), clock: ContinuousClock()))
                await save?.value
            }
            #expect(model.finishSheet?.refusal != nil && !model.quitWaitsForHouse)
            #expect(await model.finishHouseWrites(bound: .seconds(60), clock: ContinuousClock()))
            let save = model.saveFinishSheet(RoomSurfaces(floor: oak))
            #expect(await model.finishHouseWrites(bound: .seconds(60), clock: ContinuousClock()))
            await save?.value
        }

        // MARK: The covering sheet

        private func theyCover(_ coverings: [OpeningCovering]?) throws {
            let store = try house.store(forRoom: "living-rect")
            let before = try store.room()
            try store.replaceRoom(
                with: try before.answering(.coverings(coverings)), expecting: before,
                recording: HistoryEntry(
                    timestamp: Date(), variant: "good", roomAnswer: .coverings(coverings), actor: .user))
        }

        private let roller = WindowCovering(type: .roller, mount: .inside, source: .lab)

        @Test func aRefusedCoveringKeepsTheSheet() async throws {
            let model = try await open()
            model.openCoveringSheet(.room, openingID: "window-1")
            let typed = LayeredCoveringForm(covering: roller)
            model.coveringSheet?.form = typed
            try await unwritable("living-rect") { await model.saveOpenCoveringSheet()?.value }
            #expect(model.coveringSheet?.form == typed && model.coveringSheet?.isSaving == false)
            #expect(model.coveringSheet?.refusal == BuiltInText.cannotReachRoom && model.notice == nil)
            await model.saveOpenCoveringSheet()?.value
            #expect(model.coveringSheet == nil && model.roomCoverings?.map(\.openingID) == ["window-1"])
        }

        @Test(arguments: [CoveringSheetState.Target.room, .layout])
        func aSecondCoveringSaveReplacesOnlyItsOpening(target: CoveringSheetState.Target) async throws {
            let model = try await open()
            model.openCoveringSheet(target, openingID: "window-1")
            let typed = LayeredCoveringForm(covering: roller)
            model.coveringSheet?.form = typed
            let honeycomb = WindowCovering(type: .honeycomb, mount: .inside, source: .lab)
            let theirs = ["window-1", "window-2"].map { OpeningCovering(openingID: $0, covering: honeycomb) }
            let store = try house.store(forRoom: "living-rect")
            if target == .room {
                try theyCover(theirs)
            } else {
                var layout = try store.layout(variant: "good")
                layout.proposedCoverings = theirs
                try store.save(layout: layout, variant: "good")
            }
            await model.saveOpenCoveringSheet()?.value
            #expect(model.coveringSheet?.form == typed && model.coveringSheet?.start == theirs)
            #expect(model.coveringSheet?.refusal?.contains("replace window-1's covering with yours") == true)
            await model.saveOpenCoveringSheet()?.value
            #expect(model.coveringSheet == nil && model.notice == nil)
            let saved =
                try target == .room ? store.room().coverings : store.layout(variant: "good").proposedCoverings
            #expect(saved?.map(\.covering.type) == [.roller, .honeycomb])
        }

        /// A door whose glass was taken out while its sheet was up can take no covering: said, and nothing written.
        @Test func anOpeningThatTakesNoCoveringIsSaid() async throws {
            let model = try await open()
            await model.setGlazed(openingID: "door-1", true)
            model.openCoveringSheet(.room, openingID: "door-1")
            model.coveringSheet?.form = LayeredCoveringForm(
                covering: WindowCovering(type: .roller, mount: .onDoor, source: .lab))
            let store = try house.store(forRoom: "living-rect")
            let before = try store.room()
            let answer = RoomAnswer.glazed(openingID: "door-1", glazed: false)
            try store.replaceRoom(
                with: try before.answering(answer), expecting: before,
                recording: HistoryEntry(timestamp: Date(), variant: "good", roomAnswer: answer, actor: .user))
            await model.saveOpenCoveringSheet()?.value
            #expect(model.coveringSheet?.refusal?.contains("door-1 can no longer take a covering") == true)
            #expect(try store.room().coverings == nil)
        }

        /// `--save-sheet`'s two values each leave the sheet up with its words, for the screenshots.
        @Test(arguments: [SheetSaveLaunch.refused, .changed])
        func aLaunchShowsASaveNotWritten(launch: SheetSaveLaunch) async throws {
            let model = try await open()
            model.openFinishSheet(.room, .walls)
            model.finishSheet?.selectedWallID = "wall-3"
            await model.launchSheetSave(launch)
            #expect(model.finishSheet?.refusal != nil)
            #expect(model.finishSheet?.draft.own["wall-3"]?.name == "Made-up Dusk Blue")
            let options = try StudioLaunchOptions.parse([
                "app", "--fixture-house", "/tmp/x", "--room", "living-rect", "--finish-sheet", "walls", "--save-sheet",
                launch.rawValue,
            ])
            #expect(options.saveSheet == launch)
            #expect(throws: StudioLaunchOptions.ParseError.self) {
                try StudioLaunchOptions.parse(["app", "--fixture-house", "/tmp/x", "--save-sheet", launch.rawValue])
            }
        }
    }
#endif
