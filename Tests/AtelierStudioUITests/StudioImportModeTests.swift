#if os(macOS)
    import AtelierCore
    import Foundation
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// The import mode in the model: importing, adding, answering, and open layouts following the room
    /// (decisions 360 to 363). Made-up files only.
    @MainActor
    struct StudioImportModeTests {
        private let house: House
        private let hinged = DoorSwing(style: .hinged, hinge: .nearStart, direction: .inward)

        init() throws {
            house = try smallFixtureHouse()
        }

        private func fixture(_ name: String) throws -> Room {
            try fixtureCatalog.room(name).validated()
        }

        /// A made-up `plan.xml` of `living-rect` and `bedroom-rect`, with the traps when asked.
        private func plan(traps: Bool = false) throws -> URL {
            let folder = try temporaryDirectory().appending(path: "export")
            let rooms = [try fixture("living-rect"), try fixture("bedroom-rect")]
            try (traps ? SyntheticMagicPlanExport.withTraps(rooms) : .row(of: rooms)).write(to: folder)
            return folder
        }

        private func model(selecting room: String? = "living-rect") async -> StudioModel {
            let model = StudioModel(house: house, playbook: nil)
            if let room {
                model.selectRoom(room)
                await model.waitForVariants()
            }
            return model
        }

        /// The model with the made-up plan imported and `index` added as `name`, its checklist shown.
        private func added(_ index: Int = 0, name: String = "Made-up Living", traps: Bool = false) async throws
            -> StudioModel
        {
            let model = await model()
            await model.importFile(at: try plan(traps: traps))
            await model.addFoundRoom(index, name: name, ceilingHeight: 2.44, roomType: .unspecified)
            return model
        }

        private func index(of name: String, in model: StudioModel) throws -> Int {
            try #require(model.importReview?.record.rooms.firstIndex { $0.name == name })
        }

        @Test func importingAFolderShowsItsRooms() async throws {
            let model = await model()
            await model.importFile(at: try plan())
            #expect(model.mode == .importing)
            #expect(model.imports.count == 1)
            let review = try #require(model.importReview)
            #expect(review.selectedRoom == 0)
            #expect(review.scene.elements.contains { $0.style == .wall })
            #expect(review.record.rooms.map(\.name) == ["Living Room", "Bedroom"])
        }

        @Test func addingAFoundRoomPutsItInTheSidebar() async throws {
            let model = try await added()
            let entry = try #require(model.rooms.first { $0.id == "made-up-living" })
            let room = try house.store(forRoom: "made-up-living").room()
            #expect(entry.gapCount == room.annotationGaps.count)
            #expect(entry.gapCount > 0)
            #expect(model.annotation?.slug == "made-up-living")
            #expect(model.mode == .importing)
        }

        @Test func confirmingAProposalIsAnAnswer() async throws {
            let model = try await added()
            let state = try #require(model.annotation)
            let row = try #require(state.checklist.row("door-1"))
            #expect(row.proposal == .swing(hinged))
            #expect(try house.store(forRoom: "made-up-living").room().opening("door-1")?.swing == nil)
            await model.answer(.door(openingID: "door-1", kind: .door, swing: hinged))
            let room = try house.store(forRoom: "made-up-living").room()
            #expect(room.opening("door-1")?.swing == hinged)
            #expect(room.opening("door-1")?.origin == .annotated)
            #expect(!room.annotationGaps.contains(.doorWithoutSwing(openingID: "door-1")))
            #expect(try house.store(forRoom: "made-up-living").history().last?.roomAnswer != nil)
        }

        /// Add to House does not start while a rename is writing `house.json` (decision 418).
        @Test func addingWaitsForARename() async throws {
            let model = await model()
            await model.importFile(at: try plan())
            let rooms = try house.manifest().rooms
            // Rename House is off in the import mode, whose Add sheet the model cannot see.
            #expect(!model.canRenameHouse)
            model.isRenamingHouse = true
            await model.addFoundRoom(0, name: "Made-up Living", ceilingHeight: 2.44, roomType: .unspecified)
            #expect(try house.manifest().rooms == rooms)
            model.isRenamingHouse = false
            await model.addFoundRoom(0, name: "Made-up Living", ceilingHeight: 2.44, roomType: .unspecified)
            #expect(try house.manifest().rooms == rooms + ["made-up-living"])
        }

        @Test func aDefaultedValueIsUnconfirmed() async throws {
            let model = await model()
            await model.importFile(at: try plan(traps: true))
            await model.addFoundRoom(
                try index(of: "Made-up Bedroom", in: model), name: "Upstairs", ceilingHeight: 2.6, roomType: .bedroom)
            let state = try #require(model.annotation)
            let measure = state.checklist.open.filter { $0.group == .toMeasure }
            #expect(measure.contains { $0.id == "measure-window-1" })
            #expect(state.marks["window-1"] == .unconfirmed)
            // The room is usable: its layout opens and evaluates.
            model.endImport()
            await model.waitForVariants()
            #expect(model.selectedRoom == "upstairs")
            #expect(model.session != nil)
        }

        @Test func confirmingADefaultedValueUnchanged() async throws {
            let model = await model()
            await model.importFile(at: try plan(traps: true))
            await model.addFoundRoom(
                try index(of: "Made-up Bedroom", in: model), name: "Upstairs", ceilingHeight: 2.6, roomType: .bedroom)
            let room = try house.store(forRoom: "upstairs").room()
            let window = try #require(room.opening("window-1"))
            #expect(model.annotation?.unconfirmed.contains(.height(openingID: "window-1")) == true)
            await model.answer(.measurement(openingID: "window-1", sillHeight: nil, height: window.height))
            let after = try house.store(forRoom: "upstairs").room()
            #expect(after.opening("window-1")?.height == window.height)
            #expect(after.opening("window-1")?.origin == .annotated)
            #expect(model.annotation?.unconfirmed.contains(.height(openingID: "window-1")) == false)
            #expect(model.annotation?.checklist.row("measure-window-1") == nil)
            #expect(
                !ImportLibrary(house: house).pending(forRoom: "upstairs").unconfirmed.contains(
                    .height(openingID: "window-1")))
            #expect(try house.store(forRoom: "upstairs").history().count == 1)
        }

        @Test func correctingADefaultedValue() async throws {
            let model = await model()
            await model.importFile(at: try plan(traps: true))
            await model.addFoundRoom(
                try index(of: "Made-up Bedroom", in: model), name: "Upstairs", ceilingHeight: 2.6, roomType: .bedroom)
            await model.answer(.measurement(openingID: "window-1", sillHeight: nil, height: 1.1))
            #expect(try house.store(forRoom: "upstairs").room().opening("window-1")?.height == 1.1)
            #expect(model.annotation?.checklist.row("measure-window-1") == nil)
        }

        @Test func fixingAFoundRoomLetsItBeAdded() async throws {
            let model = await model()
            await model.importFile(at: try plan(traps: true))
            let laundry = try index(of: "Made-up Laundry", in: model)
            model.selectFoundRoom(laundry)
            let review = try #require(model.importReview)
            #expect(!review.found.canAdd)
            #expect(review.checklist.open.first?.group == .problem)
            let window = try #require(review.found.room.openings.first { $0.kind == .window })
            let roomsBefore = try house.rooms().count
            await model.fixFoundRoom(
                laundry,
                with: .measurement(
                    openingID: window.id, sillHeight: nil, height: review.found.room.ceilingHeight - window.sillHeight))
            #expect(model.importReview?.found.issues.isEmpty == true)
            #expect(model.importReview?.found.canAdd == true)
            #expect(try house.rooms().count == roomsBefore)
            await model.addFoundRoom(laundry, name: "Laundry", ceilingHeight: 2.0, roomType: .other)
            #expect(try house.rooms().count == roomsBefore + 1)
        }

        @Test func correctingTheCeilingAfterImportRescores() async throws {
            let model = await model()
            model.annotateRoom("living-rect", row: "ceilingHeight")
            #expect(model.annotation?.selectedRow == "ceilingHeight")
            let gaps = model.rooms.first { $0.id == "living-rect" }?.gapCount
            await model.answer(.ceilingHeight(2.7432))
            let room = try house.store(forRoom: "living-rect").room()
            #expect(room.ceilingHeight == 2.7432 && room.walls.allSatisfy { $0.height == 2.7432 })
            let session = try #require(model.sessions[StudioModel.key("living-rect", "good")])
            #expect(session.room.room.ceilingHeight == 2.7432)
            #expect(
                session.report
                    == RuleCatalog.standard.evaluate(
                        prepared: try PreparedRoom(room), layout: session.layout, mode: .full))
            #expect(model.rooms.first { $0.id == "living-rect" }?.gapCount == gaps)
        }

        @Test func loweringTheCeilingNamesTheLayoutsItBreaks() async throws {
            let store = try house.store(forRoom: "living-rect")
            // A ceiling light at the room's 2.44 m ceiling.
            try store.save(
                layout: try fixtureCatalog.layout(room: "living-rect", variant: "ceiling-light-off-center"),
                variant: "lit")
            let model = await model()
            model.annotateRoom("living-rect", row: "ceilingHeight")
            await model.answer(.ceilingHeight(2.2))
            #expect(try store.room().ceilingHeight == 2.2)
            let message = try #require(model.notice?.message)
            #expect(message.hasPrefix("The lower ceiling leaves"))
            #expect(message.contains("lit"))
            #expect(!message.contains("chair-in-door-swing"))  // it failed a hard rule before
        }

        @Test func theSidebarCountsDownAsGapsAreAnswered() async throws {
            let model = try await added()
            func count() -> Int? { model.rooms.first { $0.id == "made-up-living" }?.gapCount }
            let start = try #require(count())
            await model.setRoomType(.livingRoom, ofRoom: "made-up-living")
            #expect(count() == start - 1)
            await model.answer(.door(openingID: "door-1", kind: .door, swing: hinged))
            #expect(count() == start - 2)
            #expect(count() == 0)
        }

        @Test func theChecklistsRoomTypeIsTheInspectorsStep() async throws {
            let model = await model()
            model.annotateRoom("living-rect")
            await model.setRoomType(.bedroom, ofRoom: "living-rect")
            #expect(model.session?.undoName == "Change Room Type")
            #expect(try house.store(forRoom: "living-rect").history().last?.roomTypeChange?.to == .bedroom)

            let other = await self.model(selecting: nil)
            other.annotateRoom("bedroom-rect")
            await other.setRoomType(.homeOffice, ofRoom: "bedroom-rect")
            let line = try #require(try house.store(forRoom: "bedroom-rect").history().last)
            #expect(line.roomTypeChange == RoomTypeChange(from: .bedroom, to: .homeOffice))
            #expect(line.variant == (try house.store(forRoom: "bedroom-rect").manifest().activeVariant))
        }

        @Test func aRoomThatIsNotSelectedFollowsItsAnswer() async throws {
            let model = await model()
            let store = try house.store(forRoom: "living-rect")
            var room = try store.room()
            room.openings[0].swing = nil
            try store.replaceRoom(
                with: room, expecting: try store.room(),
                recording: HistoryEntry(
                    timestamp: Date(), variant: "good", roomAnswer: .ceilingHeight(2.44), actor: .user))
            model.reloadActiveVariant()
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.selectRoom("bedroom-rect")
            await model.waitForVariants()
            model.annotateRoom("living-rect")
            await model.answer(.door(openingID: "door-1", kind: .door, swing: hinged))
            let session = try #require(model.sessions[StudioModel.key("living-rect", "good")])
            #expect(session.room.room.opening("door-1")?.swing == hinged)
            model.endImport()
            await model.waitForVariants()
            #expect(model.selectedRoom == "living-rect")
            #expect(model.session?.room.room.opening("door-1")?.swing == hinged)
        }

        @Test func undoIsOffWhileImporting() async throws {
            let model = await model()
            await model.apply(.rotate(itemID: "reading-chair-1", yawDegrees: 90))
            model.selectedItemID = "reading-chair-1"
            #expect(model.canRemoveSelection)
            model.annotateRoom("living-rect")
            #expect(model.mode == .importing)
            #expect(!model.canRemoveSelection)
            #expect(!model.canRepair && !model.canImprove && !model.canChangeStyle)
            #expect(model.editsAreOff)
        }

        /// The toolbar's Undo and Redo ask for a step as the Edit menu's do, and the layout they would change is not on
        /// screen while a room's details are filled in (decision 1642).
        @Test func theToolbarUndoesNothingWhileImporting() async throws {
            let model = await model()
            await model.apply(.rotate(itemID: "reading-chair-1", yawDegrees: 90))
            let edited = try #require(model.session?.layout)
            model.annotateRoom("living-rect")
            await model.requestUndo().value
            #expect(model.session?.layout == edited)
            #expect(model.session?.canUndo == true)
            model.endImport()
            await model.requestUndo().value
            #expect(model.session?.layout != edited)
        }

        /// The traps plan's hall added with its closet, whose ceiling MagicPlan did not give.
        private func hallWithUnmeasuredCloset() async throws -> StudioModel {
            let folder = try temporaryDirectory().appending(path: "export")
            var export = SyntheticMagicPlanExport.withTraps([try fixture("living-rect"), try fixture("bedroom-rect")])
            for floor in export.floors.indices {
                for room in export.floors[floor].rooms.indices where export.floors[floor].rooms[room].type == "Closet" {
                    export.floors[floor].rooms[room].ceilingHeight = nil
                }
            }
            try export.write(to: folder)
            let model = await model()
            await model.importFile(at: folder)
            await model.addFoundRoom(
                try index(of: "Made-up Hall", in: model), name: "Upper Hall", ceilingHeight: 2.5, roomType: .other)
            return model
        }

        private func attachments(in model: StudioModel) -> [ClosetAttachment] {
            model.importLibrary.records().records.flatMap(\.rooms).flatMap { $0.attachments ?? [] }
        }

        @Test func aNewClosetCeilingSettlesIt() async throws {
            let model = try await hallWithUnmeasuredCloset()
            let value = UnconfirmedValue.closetCeiling(closetID: "closet-1")
            #expect(model.annotation?.unconfirmed.contains(value) == true)
            var closet = try #require(model.annotation?.room.closets?.first)
            closet.ceilingHeight = 2.3
            await model.answer(.setCloset(closet))
            #expect(model.annotation?.room.closets?.first?.ceilingHeight == 2.3)
            #expect(model.annotation?.unconfirmed.contains(value) == false)
            #expect(attachments(in: model).map(\.ceilingUnconfirmed) == [false])
        }

        /// A removed closet's attachment goes with it, so it says nothing of the next closet to take its ID.
        @Test func removingAClosetDropsItsAttachment() async throws {
            let model = try await hallWithUnmeasuredCloset()
            let value = UnconfirmedValue.closetCeiling(closetID: "closet-1")
            let slug = try #require(model.annotation?.slug)
            let closet = try #require(model.annotation?.room.closets?.first)
            #expect(attachments(in: model) == [.init(slug: slug, closetID: "closet-1", ceilingUnconfirmed: true)])
            await model.answer(.removeCloset(closetID: "closet-1"))
            #expect(model.annotation?.room.closets == nil)
            #expect(attachments(in: model).isEmpty)
            #expect(model.annotation?.unconfirmed.contains(value) == false)
            // One drawn by hand takes the ID, and is no closet of the import's.
            var drawn = closet
            drawn.sourceUID = nil
            await model.answer(.addCloset(drawn, door: nil))
            #expect(model.annotation?.room.closets?.map(\.id) == ["closet-1"])
            #expect(attachments(in: model).isEmpty)
            #expect(model.annotation?.unconfirmed.contains(value) == false)
            // Attached from the plan again, its ceiling is to measure again.
            await model.answer(.removeCloset(closetID: "closet-1"))
            let record = try #require(model.importLibrary.records().records.first)
            let index = try #require(record.rooms.firstIndex { $0.isCloset == true })
            let again = try model.importLibrary.attach(index, of: record.id, toRoom: slug)
            #expect(again == .init(slug: slug, closetID: "closet-1", ceilingUnconfirmed: true))
            #expect(model.importLibrary.pending(forRoom: slug).unconfirmed.contains(value))
        }

        @Test func answeringASwingRescoresEveryOpenLayout() async throws {
            let store = try house.store(forRoom: "living-rect")
            var room = try store.room()
            room.openings[0].swing = nil
            try store.replaceRoom(
                with: room, expecting: try store.room(),
                recording: HistoryEntry(
                    timestamp: Date(), variant: "good", roomAnswer: .ceilingHeight(2.44), actor: .user))
            let model = await model()
            model.referenceVariant = "no-lamps"
            model.annotateRoom("living-rect")
            await model.answer(.door(openingID: "door-1", kind: .door, swing: hinged))
            let answered = try PreparedRoom(try store.room())
            for variant in ["good", "no-lamps"] {
                let session = try #require(model.sessions[StudioModel.key("living-rect", variant)])
                #expect(session.room.room.opening("door-1")?.swing == hinged)
                #expect(
                    session.report
                        == RuleCatalog.standard.evaluate(prepared: answered, layout: session.layout, mode: .full))
                let entry = model.variants.first { $0.id == variant }
                #expect(entry?.softScore == session.report.softScore)
            }
            #expect(model.thumbnails["good"] != nil)
        }

        @Test func anAnswerAfterTheRoomChangedOnDiskIsRefused() async throws {
            let model = await model()
            model.annotateRoom("living-rect")
            let store = try house.store(forRoom: "living-rect")
            try store.setRoomType(.bedroom, expecting: .livingRoom)
            let before = try Data(contentsOf: store.url.appending(path: "room.json"))
            await model.answer(.ceilingHeight(2.6))
            #expect(model.notice?.message == "The room changed since; read it again and answer once more.")
            #expect(try Data(contentsOf: store.url.appending(path: "room.json")) == before)
            #expect(model.annotation?.room.roomType == .bedroom)
        }

        @Test func previewDoesNotSave() async throws {
            let model = try await added()
            let before = try house.store(forRoom: "made-up-living").room()
            model.selectRow("door-1")
            model.previewAnswer(.door(openingID: "door-1", kind: .door, swing: hinged))
            #expect(model.annotation?.preview?.opening("door-1")?.swing == hinged)
            #expect(try house.store(forRoom: "made-up-living").room() == before)
        }

        @Test func selectingAProposedDoorPreviewsItsSwing() async throws {
            let model = try await added()
            model.selectRow("door-1")
            #expect(model.annotation?.preview?.opening("door-1")?.swing == hinged)
        }

        @Test func importingIsOffDuringADrag() async throws {
            let model = await model()
            #expect(model.canImport)
            let item = try #require(model.session?.layout.item("reading-chair-1"))
            model.beginDrag(itemID: "reading-chair-1", at: item.position)
            #expect(!model.canImport)
            model.cancelDrag()
        }

        @Test func enteringImportCancelsThePiecePicker() async throws {
            let model = await model()
            model.selectedItemID = "sofa-1"
            model.openPiecePicker()
            let opened = model.piecePicker != nil
            model.closePiecePicker()
            model.selectedItemID = "sofa-1"
            model.openPiecePicker()
            if opened { #expect(model.piecePicker != nil) }
            model.annotateRoom("living-rect")
            #expect(model.piecePicker == nil)
        }

        @Test func endingImportReturnsToTheRoom() async throws {
            let model = try await added()
            model.endImport()
            #expect(model.mode == .edit)
            #expect(model.selectedRoom == "made-up-living")
        }

        @Test func endingImportFromAnotherRoom() async throws {
            let model = await model()
            await model.apply(.rotate(itemID: "reading-chair-1", yawDegrees: 90))
            model.annotateRoom("bedroom-rect")
            model.endImport()
            await model.waitForVariants()
            #expect(model.selectedRoom == "bedroom-rect")
            #expect(model.sessions[StudioModel.key("living-rect", "good")]?.canUndo == true)
        }

        @Test func endingAnImportThatAddedNothingReturnsWhereItBegan() async throws {
            let model = await model()
            await model.importFile(at: try plan())
            model.endImport()
            #expect(model.mode == .edit && model.selectedRoom == "living-rect")
        }

        // MARK: Answers in flight (the review's I5)

        @Test func aSecondAnswerWhileOneIsWrittenIsIgnored() async throws {
            let model = try await added()
            // The second answer is sent from inside the first, while it is still in flight, so the test never races.
            model.afterAnswerWritten = { await model.answer(.ceilingHeight(2.6)) }
            await model.answer(.door(openingID: "door-1", kind: .door, swing: hinged))
            #expect(model.notice?.message != ProjectStoreError.roomChanged.description)
            #expect(try house.store(forRoom: "made-up-living").history().count == 1)
            #expect(!model.isAnswering)
        }

        @Test func aChecklistIsNotBroughtBackAfterLeaving() async throws {
            let model = try await added()
            model.afterAnswerWritten = { model.selectRoom("bedroom-rect") }
            await model.answer(.door(openingID: "door-1", kind: .door, swing: hinged))
            #expect(model.mode == .edit)
            #expect(model.annotation == nil)
            #expect(try house.store(forRoom: "made-up-living").room().opening("door-1")?.swing == hinged)
        }

        @Test func aChecklistOfAnotherRoomIsKept() async throws {
            let model = try await added()
            model.afterAnswerWritten = { model.annotateRoom("bedroom-rect") }
            await model.answer(.door(openingID: "door-1", kind: .door, swing: hinged))
            #expect(model.annotation?.slug == "bedroom-rect")
        }

        // MARK: The highest point (decision 364)

        @Test func settingTheHighestPointLetsAProblemRoomBeAdded() async throws {
            let model = await model()
            await model.importFile(at: try plan(traps: true))
            let laundry = try index(of: "Made-up Laundry", in: model)
            model.selectFoundRoom(laundry)
            #expect(model.importReview?.checklist.open.first?.alternative == .ceilingPeak)
            await model.fixFoundRoom(laundry, with: .ceilingPeak(2.6))
            #expect(model.importReview?.found.issues.isEmpty == true)
            await model.addFoundRoom(laundry, name: "Laundry", ceilingHeight: 2.0, roomType: .other)
            let room = try house.store(forRoom: "laundry").room()
            #expect(room.ceilingHeight == 2.0 && room.ceilingPeakHeight == 2.6)
            #expect(model.annotation?.checklist.row("ceilingPeak")?.detail.contains("vault") == true)
        }

        // MARK: A plan's cabinets (decision 1374)

        /// The Add sheet's rooms are its import's: no other import opens under it, by File > Import… or the sidebar.
        @Test func nothingReplacesTheImportUnderTheAddSheet() async throws {
            let model = await model()
            await model.importFile(at: try plan())
            let first = try #require(model.importReview?.record.id)
            await model.importFile(at: try plan(traps: true))
            let open = try #require(model.importReview?.record.id)
            #expect(open != first && model.canImport)
            model.openAddRoomForm(0)
            #expect(model.addRoomForm?.importID == open && !model.canImport)
            await model.importFile(at: try plan())
            #expect(model.imports.count == 2)
            model.openImport(first)
            #expect(model.importReview?.record.id == open && model.addRoomForm != nil)
            model.addRoomForm = nil
            #expect(model.canImport)
        }

        /// An import still being read opens when it is done, so the Add sheet waits for it.
        @Test func theAddSheetDoesNotOpenWhileAnImportIsRead() async throws {
            let model = await model()
            await model.importFile(at: try plan())
            model.isReadingImport = true
            model.openAddRoomForm(0)
            #expect(model.addRoomForm == nil)
            model.isReadingImport = false
            model.openAddRoomForm(0)
            #expect(model.addRoomForm != nil)
        }

        /// A form whose import is not the open one adds nothing and says so.
        @Test func aFormOfAnotherImportAddsNothing() async throws {
            let model = await model()
            await model.importFile(at: try plan())
            model.openAddRoomForm(0)
            let form = try #require(model.addRoomForm)
            model.addRoomForm = nil
            await model.importFile(at: try plan(traps: true))
            let rooms = try house.rooms().count
            await model.addFoundRoom(form, closets: [])
            #expect(try house.rooms().count == rooms && model.importReview != nil && !model.isAnswering)
            #expect(model.notice?.message == "Another import is open now, so the room was not added.")
            model.openImport(form.importID)
            await model.addFoundRoom(form, closets: [])
            #expect(try house.rooms().count == rooms + 1 && model.annotation != nil)
        }

        /// A room the house refuses leaves the Add sheet up to say why, and the same form adds it once that is fixed
        /// (decision 1825).
        @Test func aRefusedRoomLeavesTheAddSheetUp() async throws {
            let model = await model()
            await model.importFile(at: try plan())
            model.openAddRoomForm(0)
            var form = try #require(model.addRoomForm)
            form.name = "Made-up Den"
            let record = house.url.appending(path: "imports/\(form.importID)", directoryHint: .isDirectory)
            let aside = try temporaryDirectory().appending(path: "record", directoryHint: .isDirectory)
            try FileManager.default.moveItem(at: record, to: aside)
            let problem = await model.addFoundRoom(form, closets: [])
            #expect(problem != nil && problem == model.notice?.message)
            #expect(model.addRoomForm != nil && !model.isAnswering)
            try FileManager.default.moveItem(at: aside, to: record)
            #expect(await model.addFoundRoom(form, closets: []) == nil)
            #expect(model.addRoomForm == nil && model.annotation?.slug == "made-up-den")
            #expect(model.notice == nil)
        }

        /// Leaving the import for a room, or for a room's checklist, takes the Add sheet with it.
        @Test func leavingTheImportClosesTheAddSheet() async throws {
            let model = await model()
            await model.importFile(at: try plan())
            let id = try #require(model.importReview?.record.id)
            model.openAddRoomForm(0)
            model.selectRoom("living-rect")
            #expect(model.addRoomForm == nil && !model.isPresentingSheet && model.mode == .edit)
            await model.waitForVariants()
            model.openImport(id)
            model.openAddRoomForm(0)
            model.annotateRoom("living-rect")
            #expect(model.addRoomForm == nil && !model.isPresentingSheet && model.annotation != nil)
        }

        /// `dining-rect` with the made-up run of cabinets, or the export `change` makes of it, imported; the Add
        /// sheet's form over its first room, its objects read.
        private func cabinetForm(_ change: (inout SyntheticMagicPlanExport) -> Void = { _ in }) async throws
            -> (model: StudioModel, form: AddRoomForm)
        {
            var export = SyntheticMagicPlanExport.row(of: [try fixture("dining-rect")])
            try export.addCabinets()
            change(&export)
            let folder = try temporaryDirectory().appending(path: "cabinets")
            try export.write(to: folder)
            let model = await model()
            await model.importFile(at: folder)
            model.openAddRoomForm(0)
            var form = try #require(model.addRoomForm)
            #expect(!form.canAdd, "The objects are not read yet")
            try await read(&form, model)
            return (model, form)
        }

        /// What the sheet does when its ceiling changes.
        private func read(_ form: inout AddRoomForm, _ model: StudioModel) async throws {
            let height = try #require(form.ceiling.value)
            form.show(await model.foundFeatures(form.index, ceilingHeight: height).room, at: height)
        }

        private func groups(_ form: AddRoomForm) -> [FeatureProposalGroup] {
            FeatureProposalGroups.groups(of: form.features, in: form.room)
        }

        private let run = (1...8).map { "mu-cab-\($0)" }

        @Test func theAddSheetListsTheCabinetsByRunUnchecked() async throws {
            let (_, form) = try await cabinetForm()
            #expect(groups(form).count == 2)
            #expect(groups(form)[0].title.hasPrefix("Base cabinets along "))
            #expect(Set(groups(form)[0].proposalIDs) == Set(run))
            #expect(form.chosenFeatures.isEmpty && form.canAdd)
            #expect(AddRoomFeatures.footer == "Check where each lands before bringing it in.")
        }

        /// Decision 1378.
        @Test func aLengthInAFixedObjectsLineStaysOnOneLine() {
            #expect(
                FeatureChoiceRows.keepingLengths("Wall cabinet, 1′ 6″ × 1′ 0″ · hung at 4′ 6″, to confirm")
                    == "Wall cabinet, 1′\u{00A0}6″ × 1′\u{00A0}0″ · hung at 4′\u{00A0}6″, to confirm")
        }

        /// Through the bindings the group's box uses: a click on a mixed box checks every member, the next none.
        @Test func checkingARunChecksItsCabinets() async throws {
            let (_, start) = try await cabinetForm()
            let box = FormBox(form: start)
            let ids = groups(start)[0].proposalIDs
            func click(_ value: Bool) {
                for binding in FeatureChoiceRows.bindings(
                    ids, chosen: box.form.chosenFeatures, choose: { box.form.choose($0, $1) })
                { binding.wrappedValue = value }
            }
            click(true)
            #expect(box.form.chosenFeatures == Set(run))
            box.form.choose(["mu-cab-3"], false)
            let mixed = FeatureChoiceRows.bindings(ids, chosen: box.form.chosenFeatures, choose: { _, _ in })
            #expect(Set(mixed.map(\.wrappedValue)) == [true, false])
            // Whichever value SwiftUI writes for a mixed box.
            click(false)
            #expect(box.form.chosenFeatures == Set(run))
            click(false)
            #expect(box.form.chosenFeatures.isEmpty)
            // One member's binding sets the whole group, whichever member SwiftUI writes.
            FeatureChoiceRows.bindings(ids, chosen: [], choose: { box.form.choose($0, $1) })[4].wrappedValue = true
            #expect(box.form.chosenFeatures == Set(run))
        }

        private final class FormBox {
            var form: AddRoomForm
            init(form: AddRoomForm) { self.form = form }
        }

        @Test func addingWithARunCheckedWritesItsFeatures() async throws {
            var (model, form) = try await cabinetForm()
            form.choose(groups(form)[0].proposalIDs, true)
            await model.addFoundRoom(
                0, name: "Made-up Dining", ceilingHeight: try #require(form.ceiling.value), roomType: .diningRoom,
                features: form.chosenFeatures)
            let room = try house.store(forRoom: "made-up-dining").room()
            #expect(Set(room.fixedFeatures.compactMap(\.sourceUID)) == Set(run))
            #expect(model.annotation?.slug == "made-up-dining" && model.notice == nil)
        }

        @Test func anOutsideProposalCannotBeChecked() async throws {
            let (_, start) = try await cabinetForm {
                $0.floors[0].rooms[0].furniture.append(
                    .plain("islandkitchen", width: 1, depth: 0.6, height: 0.9, at: Vec2(x: 90, z: 90), uid: "mu-far"))
            }
            let box = FormBox(form: start)
            let far = try #require(start.features.proposals.first { $0.id == "mu-far" })
            #expect(!FeatureChoiceRows.canChoose(far))
            let line = FeatureProposalGroups.line(for: far, in: start.room)
            #expect(line == "Kitchen island: outside the room, so not brought in")
            FeatureChoiceRows.binding(far, chosen: [], choose: { box.form.choose($0, $1) }).wrappedValue = true
            #expect(box.form.chosenFeatures.isEmpty)
            box.form.choose(["mu-far"], true)
            #expect(box.form.chosenFeatures.isEmpty)
        }

        /// Another ceiling reads the objects again; the checks stay on those still there, and Add waits for the reading.
        @Test func anotherCeilingOrTypeKeepsTheChecks() async throws {
            var (model, form) = try await cabinetForm()
            form.choose(["mu-cab-1", "mu-cab-6"], true)
            form.roomType = .diningRoom
            #expect(form.chosenFeatures == ["mu-cab-1", "mu-cab-6"] && form.canAdd)
            let earlier = form.features
            form.ceiling.text = "7′ 0″"
            #expect(!form.canAdd)
            form.show(earlier, at: start(form))
            #expect(!form.canAdd, "A reading under the height typed before is not shown")
            try await read(&form, model)
            #expect(form.canAdd && form.features != earlier)
            #expect(form.chosenFeatures == ["mu-cab-1", "mu-cab-6"])
            // One gone from the reading is not brought in; back again, it is still checked.
            let whole = form.features
            var fewer = whole
            fewer.proposals.removeAll { $0.id == "mu-cab-6" }
            let height = try #require(form.ceiling.value)
            form.show(fewer, at: height)
            #expect(form.chosenFeatures == ["mu-cab-1"])
            form.show(whole, at: height)
            #expect(form.chosenFeatures == ["mu-cab-1", "mu-cab-6"])
        }

        private func start(_ form: AddRoomForm) -> Double { form.room.ceilingHeight }

        /// A built-in is changed in the room (decision 1730); a vent or an outlet has no row there.
        @Test func theChecklistSaysWhatConfirmDoesForACabinet() {
            func note(_ kind: FixedFeature.Kind) -> String {
                ConfirmEditor.note(
                    for: FixedFeature(
                        id: "feature-1", kind: kind,
                        footprint: OrientedBox(center: .zero, width: 1, depth: 0.6, yawDegrees: 0), height: 0.9,
                        blocksFloor: true))
            }
            for kind in FixedFeature.Kind.allCases {
                #expect(
                    note(kind)
                        == ([FixedFeature.Kind.vent, .outlet].contains(kind)
                            ? "To correct it, capture or import the room again." : BuiltInText.confirmNote))
            }
        }
    }
#endif
