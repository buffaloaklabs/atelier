#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import AtelierTestSupport
    import AtelierUSD
    import Foundation
    import SceneKit
    import Synchronization
    import Testing

    @testable import AtelierStudioUI

    /// The room in 3D (decision 834) over a fixture house in a temporary folder: the toolbar's toggle, the exports it
    /// asks for while it shows and only then, debounced, and Send to Vision Pro from it to a stand-in headset.
    @MainActor
    final class StudioRoom3DTests {
        private let house: House

        /// This test's folder, which holds each model's 3D folder too, so the test removes them all.
        private let directory: URL

        init() throws {
            house = try smallFixtureHouse()
            directory = try temporaryDirectory()
        }

        deinit {
            try? FileManager.default.removeItem(at: directory)
        }

        private func open(_ variant: String = "good") async -> (StudioModel, StandInSpatialPreview) {
            let model = StudioModel(house: house, playbook: nil)
            model.room3DFolder = directory.appending(path: "3d-\(UUID().uuidString)", directoryHint: .isDirectory)
            let sender = StandInSpatialPreview(.connected)
            model.makeSpatialSender = { sender }
            model.room3DDebounce = .milliseconds(150)
            model.selectRoom("living-rect")
            model.selectVariant(variant)
            await model.waitForVariants()
            return (model, sender)
        }

        private func moved(_ model: StudioModel, by step: Double) async {
            guard let sofa = model.session?.layout.items.first(where: { $0.id == "sofa-1" })?.position else {
                Issue.record("No sofa-1 in the layout")
                return
            }
            _ = await model.apply(.move(itemID: "sofa-1", position: Vec2(x: sofa.x + step, z: sofa.z)))
        }

        /// A wall, surface or ceiling item waits for a click on the plan, so the plan comes back for it, and showing the
        /// room in 3D again gives the wait up (decision 1643).
        @Test func addingAMountedItemPutsThePlanBack() async throws {
            let (model, _) = await open()
            model.showRoom3D()
            await model.beginAdding(.wallArt)
            #expect(!model.showsRoom3D)
            #expect(model.pendingMountedKind == .wallArt)
            model.showRoom3D()
            #expect(model.showsRoom3D)
            #expect(model.pendingMountedKind == nil)
            // A floor item needs no click, so the 3D view stays.
            await model.beginAdding(.plant)
            #expect(model.showsRoom3D)
        }

        @Test func theToggleShowsTheRoomIn3DAndPutsThePlanBack() async throws {
            let (model, _) = await open()
            #expect(!model.showsRoom3D)
            #expect(model.canShowRoom3D)
            model.toggleRoom3D()
            #expect(model.showsRoom3D)
            await model.waitForRoom3D()
            let scene = try #require(model.room3D.scene)
            #expect(model.room3D.failure == nil)
            #expect(!model.room3D.isGenerating)
            #expect(FileManager.default.fileExists(atPath: scene.file.path))
            // A temporary file, never the house's exports.
            #expect(!scene.file.path.hasPrefix(house.url.path))
            #expect(!FileManager.default.fileExists(atPath: house.url.appending(path: "exports").path))
            #expect(model.room3DExportCount == 1)

            model.toggleRoom3D()
            #expect(!model.showsRoom3D)
            #expect(model.room3D.scene == nil)
            #expect(StudioToolbar.room3DHelp(showing: true) == "Back to the plan")
            #expect(StudioToolbar.room3DHelp(showing: false) == "Show the room in 3D")
        }

        @Test func editsUndoAndAnotherLayoutExportAgainWhileItShows() async throws {
            let (model, _) = await open()
            model.showRoom3D()
            await model.waitForRoom3D()
            let first = try #require(model.room3D.scene)

            await moved(model, by: 0.1)
            await model.waitForRoom3D()
            #expect(model.room3DExportCount == 2)
            let afterEdit = try #require(model.room3D.scene)
            #expect(afterEdit.file != first.file)
            // The same room, so the camera stays where the person put it.
            #expect(afterEdit.room == first.room)

            await model.undo()
            await model.waitForRoom3D()
            #expect(model.room3DExportCount == 3)

            model.selectVariant("no-lamps")
            await model.waitForVariants()
            await model.waitForRoom3D()
            #expect(model.room3DExportCount == 4)
            #expect(model.room3D.scene?.room == first.room)
        }

        @Test func nothingIsExportedWhileThePlanShows() async throws {
            let (model, _) = await open()
            await moved(model, by: 0.1)
            model.selectVariant("no-lamps")
            await model.waitForVariants()
            await model.waitForRoom3D()
            #expect(model.room3DExportCount == 0)
            #expect(model.room3DTask == nil)

            model.showRoom3D()
            await model.waitForRoom3D()
            model.hideRoom3D()
            await moved(model, by: 0.1)
            await model.undo()
            await model.waitForRoom3D()
            #expect(model.room3DExportCount == 1)
        }

        @Test func aBurstOfEditsMakesOneExport() async throws {
            let (model, _) = await open()
            // Long enough that the edits, each evaluated in a debug build on a busy machine, land inside it.
            model.room3DDebounce = .seconds(3)
            model.showRoom3D()
            await model.waitForRoom3D()
            #expect(model.room3DExportCount == 1)
            await moved(model, by: 0.05)
            await moved(model, by: 0.05)
            await moved(model, by: 0.05)
            await model.waitForRoom3D()
            #expect(model.room3DExportCount == 2)
        }

        @Test func sendingFromThe3DViewReachesTheHeadset() async throws {
            let (model, sender) = await open()
            model.showRoom3D()
            await model.waitForRoom3D()
            #expect(model.canSend)
            await model.sendToVisionPro()
            #expect(model.sendState?.phase == .sent(SendResult(route: .usdStage, device: "Made-up Vision Pro")))
            #expect(sender.sent.count == 1)
            // The send's file is the house's export, with its ceiling, not the 3D view's.
            #expect(sender.sent.first?.file == house.url.appending(path: "exports/living-rect/good.usdz"))
            #expect(sender.sent.first?.options.includeCeiling == true)
            model.dismissSend()
            #expect(model.showsRoom3D)
            await model.closeSendSession()
        }

        @Test func the3DViewOutlivesASheet() async throws {
            let (model, _) = await open()
            model.showRoom3D()
            await model.waitForRoom3D()
            model.openFinishSheet(.room, .walls)
            #expect(model.finishSheet != nil)
            #expect(model.showsRoom3D)
            model.closeFinishSheet()
            #expect(model.finishSheet == nil)
            #expect(model.showsRoom3D)
            #expect(model.room3D.scene != nil)
        }

        @Test func compareAllPutsThePlanBack() async throws {
            let (model, _) = await open()
            model.showRoom3D()
            await model.waitForRoom3D()
            await model.enterCompareAll()
            #expect(!model.showsRoom3D)
            #expect(!model.canShowRoom3D)
            model.leaveCompareAll()
            #expect(!model.showsRoom3D)
        }

        /// What the 3D view's folder holds beside the models' copies.
        private func exports(in folder: URL) -> [String] {
            ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
                .filter { $0 != Room3DModels.folderName }
        }

        /// Hiding the view removes its exports, and letting the window go removes its folder.
        @Test func hidingRemovesTheExports() async throws {
            let (model, _) = await open()
            model.showRoom3D()
            await model.waitForRoom3D()
            let folder = try #require(model.room3DFolder)
            #expect(exports(in: folder) == ["room-1.usdz"])
            model.hideRoom3D()
            #expect(exports(in: folder).isEmpty)
            model.removeRoom3DFolder()
            #expect(model.room3DFolder == nil)
            #expect(!FileManager.default.fileExists(atPath: folder.path))
        }

        /// Opens the 3D view's house with a made-up chair's model on `armchair-1`.
        private func openWithAModel() async throws -> StudioModel {
            let (model, _) = await open()
            let file = directory.appending(path: "made-up-chair.usdz")
            try SyntheticPieceModel.write(SyntheticPieceModel.chair, to: file)
            await model.attachModel(from: file, to: "reading-lounge-chair")
            let piece = try #require(model.pieces.first { $0.id == "reading-lounge-chair" })
            try #require(piece.modelFile != nil)
            await model.apply(.setPiece(itemID: "armchair-1", piece: PieceAssignment(piece)))
            return model
        }

        /// Each file under the 3D folder's `models/`, with the number the file system gives it, which a file written
        /// again does not keep.
        private func copies(in folder: URL) throws -> [String: UInt64] {
            let models = folder.appending(path: Room3DModels.folderName)
            var found: [String: UInt64] = [:]
            for name in try FileManager.default.contentsOfDirectory(atPath: models.path) {
                let attributes = try FileManager.default.attributesOfItem(atPath: models.appending(path: name).path)
                found[name] = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value
            }
            return found
        }

        /// The models' copies outlive the view, so showing the room in 3D again writes none, and they go with the
        /// window's house (decision 2040).
        @Test func showingTheRoomAgainReusesTheModelsCopies() async throws {
            let model = try await openWithAModel()
            model.showRoom3D()
            await model.waitForRoom3D()
            #expect(model.room3D.scene?.notes == [])
            let folder = try #require(model.room3DFolder)
            let first = try copies(in: folder)
            #expect(first.count == 1)
            model.hideRoom3D()
            model.showRoom3D()
            await model.waitForRoom3D()
            #expect(model.room3DFolder == folder)
            #expect(try copies(in: folder) == first)
            #expect(model.room3D.scene.map { FileManager.default.fileExists(atPath: $0.file.path) } == true)
            model.tearDownForSwitch()
            #expect(!FileManager.default.fileExists(atPath: folder.path))
        }

        /// A model replaced leaves no copy of the one before it.
        @Test func aChangedModelsOldCopyGoes() async throws {
            let source = directory.appending(path: "chair.usdz")
            try SyntheticPieceModel.write(SyntheticPieceModel.chair, to: source)
            let folder = directory.appending(path: "views", directoryHint: .isDirectory)
            let old = try #require(Room3DModels.previewCopies(of: ["chair": source], in: folder)["chair"])
            try FileManager.default.setAttributes(
                [.modificationDate: Date(timeIntervalSinceNow: 60)], ofItemAtPath: source.path)
            let new = try #require(Room3DModels.previewCopies(of: ["chair": source], in: folder)["chair"])
            #expect(new != old)
            #expect(try copies(in: folder).keys.sorted() == [new.lastPathComponent])
        }

        /// A crash's folder goes at the next launch, and a running copy of the app keeps its own (decision 2040).
        @Test func foldersOfProcessesThatAreGoneAreSwept() throws {
            let uuid = UUID().uuidString
            let prefix = StudioModel.room3DFolderPrefix
            let gone = "\(prefix)4242-\(uuid)"
            let running = "\(prefix)4343-\(uuid)"
            let mine = StudioModel.newRoom3DFolderName()
            let earlier = "\(prefix)\(UUID().uuidString)"
            let earlierAndOld = "\(prefix)\(UUID().uuidString)"
            let other = "keep-me"
            let temporary = directory.appending(path: "temporary", directoryHint: .isDirectory)
            for name in [gone, running, mine, earlier, earlierAndOld, other] {
                try FileManager.default.createDirectory(
                    at: temporary.appending(path: name).appending(path: Room3DModels.folderName),
                    withIntermediateDirectories: true)
            }
            for name in [running, mine, earlierAndOld, other] {
                try FileManager.default.setAttributes(
                    [.modificationDate: Date(timeIntervalSinceNow: -7 * 3600)],
                    ofItemAtPath: temporary.appending(path: name).path)
            }
            let own = ProcessInfo.processInfo.processIdentifier
            StudioModel.sweepRoom3DFolders(in: temporary, isRunning: { $0 == 4343 || $0 == own })
            let left = try FileManager.default.contentsOfDirectory(atPath: temporary.path)
            #expect(Set(left) == [running, mine, earlier, other])
            // This process is one that runs.
            StudioModel.sweepRoom3DFolders(in: temporary)
            #expect(try FileManager.default.contentsOfDirectory(atPath: temporary.path).contains(mine))
        }

        /// The layouts a stand-in writer was asked for, the first held until `release`.
        private final class HeldWriter: Sendable {
            private let state = Mutex((layouts: [Layout](), released: false, running: 0, most: 0))
            var layouts: [Layout] { state.withLock { $0.layouts } }
            /// The most exports that were being written at once.
            var most: Int { state.withLock { $0.most } }
            func release() { state.withLock { $0.released = true } }

            func write(_ layout: Layout, to url: URL) -> Result<[String], StudioModel.WriteFailure> {
                state.withLock {
                    $0.layouts.append(layout)
                    $0.running += 1
                    $0.most = max($0.most, $0.running)
                }
                defer { state.withLock { $0.running -= 1 } }
                // At most a minute, so a failed test still ends.
                let deadline = Date().addingTimeInterval(60)
                while !state.withLock({ $0.released }), Date() < deadline { usleep(5_000) }
                guard (try? Data("made up".utf8).write(to: url)) != nil else {
                    return .failure(StudioModel.WriteFailure(words: "Not written."))
                }
                return .success([])
            }
        }

        /// Changes made while an export runs make one more between them, of the newest state, after it (decision 2038).
        @Test func changesDuringAnExportMakeOneMore() async throws {
            let (model, _) = await open()
            model.room3DDebounce = .milliseconds(20)
            let held = HeldWriter()
            model.room3DWriter = { _, layout, url, _ in held.write(layout, to: url) }
            model.showRoom3D()
            for _ in 0..<1000 where held.layouts.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
            for _ in 0..<3 {
                await moved(model, by: 0.05)
                try await Task.sleep(for: .milliseconds(150))
            }
            #expect(model.isDrawingRoom3D)
            held.release()
            await model.waitForRoom3D()
            #expect(held.most == 1)
            #expect(held.layouts.count == 2)
            #expect(held.layouts.last == model.session?.layout)
            let folder = try #require(model.room3DFolder)
            #expect(model.room3D.scene.map { [$0.file.lastPathComponent] } == exports(in: folder))
            #expect(!model.room3D.isGenerating)
        }

        /// The room shown in 3D again while the last export of the view before it still runs waits for it, and says it
        /// is drawing meanwhile.
        @Test func theViewShownAgainWaitsForTheLastExport() async throws {
            let (model, _) = await open()
            let held = HeldWriter()
            model.room3DWriter = { _, layout, url, _ in held.write(layout, to: url) }
            model.showRoom3D()
            for _ in 0..<1000 where held.layouts.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
            model.hideRoom3D()
            #expect(!model.isDrawingRoom3D)
            model.showRoom3D()
            for _ in 0..<200 where !model.isDrawingRoom3D { try await Task.sleep(for: .milliseconds(10)) }
            #expect(model.isDrawingRoom3D)
            #expect(held.layouts.count == 1)
            held.release()
            await model.waitForRoom3D()
            #expect(held.most == 1)
            #expect(held.layouts.count == 2)
            #expect(model.room3D.scene != nil && model.room3D.failure == nil)
        }

        @Test func anExportLandingAfterHideLeavesNoFile() async throws {
            let (model, _) = await open()
            let started = Mutex(false)
            let released = Mutex(false)
            let finished = Mutex(false)
            let writer = model.room3DWriter
            model.room3DWriter = { room, layout, url, options in
                started.withLock { $0 = true }
                // Held until the test lets it go, after the view has hidden.
                while !released.withLock({ $0 }) { usleep(10_000) }
                defer { finished.withLock { $0 = true } }
                return writer(room, layout, url, options)
            }
            model.showRoom3D()
            try await Wait.until("the 3D export to start") { started.withLock { $0 } }
            let folder = try #require(model.room3DFolder)
            model.hideRoom3D()
            released.withLock { $0 = true }
            try await Wait.until("the 3D export to end") { finished.withLock { $0 } }
            // The export's own end, on the main actor, after the writer returns.
            try await Task.sleep(for: .milliseconds(300))
            #expect(exports(in: folder).isEmpty)
        }

        /// The window let go during an export: the folder the export made again goes too.
        @Test func anExportLandingAfterTheWindowLeavesNoFolder() async throws {
            let (model, _) = await open()
            let held = HeldWriter()
            model.room3DWriter = { _, layout, url, _ in
                let result = held.write(layout, to: url)
                try? FileManager.default.createDirectory(
                    at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                return result
            }
            model.showRoom3D()
            for _ in 0..<1000 where held.layouts.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
            let folder = try #require(model.room3DFolder)
            let export = try #require(model.room3DTask)
            model.hideRoom3D()
            model.removeRoom3DFolder()
            held.release()
            await export.value
            #expect(!FileManager.default.fileExists(atPath: folder.path))
        }

        @Test func aFailedExportKeepsTheSceneDrawn() async throws {
            let (model, _) = await open()
            model.showRoom3D()
            await model.waitForRoom3D()
            let scene = try #require(model.room3D.scene)
            model.room3DWriter = { _, _, _, _ in .failure(StudioModel.WriteFailure(words: "Made-up failure.")) }
            await moved(model, by: 0.1)
            await model.waitForRoom3D()
            #expect(model.room3D.scene == scene)
            #expect(model.room3D.failure?.contains("Made-up failure.") == true)
            #expect(FileManager.default.fileExists(atPath: scene.file.path))
        }

        @Test func anImageArrivingExportsAgain() async throws {
            let (model, _) = await open()
            model.room3DRecheckInterval = .milliseconds(100)
            let rgba: [UInt8] = (0..<(16 * 8)).flatMap { _ -> [UInt8] in [80, 120, 160, 255] }
            let png = directory.appending(path: "made-up-wallpaper.png")
            #expect(FinishImage.writePNG(rgba, width: 16, height: 8, to: png))
            let image = try await model.storeSurfaceImage(from: .file(png)).get()
            let stored = house.url.appending(path: "images").appending(path: image.fileName)
            let aside = directory.appending(path: image.fileName)
            try FileManager.default.moveItem(at: stored, to: aside)
            let surfaces = RoomSurfaces(wallFinishes: [
                WallFinish(wallID: "wall-2", finish: SurfaceFinish(kind: .paint, source: .image, image: image))
            ])
            await model.setRoomSurfaces(surfaces, replacing: model.roomSurfaces)

            model.showRoom3D()
            await model.waitForRoom3D()
            #expect(model.room3DExportCount == 1)
            #expect(model.room3D.scene?.notes.isEmpty == false)
            #expect(model.room3DImageRecheck != nil)

            // The image lands, as iCloud Drive would bring it: the next look finds it and exports once more.
            try FileManager.default.moveItem(at: aside, to: stored)
            for _ in 0..<100 where model.room3DImageArrivals == 0 {
                try await Task.sleep(for: .milliseconds(50))
            }
            #expect(model.room3DImageArrivals == 1)
            await model.waitForRoom3D()
            #expect(model.room3DExportCount == 2)
            #expect(model.room3DImageRecheck == nil)
        }

        /// The export draws the pieces the studio holds and does not read the catalog again (decision 1605).
        @Test func anExportReadsThePiecesTheStudioHolds() async throws {
            let (model, _) = await open()
            let piece = try #require(model.pieces.first { $0.kind == .sofa })
            await model.apply(.setPiece(itemID: "sofa-1", piece: PieceAssignment(piece)))
            let catalog = house.url.appending(path: "pieces/catalog.json")
            #expect(FileManager.default.fileExists(atPath: catalog.path))
            try Data("not a catalog".utf8).write(to: catalog)
            model.showRoom3D()
            await model.waitForRoom3D()
            let scene = try #require(model.room3D.scene)
            #expect(scene.notes == [])
        }

        /// A made-up room `width` meters wide written as the 3D view's file, and its key.
        private func drawnRoom(_ slug: String, width: Double) throws -> (file: URL, key: StudioModel.Room3DRoomKey) {
            let outline = [Vec2(x: 0, z: 3), Vec2(x: width, z: 3), Vec2(x: width, z: 0), Vec2(x: 0, z: 0)]
            var room = try fixtureCatalog.room("living-rect")
            room.outline = outline
            room.walls = outline.indices.map {
                Wall(id: "wall-\($0 + 1)", start: outline[$0], end: outline[($0 + 1) % 4], height: 2.44)
            }
            (room.openings, room.fixedFeatures, room.mainEntryID) = ([], [], nil)
            room = try room.validated()
            let file = directory.appending(path: "\(slug)-\(UUID().uuidString).usdz")
            try USDExporter.export(room: room, layout: nil, to: file)
            return (file, StudioModel.Room3DRoomKey(slug: slug, room: room))
        }

        /// The files a view said it drew.
        @MainActor
        private final class DrawnFiles {
            var files: [URL] = []
        }

        /// The camera stays only while the room drawn is the same: a second export of a newly chosen room, landing before
        /// its first was drawn, still opens on that room (decision 1604).
        @Test func aNewRoomNeverOpensFromTheLastRoomsCamera() async throws {
            let view = SCNView(frame: NSRect(x: 0, y: 0, width: 200, height: 150))
            let coordinator = RoomSceneCanvas.Coordinator(request: nil)
            let drawn = DrawnFiles()
            func show(_ room: (file: URL, key: StudioModel.Room3DRoomKey)) {
                coordinator.show(
                    StudioModel.Room3DScene(file: room.file, notes: [], room: room.key), in: view,
                    loading: { _ in }, drawn: { drawn.files.append($0) }, failed: { _ in Issue.record("not read") })
            }
            func place() throws -> SIMD3<Float> { try #require(view.pointOfView).simdWorldPosition }
            show(try drawnRoom("small", width: 3))
            await coordinator.loading?.value
            let small = try place()
            // Two exports of the wide room in a row: the first is canceled before it is drawn.
            show(try drawnRoom("wide", width: 12))
            let second = try drawnRoom("wide", width: 12)
            show(second)
            await coordinator.loading?.value
            #expect(drawn.files.count == 2 && drawn.files.last == second.file)
            let wide = try place()
            #expect(simd_distance(small, wide) > 1)
            // The same room again keeps the camera where the person put it.
            view.pointOfView?.simdPosition += SIMD3(0.5, 0, 0)
            let moved = try place()
            show(try drawnRoom("wide", width: 12))
            await coordinator.loading?.value
            #expect(simd_distance(try place(), moved) < 1e-4)
        }

        /// A file SceneKit cannot read is told, and is no longer held as loading (decision 1606).
        @Test func aSceneThatDoesNotLoadSaysSo() async throws {
            let (model, _) = await open()
            model.room3DWriter = { _, _, url, _ in
                do { try Data("not a scene".utf8).write(to: url) } catch {
                    return .failure(StudioModel.WriteFailure(words: "\(error)"))
                }
                return .success([])
            }
            model.showRoom3D()
            await model.waitForRoom3D()
            let scene = try #require(model.room3D.scene)
            #expect(model.isDrawingRoom3D)
            let view = SCNView(frame: NSRect(x: 0, y: 0, width: 200, height: 150))
            let coordinator = RoomSceneCanvas.Coordinator(request: nil)
            coordinator.show(
                scene, in: view, loading: { model.room3DLoadingFile = $0 }, drawn: { model.room3DDrawnFile = $0 },
                failed: { model.room3DLoadFailed($0) })
            await coordinator.loading?.value
            #expect(model.room3D.failure != nil)
            #expect(!model.isDrawingRoom3D)
            #expect(model.room3DLoadingFile == nil)
            #expect(model.room3DDrawnFile == nil)
        }

        /// The spinner stays while the exported file waits to be loaded, not only while it is written (decision 1741).
        @Test func theViewIsDrawingUntilTheSceneIsOnScreen() async throws {
            let (model, _) = await open()
            #expect(!model.isDrawingRoom3D)
            model.showRoom3D()
            await model.waitForRoom3D()
            #expect(!model.room3D.isGenerating)
            #expect(model.isDrawingRoom3D)
            model.room3DDrawnFile = try #require(model.room3D.scene).file
            #expect(!model.isDrawingRoom3D)
        }

        @Test func theLaunchFlagNeedsARoom() throws {
            #expect(throws: StudioLaunchOptions.ParseError.self) {
                try StudioLaunchOptions.parse(["app", "--fixture-house", "/tmp/house", "--show-3d"])
            }
            let options = try StudioLaunchOptions.parse([
                "app", "--fixture-house", "/tmp/house", "--room", "living-rect", "--show-3d",
            ])
            #expect(options.showsRoom3D)
        }
    }
#endif
