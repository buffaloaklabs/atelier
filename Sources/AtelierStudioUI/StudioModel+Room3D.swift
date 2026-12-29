#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import AtelierUSD
    import Foundation
    import Observation

    /// The room in 3D (decision 834): the toolbar's toggle puts the active layout, as Send to Vision Pro exports it,
    /// in the canvas's place, and exports it again, debounced, when the layout, the room or the catalog changes while it
    /// shows. The export goes to a temporary folder, never the house's `exports/`, and runs off the main actor.
    extension StudioModel {
        /// The 3D view's state.
        struct Room3DState: Equatable {
            /// The scene last exported; `nil` before the first.
            var scene: Room3DScene?
            /// Whether an export is under way.
            var isGenerating = false
            /// Why the last export failed, in words; `nil` when it did not.
            var failure: String?
        }

        /// One export the 3D view draws.
        struct Room3DScene: Equatable {
            /// The USDZ file, in the temporary folder.
            var file: URL
            /// The export's notes: pieces drawn as boxes and images drawn in their colors, and why.
            var notes: [String]
            /// The room the scene draws: the view keeps its camera where the person put it while it draws the same one.
            var room: Room3DRoomKey
        }

        /// What one export made: what it was asked to draw, and the file's notes or why there is none.
        struct Room3DExport: Sendable {
            var plan: VisionExport
            var result: Result<[String], WriteFailure>
        }

        /// What decides whether a new scene keeps the camera: the room's slug and its shell, its closets included
        /// (decision 1438), so an edit, another layout or a finish keeps it and another room, a changed outline or a
        /// changed closet does not.
        struct Room3DRoomKey: Equatable {
            var slug: String
            var outline: [Vec2]
            var walls: [Wall]
            var ceilingHeight: Double
            var ceilingPeakHeight: Double?
            var closets: [Closet]?

            init(slug: String, room: Room) {
                self.slug = slug
                outline = room.outline
                walls = room.walls
                ceilingHeight = room.ceilingHeight
                ceilingPeakHeight = room.ceilingPeakHeight
                closets = room.closets
            }
        }

        /// What an export reads: the room and layout as they stand and the house's catalog.
        struct Room3DInput: Equatable {
            var roomSlug: String
            var variant: String
            var room: Room
            var layout: Layout
            var pieces: [Piece]
            /// `room3DImageArrivals`, so an image arriving exports again.
            var imageArrivals: Int
            /// What See the Room with These draws on the products' pieces, which the house does not hold (decision 1891).
            var preview: PreviewDrawing?
        }

        /// The input as it stands, `nil` when no layout is open.
        var room3DInput: Room3DInput? {
            guard let selectedRoom, let session else { return nil }
            if productPreview != nil, let previewRoom {
                return Room3DInput(
                    roomSlug: selectedRoom, variant: session.variant, room: session.room.room,
                    layout: previewRoom.layout, pieces: pieces + previewRoom.pieces, imageArrivals: room3DImageArrivals,
                    preview: previewDrawing)
            }
            return Room3DInput(
                roomSlug: selectedRoom, variant: session.variant, room: session.room.room, layout: session.layout,
                pieces: pieces, imageArrivals: room3DImageArrivals)
        }

        /// Whether the view has a newer scene to come: an export is under way, or its file is not on screen yet, which can
        /// take a while when other USD work holds the turn (decision 1720).
        var isDrawingRoom3D: Bool {
            if room3D.isGenerating { return true }
            guard let file = room3D.scene?.file, room3D.failure == nil else { return false }
            return file != room3DDrawnFile
        }

        /// Whether the toolbar's toggle may show the 3D view: a layout is open in the edit mode.
        var canShowRoom3D: Bool {
            mode == .edit && session != nil
        }

        /// The toolbar's toggle and View > Show 3D: the 3D view in the canvas's place, or the plan back.
        func toggleRoom3D() {
            if showsRoom3D { hideRoom3D() } else { showRoom3D() }
        }

        /// Shows the 3D view and exports the room at once.
        func showRoom3D() {
            guard !showsRoom3D, canShowRoom3D else { return }
            // An item waiting for a click on the plan is given up with the plan (decision 1643).
            cancelAdding()
            showsRoom3D = true
            scheduleRoom3D(after: nil)
        }

        /// Puts the plan back: the export under way is dropped, the scene forgotten and its files removed. The models'
        /// copies stay for the next time the room is shown in 3D (decision 2040).
        func hideRoom3D() {
            guard showsRoom3D else { return }
            showsRoom3D = false
            // The products are shown in the 3D view alone (decision 1891).
            endProductPreview()
            room3DWatch += 1
            room3DGeneration += 1
            room3DTask?.cancel()
            room3DTask = nil
            room3DExport?.cancel()
            room3DImageRecheck?.cancel()
            room3DImageRecheck = nil
            room3D = Room3DState()
            lastRoom3DInput = nil
            room3DDrawnFile = nil
            room3DLoadingFile = nil
            if let room3DFolder { StudioModel.removeRoom3DFiles(StudioModel.room3DFiles(in: room3DFolder)) }
        }

        /// Removes the 3D view's temporary folder, the models' copies included: when the window closes, shows another
        /// house or the app quits.
        func removeRoom3DFolder() {
            guard let folder = room3DFolder else { return }
            room3DFolder = nil
            try? FileManager.default.removeItem(at: folder)
        }

        /// Waits for the 3D view's exports to settle, the debounce included.
        func waitForRoom3D() async {
            while let task = room3DTask {
                await task.value
                if room3DTask == task { break }
            }
        }

        /// Waits until the view has drawn the scene last exported or said why not, at most `bound`; for `--screenshot`.
        func waitForRoom3DDrawn(bound: Duration = .seconds(20)) async {
            let clock = ContinuousClock()
            let deadline = clock.now + bound
            while showsRoom3D, let file = room3D.scene?.file, room3DDrawnFile != file, room3D.failure == nil,
                clock.now < deadline
            {
                try? await Task.sleep(for: .milliseconds(50))
            }
        }

        /// Asks for an export after `delay` (none: at once), canceling any asked for before. One already being written
        /// stops if it has not begun its file.
        func scheduleRoom3D(after delay: Duration?) {
            room3DTask?.cancel()
            room3DExport?.cancel()
            room3DGeneration += 1
            let generation = room3DGeneration
            room3DTask = Task { [weak self] in
                if let delay {
                    do { try await Task.sleep(for: delay) } catch { return }
                }
                guard let self, generation == self.room3DGeneration else { return }
                await self.exportRoom3D(generation: generation)
            }
        }

        /// Reads the input while watching it, so the next change asks for another export.
        private func watchedRoom3DInput() -> Room3DInput? {
            let watch = room3DWatch
            return withObservationTracking {
                room3DInput
            } onChange: { [weak self] in
                // Called as a property the input read is about to change, which happens on the main actor alone.
                MainActor.assumeIsolated {
                    guard let self, self.showsRoom3D, watch == self.room3DWatch else { return }
                    self.scheduleRoom3D(after: self.room3DDebounce)
                }
            }
        }

        /// Exports the input as it stands to a new file in the temporary folder and hands it to the view. One export runs
        /// at a time: the changes made during one wait for it and make one more together, of the newest state (decision
        /// 2038).
        private func exportRoom3D(generation: Int) async {
            if room3DExport != nil { room3D.isGenerating = true }
            while let export = room3DExport {
                _ = await export.value
                if room3DExport == export { room3DExport = nil }
            }
            guard generation == room3DGeneration, showsRoom3D else { return }
            guard let input = watchedRoom3DInput(), let report = session?.report else {
                // The scene drawn stays, with why nothing newer is (the review's 6).
                room3D.isGenerating = false
                room3D.failure = "No layout is open."
                return
            }
            let key = Room3DRoomKey(slug: input.roomSlug, room: input.room)
            // A change the export would not show, such as another layout's evaluation, exports nothing.
            if let scene = room3D.scene, room3D.failure == nil, lastRoom3DInput == input, scene.room == key {
                room3D.isGenerating = false
                return
            }
            room3D.isGenerating = true
            // iCloud Drive is asked for the floor's, the walls', the rugs' and the wall art's images without waiting:
            // the export draws a missing one in its color, and its arrival exports again (`watchForRoom3DImages`).
            let named = VisionExport.namedImages(room: input.room, layout: input.layout, pieces: input.pieces)
            if !named.isEmpty {
                let folder = surfaceImageLibrary.url
                let cloud = houseCloud
                let files = named.map { folder.appending(path: $0.fileName) }
                Task { try? await cloud.download(files: files, timeout: Self.imageDownloadWait) }
            }
            let house = house
            let folder =
                room3DFolder
                ?? FileManager.default.temporaryDirectory
                .appending(path: StudioModel.newRoom3DFolderName(), directoryHint: .isDirectory)
            room3DFolder = folder
            room3DExportCount += 1
            let file = folder.appending(path: "room-\(room3DExportCount).usdz")
            let room = input.room
            let layout = input.layout
            let writer = room3DWriter
            let export = Task.detached(executorPreference: USDWork.executor) { () -> Room3DExport in
                // Off the main actor, since it looks for each model's and image's file, and from the pieces the studio
                // holds, so the catalog is not read again (decision 1605).
                var plan = VisionExport.plan(
                    house: house, roomSlug: input.roomSlug, variant: input.variant, layout: input.layout,
                    report: report, catalog: PieceCatalog(house: house), pieces: input.pieces, room: input.room,
                    includeCeiling: false, seeThroughWalls: false)
                if let preview = input.preview {
                    plan.pieceModels.merge(preview.models) { _, new in new }
                    plan.imageFiles.merge(preview.imageFiles) { _, new in new }
                    plan.pieceImages.merge(preview.pieceImages) { _, new in new }
                }
                do {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                } catch {
                    let failure = WriteFailure(words: error.localizedDescription)
                    return Room3DExport(plan: plan, result: .failure(failure))
                }
                // The models as SceneKit can draw their textures (decision 854).
                var options = Self.exportOptions(plan)
                options.pieceModels = Room3DModels.previewCopies(of: options.pieceModels, in: folder)
                // Replaced or hidden meanwhile: the result would be dropped, so nothing is written.
                if Task.isCancelled {
                    return Room3DExport(plan: plan, result: .failure(WriteFailure(words: "It was replaced.")))
                }
                return Room3DExport(plan: plan, result: writer(room, layout, file, options))
            }
            room3DExport = export
            let made = await export.value
            if room3DExport == export { room3DExport = nil }
            let plan = made.plan
            guard generation == room3DGeneration, showsRoom3D, folder == room3DFolder else {
                // A result that lands late: its file goes, and its folder too when the window has let it go, since the
                // export made it again after the window removed it (the review's 4).
                if folder != room3DFolder {
                    try? FileManager.default.removeItem(at: folder)
                } else {
                    try? FileManager.default.removeItem(at: file)
                }
                return
            }
            room3D.isGenerating = false
            switch made.result {
            case .failure(let failure):
                // The scene drawn and its camera stay; the failure shows as a pill over them (the review's 6).
                room3D.failure = "The room could not be drawn in 3D: \(failure.words)"
            case .success(let notes):
                let previous = room3D.scene
                room3D.failure = nil
                room3D.scene = Room3DScene(file: file, notes: plan.notes + notes, room: key)
                lastRoom3DInput = input
                let kept = [file, previous?.file, room3DDrawnFile, room3DLoadingFile].compactMap { $0 }
                removeOldRoom3DFiles(keeping: kept, in: folder)
                let missing = named.filter { plan.imageFiles[$0.fileName] == nil }
                watchForRoom3DImages(missing)
            }
        }

        /// SceneKit could not read `file`: the scene drawn stays, with the reason as a failed export shows it, and the
        /// next change, or showing the view again, exports again (decision 1606).
        func room3DLoadFailed(_ file: URL) {
            if room3DLoadingFile == file { room3DLoadingFile = nil }
            guard room3D.scene?.file == file else { return }
            room3D.failure = "The room could not be drawn in 3D: the exported scene could not be read."
        }

        /// Looks every `room3DRecheckInterval` for `missing`, the images the scene drew in their colors, as the plan's
        /// canvas looks again (decision 828), and bumps `room3DImageArrivals` once one has arrived, which exports again.
        private func watchForRoom3DImages(_ missing: [SurfaceImage]) {
            room3DImageRecheck?.cancel()
            room3DImageRecheck = nil
            guard !missing.isEmpty else { return }
            let library = surfaceImageLibrary
            let interval = room3DRecheckInterval
            room3DImageRecheck = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: interval) } catch { return }
                    let arrived = await Task.detached {
                        missing.contains { image in
                            if case .success = library.fileURL(for: image) { return true }
                            return false
                        }
                    }.value
                    guard let self, !Task.isCancelled, self.showsRoom3D else { return }
                    if arrived {
                        self.room3DImageRecheck = nil
                        self.room3DImageArrivals += 1
                        return
                    }
                }
            }
        }

        /// Removes the folder's exports but `kept`: the view still holds the scene before the newest until it loads it.
        /// The models' copies stay, for the next export (decision 854). The files are listed here, before another export
        /// can begin one.
        private func removeOldRoom3DFiles(keeping kept: [URL], in folder: URL) {
            let names = Set(kept.map(\.lastPathComponent))
            let old = StudioModel.room3DFiles(in: folder).filter { !names.contains($0.lastPathComponent) }
            Task.detached { StudioModel.removeRoom3DFiles(old) }
        }

        /// What `folder` holds beside the models' copies.
        nonisolated private static func room3DFiles(in folder: URL) -> [URL] {
            let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
            return (files ?? []).filter { $0.lastPathComponent != Room3DModels.folderName }
        }

        nonisolated private static func removeRoom3DFiles(_ files: [URL]) {
            for file in files { try? FileManager.default.removeItem(at: file) }
        }

        /// The prefix of every 3D view's folder in the temporary directory.
        nonisolated static let room3DFolderPrefix = "DrawingRoom-3D-"

        /// A new 3D view's folder's name, which says which process it belongs to.
        nonisolated static func newRoom3DFolderName() -> String {
            "\(room3DFolderPrefix)\(ProcessInfo.processInfo.processIdentifier)-\(UUID().uuidString)"
        }

        /// Removes the 3D folders of processes that are gone, which a crash leaves with a copy of every model shown
        /// (decision 2040). A running copy of the app keeps its own, however old. A name with no process in it is an
        /// earlier version's, and goes once `age` old.
        nonisolated static func sweepRoom3DFolders(
            in directory: URL = FileManager.default.temporaryDirectory, olderThan age: TimeInterval = 6 * 3600,
            now: Date = Date(), isRunning: (Int32) -> Bool = { kill($0, 0) == 0 || errno == EPERM }
        ) {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
            for name in names where name.hasPrefix(room3DFolderPrefix) {
                let url = directory.appending(path: name, directoryHint: .isDirectory)
                guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                    attributes[.type] as? FileAttributeType == .typeDirectory
                else { continue }
                // A UUID has five parts; the process comes before them.
                let parts = name.dropFirst(room3DFolderPrefix.count).split(separator: "-")
                if parts.count == 6, let process = Int32(parts[0]) {
                    if isRunning(process) { continue }
                } else {
                    guard let modified = attributes[.modificationDate] as? Date, now.timeIntervalSince(modified) > age
                    else { continue }
                }
                try? FileManager.default.removeItem(at: url)
            }
        }
    }
#endif
