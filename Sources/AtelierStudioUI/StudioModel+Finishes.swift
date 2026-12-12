#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import AtelierUSD
    import Foundation

    /// The finish sheet's target while it is up (decision 767): the room's finishes or the layout's proposal, its floor
    /// or its walls, and the wall whose row is selected, which the plan highlights.
    struct FinishSheetState: Equatable {
        enum Target: Equatable { case room, layout }
        enum Surface: Equatable { case floor, walls }

        var target: Target
        var surface: Surface
        var selectedWallID: String?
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
            finishSheet = FinishSheetState(target: target, surface: surface, selectedWallID: nil)
        }

        func closeFinishSheet() {
            finishSheet = nil
        }

        /// Gives the open room the finishes `surfaces` (`nil` or empty for none): after every commit queued before it,
        /// `RoomAnswer.surfaces` is written through `ProjectStore.replaceRoom` off the main actor with a line naming the
        /// active variant, then every open layout of the room takes the room. A room changed on disk is read again,
        /// and the notice says so; any other refusal becomes the notice. Not on the undo stack.
        func setRoomSurfaces(_ surfaces: RoomSurfaces?) async {
            guard canChangeRoomType, !isWritingHouse, let slug = selectedRoom, let store = openRoom?.store else {
                return
            }
            isWritingFinishes = true
            defer { isWritingFinishes = false }
            await waitForQueuedCommits()
            guard let expected = openRoom?.room.room, openRoom?.slug == slug else { return }
            let answer = RoomAnswer.surfaces(surfaces)
            let answered: Room
            do {
                answered = try expected.answering(answer)
            } catch {
                notice = Notice(message: error.description)
                return
            }
            guard answered != expected else { return }
            let entry = HistoryEntry(
                timestamp: Date(), variant: activeVariant ?? "main", roomAnswer: answer, actor: .user)
            let result = await Task.detached(priority: .userInitiated) {
                () -> Result<PreparedRoom, ProjectStoreError> in
                do throws(ProjectStoreError) {
                    try store.replaceRoom(with: answered, expecting: expected, recording: entry)
                    return .success(try StudioModel.preparedRoom(in: store))
                } catch {
                    return .failure(error)
                }
            }.value
            switch result {
            case .success(let prepared):
                await roomChanged(to: prepared, slug: slug)
            case .failure(.roomChanged):
                let reread = await Task.detached(priority: .userInitiated) {
                    try? StudioModel.preparedRoom(in: store)
                }.value
                if let reread { await roomChanged(to: reread, slug: slug) }
                notice = Notice(message: ProjectStoreError.roomChanged.description)
            case .failure(let error):
                notice = Notice(message: error.description)
            }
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
        func setProposedSurfaces(_ surfaces: RoomSurfaces?) async {
            guard canChangeRoomType else { return }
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
            if script.room != roomSurfaces { await setRoomSurfaces(script.room) }
            await setProposedSurfaces(script.layout)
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
