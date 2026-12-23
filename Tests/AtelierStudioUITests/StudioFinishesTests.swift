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
            await model.setRoomSurfaces(surfaces, replacing: model.roomSurfaces)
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
            await model.setRoomSurfaces(surfaces, replacing: model.roomSurfaces)
            #expect(model.session?.canUndo == false)
            await model.setRoomSurfaces(nil, replacing: model.roomSurfaces)
            #expect(try house.store(forRoom: "living-rect").room().surfaces == nil)
            #expect(model.roomSurfaces == nil)
        }

        /// A room changed on disk in what the sheet does not touch, its ceiling here, takes the finishes on top of
        /// the change, and the window takes both.
        @Test func aFinishIsWrittenOverTheRoomOnDisk() async throws {
            let model = try await openGood()
            let store = try house.store(forRoom: "living-rect")
            var behind = try store.room()
            behind.ceilingHeight += 0.1
            try store.replaceRoom(
                with: behind, expecting: try store.room(),
                recording: HistoryEntry(
                    timestamp: Date(), variant: "good", roomAnswer: .ceilingHeight(behind.ceilingHeight), actor: .user))
            await model.setRoomSurfaces(surfaces, replacing: model.roomSurfaces)
            #expect(model.notice == nil)
            #expect(try store.room().surfaces == surfaces)
            #expect(try store.room().ceilingHeight == behind.ceilingHeight)
            #expect(model.session?.room.room == (try store.room()))
        }

        /// Another Mac changed the finishes while the sheet was up: nothing is written over them, the window takes
        /// them, and the notice says so (the review's finding 3).
        @Test func finishesChangedOnAnotherMacAreNotOverwritten() async throws {
            let model = try await openGood()
            model.openFinishSheet(.room, .floor)
            let start = try #require(model.finishSheet).start
            let store = try house.store(forRoom: "living-rect")
            let theirs = RoomSurfaces(walls: sage)
            let before = try store.room()
            try store.replaceRoom(
                with: try before.answering(.surfaces(theirs)), expecting: before,
                recording: HistoryEntry(timestamp: Date(), variant: "good", roomAnswer: .surfaces(theirs), actor: .user)
            )
            model.closeFinishSheet()
            await model.setRoomSurfaces(surfaces, replacing: start)
            #expect(try store.room().surfaces == theirs)
            #expect(model.roomSurfaces == theirs)
            #expect(model.notice?.message == StudioModel.finishesChangedElsewhere)
            #expect(StudioModel.finishesChangedElsewhere.hasPrefix(StudioModel.updatedFromAnotherMac))
        }

        /// A proposal changed while the sheet was up is not overwritten either.
        @Test func aProposalChangedMeanwhileIsNotOverwritten() async throws {
            let model = try await openGood()
            model.openFinishSheet(.layout, .walls)
            let start = try #require(model.finishSheet).start
            model.closeFinishSheet()
            let theirs = RoomSurfaces(floor: oak)
            await model.setProposedSurfaces(theirs, replacing: model.proposedSurfaces)
            await model.setProposedSurfaces(RoomSurfaces(walls: sage), replacing: start)
            #expect(model.proposedSurfaces == theirs)
            #expect(model.notice?.message == StudioModel.finishesChangedElsewhere)
        }

        /// ⌘] with the sheet up changes nothing, so the sheet's forms are never saved onto another layout, and choosing
        /// a layout or a room closes the sheet (the review's findings 1 and 2).
        @Test func theSheetHoldsTheLayoutItOpenedOver() async throws {
            let model = try await openGood()
            model.openFinishSheet(.layout, .walls)
            #expect(!model.canChooseLayout && !model.canRepair && !model.canImport && !model.canOpenNewPiece)
            #expect(!model.canRenameHouse && model.sheetBlock(besides: nil) != nil)
            model.selectAdjacentVariant(1)
            #expect(model.activeVariant == "good" && model.finishSheet != nil)
            model.selectVariant("no-lamps")
            #expect(model.finishSheet == nil)
            model.selectVariant("good")
            model.openFinishSheet(.room, .floor)
            model.selectRoom("bedroom-rect")
            await model.waitForVariants()
            #expect(model.finishSheet == nil)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.openFinishSheet(.room, .floor)
            model.clearRoomSelection()
            #expect(model.finishSheet == nil)
        }

        @Test func aRoomFinishWaitsForQueuedCommits() async throws {
            let model = try await openGood()
            // Each runs at once to where it waits for its commit.
            // Four edits: with one, the room's write could land after it without having waited.
            let move = Task.immediate {
                await model.apply(.move(itemID: "armchair-1", position: Vec2(x: 3.0, z: 2.6)))
            }
            let locks = ["sofa-1", "rug-1", "plant-1"].map { id in
                Task.immediate { await model.apply(.lock(itemID: id)) }
            }
            #expect(model.queuedCommitCount == 4)
            await model.setRoomSurfaces(surfaces, replacing: model.roomSurfaces)
            _ = await move.value
            for lock in locks { _ = await lock.value }
            let history = try house.store(forRoom: "living-rect").history()
            let lastEdit = try #require(history.lastIndex { $0.operation != nil })
            let answerIndex = try #require(history.firstIndex { $0.roomAnswer != nil })
            #expect(lastEdit < answerIndex && history.count { $0.operation != nil } == 4)
            #expect(model.session?.room.room.surfaces == surfaces)
            #expect(model.session?.layout.item("armchair-1")?.position == Vec2(x: 3.0, z: 2.6))
        }

        @Test func proposalsUndoAndRedo() async throws {
            let model = try await openGood()
            // The first commit stamps the layout's provenance `edited`; still no score change shows.
            await model.setProposedSurfaces(RoomSurfaces(floor: oak), replacing: model.proposedSurfaces)
            #expect(model.lastDelta == nil)
            await model.undo()
            #expect(model.lastDelta == nil && model.proposedSurfaces == nil)
            await model.apply(.move(itemID: "armchair-1", position: Vec2(x: 3.0, z: 2.6)))
            let moved = try #require(model.lastDelta)
            let proposal = RoomSurfaces(wallFinishes: [WallFinish(wallID: "wall-3", finish: sage)])
            await model.setProposedSurfaces(proposal, replacing: model.proposedSurfaces)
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
            await model.setProposedSurfaces(RoomSurfaces(), replacing: model.proposedSurfaces)
            #expect(model.proposedSurfaces == nil)
        }

        @Test func finishesAreHeldWhileASheetOrSendIsUp() async throws {
            let model = try await openGood()
            #expect(model.canChangeFinishes)
            model.sendState = StudioModel.SendState(
                phase: .canceled, roomSlug: "living-rect", variant: "good", includeCeiling: false,
                seeThroughWalls: false)
            #expect(!model.canChangeFinishes)
            await model.setProposedSurfaces(RoomSurfaces(floor: oak), replacing: model.proposedSurfaces)
            #expect(model.proposedSurfaces == nil)
            await model.setRoomSurfaces(surfaces, replacing: model.roomSurfaces)
            #expect(try house.store(forRoom: "living-rect").room().surfaces == nil)
            model.sendState = nil

            model.selectVariant("chair-in-door-swing")
            await model.waitForVariants()
            await model.proposeRepair()
            #expect(model.repairProposal != nil)
            #expect(!model.canChangeFinishes)
            await model.setProposedSurfaces(RoomSurfaces(floor: oak), replacing: model.proposedSurfaces)
            #expect(model.proposedSurfaces == nil)
        }

        @Test func theFinishSheetHoldsTheEditMenu() async throws {
            let model = try await openGood()
            #expect(!model.isPresentingSheet && model.editMenuReachesLayout)
            model.openFinishSheet(.room, .walls)
            let id = try #require(model.finishSheet?.id)
            #expect(model.finishSheet == FinishSheetState(id: id, target: .room, surface: .walls, selectedWallID: nil))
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

        private func paintPage() throws -> ProductPage {
            let url = fixtureCatalog.root.appending(path: "listings/pages/paint-labeled.page.json")
            return try ProductPage.decoded(from: Data(contentsOf: url))
        }

        /// A paint color's page is read through the loader the window holds, and fills nothing on its own: the room
        /// and the layout keep their finishes until Save (decision 838).
        @Test func aPaintPageIsReadAndNothingIsSaved() async throws {
            let model = try await openGood()
            #expect(!model.canReadPaintPage)
            model.paintPageLoader = StandInPageLoader(result: .success(try paintPage()))
            #expect(model.canReadPaintPage)
            let paint = try await model.readPaintPage(" https://www.example.com/colors/lp-218 ").get()
            #expect(paint.hex == "#5A7380" && paint.label == "Larkspur Paint Harbor Fog LP-218")
            #expect(model.roomSurfaces == nil && model.proposedSurfaces == nil)
            #expect(try house.store(forRoom: "living-rect").room().surfaces == nil)
            #expect(await model.readPaintPage("harbor fog") == .failure(.notAWebAddress))
            model.paintPageLoader = StandInPageLoader(result: .failure(.blocked(site: "example.com", status: 403)))
            #expect(
                await model.readPaintPage("https://www.example.com/x")
                    == .failure(.load(.blocked(site: "example.com", status: 403))))
        }

        /// The import fills the row's form as it stands then; a wall row cleared meanwhile takes nothing.
        @Test func aPaintImportFillsItsRow() throws {
            let paint = try PaintPageReader.read(try paintPage()).get()
            var floor: FinishForm? = nil
            var builtIn: FinishForm? = nil
            var walls: FinishForm? = FinishForm(nil)
            var own: [String: FinishForm] = ["wall-2": FinishForm(nil)]
            own["wall-2"]?.lrv = "20"
            let wall = FinishSheet.importing(
                paint, surface: .walls, toRow: "wall-2", floor: &floor, walls: &walls, own: &own, builtIn: &builtIn)
            #expect(wall?.offeredLRV == "16" && own["wall-2"]?.lrv == "20" && own["wall-2"]?.hex == "#5A7380")
            #expect(walls == FinishForm(nil))
            _ = FinishSheet.importing(
                paint, surface: .walls, toRow: nil, floor: &floor, walls: &walls, own: &own, builtIn: &builtIn)
            #expect(walls?.lrv == "16")
            #expect(
                FinishSheet.importing(
                    paint, surface: .walls, toRow: "wall-3", floor: &floor, walls: &walls, own: &own, builtIn: &builtIn)
                    == nil)
            #expect(
                FinishSheet.importing(
                    paint, surface: .floor, toRow: nil, floor: &floor, walls: &walls, own: &own, builtIn: &builtIn)
                    == nil)
        }

        /// A Nix reading's image is read through the window's text reader and fills nothing on its own (decision 859).
        /// The stand-in gives made-up lines; with none, or none that hold a color, the image's swatch is sampled.
        @Test func aNixImageIsReadThroughTheReaderThenItsSwatch() async throws {
            let directory = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: directory) }
            let (width, height) = (60, 40)
            var rgba = [UInt8](repeating: 255, count: width * height * 4)
            for index in stride(from: 0, to: rgba.count, by: 4) {
                (rgba[index], rgba[index + 1], rgba[index + 2]) = (0xEC, 0xE9, 0xDF)
            }
            let url = directory.appending(path: "made-up-reading.png")
            #expect(FinishImage.writePNG(rgba, width: width, height: height, to: url))
            let model = try await openGood()
            model.scanTextReader = StandInScanTextReader(lines: ["#ece9df", "92.23, -0.10, 4.88", "nix"])
            let read = await model.readNixImage(.file(url))
            #expect(read == .reading(NixReading(hex: "#ECE9DF", lab: LabColor(l: 92.23, a: -0.10, b: 4.88))))
            #expect(model.roomSurfaces == nil && model.proposedSurfaces == nil)
            #expect(try house.store(forRoom: "living-rect").room().surfaces == nil)
            model.scanTextReader = StandInScanTextReader(lines: ["nix", "Color Sensor"])
            #expect(await model.readNixImage(.file(url)) == .swatch(hex: "ECE9DF"))
            model.scanTextReader = nil
            #expect(await model.readNixImage(.data(try Data(contentsOf: url), name: nil)) == .swatch(hex: "ECE9DF"))
            model.scanTextReader = StandInScanTextReader(lines: ["92,23, -0,10, 4,88"])
            #expect(await model.readNixImage(.file(url)) == .failure(.commaDecimal))
            model.scanTextReader = StandInScanTextReader(lines: nil)
            #expect(await model.readNixImage(.data(Data("nope".utf8), name: nil)) == .failure(.notAnImage))
        }

        /// A Nix reading fills the row's form as it stands then; a row cleared meanwhile, or a failure, takes nothing.
        @Test func aNixReadingFillsItsRow() {
            let scan = NixScan.reading(NixReading(hex: "#ECE9DF", lab: LabColor(l: 92.23, a: -0.10, b: 4.88)))
            var floor: FinishForm? = nil
            var builtIn: FinishForm? = nil
            var walls: FinishForm? = FinishForm(nil)
            var own: [String: FinishForm] = [:]
            let made = FinishSheet.importing(
                scan, surface: .walls, toRow: nil, floor: &floor, walls: &walls, own: &own, builtIn: &builtIn)
            #expect(made?.notes.first == NixReadingText.adapted)
            #expect(walls?.entry == .lab && walls?.l == "92.18" && walls?.lrv == "81")
            #expect(
                FinishSheet.importing(
                    scan, surface: .walls, toRow: "wall-3", floor: &floor, walls: &walls, own: &own, builtIn: &builtIn)
                    == nil)
            #expect(
                FinishSheet.importing(
                    scan, surface: .floor, toRow: nil, floor: &floor, walls: &walls, own: &own, builtIn: &builtIn)
                    == nil)
            #expect(
                FinishSheet.importing(
                    .failure(.noColor), surface: .walls, toRow: nil, floor: &floor, walls: &walls, own: &own,
                    builtIn: &builtIn) == nil)
        }

        // MARK: Floor images and tiles (decision 1190)

        private static let tiledFloor: SurfaceImage = {
            let original = SurfaceTile.Original(
                digest: String(repeating: "a1", count: 32), fileExtension: .png, pixelWidth: 600, pixelHeight: 240)
            let tile = SurfaceTile(
                width: 1.905, height: 0.762, match: .straight, repeatWidth: 1.905, repeatHeight: 0.762,
                widthSource: .owner, heightSource: .owner, original: original,
                crop: SurfaceTile.PixelRect(x: 0, y: 0, width: 600, height: 240), directionDegrees: 90)
            return SurfaceImage(digest: String(repeating: "b2", count: 32), fileExtension: .png, tile: tile)
        }()

        private func schemaVersion(of file: URL) throws -> Int? {
            let object = try JSONSerialization.jsonObject(with: Data(contentsOf: file)) as? [String: Any]
            return object?["schemaVersion"] as? Int
        }

        @Test func aFloorImageIsSavedOnTheRoom() async throws {
            let model = try await openGood()
            var floor = oak
            floor.image = SurfaceImage(digest: String(repeating: "c3", count: 32), fileExtension: .jpg)
            let wanted = RoomSurfaces(floor: floor)
            await model.setRoomSurfaces(wanted, replacing: model.roomSurfaces)
            #expect(model.notice == nil)
            let store = try house.store(forRoom: "living-rect")
            #expect(try schemaVersion(of: store.url.appending(path: "room.json")) == 9)
            #expect(try store.room().surfaces?.floor?.image == floor.image)
            #expect(model.roomSurfaces == wanted)
            #expect(FinishText.chip(model.roomSurfaces?.floor) == "Wood · White oak · image")
        }

        @Test func aTiledProposalIsAnUndoableEdit() async throws {
            let model = try await openGood()
            var floor = oak
            floor.image = Self.tiledFloor
            let proposal = RoomSurfaces(floor: floor)
            await model.setProposedSurfaces(proposal, replacing: model.proposedSurfaces)
            let store = try house.store(forRoom: "living-rect")
            let file = store.url.appending(path: "designs/good.json")
            #expect(try schemaVersion(of: file) == 7)
            #expect(try store.layout(variant: "good").proposedSurfaces == proposal)
            #expect(model.session?.undoName == "Proposed Finishes")
            #expect(FinishText.proposed(model.proposedSurfaces?.floor, room: nil) == "Wood · White oak · tiled")
            await model.undo()
            #expect(model.proposedSurfaces == nil)
            #expect(try store.layout(variant: "good").proposedSurfaces == nil)
            #expect(try schemaVersion(of: file).map { $0 < 7 } == true)
            await model.redo()
            #expect(model.proposedSurfaces == proposal)
        }

        /// An image entered for the floor lands on the floor's form, and the sheet's surfaces carry it.
        @Test func theSheetMakesAFloorWithItsImage() throws {
            let room = try fixtureCatalog.room("living-rect")
            var floor: FinishForm? = FinishForm(oak)
            FinishSheet.applying(Self.tiledFloor, toFloor: &floor)
            #expect(floor?.image == Self.tiledFloor)
            let made = try #require(try FinishSheet.surfaces(floor: floor, walls: nil, own: [:], room: room).get())
            #expect(made.floor?.image == Self.tiledFloor && made.floor?.name == "White oak")
            #expect(made.walls == nil && made.wallFinishes.isEmpty)
            // A floor form cleared meanwhile takes nothing.
            var cleared: FinishForm? = nil
            FinishSheet.applying(Self.tiledFloor, toFloor: &cleared)
            #expect(cleared == nil)
        }

        /// What was started for a wall's form still lands on it with another wall selected, and not once the form was
        /// cleared, though it has a form again, or the sheet was closed and opened again (decision 1377).
        @Test func aLateResultIsForItsOwnSheetAndRow() async throws {
            let model = try await openGood()
            model.openFinishSheet(.room, .walls)
            model.finishSheet?.selectedWallID = "wall-1"
            let first = try #require(model.finishSheet?.ticket(row: "wall-1"))
            let walls = try #require(model.finishSheet?.ticket(row: nil))
            model.finishSheet?.selectedWallID = "wall-2"
            #expect(model.finishSheet?.takes(first) == true && model.finishSheet?.takes(walls) == true)
            model.finishSheet?.noteCleared(row: "wall-1")
            #expect(model.finishSheet?.takes(first) == false && model.finishSheet?.takes(walls) == true)
            let again = try #require(model.finishSheet?.ticket(row: "wall-1"))
            #expect(model.finishSheet?.takes(again) == true)
            model.closeFinishSheet()
            model.openFinishSheet(.room, .walls)
            #expect(model.finishSheet?.takes(again) == false && model.finishSheet?.takes(walls) == false)
        }
    }
#endif
