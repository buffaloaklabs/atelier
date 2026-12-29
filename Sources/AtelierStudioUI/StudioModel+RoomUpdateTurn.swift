#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// Updating every room of a plan that surely matches one of the house, one review after another (decision 2090). The
    /// turn is part of the review's state, so nothing else can end it, and every room is read, reviewed and applied as
    /// one updated on its own.
    extension StudioModel {
        /// The turn the import shown offers; `nil` with fewer than two rooms to review.
        var offeredRoomUpdates: RoomUpdateTurn? {
            guard let review = importReview, review.record.kind == .magicPlan else { return nil }
            return RoomUpdateTurn(record: review.record, matches: updateMatches, rooms: updatableRooms)
        }

        /// Whether the turn may start: nothing is being read or written and no sheet is up.
        var canUpdateRooms: Bool { !isAnswering && !isReadingImport && !isPresentingSheet }

        /// Update 5 Rooms…: opens the first room's review.
        func openRoomUpdates() {
            guard canUpdateRooms, let turn = offeredRoomUpdates else { return }
            notice = nil
            reviewNextRoom(turn)
        }

        /// Skip: leaves the room reviewed as it is, and goes to the next.
        func skipRoomUpdate() {
            guard !isAnswering else { return }
            settleRoomUpdate(.skipped)
        }

        /// Stop: ends the turn where it is, with its notice.
        func stopRoomUpdates() {
            guard let turn = roomUpdate?.turn, !isAnswering else { return }
            endRoomUpdates(turn)
        }

        /// Settles the turn's room and reviews the next one.
        func settleRoomUpdate(_ outcome: RoomUpdateTurn.Outcome) {
            guard var turn = roomUpdate?.turn else { return }
            turn.settle(outcome)
            reviewNextRoom(turn)
        }

        /// Opens the review of the turn's next room with no choice made, over the house, its imports and the matches as
        /// they are on disk now, passing over a room that no longer matches; ends the turn after the last one.
        private func reviewNextRoom(_ turn: RoomUpdateTurn) {
            var turn = turn
            reloadRooms()
            reloadImports()
            let record: ImportRecord
            do throws(ImportLibraryError) {
                record = try importLibrary.record(turn.recordID)
            } catch {
                return endRoomUpdates(turn, why: "The import can't be read any more: \(error.description)")
            }
            guard let shown = importReview, record.rooms.indices.contains(shown.selectedRoom) else {
                return endRoomUpdates(turn, why: "The import changed meanwhile.")
            }
            importReview = foundReview(record, selecting: shown.selectedRoom)
            refreshUpdateMatches()
            while let entry = turn.current {
                guard turn.currentStillMatches(record: record, matches: updateMatches) else {
                    turn.settle(.noLongerMatches)
                    continue
                }
                selectFoundRoom(entry.foundIndex)
                roomUpdate = RoomUpdateSheetState(
                    source: .found(recordID: record.id, index: entry.foundIndex, how: .sourceUID), slug: entry.slug,
                    choices: .defaults, review: nil, isChecking: true, problem: nil, turn: turn)
                return readRoomUpdate()
            }
            endRoomUpdates(turn)
        }

        /// Closes the sheet and says what the turn did.
        private func endRoomUpdates(_ turn: RoomUpdateTurn, why: String? = nil) {
            roomUpdateTask?.cancel()
            roomUpdateTask = nil
            roomUpdate = nil
            notice = Notice(message: turn.summary(why: why))
        }
    }
#endif
