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
            try export.write(to: folder)
            let model = await model()
            await model.importFile(at: folder)
            return model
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

        // MARK: Placing by hand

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

        @Test func theSidebarOffersAttachOnlyForMagicPlanRooms() async throws {
            let model = try await hallAndClosetRoom()
            #expect(model.rooms.first { $0.id == "closet" }?.isMagicPlan == true)
            #expect(model.rooms.first { $0.id == "living-rect" }?.isMagicPlan == false)
            model.requestClosetAttach("living-rect")
            #expect(model.closetAttachRequest == nil)
            model.requestClosetAttach("closet")
            let request = try #require(model.closetAttachRequest)
            #expect(request.name == "Closet")
            #expect(request.candidates.map(\.parentSlug) == ["upper-hall"])
            #expect(HouseClosetAttach.removesByDefault(request.contents))
            // A sheet, which the keys and the other sheets wait for.
            #expect(model.isPresentingSheet && !model.canImport)
        }

        @Test func attachRoomAsClosetRemovesTheRoomAndSelectsTheParent() async throws {
            let model = try await hallAndClosetRoom()
            model.selectRoom("closet")
            await model.waitForVariants()
            model.requestClosetAttach("closet")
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

        @Test func aRoomKeptBesideItsClosetStays() async throws {
            let model = try await hallAndClosetRoom()
            // Nothing is moved to the Trash, so none is needed.
            model.roomTrash = nil
            model.requestClosetAttach("closet")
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
            model.requestClosetAttach("closet")
            let request = try #require(model.closetAttachRequest)
            var candidate = try #require(request.candidates.first)
            candidate.closet.outline = candidate.closet.outline.map { $0 + Vec2(x: 30, z: 0) }
            await model.attachRoomAsCloset(request, to: candidate, removingRoom: true)
            #expect(model.notice?.message.isEmpty == false)
            #expect(try room("upper-hall").closets == nil)
            #expect(try house.manifest().rooms.contains("closet"))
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
