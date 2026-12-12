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
            /// Whether the view keeps its camera where the person put it: the room is the one drawn before.
            var keepsCamera: Bool
            /// The export's notes: pieces drawn as boxes and images drawn in their colors, and why.
            var notes: [String]
            /// The room the scene draws, which decides whether the next keeps the camera.
            var room: Room3DRoomKey
        }

        /// What decides whether a new export keeps the camera: the room's slug and its shell, so an edit, another
        /// layout or a finish keeps it and another room or a changed outline does not.
        struct Room3DRoomKey: Equatable {
            var slug: String
            var outline: [Vec2]
            var walls: [Wall]
            var ceilingHeight: Double
            var ceilingPeakHeight: Double?

            init(slug: String, room: Room) {
                self.slug = slug
                outline = room.outline
                walls = room.walls
                ceilingHeight = room.ceilingHeight
                ceilingPeakHeight = room.ceilingPeakHeight
            }
        }

        /// What an export reads: the room and layout as they stand and the house's catalog.
        struct Room3DInput: Equatable {
            var roomSlug: String
            var variant: String
            var room: Room
            var layout: Layout
            var pieces: [Piece]
        }

        /// The input as it stands, `nil` when no layout is open.
        var room3DInput: Room3DInput? {
            guard let selectedRoom, let session else { return nil }
            return Room3DInput(
                roomSlug: selectedRoom, variant: session.variant, room: session.room.room, layout: session.layout,
                pieces: pieces)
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
            showsRoom3D = true
            scheduleRoom3D(after: nil)
        }

        /// Puts the plan back: the export under way is dropped, the scene forgotten and its files removed.
        func hideRoom3D() {
            guard showsRoom3D else { return }
            showsRoom3D = false
            room3DWatch += 1
            room3DGeneration += 1
            room3DTask?.cancel()
            room3DTask = nil
            room3D = Room3DState()
            lastRoom3DInput = nil
            room3DDrawnFile = nil
            if let folder = room3DFolder {
                room3DFolder = nil
                Task.detached { try? FileManager.default.removeItem(at: folder) }
            }
        }

        /// Waits for the 3D view's exports to settle, the debounce included.
        func waitForRoom3D() async {
            while let task = room3DTask {
                await task.value
                if room3DTask == task { break }
            }
        }

        /// Waits until the view has drawn the scene last exported, at most `bound`; for `--screenshot`.
        func waitForRoom3DDrawn(bound: Duration = .seconds(20)) async {
            let clock = ContinuousClock()
            let deadline = clock.now + bound
            while showsRoom3D, let file = room3D.scene?.file, room3DDrawnFile != file, clock.now < deadline {
                try? await Task.sleep(for: .milliseconds(50))
            }
        }

        /// Asks for an export after `delay` (none: at once), cancelling any asked for before.
        func scheduleRoom3D(after delay: Duration?) {
            room3DTask?.cancel()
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

        /// Exports the input as it stands to a new file in the temporary folder and hands it to the view.
        private func exportRoom3D(generation: Int) async {
            guard let input = watchedRoom3DInput(), let report = session?.report else {
                room3D = Room3DState(scene: nil, isGenerating: false, failure: "No layout is open.")
                return
            }
            let key = Room3DRoomKey(slug: input.roomSlug, room: input.room)
            // A change the export would not show, such as another layout's evaluation, exports nothing.
            if let scene = room3D.scene, room3D.failure == nil, lastRoom3DInput == input, scene.room == key {
                room3D.isGenerating = false
                return
            }
            room3D.isGenerating = true
            await downloadImages(room: input.room, layout: input.layout)
            guard generation == room3DGeneration else { return }
            let plan = VisionExport.plan(
                house: house, roomSlug: input.roomSlug, variant: input.variant, layout: input.layout,
                report: report, catalog: PieceCatalog(house: house), room: input.room,
                includeCeiling: false, seeThroughWalls: false)
            let options = Self.exportOptions(plan)
            let folder =
                room3DFolder
                ?? FileManager.default.temporaryDirectory
                .appending(path: "DrawingRoom-3D-\(UUID().uuidString)", directoryHint: .isDirectory)
            room3DFolder = folder
            room3DExportCount += 1
            let file = folder.appending(path: "room-\(room3DExportCount).usdz")
            let room = input.room
            let layout = input.layout
            let result = await Task.detached {
                do {
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                } catch {
                    return Result<[String], WriteFailure>.failure(WriteFailure(words: error.localizedDescription))
                }
                return StudioModel.write(room: room, layout: layout, to: file, options: options)
            }.value
            guard generation == room3DGeneration, showsRoom3D else {
                try? FileManager.default.removeItem(at: file)
                return
            }
            room3D.isGenerating = false
            switch result {
            case .failure(let failure):
                room3D.failure = "The room could not be drawn in 3D: \(failure.words)"
            case .success(let notes):
                let previous = room3D.scene
                room3D.failure = nil
                room3D.scene = Room3DScene(
                    file: file, keepsCamera: previous?.room == key, notes: plan.notes + notes, room: key)
                lastRoom3DInput = input
                removeOldRoom3DFiles(keeping: [file, previous?.file].compactMap { $0 }, in: folder)
            }
        }

        /// Removes the folder's exports but `kept`: the view still holds the scene before the newest until it loads it.
        private func removeOldRoom3DFiles(keeping kept: [URL], in folder: URL) {
            let names = Set(kept.map(\.lastPathComponent))
            Task.detached {
                let files = (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil))
                for file in files ?? [] where !names.contains(file.lastPathComponent) {
                    try? FileManager.default.removeItem(at: file)
                }
            }
        }
    }
#endif
