#if os(macOS)
    import Foundation

    /// What the File menu does to the selected room, which its row's context menu does too (decision 1706).
    extension StudioModel {
        /// Whether File > Find Built-Ins in Its Plan… is on for the selected room, as its row's is.
        var canFindBuiltInsInSelectedRoom: Bool {
            guard mode == .edit, let selectedRoom else { return false }
            return canFindBuiltIns(inRoom: selectedRoom) && !isAnswering && !isPresentingSheet
        }

        func findBuiltInsInSelectedRoom() {
            guard canFindBuiltInsInSelectedRoom, let selectedRoom else { return }
            findBuiltIns(inRoom: selectedRoom)
        }

        /// Whether File > Attach to a Room as a Closet… is on: the selected room came from MagicPlan, as the rows that
        /// offer it did, and may leave the list.
        var canAttachSelectedRoom: Bool {
            guard let selectedRoom, canDeleteRoom(selectedRoom) else { return false }
            return rooms.first { $0.id == selectedRoom }?.isMagicPlan == true
        }

        func requestSelectedRoomClosetAttach() async {
            guard canAttachSelectedRoom, let selectedRoom else { return }
            await requestClosetAttach(selectedRoom)
        }
    }
#endif
