#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// Updating a house room from a newer MagicPlan plan, in the import mode (decisions 1041 to 1048).
    extension StudioModel {
        /// A room update's review sheet: what was matched, the owner's choices and the review read off the main actor.
        struct RoomUpdateSheetState: Identifiable {
            var recordID: String
            var foundIndex: Int
            var slug: String
            var how: RoomUpdateMatch.How
            var choices: RoomUpdateChoices
            /// `nil` until the first review is read.
            var review: RoomUpdateReview?
            /// Whether a review, with its layouts, is being read.
            var isChecking: Bool
            /// Why the review could not be made or applied, shown in the sheet.
            var problem: String?
            /// The room's name when its own plan is read again for its built-ins (decision 1376); `nil` for an update.
            var builtInsRoom: String?

            var id: String { builtInsRoom == nil ? "\(recordID)/\(foundIndex)" : "built-ins/\(slug)" }
            var match: RoomUpdateMatch { RoomUpdateMatch(foundIndex: foundIndex, slug: slug, how: how) }
        }

        /// The match of the found room `index` of the import shown, when it updates a house room on its own.
        func updateMatch(forFoundRoom index: Int) -> RoomUpdateMatch? {
            updateMatches.first { $0.foundIndex == index }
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
                recordID: review.record.id, foundIndex: index, slug: slug, how: how, choices: .defaults, review: nil,
                isChecking: true, problem: nil)
            readRoomUpdate()
        }

        /// Reads again why each room has no stored plan to find built-ins in, by its slug, for its menu item.
        func refreshBuiltInsProblems() {
            builtInsProblems = Dictionary(
                rooms.compactMap { room in
                    let problem =
                        room.problem
                        ?? BuiltInsFinder.problem(
                            forRoom: room.id, isMagicPlan: room.isMagicPlan, records: imports, house: house)?
                        .description
                    return problem.map { (room.id, $0) }
                }, uniquingKeysWith: { first, _ in first })
        }

        /// Find Built-Ins in Its Plan…: opens the review of the house room `slug` over the plan it came from (decision
        /// 1376).
        func findBuiltIns(inRoom slug: String) {
            guard let room = rooms.first(where: { $0.id == slug }), builtInsProblems[slug] == nil, !isAnswering,
                !isPresentingSheet
            else { return }
            let source: (record: ImportRecord, foundIndex: Int)
            do throws(BuiltInsFinderError) {
                source = try BuiltInsFinder.source(of: slug, house: house)
            } catch {
                notice = Notice(message: error.description)
                return
            }
            roomUpdate = RoomUpdateSheetState(
                recordID: source.record.id, foundIndex: source.foundIndex, slug: slug, how: .importRecord,
                choices: .defaults, review: nil, isChecking: true, problem: nil, builtInsRoom: room.name)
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

        /// Takes the feature `id`, gone from the plan, out of the room or keeps it, and reads the review again.
        func setRoomUpdateRemoval(_ id: String, removed: Bool) {
            guard roomUpdate != nil else { return }
            roomUpdate!.choices.removals[id] = removed
            readRoomUpdate()
        }

        /// Keeps the owner's old `value` over MagicPlan's, or not, and reads the review again.
        func setRoomUpdateKeepsOld(_ value: UnconfirmedValue, _ keepsOld: Bool) {
            guard roomUpdate != nil else { return }
            roomUpdate!.choices.keepOld[value] = keepsOld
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
                let result = await Task.detached(priority: .userInitiated) {
                    () -> Result<RoomUpdateReview, BuiltInsFinderError> in
                    if state.builtInsRoom != nil {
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
                            record = try library.record(state.recordID)
                        } catch {
                            throw .library(error)
                        }
                        return .success(
                            try RoomUpdater.review(
                                record: record, match: state.match, house: house, choices: state.choices))
                    } catch {
                        return .failure(.update(error))
                    }
                }.value
                guard let self, !Task.isCancelled, self.roomUpdate?.id == state.id else { return }
                switch result {
                case .success(let review):
                    self.roomUpdate?.review = review
                    self.roomUpdate?.problem = nil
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

        func cancelRoomUpdate() {
            roomUpdateTask?.cancel()
            roomUpdateTask = nil
            roomUpdate = nil
        }

        /// Applies the review shown (`RoomUpdater.apply`) off the main actor, after every queued commit has landed;
        /// then the room's open layouts are dropped and read again, the house's rooms, imports and pieces read again,
        /// and the updated room's checklist shown. A room changed since the review keeps the sheet and reads it again.
        func applyRoomUpdate() async {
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
                roomUpdate = nil
                forgetSessions(ofRoom: outcome.slug)
                reloadRooms()
                reloadImports()
                reloadPieces()
                annotateRoom(outcome.slug)
                var message = "Updated \(review.plan.before.name)."
                if review.isRereading {
                    let count = review.plan.accepted.count
                    message =
                        "Brought \(count) built-in\(count == 1 ? "" : "s") into \(review.plan.before.name) from its plan."
                }
                if !outcome.addedVariants.isEmpty {
                    message += " Saved \(outcome.addedVariants.joined(separator: ", ")) beside the earlier layouts."
                }
                if outcome.piecesAdded > 0 {
                    message +=
                        " Added \(outcome.piecesAdded) piece\(outcome.piecesAdded == 1 ? "" : "s") to the catalog."
                }
                message += outcome.warnings.map { " \($0)" }.joined()
                notice = Notice(message: message)
            case .failure(let error):
                switch error {
                case .store(.roomChanged), .store(.variantsChanged):
                    readRoomUpdate()
                    await waitForRoomUpdate()
                case .store(.unconfirmedUpdate):
                    // The files may have changed: the room's sessions and the room list are read again (decision 1051).
                    forgetSessions(ofRoom: review.slug)
                    reloadRooms()
                default:
                    break
                }
                roomUpdate?.problem = error.description
            }
        }
    }
#endif
