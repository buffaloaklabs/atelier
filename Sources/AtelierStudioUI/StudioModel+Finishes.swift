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
        /// The finishes the sheet opened over, the room's or the layout's: Save refuses when they changed meanwhile.
        var start: RoomSurfaces?
        /// The built-ins' scope, which the plan highlights, and their form.
        var builtIn: BuiltInFinishDraft?
        /// The room's features a built-in's sheet opened over: Save refuses when a finish of its scope changed
        /// meanwhile or a feature of it is gone.
        var startFeatures: [FixedFeature] = []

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
                target: target, surface: surface, selectedWallID: nil,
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

        /// Closes the sheet, by Save, Cancel, Escape or the room or layout changing under it, and removes the files of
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
        /// other refusal becomes the notice. Not on the undo stack.
        func setRoomSurfaces(_ surfaces: RoomSurfaces?, replacing start: RoomSurfaces?) async {
            await writeRoomFinish { stored in
                stored.surfaces == start
                    ? .answer(.surfaces(surfaces)) : .overtaken(notice: StudioModel.finishesChangedElsewhere)
            }
        }

        /// The built-ins' Save (decision 1377): closes the sheet, then gives every body of `scope` `finish`, `nil` to
        /// clear them, in one `featureFinishes` answer written as `setRoomSurfaces` writes its own, counters kept. When
        /// the room on disk lacks a feature of the scope, or has given one another finish than the sheet opened over,
        /// nothing is written, the room read is taken and the notice says which. Not on the undo stack.
        func saveBuiltInFinish(_ finish: SurfaceFinish?, scope: FeatureFinishScope) async {
            let opened = finishSheet?.startFeatures ?? []
            let known = opened.isEmpty ? session?.room.room.allFixedFeatures ?? [] : opened
            let start = known.filter { scope.featureIDs.contains($0.id) }
            if finishSheet != nil { closeFinishSheet() }
            await writeRoomFinish { stored in
                let gone = start.filter { stored.placedFeature($0.id) == nil }
                guard gone.isEmpty else {
                    return .overtaken(notice: "\(StudioModel.updatedFromAnotherMac) \(BuiltInFinishes.gone(gone))")
                }
                guard start.allSatisfy({ stored.placedFeature($0.id)?.bodyFinish == $0.bodyFinish }) else {
                    return .overtaken(notice: StudioModel.finishesChangedElsewhere)
                }
                return BuiltInFinishes.answer(finish, for: scope, in: stored).map(FinishStep.answer) ?? .unchanged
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
            guard canChangeRoomType, !isWritingHouse, let slug = selectedRoom, let store = openRoom?.store else {
                return
            }
            isWritingFinishes = true
            defer { isWritingFinishes = false }
            await waitForQueuedCommits()
            guard openRoom?.slug == slug else { return }
            let variant = activeVariant ?? "main"
            let result = await Task.detached(priority: .userInitiated) { () -> FinishWrite in
                do throws(ProjectStoreError) {
                    let stored = try store.room()
                    let answer: RoomAnswer
                    switch step(stored) {
                    case .answer(let made): answer = made
                    case .unchanged: return .unchanged
                    case .overtaken: return .changedElsewhere(try StudioModel.preparedRoom(in: store))
                    }
                    let answered: Room
                    do {
                        answered = try stored.answering(answer)
                    } catch {
                        return .refused(String(describing: error))
                    }
                    guard answered != stored else { return .unchanged }
                    try store.replaceRoom(
                        with: answered, expecting: stored,
                        recording: HistoryEntry(
                            timestamp: Date(), variant: variant, roomAnswer: answer, actor: .user))
                    return .written(try StudioModel.preparedRoom(in: store))
                } catch .roomChanged {
                    return .changedElsewhere(try? StudioModel.preparedRoom(in: store))
                } catch {
                    return .refused(error.description)
                }
            }.value
            switch result {
            case .written(let prepared):
                await roomChanged(to: prepared, slug: slug)
            case .unchanged:
                break
            case .changedElsewhere(let prepared):
                guard let prepared else {
                    notice = Notice(message: StudioModel.roomUnreadableAfterChange)
                    break
                }
                await roomChanged(to: prepared, slug: slug)
                // The room can have changed in something else than what is being finished.
                var words = StudioModel.roomChangedElsewhere
                if case .overtaken(let said) = step(prepared.room) { words = said }
                notice = Notice(message: words)
            case .refused(let message):
                notice = Notice(message: message)
            }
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

        /// What a room finish's write came to.
        enum FinishWrite: Sendable {
            case written(PreparedRoom)
            case unchanged
            case changedElsewhere(PreparedRoom?)
            case refused(String)
        }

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
            guard canChangeRoomType else { return }
            await waitForQueuedCommits()
            guard canChangeRoomType, let current = session else { return }
            guard current.layout.proposedSurfaces == start?.nonEmptyProposal else {
                notice = Notice(message: StudioModel.finishesChangedElsewhere)
                return
            }
            let wanted = surfaces?.nonEmptyProposal
            await commit { session throws(EditSessionError) in
                guard session.layout.proposedSurfaces != wanted else { return nil }
                _ = try session.apply(.setSurfaces(wanted))
                return nil
            }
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
