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
        /// The commit's outcome is `nil`, as an undo's is, so the inspector keeps the score's change from the last
        /// layout edit: no rule reads the type, so a type change would otherwise show "0.97 → 0.97" and sort the
        /// findings by a change that did not happen. A refusal still becomes the notice.
        public func setRoomType(_ roomType: RoomType) async {
            guard canChangeRoomType else { return }
            await commit { session throws(EditSessionError) in
                _ = try session.setRoomType(roomType)
                return nil
            }
        }
    }
#endif
