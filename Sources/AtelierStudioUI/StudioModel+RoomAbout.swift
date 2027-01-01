#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// What the owner writes about the open room (decision 2152): an answer on the room, so it is not on the undo stack.
    extension StudioModel {
        /// The About This Room sheet: what the room said when it opened, and its save.
        struct RoomAboutState: Equatable {
            var start: String?
            /// What the editor opens with.
            var draft: String
            var isSaving = false
            var error: String?
        }

        var canChangeRoomAbout: Bool { canChangeRoomType && !isPresentingSheet && !isWritingHouse }

        /// Opens the sheet over the open room, with `draft` in its editor in place of what the room says.
        func openRoomAbout(draft: String? = nil) {
            guard canChangeRoomAbout, let room = session?.room.room else { return }
            roomAbout = RoomAboutState(start: room.about, draft: draft ?? room.about ?? "")
        }

        func dismissRoomAbout() {
            guard roomAbout?.isSaving != true else { return }
            roomAbout = nil
        }

        /// Saves `text` as what is written about the room, or clears it when blank. The sheet closes once it is written,
        /// and otherwise says why; what another Mac wrote meanwhile is replaced only by a second save.
        func saveRoomAbout(_ text: String) async {
            guard let sheet = roomAbout, !sheet.isSaving, RoomAboutText.tooLong(text) == nil else { return }
            roomAbout?.isSaving = true
            roomAbout?.error = nil
            let save = await attemptRoomAnswer(
                isWriting: \.isWritingRoomAbout, whenRoomChanged: RoomAboutText.changedElsewhere,
                whenUnreadable: ProjectStoreError.roomChanged.description, whenInvalid: RoomAboutText.notSaved
            ) { stored in
                stored.about == sheet.start ? .answer(.about(text)) : .overtaken(notice: RoomAboutText.changedElsewhere)
            }
            switch save {
            case .saved(let note):
                roomAbout = nil
                if let note { notice = Notice(message: note) }
            case .overtaken(let words):
                roomAbout?.isSaving = false
                roomAbout?.start = session?.room.room.about
                roomAbout?.error = words
            case .refused(let words), .notStarted(let words):
                roomAbout?.isSaving = false
                roomAbout?.error = words
            }
        }
    }
#endif
