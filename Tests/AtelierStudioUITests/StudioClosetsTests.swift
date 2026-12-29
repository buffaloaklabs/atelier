#if os(macOS)
    import AppKit
    import AtelierCore
    import Foundation
    import SwiftUI
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// A room's closets in the studio (decision 1325): attached in the import mode and from the sidebar, items placed in
    /// one by hand, and what the checklist and the inspector show. Made-up plans, temporary houses, a stand-in Trash.
    @MainActor
    struct StudioClosetsTests {
        private let house: House
        private let trashFolder: URL
        /// A point in the fixture bedroom's walk-in, and one in the wall in front of it.
        private let inWalkIn = Vec2(x: 1.375, z: -1.35)
        private let inWall = Vec2(x: 1.375, z: -0.05)

        init() throws {
            house = try smallFixtureHouse()
            trashFolder = house.url.deletingLastPathComponent().appending(path: "Trash")
        }

        /// A changed closet changes the 3D view's shell, so the next export opens with a new camera (decision 1438).
        @Test func aChangedClosetIsAnotherRoomToThe3DCamera() throws {
            let room = try fixtureCatalog.room("bedroom-closets").validated()
            let key = StudioModel.Room3DRoomKey(slug: "bedroom", room: room)
            #expect(key == StudioModel.Room3DRoomKey(slug: "bedroom", room: room))
            var changed = room
            changed.closets?[0].ceilingHeight = 2.2
            #expect(key != StudioModel.Room3DRoomKey(slug: "bedroom", room: changed))
        }

        // MARK: Setup

        private func model(room: String = "living-rect", variant: String? = nil) async -> StudioModel {
            let model = StudioModel(house: house, playbook: nil)
            model.roomTrash = StandInTrash(folder: trashFolder)
            model.selectRoom(room)
            if let variant { model.selectVariant(variant) }
            await model.waitForVariants()
            return model
        }

        /// The model with the made-up traps plan imported, whose hall opens into a closet through two doors.
        private func importing(unmeasured: Bool = false) async throws -> StudioModel {
            let folder = try temporaryDirectory().appending(path: "export")
            var export = SyntheticMagicPlanExport.withTraps([
                try fixtureCatalog.room("living-rect").validated(), try fixtureCatalog.room("bedroom-rect").validated(),
            ])
            if unmeasured {
                for floor in export.floors.indices {
                    for room in export.floors[floor].rooms.indices
                    where export.floors[floor].rooms[room].type == "Closet" {
                        export.floors[floor].rooms[room].ceilingHeight = nil
                    }
                }
            }
            return try await importing(export, to: folder)
        }

        private func importing(_ export: SyntheticMagicPlanExport, to folder: URL) async throws -> StudioModel {
            try export.write(to: folder)
            let model = await model()
            await model.importFile(at: folder)
            return model
        }

        /// A made-up hall and den, each with a door into the closet between them.
        private func closetBetweenRooms() -> SyntheticMagicPlanExport {
            typealias Export = SyntheticMagicPlanExport
            func room(_ type: String, _ label: String?, x: Double, width: Double, doorWall: Int?) -> Export.RoomSpec {
                let door = doorWall.map {
                    Export.ItemSpec(
                        element: .door, symbolID: "doorhinged", wallIndex: $0, u: 0.5, width: 0.8,
                        uid: "\(type)-door")
                }
                return Export.RoomSpec(
                    type: type, label: label, origin: Vec2(x: x, z: 0),
                    points: [
                        Vec2(x: 0, z: 0), Vec2(x: width, z: 0), Vec2(x: width, z: 3), Vec2(x: 0, z: 3),
                    ], ceilingHeight: 2.5, items: door.map { [$0] } ?? [], uid: "made-up-\(type)")
            }
            return Export(floors: [
                .init(
                    floorType: 0, ceilingHeight: 2.5,
                    rooms: [
                        room("Hall", "Made-up Hall", x: 0, width: 6, doorWall: 1),
                        room("Closet", nil, x: 6.12, width: 2, doorWall: nil),
                        room("Den", "Made-up Den", x: 8.24, width: 4, doorWall: 3),
                    ])
            ])
        }

        private func index(of name: String, in model: StudioModel) throws -> Int {
            try #require(model.importReview?.record.rooms.firstIndex { $0.name == name })
        }

        private func addHall(_ model: StudioModel, closets: [Int]? = nil) async throws {
            await model.addFoundRoom(
                try index(of: "Made-up Hall", in: model), name: "Upper Hall", ceilingHeight: 2.5, roomType: .other,
                closets: closets)
        }

        /// The hall added without its closet and the closet added as a room, the window back to editing.
        private func hallAndClosetRoom() async throws -> StudioModel {
            let model = try await importing()
            let record = try #require(model.importReview?.record.id)
            try await addHall(model, closets: [])
            model.openImport(record)
            await model.addFoundRoom(
                try index(of: "Closet", in: model), name: "Closet", ceilingHeight: 2.4, roomType: .other)
            model.endImport()
            await model.waitForVariants()
            return model
        }

        private func room(_ slug: String) throws -> Room {
            try house.store(forRoom: slug).room()
        }

        private func layOut<V: View>(_ view: V) {
            let host = NSHostingView(rootView: view.frame(width: 900, height: 600))
            host.frame = NSRect(x: 0, y: 0, width: 900, height: 600)
            host.layoutSubtreeIfNeeded()
            _ = host.fittingSize
        }

        // MARK: Rooms found

        @Test func addingAFoundRoomAttachesItsCheckedClosets() async throws {
            let model = try await importing()
            let hall = try index(of: "Made-up Hall", in: model)
            let closet = try index(of: "Closet", in: model)
            #expect(model.foundClosets.marks[closet] == "Closet of Made-up Hall")
            #expect(!model.foundClosets.attached.contains(closet))
            let checked = model.checkedClosets(forFound: hall)
            #expect(checked.count == 1)
            model.selectFoundRoom(hall)
            #expect(model.importReview?.closets.count == 1)
            try await addHall(model, closets: checked)
            #expect(model.annotation?.room.closets?.map(\.id) == ["closet-1"])
            #expect(try room("upper-hall").closets?.count == 1)
            // Opened again, the closet is its room's, not a room to add or attach.
            model.openImport(try #require(model.imports.first?.id))
            #expect(model.foundClosets.marks[closet] == "Closet of Upper Hall")
            #expect(model.foundClosets.attached == [closet])
            #expect(model.attachTargets(forFound: closet).isEmpty)
        }

        /// The closet lies beyond the hall's east wall, so its own x by z would read the other way round (decision 1434).
        @Test func aFoundClosetsOwnRowReadsItsSizeAsItsParentsLineDoes() async throws {
            let model = try await importing()
            let hall = try index(of: "Made-up Hall", in: model)
            let closet = try index(of: "Closet", in: model)
            func check(_ mark: String) throws {
                let rooms = try #require(model.importReview?.record.rooms)
                #expect(model.foundClosets.marks[closet] == mark)
                let proposal = try #require(rooms[hall].proposedClosets.first)
                #expect(ClosetText.foundRow(proposal, in: rooms[hall].room).hasPrefix("Closet · 9′ 10″ × 6′ 6½″ · "))
                let row = FoundRoomRow.summary(rooms[closet], closetSize: model.foundClosets.sizes[closet])
                #expect(row.hasPrefix("9′ 10″ × 6′ 6½″ · 4 walls"), "\(row)")
                // A room that is no closet reads as before.
                #expect(model.foundClosets.sizes[hall] == nil)
            }
            try check("Closet of Made-up Hall")
            #expect(
                FoundRoomRow.summary(try #require(model.importReview?.record.rooms[closet]))
                    .hasPrefix("6′ 6½″ × 9′ 10″ · 4 walls"))
            // Attached, and the import opened again.
            try await addHall(model)
            model.openImport(try #require(model.imports.first?.id))
            try check("Closet of Upper Hall")
        }

        /// A closet of a room this import does not name still reads along its door's wall, by the found room whose door
        /// opens into it (decision 1434).
        @Test func aClosetMarkedForAnotherRoomReadsItsSizeByTheDoorIntoIt() async throws {
            let model = try await importing()
            var record = try #require(model.importReview?.record)
            let hall = try index(of: "Made-up Hall", in: model)
            let closet = try index(of: "Closet", in: model)
            record.rooms[hall].adjoining?[0].recognized = false
            record.rooms[closet].attachments = [
                ClosetAttachment(slug: "living-rect", closetID: "closet-1", ceilingUnconfirmed: false)
            ]
            try model.importLibrary.save(record)
            model.openImport(record.id)
            #expect(model.foundClosets.marks[closet]?.hasPrefix("Closet of ") == true)
            #expect(model.foundClosets.sizes[closet] == "9′ 10″ × 6′ 6½″")
        }

        /// What the import shows of closets comes from what the model holds: nothing is read from disk for a room.
        @Test func theFoundClosetsAreWorkedOutWithoutReadingTheDisk() async throws {
            let model = try await importing()
            let record = try #require(model.importReview?.record.id)
            try await addHall(model, closets: [])
            model.openImport(record)
            let hall = try index(of: "Made-up Hall", in: model)
            let closet = try index(of: "Closet", in: model)
            let shown = model.foundClosets
            #expect(shown.targets[closet]?.map(\.slug) == ["upper-hall"])
            let folder = house.url.appending(path: "imports")
            let aside = house.url.deletingLastPathComponent().appending(path: "imports-aside")
            try FileManager.default.moveItem(at: folder, to: aside)
            model.refreshFoundClosets()
            #expect(model.foundClosets == shown)
            #expect(!model.leavesNoWayIn(hall))
        }

        @Test func aClosetBetweenTwoPendingRoomsNamesBoth() async throws {
            let model = try await importing(
                closetBetweenRooms(), to: try temporaryDirectory().appending(path: "export"))
            let closet = try index(of: "Closet", in: model)
            #expect(model.attachTargets(forFound: closet).map(\.parentName) == ["Made-up Hall", "Made-up Den"])
            #expect(model.foundClosets.marks[closet] == "Closet of Made-up Hall and Made-up Den")
        }

        @Test func aCheckedClosetTheRoomRefusesIsNamed() async throws {
            let model = try await importing()
            var record = try #require(model.importReview?.record)
            let hall = try index(of: "Made-up Hall", in: model)
            record.rooms[hall].adjoining?[0].closet.openingIDs.append("door-99")
            try model.importLibrary.save(record)
            try await addHall(model, closets: [0])
            #expect(try room("upper-hall").closets == nil)
            #expect(model.annotation?.slug == "upper-hall")
            #expect(model.notice?.message == "Closet was not attached: The room has no 'door-99'.")
        }

        @Test func uncheckingAClosetAddsTheRoomWithoutIt() async throws {
            let model = try await importing()
            let hall = try index(of: "Made-up Hall", in: model)
            model.selectFoundRoom(hall)
            let position = try #require(model.checkedClosets(forFound: hall).first)
            model.setCloset(position, checked: false, forFound: hall)
            #expect(model.checkedClosets(forFound: hall).isEmpty)
            #expect(model.importReview?.closets.isEmpty == true)
            // The choice outlives a look at another room.
            model.selectFoundRoom(0)
            model.selectFoundRoom(hall)
            #expect(model.importReview?.closets.isEmpty == true)
            try await addHall(model, closets: model.checkedClosets(forFound: hall))
            #expect(try room("upper-hall").closets == nil)
        }

        @Test func aClosetDrawnBesideItsRoomFitsTheCanvas() async throws {
            let model = try await importing()
            model.selectFoundRoom(try index(of: "Made-up Hall", in: model))
            let review = try #require(model.importReview)
            let frame = try #require(review.scene.frame)
            for corner in try #require(review.closets.first).outline {
                let point = frame.scenePoint(corner)
                #expect(point.x > 0 && point.x < review.scene.bounds.width)
                #expect(point.y > 0 && point.y < review.scene.bounds.height)
            }
            // A room with no closet keeps its canvas.
            model.selectFoundRoom(0)
            let plain = try #require(model.importReview)
            #expect(plain.scene.frame?.margin == StudioModel.annotationPlanOptions.margin)
        }

        @Test func attachToAPendingRoomChecksTheClosetThere() async throws {
            let model = try await importing()
            let hall = try index(of: "Made-up Hall", in: model)
            let closet = try index(of: "Closet", in: model)
            model.setCloset(0, checked: false, forFound: hall)
            model.selectFoundRoom(closet)
            let target = try #require(model.attachTargets(forFound: closet).first)
            #expect(target.slug == nil && target.parentIndex == hall)
            model.checkCloset(of: target)
            #expect(model.importReview?.selectedRoom == hall)
            #expect(model.checkedClosets(forFound: hall).count == 1)
        }

        @Test func attachToAHouseRoomAnswersAndRefreshesTheChecklist() async throws {
            let model = try await importing(unmeasured: true)
            let record = try #require(model.importReview?.record.id)
            try await addHall(model, closets: [])
            model.openImport(record)
            let closet = try index(of: "Closet", in: model)
            #expect(model.attachTargets(forFound: closet).map(\.slug) == ["upper-hall"])
            await model.attachFoundRoom(closet, toRoom: "upper-hall")
            #expect(model.notice == nil)
            let state = try #require(model.annotation)
            #expect(state.slug == "upper-hall")
            #expect(state.room.closets?.map(\.id) == ["closet-1"])
            #expect(state.checklist.answered.contains { $0.id == "closet-closet-1" })
            #expect(state.checklist.open.contains { $0.id == "measure-closet-1-ceiling" })
            let answer = try house.store(forRoom: "upper-hall").history().last?.roomAnswer
            guard case .addCloset = answer else {
                Issue.record("\(String(describing: answer))")
                return
            }
            // One that is attached already is refused, in words.
            model.openImport(record)
            await model.attachFoundRoom(closet, toRoom: "upper-hall")
            #expect(model.notice != nil)
            #expect(try room("upper-hall").closets?.count == 1)
        }

        /// Attach as a Closet to… asks which of its plan's built-ins to bring in, and brings in those (decision 1815).
        @Test func attachingAClosetWithCabinetsAsks() async throws {
            var export = SyntheticMagicPlanExport.withTraps([
                try fixtureCatalog.room("living-rect").validated(), try fixtureCatalog.room("bedroom-rect").validated(),
            ])
            for floor in export.floors.indices {
                for room in export.floors[floor].rooms.indices where export.floors[floor].rooms[room].type == "Closet" {
                    export.floors[floor].rooms[room].furniture += [0.3, 0.9].enumerated().map { index, x in
                        .plain(
                            "basecabinet", width: 0.6, depth: 0.6, height: 0.9, at: Vec2(x: x, z: 0.3),
                            uid: "mu-inside-\(floor)-\(room)-\(index)")
                    }
                }
            }
            let folder = try temporaryDirectory().appending(path: "export")
            let model = try await importing(export, to: folder)
            let record = try #require(model.importReview?.record.id)
            let closet = try index(of: "Closet", in: model)
            #expect(model.foundClosets.unreadBuiltIns.isEmpty)
            layOut(AddRoomClosets(model: model, index: try index(of: "Made-up Hall", in: model)))
            layOut(AttachToMenu(model: model, index: closet))
            try await addHall(model, closets: [])
            #expect(model.notice == nil)
            model.openImport(record)
            let target = try #require(model.attachTargets(forFound: closet).first { $0.slug == "upper-hall" })
            await model.requestAttach(closet, to: target)
            let request = try #require(model.foundClosetRequest)
            #expect(model.isPresentingSheet && request.features.reading.proposals.count == 2)
            #expect(try room("upper-hall").closets == nil)
            layOut(FoundClosetSheet(model: model, request: request))
            let first = try #require(request.features.reading.proposals.first?.id)
            await model.attachFoundRoom(request, features: [first])
            #expect(model.notice == nil && model.foundClosetRequest == nil)
            let held = try #require(try room("upper-hall").closets?.first?.fixedFeatures)
            #expect(try held.map(\.id) == ["baseCabinet-1"] && room("upper-hall").fixedFeatures.isEmpty)
            // Added with its closet, in another import of the plan.
            await model.importFile(at: folder)
            let hall = try index(of: "Made-up Hall", in: model)
            model.openAddRoomForm(hall)
            var form = try #require(model.addRoomForm)
            let reading = await model.foundFeatures(hall, ceilingHeight: try #require(form.ceiling.value))
            form.show(reading.room, closets: reading.closets, at: try #require(form.ceiling.value))
            let ids = try #require(reading.closets.first).reading.proposals.map(\.id)
            #expect(ids.count == 2 && form.chosenFeatures(inClosets: [closet]).isEmpty)
            form.choose(ids, true)
            #expect(form.chosenFeatures.isEmpty && form.chosenFeatures(inClosets: []).isEmpty)
            #expect(form.chosenFeatures(inClosets: [closet]) == Set(ids))
            form.name = "Second Hall"
            await model.addFoundRoom(form, closets: model.checkedClosets(forFound: hall))
            #expect(model.notice == nil)
            #expect(try room("second-hall").closets?.first?.fixedFeatures?.count == 2)
        }

        /// The export `importing` reads, a base cabinet in each closet.
        private func cabinetsInClosets() throws -> SyntheticMagicPlanExport {
            var export = SyntheticMagicPlanExport.withTraps([
                try fixtureCatalog.room("living-rect").validated(), try fixtureCatalog.room("bedroom-rect").validated(),
            ])
            for floor in export.floors.indices {
                for room in export.floors[floor].rooms.indices where export.floors[floor].rooms[room].type == "Closet" {
                    export.floors[floor].rooms[room].furniture.append(
                        .plain(
                            "basecabinet", width: 0.6, depth: 0.6, height: 0.9, at: Vec2(x: 0.3, z: 0.3),
                            uid: "mu-one-\(floor)-\(room)"))
                }
            }
            return export
        }

        /// A room MagicPlan does not call a closet keeps the menu, for a closet typed as something else, but nothing
        /// heads its rooms, not even that its plan cannot be read (decision 1815).
        @Test func aRoomThatIsNoClosetHasNoLineOverItsMenu() async throws {
            var export = try cabinetsInClosets()
            for floor in export.floors.indices {
                for room in export.floors[floor].rooms.indices where export.floors[floor].rooms[room].type == "Closet" {
                    export.floors[floor].rooms[room].type = "Other"
                    export.floors[floor].rooms[room].label = "Made-up Nook"
                }
            }
            let model = try await importing(export, to: try temporaryDirectory().appending(path: "export"))
            let record = try #require(model.importReview?.record)
            let nook = try index(of: "Made-up Nook", in: model)
            #expect(!model.attachTargets(forFound: nook).isEmpty)
            let file = ImportLibrary(house: house).url.appending(path: record.id).appending(path: "plan.xml")
            try FileManager.default.removeItem(at: file)
            await model.readClosetBuiltIns(record)
            #expect(model.foundClosets.unreadBuiltIns[nook] != nil)
            #expect(model.attachMenuHeading(forFound: nook) == nil)
        }

        /// A plan iCloud has not brought yet is said to be unread, and is read again once the import changes (decision
        /// 1380).
        @Test func aPlanNotYetReadIsReadAgain() async throws {
            let folder = try temporaryDirectory().appending(path: "export")
            let model = try await importing(try cabinetsInClosets(), to: folder)
            let record = try #require(model.importReview?.record)
            let closet = try index(of: "Closet", in: model)
            let file = ImportLibrary(house: house).url.appending(path: record.id).appending(path: "plan.xml")
            let stored = try Data(contentsOf: file)
            try FileManager.default.removeItem(at: file)
            await model.readClosetBuiltIns(record)
            #expect(
                model.foundClosets.unreadBuiltIns[closet]
                    == "Closet's plan could not be read, so its built-ins could not be checked.")
            #expect(model.attachMenuHeading(forFound: closet) == model.foundClosets.unreadBuiltIns[closet])
            #expect(ClosetText.attachMenu == "Attach as a Closet to…")
            layOut(AttachToMenu(model: model, index: closet))
            try stored.write(to: file)
            model.refreshFoundClosets()
            await model.importFurnitureRead?.value
            #expect(model.foundClosets.unreadBuiltIns.isEmpty)
            // Read, it is not read again.
            let read = model.importFurnitureRead
            model.refreshFoundClosets()
            #expect(model.importFurnitureRead == read)
        }

        /// The sheet for a house room says what its plan has and the room does not.
        @Test func theAttachSheetSaysWhatThePlanHas() async throws {
            let folder = try temporaryDirectory().appending(path: "export")
            let model = try await importing(try cabinetsInClosets(), to: folder)
            let id = try #require(model.importReview?.record.id)
            let library = ImportLibrary(house: house)
            let closet = try index(of: "Closet", in: model)
            let slug = try library.add(
                closet, of: id, name: "Made-up Nook", ceilingHeight: 2.4, roomType: .other
            ).slug
            let request = ClosetAttachRequest(slug: slug, name: "Made-up Nook", house: house, imports: library)
            #expect(request.contents.builtIns == 0)
            let features = try #require(
                library.closetFeatures(of: try index(of: "Made-up Hall", in: model), in: id).first)
            let candidate = HouseClosetAttach.Candidate(
                slug: slug, parentSlug: "upper-hall", parentName: "Upper Hall",
                closet: Closet(id: "closet-1", outline: [], ceilingHeight: 2.4, openingIDs: []), gap: 0.12)
            func height(_ offered: ClosetFeatures?) -> CGFloat {
                var builtIns = HouseClosetAttach.BuiltIns()
                builtIns.offered = offered
                let shown = ClosetAttachRequest(
                    slug: slug, name: "Made-up Nook", candidates: [candidate], contents: request.contents,
                    builtIns: ["upper-hall": builtIns])
                return NSHostingView(rootView: ClosetAttachSheet(model: model, request: shown)).fittingSize.height
            }
            #expect(height(features) > height(nil))
        }

        // MARK: The checklist

        @Test func confirmingAClosetsCeilingSettlesItAsItIs() async throws {
            let model = try await importing(unmeasured: true)
            try await addHall(model)
            let value = UnconfirmedValue.closetCeiling(closetID: "closet-1")
            #expect(model.annotation?.unconfirmed.contains(value) == true)
            let before = try #require(model.annotation?.room)
            let lines = try house.store(forRoom: "upper-hall").history().count
            let height = try #require(before.closets?.first?.ceilingHeight)
            await model.setClosetCeiling("closet-1", to: height, ofRoom: "upper-hall")
            #expect(model.annotation?.unconfirmed.contains(value) == false)
            #expect(model.annotation?.room == before)
            #expect(try house.store(forRoom: "upper-hall").history().count == lines)
            await model.setClosetCeiling("closet-1", to: 2.2, ofRoom: "upper-hall")
            #expect(try room("upper-hall").closets?.first?.ceilingHeight == 2.2)
        }

        @Test func aClosetHoldingItemsCannotBeRemoved() async throws {
            let model = await model(room: "bedroom-closets", variant: "good")
            let before = try room("bedroom-closets")
            model.annotateRoom("bedroom-closets", row: "closet-closet-2")
            // The other layout holds a dresser in it, though the one shown does not.
            let held = ClosetHoldings(count: 1, layouts: ["dresser-in-walk-in"])
            #expect(model.annotation?.closetItems == ["closet-2": held])
            await model.removeCloset("closet-2", ofRoom: "bedroom-closets")
            let walkIn = try #require(before.closet("closet-2"))
            #expect(model.notice?.message == ClosetText.holdsItems(walkIn, held))
            #expect(try room("bedroom-closets") == before)
        }

        @Test func removingAClosetIsNotUndoable() async throws {
            let model = await model(room: "bedroom-closets", variant: "good")
            model.annotateRoom("bedroom-closets", row: "closet-closet-1")
            await model.removeCloset("closet-1", ofRoom: "bedroom-closets")
            #expect(try room("bedroom-closets").closets?.map(\.id) == ["closet-2"])
            model.endImport()
            await model.waitForVariants()
            #expect(model.session?.canUndo == false)
            await model.undo()
            #expect(try room("bedroom-closets").closets?.map(\.id) == ["closet-2"])
        }

        // MARK: Placing by hand

        @Test func anItemCanBeMovedIntoAClosetAndBack() async throws {
            let model = await model(room: "bedroom-closets", variant: "good")
            let start = try #require(model.session?.layout.item("dresser-1"))
            _ = await model.apply(.move(itemID: "dresser-1", position: inWalkIn))
            #expect(model.notice == nil)
            let session = try #require(model.session)
            let moved = try #require(session.layout.item("dresser-1"))
            #expect(moved.position == inWalkIn)
            // The fixture names closet-2 "Walk-in", and a named closet goes by its name.
            #expect(SelectedItemView.closetPlace(of: moved, in: session.room.room) == "In Walk-in")
            #expect(SelectedItemView.closetPlace(of: start, in: session.room.room) == nil)
            // Turned to face the way in, as the fixture's own dresser there, it breaks no hard rule.
            _ = await model.apply(.rotate(itemID: "dresser-1", yawDegrees: 270))
            #expect(model.session?.report.isValid == true)
            await model.undo()
            await model.undo()
            #expect(model.session?.layout.item("dresser-1") == start)
            #expect(try house.store(forRoom: "bedroom-closets").layout(variant: "good").item("dresser-1") == start)
            // Both steps again, the zone it left included, and back.
            await model.redo()
            #expect(model.session?.layout.item("dresser-1") == moved)
            await model.redo()
            #expect(model.session?.layout.item("dresser-1")?.yawDegrees == 270)
            #expect(model.session?.layout.item("dresser-1")?.position == inWalkIn)
            #expect(model.session?.report.isValid == true)
            await model.undo()
            await model.undo()
            #expect(model.session?.layout.item("dresser-1") == start)
        }

        @Test func aDragIntoTheWallCommitsAndFails() async throws {
            let model = await model(room: "bedroom-closets", variant: "good")
            let start = try #require(model.session?.layout.item("dresser-1")).position
            model.beginDrag(itemID: "dresser-1", at: start)
            model.drag(to: inWalkIn)
            #expect(model.displayedLayout?.item("dresser-1")?.position == inWalkIn)
            model.drag(to: inWall)
            await model.endDrag()
            #expect(model.notice == nil)
            let landed = try #require(model.session?.layout.item("dresser-1")).position
            #expect((landed - inWall).length < 1e-9)
            let report = try #require(model.session?.report)
            #expect(!report.isValid)
            #expect(report.findings.contains { $0.ruleID == "containment" && $0.status == .fail })
        }

        @Test func aPieceDroppedInAClosetIsAdded() async throws {
            let model = await model(room: "bedroom-closets", variant: "good")
            let piece = try #require(model.pieces.first { $0.id == "reading-lounge-chair" })
            await model.dropPiece(piece.id, at: Vec2(x: 0.7, z: -1.1))
            #expect(model.notice == nil)
            #expect(model.session?.layout.items.contains { $0.pieceID == piece.id && $0.position.z < -1 } == true)
        }

        // MARK: The inspector and the sidebar

        @Test func theInspectorSummarizesClosets() async throws {
            let model = await model(room: "bedroom-closets", variant: "dresser-in-walk-in")
            let session = try #require(model.session)
            let closets = try #require(session.room.room.closets)
            #expect(ClosetText.summary(closets) == "2 · 43 sq ft")
            #expect(ClosetsList.counts(session.layout, in: session.room.room) == ["closet-2": 1])
        }

        @Test func theSidebarOffersAttachOnlyForMagicPlanRooms() async throws {
            let model = try await hallAndClosetRoom()
            #expect(model.rooms.first { $0.id == "closet" }?.isMagicPlan == true)
            #expect(model.rooms.first { $0.id == "living-rect" }?.isMagicPlan == false)
            await model.requestClosetAttach("living-rect")
            #expect(model.closetAttachRequest == nil)
            await model.requestClosetAttach("closet")
            let request = try #require(model.closetAttachRequest)
            #expect(request.name == "Closet")
            #expect(request.candidates.map(\.parentSlug) == ["upper-hall"])
            #expect(HouseClosetAttach.removesByDefault(request.contents))
            // A sheet, which the keys and the other sheets wait for.
            #expect(model.isPresentingSheet && !model.canImport)
        }

        /// File > Attach to a Room as a Closet… acts on the selected room (decision 1706).
        @Test func theFileMenuAttachesTheSelectedRoom() async throws {
            let model = try await hallAndClosetRoom()
            model.selectRoom("living-rect")
            await model.waitForVariants()
            #expect(!model.canAttachSelectedRoom)
            model.selectRoom("closet")
            await model.waitForVariants()
            #expect(model.canAttachSelectedRoom)
            await model.requestSelectedRoomClosetAttach()
            #expect(model.closetAttachRequest?.name == "Closet")
        }

        @Test func attachRoomAsClosetRemovesTheRoomAndSelectsTheParent() async throws {
            let model = try await hallAndClosetRoom()
            model.selectRoom("closet")
            await model.waitForVariants()
            await model.requestClosetAttach("closet")
            let request = try #require(model.closetAttachRequest)
            await model.attachRoomAsCloset(request, to: try #require(request.candidates.first), removingRoom: true)
            #expect(model.closetAttachRequest == nil && model.notice == nil)
            #expect(model.selectedRoom == "upper-hall")
            #expect(!model.rooms.contains { $0.id == "closet" })
            #expect(try !house.manifest().rooms.contains("closet"))
            #expect(try room("upper-hall").closets?.count == 1)
            #expect(try FileManager.default.contentsOfDirectory(atPath: trashFolder.path).count == 1)
            await model.waitForVariants()
            #expect(model.session?.room.room.closets?.count == 1)
        }

        /// A room removed for its closet takes its layouts' pins and budgets with it, as a deleted room does (decision
        /// 1221).
        @Test func aRoomRemovedForItsClosetForgetsItsPinsAndBudget() async throws {
            let model = try await hallAndClosetRoom()
            let store = SuggestionStore(dataDirectory: try temporaryDirectory())
            model.suggestionStore = store
            let layout = SuggestionLayoutKey(house: house.url.lastPathComponent, room: "closet", variant: "layout")
            let budget = Money(amount: 900, currency: "USD")
            try store.setPin("made-up", for: layout.item("dresser-1"), keepingItems: ["dresser-1"])
            try store.setRoomBudget(budget, for: layout)
            await model.requestClosetAttach("closet")
            let request = try #require(model.closetAttachRequest)
            #expect(try store.pins(for: layout).count == 1 && store.roomBudget(for: layout) == budget)
            await model.attachRoomAsCloset(request, to: try #require(request.candidates.first), removingRoom: true)
            #expect(!model.rooms.contains { $0.id == "closet" })
            #expect(try store.pins(for: layout).isEmpty && store.roomBudget(for: layout) == nil)
        }

        @Test func aRoomKeptBesideItsClosetStays() async throws {
            let model = try await hallAndClosetRoom()
            // Nothing is moved to the Trash, so none is needed.
            model.roomTrash = nil
            await model.requestClosetAttach("closet")
            let request = try #require(model.closetAttachRequest)
            let candidate = try #require(request.candidates.first)
            await model.attachRoomAsCloset(request, to: candidate, removingRoom: true)
            #expect(model.notice?.message == StudioModel.noTrashMessage)
            #expect(try room("upper-hall").closets == nil)
            model.notice = nil
            await model.attachRoomAsCloset(request, to: candidate, removingRoom: false)
            #expect(model.notice == nil)
            #expect(try room("upper-hall").closets?.count == 1)
            #expect(try house.manifest().rooms.contains("closet"))
        }

        @Test func aRefusedAttachShowsItsWords() async throws {
            let model = try await hallAndClosetRoom()
            await model.requestClosetAttach("closet")
            let request = try #require(model.closetAttachRequest)
            var candidate = try #require(request.candidates.first)
            candidate.closet.outline = candidate.closet.outline.map { $0 + Vec2(x: 30, z: 0) }
            await model.attachRoomAsCloset(request, to: candidate, removingRoom: true)
            // The house offers no such closet, so it is taken for one that changed.
            #expect(model.notice?.message == ClosetText.attachIsStale("Closet"))
            #expect(try room("upper-hall").closets == nil)
            #expect(try house.manifest().rooms.contains("closet"))
        }

        /// A layout with an item saved while the sheet is up, as a designer run or another Mac saves one: the room is
        /// not thrown away for the empty one the sheet showed.
        @Test func aRoomThatGainedALayoutSinceTheSheetOpenedStays() async throws {
            let model = try await hallAndClosetRoom()
            await model.requestClosetAttach("closet")
            let request = try #require(model.closetAttachRequest)
            #expect(HouseClosetAttach.removesByDefault(request.contents))
            let store = try house.store(forRoom: "closet")
            let outline = try store.room().outline
            let center = outline.reduce(Vec2(x: 0, z: 0), +) * (1 / Double(outline.count))
            var layout = try store.layout(variant: try store.manifest().activeVariant)
            layout.items = [
                PlacedItem(
                    id: "dresser-9", kind: .dresser, name: "Dresser",
                    size: ItemSize(width: 0.9, depth: 0.45, height: 0.8), position: center, yawDegrees: 0,
                    placedBy: .user)
            ]
            try store.addVariant(named: "dressed", layout: layout)
            let candidate = try #require(request.candidates.first)
            await model.attachRoomAsCloset(request, to: candidate, removingRoom: true)
            #expect(model.notice?.message == ClosetText.attachIsStale("Closet"))
            #expect(try house.manifest().rooms.contains("closet"))
            #expect(!FileManager.default.fileExists(atPath: trashFolder.path))
            #expect(try room("upper-hall").closets == nil)
            // Asked again, the sheet has the new contents, and the room is kept unless told otherwise.
            await model.requestClosetAttach("closet")
            let again = try #require(model.closetAttachRequest)
            #expect(again.contents.layouts == 2 && again.contents.items == 1)
            #expect(!HouseClosetAttach.removesByDefault(again.contents))
            model.notice = nil
            await model.attachRoomAsCloset(again, to: candidate, removingRoom: true)
            #expect(model.notice == nil)
            #expect(try !house.manifest().rooms.contains("closet"))
        }

        /// The parent changed while the sheet is up: the closet is not written as it was.
        @Test func aParentChangedSinceTheSheetOpenedIsNotWritten() async throws {
            let model = try await hallAndClosetRoom()
            await model.requestClosetAttach("closet")
            let request = try #require(model.closetAttachRequest)
            let candidate = try #require(request.candidates.first)
            // The closet's own ceiling is measured meanwhile, which the candidate carries.
            let store = try house.store(forRoom: "closet")
            let before = try store.room()
            let answer = RoomAnswer.ceilingHeight(before.ceilingHeight - 0.1)
            try store.replaceRoom(
                with: try before.answering(answer), expecting: before,
                recording: HistoryEntry(
                    timestamp: Date(timeIntervalSince1970: 1_790_000_000),
                    variant: try store.manifest().activeVariant, roomAnswer: answer, actor: .user))
            await model.attachRoomAsCloset(request, to: candidate, removingRoom: false)
            #expect(model.notice?.message == ClosetText.attachIsStale("Closet"))
            #expect(try room("upper-hall").closets == nil)
        }

        @Test func anAttachTheWindowCannotTakeSaysSo() async throws {
            let model = try await hallAndClosetRoom()
            await model.requestClosetAttach("closet")
            let request = try #require(model.closetAttachRequest)
            let candidate = try #require(request.candidates.first)
            model.showsStyleGallery = true
            await model.attachRoomAsCloset(request, to: candidate, removingRoom: false)
            #expect(model.notice?.message == ClosetText.attachIsBlocked("Closet"))
            model.showsStyleGallery = false
            var gone = request
            gone.slug = "made-up-gone"
            gone.name = "Made-up Gone"
            await model.attachRoomAsCloset(gone, to: candidate, removingRoom: false)
            #expect(model.notice?.message == ClosetText.attachRoomIsGone("Made-up Gone"))
            #expect(try room("upper-hall").closets == nil)
        }

        @Test func theAttachSheetHoldsTheWindow() async throws {
            let model = await model(room: "bedroom-closets", variant: "good")
            #expect(model.canRenameHouse && model.canRepair && model.canChooseLayout)
            model.closetAttachRequest = ClosetAttachRequest(
                slug: "closet", name: "Closet", candidates: [], contents: .init(layouts: 1, items: 0))
            #expect(!model.canRenameHouse && !model.canRepair && !model.canImprove && !model.canChooseLayout)
            model.selectAdjacentVariant(1)
            #expect(model.activeVariant == "good")
            model.closetAttachRequest = nil
            model.selectAdjacentVariant(1)
            #expect(model.activeVariant != "good")
        }

        // MARK: Improve

        /// Improve holds a closet's items, so when one fails a hard rule it says the closet comes first (decision 1316).
        @Test func improveSaysAFailingClosetComesFirst() async throws {
            let model = await model(room: "bedroom-closets", variant: "dresser-in-walk-in")
            model.improver = { _, _, _ in nil }
            await model.proposeImprovement()
            #expect(model.notice?.message == "Improve found no nearby layout that scores higher.")
            // Through the walk-in's far wall, its center still inside.
            _ = await model.apply(.move(itemID: "dresser-2", position: Vec2(x: 0.7, z: -1.85)))
            #expect(model.session?.report.isValid == false)
            await model.proposeImprovement()
            #expect(
                model.notice?.message
                    == "Walk-in fails a hard rule, and Improve leaves a closet's items where they stand, so fix it first."
            )
        }

        // MARK: The designer

        /// A run keeps an item in a closet, locked or not, whatever the designer answers (decision 1325).
        @Test func aDesignerRunKeepsAnUnlockedClosetItem() async throws {
            let script = try temporaryDirectory().appending(path: "script.json")
            try """
            {"schemaVersion": 1, "models": [{"name": "made-up:model", "billing": "subscription", "concurrency": 3}],
             "tally": {"subscription": 0, "privateCloudCompute": 0, "api": 0, "sinceLaunch": 0, "launchCap": 100},
             "attempts": {"none": {"layout": "bedroom-closets/good"}},
             "critique": {"chooses": "good", "rationale": "Made up.", "review": "Made up."}}
            """.write(to: script, atomically: true, encoding: .utf8)
            let service = try ScriptedDesignService(scriptAt: script, fixtures: fixtureCatalog)
            let model = StudioModel(
                house: house, playbook: try Playbook.load(from: repoRoot.appending(path: "Playbook")),
                designer: service, critic: service, calls: service)
            model.selectRoom("bedroom-closets")
            model.selectVariant("dresser-in-walk-in")
            await model.waitForVariants()
            let dresser = try #require(model.session?.layout.item("dresser-2"))
            #expect(!dresser.locked)
            model.openDesigner()
            await model.refreshTally()
            #expect(model.designerSheet?.lockedItems.isEmpty == true)
            #expect(model.designerSheet?.closetItems == [dresser])
            model.designerSheet?.brief = "A quiet bedroom."
            for index in model.designerSheet?.styles.indices ?? 0..<0 {
                let profileID = model.designerSheet?.styles[index].profileID
                model.designerSheet?.styles[index].isChecked = profileID == nil
            }
            let store = try house.store(forRoom: "bedroom-closets")
            let before = Set(try store.manifest().variants.map(\.name))
            await model.startDesign()
            await model.waitForRun()
            let made = try #require(try store.manifest().variants.first { !before.contains($0.name) }?.name)
            #expect(try store.layout(variant: made).item("dresser-2") == dresser)
        }

        // MARK: Views

        @Test func closetViewsCompile() async throws {
            let model = try await importing(unmeasured: true)
            let hall = try index(of: "Made-up Hall", in: model)
            let closet = try index(of: "Closet", in: model)
            for index in [hall, closet] {
                model.selectFoundRoom(index)
                layOut(StudioWindow(model: model))
                let found = try #require(model.importReview?.found)
                layOut(AddRoomSheet(model: model, form: AddRoomForm(importID: "made-up", index: index, found: found)))
            }
            let record = try #require(model.importReview?.record)
            #expect(AddRoomClosets.isSeparateRoom(closet, in: record))
            #expect(!AddRoomClosets.isSeparateRoom(hall, in: record))
            try await addHall(model)
            for row in ["closet-closet-1", "measure-closet-1-ceiling"] {
                model.selectRow(row)
                #expect(model.annotation?.selectedRow == row)
                layOut(StudioWindow(model: model))
            }
            let kept = try #require(model.annotation?.room.closets?.first)
            layOut(ClosetEditor(closet: kept, held: ClosetHoldings(count: 2, layouts: ["good"])) {})
            model.endImport()
            model.selectRoom("bedroom-closets")
            model.selectVariant("dresser-in-walk-in")
            await model.waitForVariants()
            model.selectedItemID = "dresser-2"
            layOut(StudioWindow(model: model))
            let session = try #require(model.session)
            layOut(ClosetsList(room: session.room.room, layout: session.layout) { _ in })
            let contents = HouseClosetAttach.Contents(
                layouts: 2, items: 5,
                finishes: RoomSurfaces(floor: SurfaceFinish(kind: .wood, name: "White oak", source: .lab)))
            layOut(
                ClosetAttachSheet(
                    model: model,
                    request: ClosetAttachRequest(slug: "closet", name: "Closet", candidates: [], contents: contents)))
            let candidate = HouseClosetAttach.Candidate(
                slug: "closet", parentSlug: "upper-hall", parentName: "Upper Hall", closet: kept, gap: 0.12)
            layOut(
                ClosetAttachSheet(
                    model: model,
                    request: ClosetAttachRequest(
                        slug: "closet", name: "Closet", candidates: [candidate], contents: contents)))
        }

        /// The found room's plan places its labels around the checked closet, whose outline only the marks draw, dashed;
        /// unchecked, the plan is the room's alone. The hall is not offered as a closet of its own closet.
        @Test func aFoundRoomsPlanLeavesRoomForItsCheckedClosets() async throws {
            let model = try await importing()
            let hall = try index(of: "Made-up Hall", in: model)
            model.selectFoundRoom(hall)
            let found = try #require(model.importReview?.found)
            let shown = try #require(model.importReview?.scene)
            #expect(shown.elements.contains { $0.style == .closetFloor })
            #expect(!shown.elements.contains { $0.style == .closetWall })
            #expect(shown.unplacedLabels.isEmpty)
            model.setCloset(0, checked: false, forFound: hall)
            #expect(
                model.importReview?.scene
                    == PlanSceneBuilder.build(
                        room: found.room, layout: nil, report: nil, options: StudioModel.annotationPlanOptions))
            #expect(model.attachTargets(forFound: hall).isEmpty)
            let closet = try index(of: "Closet", in: model)
            #expect(model.attachTargets(forFound: closet).map(\.parentName) == ["Made-up Hall"])
        }

        /// Add to House… opens for a room of the import, and leaving the import closes it.
        @Test func theAddSheetOpensForAFoundRoomAndClosesWithTheImport() async throws {
            let model = try await importing()
            let hall = try index(of: "Made-up Hall", in: model)
            model.openAddRoomForm(99)
            #expect(model.addRoomForm == nil)
            model.openAddRoomForm(hall)
            #expect(model.addRoomForm?.index == hall)
            model.endImport()
            #expect(model.addRoomForm == nil)
        }

        /// A click inside a closet on the checklist's plan names it.
        @Test func aClickInAClosetNamesIt() async throws {
            let model = await model(room: "bedroom-closets", variant: "good")
            model.annotateRoom("bedroom-closets")
            let state = try #require(model.annotation)
            let size = CGSize(width: 700, height: 700)
            let map = try #require(MarksLayer.mapping(size: size, scene: state.scene, colorScheme: .light))
            #expect(
                MarksLayer.subject(at: map(inWalkIn), size: size, scene: state.scene, room: state.room) == "closet-2")
        }
    }
#endif
