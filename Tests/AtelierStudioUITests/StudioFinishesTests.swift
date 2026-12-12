#if os(macOS)
    import AtelierCore
    import AtelierUSD
    import Foundation
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// Floor and wall finishes in the window (decision 767): the room's through the answer path, off the undo stack,
    /// and a layout's proposal as an undoable edit.
    @MainActor
    struct StudioFinishesTests {
        private let house: House

        init() throws {
            house = try smallFixtureHouse()
        }

        private func openGood() async throws -> StudioModel {
            let model = StudioModel(house: house, playbook: nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            return model
        }

        private let oak = SurfaceFinish(
            kind: .wood, color: LabColor(l: 62, a: 8, b: 28), name: "White oak", source: .lab)
        private let sage = SurfaceFinish(kind: .paint, name: "Sage", source: .hex)

        private var surfaces: RoomSurfaces {
            RoomSurfaces(floor: oak, walls: SurfaceFinish(kind: .paint, source: .lab))
        }

        @Test func aRoomFinishIsWrittenAsAnAnswer() async throws {
            let model = try await openGood()
            model.referenceVariant = "no-lamps"
            await model.setRoomSurfaces(surfaces)
            let store = try house.store(forRoom: "living-rect")
            let data = try Data(contentsOf: store.url.appending(path: "room.json"))
            let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            #expect(object["schemaVersion"] as? Int == 3)
            #expect(try store.room().surfaces == surfaces)
            let line = try #require(try store.history().last)
            #expect(line.roomAnswer == .surfaces(surfaces) && line.schemaVersion == 5 && line.variant == "good")
            #expect(model.roomSurfaces == surfaces)
            #expect(model.openedSession("no-lamps")?.room.room.surfaces == surfaces)
            #expect(model.notice == nil)
        }

        @Test func aRoomFinishIsNotOnTheUndoStack() async throws {
            let model = try await openGood()
            #expect(model.session?.canUndo == false)
            await model.setRoomSurfaces(surfaces)
            #expect(model.session?.canUndo == false)
            await model.setRoomSurfaces(nil)
            #expect(try house.store(forRoom: "living-rect").room().surfaces == nil)
            #expect(model.roomSurfaces == nil)
        }

        @Test func aRoomChangedOnDiskIsReadAgain() async throws {
            let model = try await openGood()
            let store = try house.store(forRoom: "living-rect")
            var behind = try store.room()
            behind.ceilingHeight += 0.1
            try store.replaceRoom(
                with: behind, expecting: try store.room(),
                recording: HistoryEntry(
                    timestamp: Date(), variant: "good", roomAnswer: .ceilingHeight(behind.ceilingHeight), actor: .user))
            await model.setRoomSurfaces(surfaces)
            #expect(model.notice?.message == ProjectStoreError.roomChanged.description)
            #expect(model.session?.room.room == (try store.room()))
            #expect(try store.room().surfaces == nil)
        }

        @Test func aRoomFinishWaitsForQueuedCommits() async throws {
            let model = try await openGood()
            let move = Task { await model.apply(.move(itemID: "armchair-1", position: Vec2(x: 3.0, z: 2.6))) }
            while model.queuedCommitCount == 0, model.session?.canUndo == false { await Task.yield() }
            await model.setRoomSurfaces(surfaces)
            _ = await move.value
            let history = try house.store(forRoom: "living-rect").history()
            let moveIndex = try #require(history.firstIndex { $0.operation != nil })
            let answerIndex = try #require(history.firstIndex { $0.roomAnswer != nil })
            #expect(moveIndex < answerIndex)
            #expect(model.session?.room.room.surfaces == surfaces)
            #expect(model.session?.layout.item("armchair-1")?.position == Vec2(x: 3.0, z: 2.6))
        }

        @Test func proposalsUndoAndRedo() async throws {
            let model = try await openGood()
            // The first commit stamps the layout's provenance `edited`; still no score change shows.
            await model.setProposedSurfaces(RoomSurfaces(floor: oak))
            #expect(model.lastDelta == nil)
            await model.undo()
            #expect(model.lastDelta == nil && model.proposedSurfaces == nil)
            await model.apply(.move(itemID: "armchair-1", position: Vec2(x: 3.0, z: 2.6)))
            let moved = try #require(model.lastDelta)
            let proposal = RoomSurfaces(wallFinishes: [WallFinish(wallID: "wall-3", finish: sage)])
            await model.setProposedSurfaces(proposal)
            #expect(model.proposedSurfaces == proposal)
            #expect(model.session?.undoName == "Proposed Finishes")
            #expect(model.lastDelta == moved)
            #expect(try house.store(forRoom: "living-rect").layout(variant: "good").proposedSurfaces == proposal)
            await model.undo()
            #expect(model.proposedSurfaces == nil)
            #expect(model.lastDelta == moved)
            await model.redo()
            #expect(model.proposedSurfaces == proposal)
            #expect(model.lastDelta == moved)
            await model.setProposedSurfaces(RoomSurfaces())
            #expect(model.proposedSurfaces == nil)
        }

        @Test func finishesAreHeldWhileASheetOrSendIsUp() async throws {
            let model = try await openGood()
            #expect(model.canChangeFinishes)
            model.sendState = StudioModel.SendState(
                phase: .canceled, roomSlug: "living-rect", variant: "good", includeCeiling: false,
                seeThroughWalls: false)
            #expect(!model.canChangeFinishes)
            await model.setProposedSurfaces(RoomSurfaces(floor: oak))
            #expect(model.proposedSurfaces == nil)
            await model.setRoomSurfaces(surfaces)
            #expect(try house.store(forRoom: "living-rect").room().surfaces == nil)
            model.sendState = nil

            model.selectVariant("chair-in-door-swing")
            await model.waitForVariants()
            await model.proposeRepair()
            #expect(model.repairProposal != nil)
            #expect(!model.canChangeFinishes)
            await model.setProposedSurfaces(RoomSurfaces(floor: oak))
            #expect(model.proposedSurfaces == nil)
        }

        @Test func theFinishSheetHoldsTheEditMenu() async throws {
            let model = try await openGood()
            #expect(!model.isPresentingSheet && model.editMenuReachesLayout)
            model.openFinishSheet(.room, .walls)
            #expect(model.finishSheet == FinishSheetState(target: .room, surface: .walls, selectedWallID: nil))
            #expect(model.isPresentingSheet && !model.editMenuReachesLayout && !model.canChangeFinishes)
            model.finishSheet?.selectedWallID = "wall-2"
            #expect(model.highlightedWallID == "wall-2")
            model.closeFinishSheet()
            #expect(model.finishSheet == nil && model.highlightedWallID == nil && model.editMenuReachesLayout)
        }

        @Test func samplingAPhotoReadsItsCenter() async throws {
            let directory = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: directory) }
            let side = 40
            var rgba = [UInt8](repeating: 255, count: side * side * 4)
            for y in 8..<32 {
                for x in 8..<32 {
                    let index = (y * side + x) * 4
                    rgba[index] = 40
                    rgba[index + 1] = 160
                    rgba[index + 2] = 60
                }
            }
            let url = directory.appending(path: "swatch.png")
            #expect(FinishImage.writePNG(rgba, width: side, height: side, to: url))
            let color = try #require(await StudioModel.sampleColor(from: url))
            #expect(color.a < -30 && color.b > 20)
            #expect(await StudioModel.sampleColor(from: directory.appending(path: "missing.png")) == nil)
        }

        /// `Fixtures/studio/finishes.json`, which `--finishes` applies for the screenshots (decision 768).
        @Test func aFinishScriptAppliesAtLaunch() async throws {
            let script = try StudioLaunchOptions.FinishScript.read(
                from: repoRoot.appending(path: "Fixtures/studio/finishes.json"))
            #expect(script.room?.wallFinishes.map(\.wallID) == ["wall-4"])
            let model = try await openGood()
            await model.applyFinishScript(script)
            let store = try house.store(forRoom: "living-rect")
            let room = try #require(
                try JSONSerialization.jsonObject(with: Data(contentsOf: store.url.appending(path: "room.json")))
                    as? [String: Any])
            let layout = try #require(
                try JSONSerialization.jsonObject(with: Data(contentsOf: store.url.appending(path: "designs/good.json")))
                    as? [String: Any])
            #expect(room["schemaVersion"] as? Int == 3 && layout["schemaVersion"] as? Int == 2)
            #expect(model.roomSurfaces == script.room && model.proposedSurfaces == script.layout)
            #expect(model.notice == nil)
        }

        /// The sheet's forms make the surfaces in the room's wall order, and name the row of a mistake.
        @Test func theSheetMakesSurfacesInWallOrder() throws {
            let room = try fixtureCatalog.room("living-rect")
            var gray = FinishForm(nil)
            gray.entry = .hex
            gray.hex = "#CCCCCC"
            let made = FinishSheet.surfaces(
                floor: nil, walls: FinishForm(sage), own: ["wall-3": gray, "wall-1": FinishForm(oak)], room: room)
            #expect(try made.get()?.wallFinishes.map(\.wallID) == ["wall-1", "wall-3"])
            #expect(FinishSheet.surfaces(floor: nil, walls: nil, own: [:], room: room) == .success(nil))
            gray.hex = "#CCC"
            let refused = FinishSheet.surfaces(floor: nil, walls: nil, own: ["wall-3": gray], room: room)
            #expect(refused == .failure(FinishSheetError(row: "wall-3", error: .hexNotSixDigits)))
        }
    }
#endif
