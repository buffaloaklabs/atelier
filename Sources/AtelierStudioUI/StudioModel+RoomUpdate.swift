#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// Updating a house room from a newer MagicPlan plan, in the import mode (decisions 1041 to 1048).
    extension StudioModel {
        /// A room update's review sheet: what was matched, the owner's choices and the review read off the main actor.
        struct RoomUpdateSheetState: Identifiable {
            /// The plan the room is read from.
            enum Source: Sendable {
                /// A found room of an import, and how it matched.
                case found(recordID: String, index: Int, how: RoomUpdateMatch.How)
                /// The room's own plan, read again for its built-ins (decision 1376).
                case ownPlan(roomName: String)
            }

            var source: Source
            var slug: String
            var choices: RoomUpdateChoices
            /// `nil` until the first review is read.
            var review: RoomUpdateReview?
            /// The updated room's plan, shown behind the sheet in the import mode (decision 2062).
            var scene: PlanScene?
            /// Whether a review, with its layouts, is being read.
            var isChecking: Bool
            /// Why the review could not be made or applied, shown in the sheet.
            var problem: String?
            /// The turn through the plan's rooms this review belongs to; `nil` for a room updated on its own (decision
            /// 2090).
            var turn: RoomUpdateTurn?

            /// The room's name when its own plan is read again for its built-ins; `nil` for an update.
            var builtInsRoom: String? {
                if case .ownPlan(let name) = source { name } else { nil }
            }

            var id: String {
                switch source {
                case .found(let recordID, let index, _): "\(recordID)/\(index)"
                case .ownPlan: "built-ins/\(slug)"
                }
            }
        }

        /// The match of the found room `index` of the import shown, when it updates a house room on its own.
        func updateMatch(forFoundRoom index: Int) -> RoomUpdateMatch? {
            updateMatches.first { $0.foundIndex == index }
        }

        /// The house room that match updates.
        func updateTarget(forFoundRoom index: Int) -> UpdatableRoom? {
            guard let match = updateMatch(forFoundRoom: index) else { return nil }
            return updatableRooms.first { $0.slug == match.slug }
        }

        /// The house rooms "Update a Room…" offers for the found room `index`: MagicPlan rooms of its floor.
        func updateCandidates(forFoundRoom index: Int) -> [UpdatableRoom] {
            guard let review = importReview, review.record.rooms.indices.contains(index) else { return [] }
            return RoomUpdateMatcher.candidates(for: review.record.rooms[index], rooms: updatableRooms)
        }

        /// Reads the house's MagicPlan rooms, the import shown's automatic matches and its closets again.
        func refreshUpdateMatches() {
            defer { refreshFoundClosets() }
            guard let review = importReview, review.record.kind == .magicPlan else {
                updateMatches = []
                updatableRooms = []
                return
            }
            let records = imports.contains(where: { $0.id == review.record.id }) ? imports : imports + [review.record]
            updatableRooms = RoomUpdateMatcher.updatableRooms(house: house, records: records)
            updateMatches = RoomUpdateMatcher.matches(record: review.record, rooms: updatableRooms, records: records)
        }

        /// Opens the review of updating the house room `slug` from the found room `index` of the import shown, and
        /// reads it, its layouts checked, off the main actor.
        func openRoomUpdate(foundRoom index: Int, slug: String, how: RoomUpdateMatch.How) {
            guard let review = importReview, review.record.rooms.indices.contains(index), !isAnswering else { return }
            roomUpdate = RoomUpdateSheetState(
                source: .found(recordID: review.record.id, index: index, how: how), slug: slug, choices: .defaults,
                review: nil, isChecking: true, problem: nil)
            readRoomUpdate()
        }

        /// Reads again, off the main actor, why each room has no stored plan to find built-ins in, for its menu item. The
        /// last answers stand meanwhile, and a later call replaces this one. The reading stops when the model is gone.
        func refreshBuiltInsProblems() {
            builtInsTask?.cancel()
            builtInsReading += 1
            let reading = builtInsReading
            let rooms = rooms
            let records = imports
            let house = house
            builtInsTask = Task.detached(priority: .userInitiated) { [weak self] in
                var problems: [String: String] = [:]
                for room in rooms {
                    guard !Task.isCancelled, self != nil else { return }
                    problems[room.id] =
                        room.problem
                        ?? BuiltInsFinder.problem(
                            forRoom: room.id, isMagicPlan: room.isMagicPlan, records: records, house: house)?
                        .description
                }
                await self?.receiveBuiltInsProblems(problems, ofRooms: Set(rooms.map(\.id)), reading: reading)
            }
        }

        /// Takes what `refreshBuiltInsProblems` read for the rooms `slugs`, dropped unless it is the latest reading.
        func receiveBuiltInsProblems(_ problems: [String: String], ofRooms slugs: Set<String>, reading: Int) {
            guard reading == builtInsReading else { return }
            builtInsProblems = problems
            builtInsAnswered = slugs
        }

        /// Returns once the latest reading is in; for tests and the screenshots.
        func waitForBuiltInsProblems() async {
            while let task = builtInsTask {
                await task.value
                if builtInsTask == task { break }
            }
        }

        /// Whether the room `slug` has a stored plan to find built-ins in: false until that has been read.
        func canFindBuiltIns(inRoom slug: String) -> Bool {
            builtInsAnswered.contains(slug) && builtInsProblems[slug] == nil
        }

        /// Find Built-Ins in Its Plan…: opens the review of the house room `slug` over the plan it came from (decision
        /// 1376). Which plan that is, or why there is none, is settled as the review is read, off the main actor.
        func findBuiltIns(inRoom slug: String) {
            guard let room = rooms.first(where: { $0.id == slug }), canFindBuiltIns(inRoom: slug), !isAnswering,
                !isPresentingSheet
            else { return }
            roomUpdate = RoomUpdateSheetState(
                source: .ownPlan(roomName: room.name), slug: slug, choices: .defaults, review: nil, isChecking: true,
                problem: nil)
            readRoomUpdate()
        }

        /// Brings the proposed features `ids` in or leaves them out, and reads the review again.
        func setRoomUpdateFeatures(_ ids: [String], included: Bool) {
            // A group's box sets its members one after another, all to the same value: one reading is enough. After a
            // reading that failed the box still shows the review before it, so the same value is asked for again.
            guard let state = roomUpdate,
                state.problem != nil || ids.contains(where: { state.choices.features[$0] != included })
            else { return }
            roomUpdate!.problem = nil
            for id in ids { roomUpdate!.choices.features[id] = included }
            readRoomUpdate()
        }

        func setRoomUpdateFeature(_ id: String, included: Bool) {
            setRoomUpdateFeatures([id], included: included)
        }

        /// Takes the feature `id`, gone from the plan, out of the room or keeps it, and reads the review again. What the
        /// box shows with no choice made is no choice, so a box checked and unchecked again leaves the feature as it was
        /// (decision 1579).
        func setRoomUpdateRemoval(_ id: String, removed: Bool) {
            let shown = roomUpdate?.review?.plan.featureRemovalDefaults[id]
            choose { $0.removals[id] = removed == shown ? nil : removed }
        }

        /// Makes the feature `id`, gone from the plan, the owner's, so no later plan asks about it, or leaves the question
        /// open again, and reads the review again (decision 1727).
        func setRoomUpdateKeeps(_ id: String, _ isKept: Bool) {
            choose { $0.removals[id] = isKept ? false : nil }
        }

        /// Keeps the owner's old `value` over MagicPlan's, or not, and reads the review again.
        func setRoomUpdateKeepsOld(_ value: UnconfirmedValue, _ keepsOld: Bool) {
            guard roomUpdate != nil else { return }
            roomUpdate!.choices.keepOld[value] = keepsOld
            readRoomUpdate()
        }

        /// Adds the closet that is the plan's found room `foundIndex` or leaves it out, and reads the review again.
        func setRoomUpdateCloset(_ foundIndex: Int, included: Bool) {
            choose { $0.closets[foundIndex] = included }
        }

        /// Takes a closet gone from the plan, or with no place in the updated room, out or keeps it, and reads the review
        /// again. What the box shows with no choice made is no choice, so a box checked and unchecked again leaves the
        /// closet as it was (decision 1465).
        func setRoomUpdateClosetRemoval(_ closetID: String, removed: Bool) {
            let shown = roomUpdate?.review?.plan.closetRemovalDefaults[closetID]
            choose { $0.closetRemovals[closetID] = removed == shown ? nil : removed }
        }

        /// Keeps the owner's shape of a closet over MagicPlan's, or not, and reads the review again.
        func setRoomUpdateKeepsShape(_ closetID: String, _ keepsOld: Bool) {
            choose { $0.keepOldShape[closetID] = keepsOld }
        }

        /// Keeps the owner's floor over MagicPlan's, or not, and reads the review again. The default is no choice.
        func setRoomUpdateKeepsFloor(_ keepsOld: Bool) {
            choose { $0.keepOldFloor = keepsOld == FloorConflict.keepsOldByDefault ? nil : keepsOld }
        }

        /// Makes a choice about the floor, the closets or a removal of the review shown. Nothing while it is being read
        /// again or the update is being written, when its controls are off.
        private func choose(_ change: (inout RoomUpdateChoices) -> Void) {
            guard let state = roomUpdate, state.review != nil, !state.isChecking, !isAnswering else { return }
            change(&roomUpdate!.choices)
            readRoomUpdate()
        }

        /// Reads the review of the sheet's update with its choices, off the main actor; a newer read replaces it.
        func readRoomUpdate() {
            guard let state = roomUpdate else { return }
            roomUpdate!.isChecking = true
            roomUpdateTask?.cancel()
            let house = house
            let library = importLibrary
            roomUpdateTask = Task { [weak self] in
                // The review holds the room's active layout, and an update made on another is refused.
                await self?.waitForActiveLayoutRecord()
                let result = await Task.detached(priority: .userInitiated) {
                    () -> Result<RoomUpdateReview, BuiltInsFinderError> in
                    guard case .found(let recordID, let index, let how) = state.source else {
                        do throws(BuiltInsFinderError) {
                            return .success(
                                try BuiltInsFinder.review(forRoom: state.slug, house: house, choices: state.choices))
                        } catch {
                            return .failure(error)
                        }
                    }
                    do throws(RoomUpdateError) {
                        let record: ImportRecord
                        do throws(ImportLibraryError) {
                            record = try library.record(recordID)
                        } catch {
                            throw .library(error)
                        }
                        return .success(
                            try RoomUpdater.review(
                                record: record, match: RoomUpdateMatch(foundIndex: index, slug: state.slug, how: how),
                                house: house, choices: state.choices))
                    } catch {
                        return .failure(.update(error))
                    }
                }.value
                guard let self, !Task.isCancelled, self.roomUpdate?.id == state.id else { return }
                switch result {
                case .success(let review):
                    self.roomUpdate?.review = review
                    if !review.isRereading { self.roomUpdate?.scene = UpdatedRoomPlan.scene(of: review.plan) }
                    self.roomUpdate?.problem = nil
                    // Only on the room's first reading: one the owner has seen is not taken from under them.
                    if state.turn != nil, state.review == nil, state.problem == nil, review.changesNothing {
                        self.settleRoomUpdate(.unchanged)
                        return
                    }
                case .failure(let error):
                    self.roomUpdate?.problem = error.description
                }
                self.roomUpdate?.isChecking = false
            }
        }

        /// Returns once the review being read is in; for tests and the screenshots.
        func waitForRoomUpdate() async {
            while let task = roomUpdateTask {
                await task.value
                if roomUpdateTask == task { break }
            }
        }

        /// Closes the review; in a turn, Stop.
        func cancelRoomUpdate() {
            guard roomUpdate?.turn == nil else { return stopRoomUpdates() }
            roomUpdateTask?.cancel()
            roomUpdateTask = nil
            roomUpdate = nil
        }

        /// Applies the review shown (`RoomUpdater.apply`) off the main actor, after every queued commit has landed;
        /// then the room's open layouts are dropped and read again, the house's rooms, imports and pieces read again,
        /// and the updated room's checklist shown. A room changed since the review keeps the sheet and reads it again.
        func applyRoomUpdate() async {
            guard !refusesWhileHouseMoves() else { return }
            guard let state = roomUpdate, let review = state.review, review.canApply, !state.isChecking, !isAnswering
            else { return }
            isAnswering = true
            defer { isAnswering = false }
            await waitForQueuedCommits()
            let house = house
            let result = await Task.detached(priority: .userInitiated) {
                () -> Result<RoomUpdateOutcome, RoomUpdateError> in
                do throws(RoomUpdateError) {
                    return .success(try RoomUpdater.apply(review, house: house))
                } catch {
                    return .failure(error)
                }
            }.value
            switch result {
            case .success(let outcome):
                var words: [String] = []
                if !outcome.addedVariants.isEmpty {
                    words.append("Saved \(outcome.addedVariants.joined(separator: ", ")) beside the earlier layouts.")
                }
                if outcome.piecesAdded > 0 {
                    words.append(
                        "Added \(outcome.piecesAdded) piece\(outcome.piecesAdded == 1 ? "" : "s") to the catalog.")
                }
                words += outcome.warnings
                forgetSessions(ofRoom: outcome.slug)
                guard roomUpdate?.turn == nil else {
                    reloadPieces()
                    if !words.isEmpty { roomUpdate?.turn?.note(words.joined(separator: " ")) }
                    settleRoomUpdate(.updated)
                    return
                }
                roomUpdate = nil
                reloadRooms()
                reloadImports()
                reloadPieces()
                annotateRoom(outcome.slug)
                var message = "Updated \(review.plan.before.name)."
                if review.isRereading {
                    let count = review.plan.parts.map(\.accepted.count).reduce(0, +)
                    message =
                        "Brought \(count) built-in\(count == 1 ? "" : "s") into \(review.plan.before.name) from its plan."
                }
                notice = Notice(message: ([message] + words).joined(separator: " "))
            case .failure(let error):
                switch error {
                case .store(.roomChanged), .store(.variantsChanged):
                    readRoomUpdate()
                    await waitForRoomUpdate()
                case .store(.unconfirmedUpdate):
                    // The files may have changed: the room's sessions and the room list are read again (decision 1051).
                    forgetSessions(ofRoom: review.slug)
                    reloadRooms()
                    // The files may need the owner, so the turn's end says it again.
                    roomUpdate?.turn?.note(error.description)
                default:
                    break
                }
                roomUpdate?.problem = error.description
            }
        }
    }
#endif
