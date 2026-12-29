#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import AtelierUSD
    import Foundation
    import SwiftUI

    /// The finish sheet's target while it is up (decision 767): the room's finishes or the layout's proposal, its floor,
    /// its walls or, for the room, its built-ins (decision 1377), the wall whose row is selected, which the plan
    /// highlights, and the finishes it opened over.
    struct FinishSheetState: Equatable {
        enum Target: Equatable { case room, layout }
        enum Surface: Equatable {
            case floor, walls, builtIns
        }

        /// The sheet's own, new for each one opened.
        var id = UUID()
        var target: Target
        var surface: Surface
        var selectedWallID: String?
        /// A paint color's page the sheet's form reads as it shows, as `--paint-page` asks (decision 838); taken once.
        var pageAddress: String?
        /// A surface product's page the sheet's tile area reads as it shows (decision 1190); taken once.
        var surfacePageAddress: String?
        /// A page sent from Safari the sheet's tile area reads as it shows (decision 1191); taken once.
        var sentPageID: UUID?
        /// What that page, or the surface page the sheet was opened to read, reads as, which gives the surface's form
        /// its kind as the sheet opens (`formKind`).
        var sentPageProduct: SurfacePageReading.Product?
        /// The pages sent from Safari a tiled image was stored from in this sheet, each with the tiled images stored
        /// from it here: a Save whose finishes hold one of them removes the page from the waiting list (decision 1191).
        var sentPageTiles: [UUID: Set<SurfaceImage>] = [:]
        /// A Nix reading's image the sheet's form reads as it shows, as `--nix-reading` asks (decision 859); taken once.
        var nixImage: SurfaceImageSource?
        /// The finishes the sheet opened over, the room's or the layout's, or was last moved over (`takeFresh`): Save
        /// writes nothing when they changed meanwhile.
        var start: RoomSurfaces?
        /// The floor's and the walls' forms once one was changed; until then they are `initialDraft`.
        private var edited: SurfaceFinishDraft?
        /// The floor's and the walls' forms as they stand (decision 1848).
        var draft: SurfaceFinishDraft {
            get { edited ?? initialDraft }
            set { if newValue != draft { edited = newValue } }
        }
        /// Whether a Save's write is under way: the sheet stays up, with its fields and buttons off (decision 1848).
        var isSaving = false
        /// Why the last Save was not written, until the next one.
        var refusal: String?
        /// The built-ins' scope, which the plan highlights, and their form.
        var builtIn: BuiltInFinishDraft?
        /// The room's features a built-in's sheet opened over, or was last moved over: Save writes nothing when a finish
        /// of its scope changed meanwhile or a feature of it is gone.
        var startFeatures: [FixedFeature] = []

        init(
            id: UUID = UUID(), target: Target, surface: Surface, selectedWallID: String? = nil,
            start: RoomSurfaces? = nil, builtIn: BuiltInFinishDraft? = nil, startFeatures: [FixedFeature] = []
        ) {
            self.id = id
            self.target = target
            self.surface = surface
            self.selectedWallID = selectedWallID
            self.start = start
            self.builtIn = builtIn
            self.startFeatures = startFeatures
        }

        /// The forms as the sheet opens, over `start`. Opened from a page sent from Safari (decision 1191), or to read
        /// `--surface-page`'s page (decision 1192), the sheet's surface has a form for the tile area to propose into,
        /// empty when it had no finish, of the kind the page reads as (`formKind`); the other surface's is left as it was.
        var initialDraft: SurfaceFinishDraft {
            var draft = SurfaceFinishDraft(start)
            guard let product = sentPageProduct else { return draft }
            func opened(_ form: FinishForm?) -> FinishForm {
                var form = form ?? FinishForm(nil)
                form.kind = FinishSheetState.formKind(for: product, current: form.kind)
                return form
            }
            switch surface {
            case .floor: draft.floor = opened(draft.floor)
            case .walls: draft.walls = opened(draft.walls)
            case .builtIns: break
            }
            return draft
        }

        /// Moves the sheet over `room` and `surfaces`, the finishes another writer left there, keeping what the owner
        /// entered, and says what the next Save replaces (decisions 1849 and 1850); `words` when nothing the sheet is
        /// about changed.
        mutating func takeFresh(_ room: Room, surfaces: RoomSurfaces?, words: String) {
            let changed = surfaces != start
            switch surface {
            case .floor, .walls:
                var draft = draft
                let rebase = draft.rebase(
                    from: start, to: surfaces, part: surface == .floor ? .floor : .walls,
                    wallIDs: room.walls.map(\.id))
                start = surfaces
                edited = draft
                if let wall = selectedWallID, !room.walls.contains(where: { $0.id == wall }) { selectedWallID = nil }
                refusal =
                    changed || !rebase.dropped.isEmpty
                    ? "\(StudioModel.updatedFromAnotherMac) \(KeptSheetText.finishes(rebase, changed: changed))" : words
            case .builtIns:
                let gone = startFeatures.filter { reached.contains($0.id) && room.placedFeature($0.id) == nil }
                let features = room.allFixedFeatures
                let isSame = startFeatures.allSatisfy {
                    !reached.contains($0.id) || room.placedFeature($0.id)?.bodyFinish == $0.bodyFinish
                }
                startFeatures = features
                let keepsYours = builtIn?.takeFreshRoom(room) ?? false
                refusal =
                    gone.isEmpty && isSame
                    ? words
                    : "\(StudioModel.updatedFromAnotherMac) "
                        + KeptSheetText.builtIns(
                            gone: gone, canSave: builtIn?.scope(in: room) != nil, keepsYours: keepsYours)
            }
        }

        /// The features the last Save was for.
        var reached: [String] = []

        /// The scope of a built-in's sheet in `room`; `nil` when it is gone and for any other surface.
        func scope(in room: Room) -> FeatureFinishScope? { builtIn?.scope(in: room) }

        /// How often each row's form was cleared: a wall's by its ID, the floor's or all the walls' under "".
        private(set) var clears: [String: Int] = [:]

        /// One form of one sheet as something slow was started for it (decision 1377): a page or a Nix reading read, a
        /// photo sampled, an image stored.
        struct FormTicket: Hashable {
            fileprivate let sheet: UUID
            /// The wall whose own form it is; `nil` for the floor's, all the walls' and the built-ins'.
            let row: String?
            fileprivate let clears: Int
            fileprivate let builtIn: BuiltInFinishDraft.Ticket?
        }

        /// The ticket of the form of `row` as it stands.
        func ticket(row: String?) -> FormTicket {
            FormTicket(sheet: id, row: row, clears: clears[row ?? "", default: 0], builtIn: builtIn?.ticket)
        }

        /// Whether the form of `ticket` is still there: not when its sheet was closed, it was cleared since, or a
        /// built-in's finish is for another scope by now. Another wall selected meanwhile changes nothing.
        func takes(_ ticket: FormTicket) -> Bool { ticket == self.ticket(row: ticket.row) }

        /// The form of `row` is cleared: what was started for it before is dropped, though it has a form again.
        mutating func noteCleared(row: String?) { clears[row ?? "", default: 0] += 1 }

        /// An image being made or stored for one row's form (decision 1947).
        struct ImageWork: Equatable {
            fileprivate let id = UUID()
            fileprivate let ticket: FormTicket
        }

        /// The images being made or stored for the sheet's forms: Save waits for them, or it would write the image each
        /// form held before.
        private(set) var imageWork: [ImageWork] = []
        /// The newest begun for each row, keyed as `clears` is.
        private var newestImageWork: [String: UUID] = [:]

        var isStoringImage: Bool { !imageWork.isEmpty }

        /// Begins an image for the form of `ticket`, in place of any begun for it before; `nil` when that form is gone.
        mutating func beginImage(for ticket: FormTicket) -> ImageWork? {
            guard takes(ticket) else { return nil }
            let work = ImageWork(ticket: ticket)
            imageWork.append(work)
            newestImageWork[ticket.row ?? ""] = work.id
            return work
        }

        /// Removes the image of the form of `ticket`, and with it any image begun for that form and not stored yet.
        mutating func removeImage(for ticket: FormTicket) {
            guard takes(ticket) else { return }
            newestImageWork[ticket.row ?? ""] = nil
            switch (surface, ticket.row) {
            case (.floor, _): draft.floor?.image = nil
            case (.walls, nil): draft.walls?.image = nil
            case (.walls, let row?): draft.own[row]?.image = nil
            case (.builtIns, _): break
            }
        }

        /// Ends `work`, stored or not.
        mutating func endImage(_ work: ImageWork) { imageWork.removeAll { $0.id == work.id } }

        /// Whether the image of `work` is still wanted: its form is there, and since it was begun
        /// no newer image was and none was removed.
        func takes(_ work: ImageWork) -> Bool {
            takes(work.ticket) && newestImageWork[work.ticket.row ?? ""] == work.id
        }

        /// The sent pages a tiled image was stored from in this sheet.
        var consumedSentPages: Set<UUID> { Set(sentPageTiles.keys) }
    }

    /// Floor and wall finishes (decision 767). The room's change through the answer path, saved to `room.json` with an
    /// answer's history line and kept off ⌘Z, as the import checklist's answers are; a layout's proposal changes as an
    /// undoable edit, "Proposed Finishes".
    extension StudioModel {
        /// The wall the plan highlights: the finish sheet's selected row.
        var highlightedWallID: String? { finishSheet?.selectedWallID }

        /// Whether a Change… button may open the sheet: on the room type's terms, with no other sheet up and nothing
        /// writing the house.
        var canChangeFinishes: Bool {
            canChangeRoomType && !isPresentingSheet && !isWritingHouse
        }

        /// The open room's finishes, as the active session holds the room.
        var roomSurfaces: RoomSurfaces? { session?.room.room.surfaces }

        /// The active layout's proposed finishes.
        var proposedSurfaces: RoomSurfaces? { session?.layout.proposedSurfaces }

        func openFinishSheet(_ target: FinishSheetState.Target, _ surface: FinishSheetState.Surface) {
            guard canChangeFinishes else { return }
            finishSheet = FinishSheetState(
                target: target, surface: surface,
                start: target == .room ? roomSurfaces : proposedSurfaces)
        }

        /// The built-ins' form as `ticket` found it: none, and nothing written, once the sheet no longer takes it.
        func builtInForm(for ticket: FinishSheetState.FormTicket) -> Binding<FinishForm?> {
            Binding(
                get: { self.finishSheet?.takes(ticket) == true ? self.finishSheet?.builtIn?.form : nil },
                set: { form in
                    guard self.finishSheet?.takes(ticket) == true else { return }
                    self.finishSheet?.builtIn?.form = form
                })
        }

        /// The features the plan highlights: the scope the built-ins' sheet has selected (decision 1377).
        var highlightedFeatures: [FixedFeature] {
            guard let room = session?.room.room, let scope = finishSheet?.scope(in: room) else { return [] }
            return scope.featureIDs.compactMap(room.placedFeature)
        }

        /// Opens the sheet on a row of the Built-ins group: on its first feature, with the widest scope that stays
        /// within the row.
        func openBuiltInFinishSheet(row: BuiltInRow) {
            guard canChangeFinishes, let room = session?.room.room, let featureID = row.featureIDs.first else { return }
            let within = BuiltInFinishes.scopes(for: featureID, in: room).last {
                Set($0.featureIDs).isSubset(of: row.featureIDs)
            }
            guard let within else { return }
            finishSheet = FinishSheetState(
                target: .room, surface: .builtIns,
                builtIn: BuiltInFinishDraft(featureID: featureID, reach: within.reach, in: room),
                startFeatures: room.allFixedFeatures)
        }

        /// Closes the sheet, once its Save succeeded, by Cancel or Escape (`dismissFinishSheet`), or as another room or
        /// layout is chosen, and removes the files of
        /// any page its tile area read, off the main actor (decision 1190).
        func closeFinishSheet() {
            finishSheet = nil
            discardSurfaceReadInBackground()
        }

        /// Gives the open room the finishes `surfaces` (`nil` or empty for none) in place of `start`, the finishes the
        /// change was made over: after every commit queued before it, the room is read from disk off the main actor,
        /// and when its finishes are no longer `start`, another Mac changed them, so nothing is written, the room read
        /// is taken and the notice says so (decision 767). Otherwise `RoomAnswer.surfaces` is applied to the room on
        /// disk and written through `ProjectStore.replaceRoom` with a line naming the active variant, and every open
        /// layout of the room takes the room. A room changed between the read and the write is read again too; any
        /// other refusal becomes the notice. Not on the undo stack. The finish sheet's Save is `saveFinishSheet`, which
        /// says the same in the sheet.
        func setRoomSurfaces(_ surfaces: RoomSurfaces?, replacing start: RoomSurfaces?) async {
            let save = await attemptRoomSurfaces(surfaces, replacing: start)
            if let words = save.noticeWords { notice = Notice(message: words) }
        }

        /// `setRoomSurfaces`, giving what it came to and leaving the notice alone.
        /// With `forSheet`, a wall another writer took out of the room is a change of the room too, which the sheet takes.
        func attemptRoomSurfaces(
            _ surfaces: RoomSurfaces?, replacing start: RoomSurfaces?, forSheet: Bool = false
        ) async -> HouseSave {
            await attemptRoomFinish { stored in
                let hasWalls =
                    !forSheet
                    || (surfaces?.wallFinishes ?? []).allSatisfy { entry in
                        stored.walls.contains { $0.id == entry.wallID }
                    }
                return stored.surfaces == start && hasWalls
                    ? .answer(.surfaces(surfaces)) : .overtaken(notice: StudioModel.finishesChangedElsewhere)
            }
        }

        /// The built-ins' Save (decision 1377): gives every body of `scope` `finish`, `nil` to clear them, in one
        /// `featureFinishes` answer written as `setRoomSurfaces` writes its own, counters kept. When the room on disk
        /// lacks a feature of the scope, or has given one another finish than the sheet opened over, nothing is written
        /// and the room read is taken. The sheet closes when the write succeeded and otherwise says why (decision 1848);
        /// with no sheet up the notice does. Not on the undo stack. Nothing while the sheet's save runs.
        func saveBuiltInFinish(_ finish: SurfaceFinish?, scope: FeatureFinishScope) async {
            let sheet = finishSheet
            guard sheet?.isSaving != true else { return }
            finishSheet?.isSaving = true
            finishSheet?.refusal = nil
            finishSheet?.reached = scope.featureIDs
            let opened = sheet?.startFeatures ?? []
            let known = opened.isEmpty ? session?.room.room.allFixedFeatures ?? [] : opened
            let start = known.filter { scope.featureIDs.contains($0.id) }
            let save = await attemptRoomFinish { stored in
                let gone = start.filter { stored.placedFeature($0.id) == nil }
                guard gone.isEmpty else {
                    return .overtaken(notice: "\(StudioModel.updatedFromAnotherMac) \(BuiltInFinishes.gone(gone))")
                }
                guard start.allSatisfy({ stored.placedFeature($0.id)?.bodyFinish == $0.bodyFinish }) else {
                    return .overtaken(notice: StudioModel.finishesChangedElsewhere)
                }
                return BuiltInFinishes.answer(finish, for: scope, in: stored).map(FinishStep.answer) ?? .unchanged
            }
            if let sheet {
                landFinishSheet(save, sheet: sheet.id)
            } else if let words = save.noticeWords {
                notice = Notice(message: words)
            }
        }

        /// What a finish's write does with the room it reads from disk.
        enum FinishStep: Sendable {
            case answer(RoomAnswer)
            case unchanged
            /// The room no longer has what the change was made over: nothing is written and `notice` says so.
            case overtaken(notice: String)
        }

        /// Writes the answer `step` gives for the room on disk, as `setRoomSurfaces` says. A room read again after another
        /// Mac's change is given to `step` once more, for its words; `roomChangedElsewhere` when it has none.
        func writeRoomFinish(_ step: @escaping @Sendable (Room) -> FinishStep) async {
            if let words = await attemptRoomFinish(step).noticeWords { notice = Notice(message: words) }
        }

        private func attemptRoomFinish(_ step: @escaping @Sendable (Room) -> FinishStep) async -> HouseSave {
            await attemptRoomAnswer(
                isWriting: \.isWritingFinishes, whenRoomChanged: StudioModel.roomChangedElsewhere,
                whenUnreadable: StudioModel.roomUnreadableAfterChange, whenInvalid: KeptSheetText.finishDoesNotFit, step
            )
        }

        /// The words shown when finishes changed on another Mac while the sheet was up, so the change was not saved.
        nonisolated static let finishesChangedElsewhere =
            "\(updatedFromAnotherMac) The finishes changed there while you were choosing, so yours were not saved."

        /// The words shown when the room changed between a save's reading and its writing, in none of its finishes that
        /// were being saved.
        nonisolated static let roomChangedElsewhere =
            "The room changed elsewhere and was read again, so your finish was not saved. Look it over and save again."

        /// The same when the changed room cannot be read.
        nonisolated static let roomUnreadableAfterChange =
            "The room changed elsewhere and cannot be read now, so your finish was not saved."

        /// The room in `store`, validated and prepared.
        nonisolated static func preparedRoom(in store: ProjectStore) throws(ProjectStoreError) -> PreparedRoom {
            let stored = try store.room()
            do {
                return try PreparedRoom(stored)
            } catch {
                throw .invalid(file: "room.json", reason: String(describing: error))
            }
        }

        /// Gives the active layout the proposal `surfaces` (`nil` or empty for none) as one undoable step, "Proposed
        /// Finishes". The commit's outcome is `nil`, as a room-type change's is: no rule reads a finish, so the
        /// inspector keeps the last layout edit's change. Nothing when the layout already proposes it.
        /// `start` is the proposal the change was made over: when the layout holds another by the change's turn, read
        /// again from another Mac's change meanwhile, nothing is changed and the notice says so (decision 767).
        func setProposedSurfaces(_ surfaces: RoomSurfaces?, replacing start: RoomSurfaces?) async {
            let save = await attemptProposedSurfaces(surfaces, replacing: start, rereading: false)
            if let words = save.noticeWords { notice = Notice(message: words) }
        }

        /// `setProposedSurfaces`, giving what it came to; `rereading` is `attemptProposal`'s.
        func attemptProposedSurfaces(
            _ surfaces: RoomSurfaces?, replacing start: RoomSurfaces?, rereading: Bool
        ) async -> HouseSave {
            let expected = start?.nonEmptyProposal
            let wanted = surfaces?.nonEmptyProposal
            return await attemptProposal(
                changedElsewhere: StudioModel.finishesChangedElsewhere, whenInvalid: KeptSheetText.finishDoesNotFit,
                rereading: rereading, isCurrent: { $0.proposedSurfaces == expected },
                operation: { session in
                    session.layout.proposedSurfaces == wanted ? nil : .setSurfaces(wanted)
                })
        }

        /// Gives the room and the active layout `script`'s finishes, as `--finishes` asks at launch (decision 768): the
        /// room's as an answer, then the layout's as an edit.
        func applyFinishScript(_ script: StudioLaunchOptions.FinishScript) async {
            if script.room != roomSurfaces { await setRoomSurfaces(script.room, replacing: roomSurfaces) }
            await setProposedSurfaces(script.layout, replacing: proposedSurfaces)
        }

        /// `--built-in-finish` (decision 1378): finishes each built-in's kind in its run, as the sheet's Save would.
        func applyLaunchBuiltInFinishes(_ launches: [BuiltInFinishLaunch]) async {
            for launch in launches {
                guard let room = session?.room.room else { return }
                let scopes = BuiltInFinishes.scopes(for: launch.featureID, in: room)
                guard let scope = scopes.first(where: { $0.reach == .kindInRun }) ?? scopes.first else { continue }
                await saveBuiltInFinish(launch.finish, scope: scope)
            }
        }

        /// `--finish-sheet built-ins@<feature-id>` (decision 1378): the sheet on the row that holds the feature, at
        /// `reach` when given one.
        func openLaunchBuiltInSheet(featureID: String, reach: FeatureFinishScope.Reach?) {
            guard let room = session?.room.room,
                let row = BuiltInFinishes.rows(in: room).first(where: { $0.featureIDs.contains(featureID) })
            else { return }
            openBuiltInFinishSheet(row: row)
            if let reach { finishSheet?.builtIn?.select(reach, in: room) }
        }

        /// Prepares the image `source` holds and stores it in the house's `images/`, off the main actor (decision 826):
        /// the image a finish or a rug shows from then on, stored when it is entered, before any Save. The same image
        /// entered twice is one file. A tiled image, an original and its unit, is stored by `proposeTile` and
        /// `storeTiledImage` (`StudioModel+SurfaceTiles`, decision 1189) through the same preparer and library.
        func storeSurfaceImage(from source: SurfaceImageSource) async -> Result<SurfaceImage, SurfaceImageError> {
            let preparer = surfaceImagePreparer
            let library = surfaceImageLibrary
            return await Task.detached(priority: .userInitiated) { () -> Result<SurfaceImage, SurfaceImageError> in
                do throws(SurfaceImageError) {
                    return .success(try library.store(try await preparer.prepare(source)))
                } catch {
                    return .failure(error)
                }
            }.value
        }

        /// Whether the finish sheet offers to read a paint color's page: only when the app gave it a page loader.
        var canReadPaintPage: Bool { paintPageLoader != nil || listingServices != nil }

        /// Reads the paint color on the page at `address` through the listing services' page loader, the offscreen
        /// WebKit view in the app (decision 838): only the page pasted, nothing else on its site. Nothing is saved.
        func readPaintPage(_ address: String) async -> Result<PaintColor, PaintPageError> {
            let trimmed = address.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let url = URL(string: trimmed), url.scheme == "https" || url.scheme == "http", url.host() != nil
            else { return .failure(.notAWebAddress) }
            guard let loader = paintPageLoader ?? listingServices?.pageLoader else { return .failure(.load(.canceled)) }
            do throws(PageLoadError) {
                return PaintPageReader.read(try await loader.load(url) { _ in })
            } catch {
                return .failure(.load(error))
            }
        }

        /// Reads a Nix reading's image (decision 859): its text through the scan text reader, then, when that finds
        /// neither a hex nor an L*a*b*, the median color of its swatch, off the main actor. A comma decimal in the text
        /// is refused rather than sampled over. Nothing is saved.
        func readNixImage(_ source: SurfaceImageSource) async -> NixScan {
            if let reader = scanTextReader, let lines = await reader.lines(in: source) {
                switch NixScanReader.read(lines) {
                case .success(let reading): return .reading(reading)
                case .failure(.commaDecimal): return .failure(.commaDecimal)
                case .failure: break
                }
            }
            let hex = await Task.detached(priority: .userInitiated) { () -> String? in
                let pixels: (width: Int, height: Int, rgba: [UInt8])?
                switch source {
                case .file(let url): pixels = FinishImage.read(url)
                case .data(let data, _): pixels = FinishImage.read(data: data)
                }
                return pixels.flatMap { FinishColorSampler.nixSwatchHex($0.rgba, width: $0.width, height: $0.height) }
            }.value
            return hex.map { .swatch(hex: $0) } ?? .failure(.notAnImage)
        }

        /// The color of a photo's central 60%, read off the main actor; `nil` when the file is not an image. The photo
        /// is not kept.
        nonisolated static func sampleColor(from url: URL) async -> LabColor? {
            await Task.detached(priority: .userInitiated) {
                guard let image = FinishImage.read(url) else { return nil }
                return FinishColorSampler.swatchColor(image.rgba, width: image.width, height: image.height)
            }.value
        }
    }

    extension RoomSurfaces {
        /// Itself, or `nil` when empty: how the studio hands a proposal to `setSurfaces`.
        fileprivate var nonEmptyProposal: RoomSurfaces? { isEmpty ? nil : self }
    }
#endif
