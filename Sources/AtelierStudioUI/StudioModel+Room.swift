#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// The room's type: the inspector's Room section (decision 287).
    extension StudioModel {
        /// The active room's type, as the active variant's session holds it; `nil` with no layout open.
        public var activeRoomType: RoomType? {
            session?.room.room.roomType
        }

        /// Whether the room's type may change: on the same terms as the style and the other edits.
        public var canChangeRoomType: Bool { canChangeStyle }

        /// Gives the room the type `roomType` as one undoable step, "Change Room Type", on the active variant's
        /// undo; saved to the room's `room.json`, and taken by every open variant of the room. Compared inside the
        /// commit, after the edits queued before it. Nothing when the room already has the type or it may not change.
        public func setRoomType(_ roomType: RoomType) async {
            guard canChangeRoomType else { return }
            await commit { session throws(EditSessionError) in try session.setRoomType(roomType) }
        }
    }
#endif
