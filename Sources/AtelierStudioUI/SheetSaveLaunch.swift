#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// `--save-sheet`'s value: why the open sheet's save is not written.
    enum SheetSaveLaunch: String, Sendable, Equatable {
        /// The room's folder cannot be written to for the moment.
        case refused
        /// Another writer changed the same row first.
        case changed
    }

    extension StudioModel {
        /// `--save-sheet` (decision 1848): the finish or covering sheet's own Save over made-up values, in the fixture
        /// house, so a screenshot shows the sheet as a save that was not written leaves it.
        func launchSheetSave(_ launch: SheetSaveLaunch) async {
            guard let store = openRoom?.store, let variant = activeVariant else { return }
            typeMadeUpValues()
            switch launch {
            case .refused:
                let folders = [store.url, store.url.appending(path: "designs")]
                func allowWriting(_ allows: Bool) {
                    for folder in folders {
                        try? FileManager.default.setAttributes(
                            [.posixPermissions: allows ? 0o755 : 0o555], ofItemAtPath: folder.path)
                    }
                }
                allowWriting(false)
                defer { allowWriting(true) }
                await saveOpenSheet()
            case .changed:
                do {
                    try changeElsewhere(store: store, variant: variant)
                } catch {
                    notice = Notice(message: "--save-sheet: \(error)")
                    return
                }
                await saveOpenSheet()
            }
        }

        private func saveOpenSheet() async {
            await saveOpenFinishSheet()?.value
            await saveOpenCoveringSheet()?.value
        }

        private static func madeUpFinish(_ name: String, hex: String) -> FinishForm {
            var form = FinishForm(nil)
            form.entry = .hex
            form.hex = hex
            form.name = name
            return form
        }

        private func typeMadeUpValues() {
            let typed = Self.madeUpFinish("Made-up Dusk Blue", hex: "#5A7380")
            switch finishSheet?.surface {
            case .floor: finishSheet?.draft.floor = typed
            case .walls:
                if let wall = finishSheet?.selectedWallID {
                    finishSheet?.draft.own[wall] = typed
                } else {
                    finishSheet?.draft.walls = typed
                }
            case .builtIns: finishSheet?.builtIn?.form = typed
            case nil: break
            }
            guard let sheet = coveringSheet else { return }
            var form = sheet.form ?? LayeredCoveringForm(covering: nil)
            form.base.material = "made-up linen"
            coveringSheet?.form = form
        }

        /// Writes another finish or covering for the sheet's row straight to the fixture house's files.
        private func changeElsewhere(store: ProjectStore, variant: String) throws {
            let room = try store.room()
            var layout = try store.layout(variant: variant)
            let theirs = try Self.madeUpFinish("Made-up Oat", hex: "#E6DCC8").finish().get()
            var answer: RoomAnswer?
            if let sheet = finishSheet {
                var surfaces = sheet.start ?? RoomSurfaces()
                switch sheet.surface {
                case .floor: surfaces.floor = theirs
                case .walls:
                    if let wall = sheet.selectedWallID {
                        var others = surfaces.wallFinishes.filter { $0.wallID != wall }
                        others.append(WallFinish(wallID: wall, finish: theirs))
                        surfaces.wallFinishes = room.walls.compactMap { wall in others.first { $0.wallID == wall.id } }
                    } else {
                        surfaces.walls = theirs
                    }
                case .builtIns:
                    answer = .featureFinishes(
                        featureIDs: sheet.scope(in: room)?.featureIDs ?? [], body: .set(theirs), counter: .keep)
                }
                if sheet.target == .layout { layout.proposedSurfaces = surfaces }
                if sheet.target == .room, sheet.surface != .builtIns { answer = .surfaces(surfaces) }
            } else if let sheet = coveringSheet {
                let covering = WindowCovering(type: .roller, mount: .inside, source: .lab)
                let coverings = CoveringSheet.updatedCoverings(
                    in: sheet.start, for: sheet.openingID, to: covering, room: room)
                if sheet.target == .layout {
                    layout.proposedCoverings = coverings
                } else {
                    answer = .coverings(coverings)
                }
            }
            if let answer {
                try store.replaceRoom(
                    with: try room.answering(answer), expecting: room,
                    recording: HistoryEntry(timestamp: Date(), variant: variant, roomAnswer: answer, actor: .user))
            } else {
                try store.save(layout: layout, variant: variant)
            }
        }
    }
#endif
