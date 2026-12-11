#if os(macOS)
    import AtelierCore
    import Foundation
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// Delete Room… (decisions 720 to 724), over temporary houses and a stand-in Trash: the room leaves the house, the
    /// selection moves on, and a run or an edit still saving refuses with its reason.
    @MainActor
    struct StudioRoomDeletionTests {
        private let house: House
        private let trashFolder: URL

        init() throws {
            house = try smallFixtureHouse()
            trashFolder = house.url.deletingLastPathComponent().appending(path: "Trash")
        }

        private func model(selecting slug: String? = "living-rect") async -> StudioModel {
            let model = StudioModel(house: house, playbook: nil)
            model.roomTrash = StandInTrash(folder: trashFolder)
            if let slug {
                model.selectRoom(slug)
                await model.waitForVariants()
            }
            return model
        }

        @Test func deletingTheSelectedRoomSelectsTheNextOne() async throws {
            let slugs = try house.manifest().rooms
            let index = try #require(slugs.firstIndex(of: "living-rect"))
            let model = await model()
            model.requestRoomDeletion("living-rect")
            let count = try house.store(forRoom: "living-rect").manifest().variants.count
            #expect(
                model.pendingRoomDeletion
                    == RoomDeletionRequest(
                        slug: "living-rect", question: RoomDeletionText.question(roomName: "living-rect"),
                        message: RoomDeletionText.message(layoutCount: count)))
            await model.deleteRoom("living-rect")
            #expect(model.pendingRoomDeletion == nil)
            #expect(model.notice == nil)
            #expect(!model.rooms.contains { $0.id == "living-rect" })
            #expect(try !house.manifest().rooms.contains("living-rect"))
            #expect(FileManager.default.fileExists(atPath: trashFolder.appending(path: "living-rect.atelier").path))
            let expected = index < slugs.count - 1 ? slugs[index + 1] : slugs[index - 1]
            #expect(model.selectedRoom == expected)
            #expect(!model.sessions.keys.contains { $0.hasPrefix("living-rect/") })
        }

        @Test func deletingTheLastRoomInTheListSelectsTheOneBefore() async throws {
            let slugs = try house.manifest().rooms
            let last = try #require(slugs.last)
            let model = await model(selecting: last)
            await model.deleteRoom(last)
            #expect(model.selectedRoom == slugs[slugs.count - 2])
        }

        @Test func deletingAnotherRoomKeepsTheSelection() async throws {
            let model = await model()
            await model.deleteRoom("office-small")
            #expect(model.selectedRoom == "living-rect")
            #expect(model.activeVariant != nil)
            #expect(!model.rooms.contains { $0.id == "office-small" })
        }

        @Test func deletingTheOnlyRoomLeavesAnEmptyHouse() async throws {
            let directory = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: directory) }
            let house = try House.openOrCreate(at: directory.appending(path: "house"), name: "H")
            try house.addRoom(try fixtureCatalog.room("living-rect"), name: "Den")
            let model = StudioModel(house: house, playbook: nil)
            model.roomTrash = StandInTrash(folder: directory.appending(path: "Trash"))
            model.selectRoom("den")
            await model.waitForVariants()
            await model.deleteRoom("den")
            #expect(model.rooms.isEmpty)
            #expect(model.selectedRoom == nil)
            #expect(model.activeVariant == nil && model.variants.isEmpty && model.session == nil)
        }

        @Test func aPiecePlacedOnlyThereReadsAsNotPlacedAndStaysInTheCatalog() async throws {
            let model = await model()
            model.selectVariant("good")
            model.selectedItemID = "sofa-1"
            await model.usePiece("harbor-sofa")
            await model.waitForQueuedCommits()
            await model.waitForPlacements()
            #expect(model.piecePlacements["harbor-sofa"]?.isEmpty == false)
            await model.deleteRoom("living-rect")
            await model.waitForPlacements()
            #expect(model.piecePlacements["harbor-sofa"] == nil)
            #expect(model.pieces.contains { $0.id == "harbor-sofa" })
        }

        @Test func aRoomPutBackIsOfferedForAddBack() async throws {
            let model = await model()
            await model.deleteRoom("living-rect")
            #expect(model.unlistedRooms.isEmpty)
            try FileManager.default.moveItem(
                at: trashFolder.appending(path: "living-rect.atelier"),
                to: house.url.appending(path: "living-rect.atelier"))
            model.refreshUnlistedRooms()
            #expect(model.unlistedRooms.map(\.slug) == ["living-rect"])
            #expect(model.canAddBackRoom)
            model.addBackRoom("living-rect")
            #expect(model.unlistedRooms.isEmpty)
            #expect(model.rooms.last?.id == "living-rect")
            #expect(model.selectedRoom == "living-rect")
        }

        @Test func aRefusedMoveKeepsTheRoomAndSaysWhy() async throws {
            let model = await model()
            model.roomTrash = StandInTrash(folder: trashFolder, refusal: "The volume has no Trash.")
            await model.deleteRoom("living-rect")
            #expect(model.rooms.contains { $0.id == "living-rect" })
            #expect(model.selectedRoom == "living-rect")
            #expect(
                model.notice?.message
                    == HouseError.trashFailed(slug: "living-rect", reason: "The volume has no Trash.").description)
        }

        @Test func withoutATrashNothingIsDeleted() async throws {
            let model = await model()
            model.roomTrash = nil
            await model.deleteRoom("living-rect")
            #expect(model.rooms.contains { $0.id == "living-rect" })
            #expect(model.notice?.message == StudioModel.noTrashMessage)
        }

        @Test func aRunWritingToTheRoomRefusesWithItsReason() async throws {
            let model = await model()
            model.designRun = DesignRunState(kind: .design, roomSlug: "living-rect", modelName: "made-up", cards: [])
            model.requestRoomDeletion("living-rect")
            #expect(model.pendingRoomDeletion == nil)
            #expect(model.notice?.message.hasPrefix("A designer run is writing to") == true)
            await model.deleteRoom("living-rect")
            #expect(model.rooms.contains { $0.id == "living-rect" })
            // Another room may go.
            model.notice = nil
            model.requestRoomDeletion("office-small")
            #expect(model.pendingRoomDeletion?.slug == "office-small")
            // A finished run no longer holds the room.
            model.pendingRoomDeletion = nil
            model.designRun?.isFinished = true
            #expect(model.roomDeletionRefusal("living-rect") == nil)
        }

        @Test func deleteRoomIsOffWhileAnotherQuestionOrModeHoldsTheWindow() async throws {
            let model = await model()
            #expect(model.canDeleteRoom("living-rect") && model.canDeleteSelectedRoom)
            model.pendingVariantDeletion = "no-lamps"
            #expect(!model.canDeleteRoom("living-rect"))
            model.pendingVariantDeletion = nil
            model.mode = .compareAll
            #expect(!model.canDeleteRoom("living-rect"))
            model.mode = .edit
            #expect(!model.canDeleteRoom("no-such-room"))
            let empty = await self.model(selecting: nil)
            #expect(!empty.canDeleteSelectedRoom)
        }
    }
#endif
