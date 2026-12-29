#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// The built-in sheet's state, and the one path by which it writes (decision 1733): Add a Built-In…, and Change… on a
    /// row of the inspector's Built-ins group, over the open room. A built-in is an answer about the room, and its
    /// change is a step of every open layout's undo (decision 1911).
    extension StudioModel {
        struct BuiltInSheetState: Identifiable, Equatable {
            let id: UUID
            var slug: String
            /// The room the sheet opened over; a save expects the store to hold it still.
            var room: Room
            /// The features of the row Change… was pressed on; empty while adding.
            var rowFeatureIDs: [String]
            /// Those the fields change now, one of the row's `BuiltInChoice`s; empty while adding.
            var featureIDs: [String]
            /// Remove All… (decision 1888): `rowFeatureIDs` are every built-in listed, and there are no fields.
            var removesAll = false
            /// The kind Add starts with.
            var addingKind = FixedFeature.Kind.baseCabinet
            /// The closet Add starts in; `nil` for the room.
            var addingClosetID: String?
            /// The room's layouts, once read.
            var layouts: [BuiltInChanges.NamedLayout]?
            /// The last answer the layouts were checked against, and those that would then fail a hard rule.
            var checked: RoomAnswer?
            var failing: [String] = []
            /// Why the last save was refused, until a field changes: the window's notice is behind the sheet.
            var refusal: String?

            /// The layouts whose focal point is on one of the features, which then cannot be removed.
            var facing: [String] { BuiltInChanges.facing(featureIDs, layouts: layouts ?? []) }

            /// The fields as they open.
            var draft: BuiltInDraft? {
                featureIDs.isEmpty
                    ? BuiltInDraft.one(.adding(addingKind, to: room, closetID: addingClosetID))
                    : BuiltInDraft(featureIDs, in: room)
            }
        }

        /// Whether a built-in may be added, changed or removed: on the terms of the room's other answers, and with
        /// nothing writing the house.
        var canEditBuiltIns: Bool { canChangeRoomType && !isWritingHouse }

        /// Opens the sheet to add a built-in, to the closet `closetID` when it is given.
        func openBuiltInSheet(adding kind: FixedFeature.Kind = .baseCabinet, inCloset closetID: String? = nil) {
            guard let (slug, room) = roomForBuiltInSheet() else { return }
            builtInSheet = BuiltInSheetState(
                id: UUID(), slug: slug, room: room, rowFeatureIDs: [], featureIDs: [], addingKind: kind,
                addingClosetID: closetID)
        }

        /// Opens the sheet to change the features `rowFeatureIDs` of the room, one row of the Built-ins group: on the
        /// first alone, or on `featureIDs`, one of its choices. Nothing when the room lacks one.
        func openBuiltInSheet(changing rowFeatureIDs: [String], selecting featureIDs: [String]? = nil) {
            guard let (slug, room) = roomForBuiltInSheet(), let first = rowFeatureIDs.first else { return }
            let selected = featureIDs ?? [first]
            guard (rowFeatureIDs + selected).allSatisfy({ room.placedFeature($0) != nil }) else { return }
            builtInSheet = BuiltInSheetState(
                id: UUID(), slug: slug, room: room, rowFeatureIDs: rowFeatureIDs, featureIDs: selected)
        }

        /// Opens the sheet that removes every built-in the room's Built-ins group lists; nothing when it lists none.
        func openRemoveBuiltInsSheet() {
            guard let (slug, room) = roomForBuiltInSheet() else { return }
            let ids = BuiltInFinishes.rows(in: room).flatMap(\.featureIDs)
            guard !ids.isEmpty else { return }
            builtInSheet = BuiltInSheetState(
                id: UUID(), slug: slug, room: room, rowFeatureIDs: ids, featureIDs: ids, removesAll: true)
        }

        /// The open room; `nil` while no sheet may open. While an edit is still being saved the notice says so.
        private func roomForBuiltInSheet() -> (slug: String, room: Room)? {
            guard canEditBuiltIns, !isPresentingSheet else { return nil }
            guard queuedCommitCount == 0, pendingReleases.isEmpty else {
                notice = Notice(message: BuiltInText.editBeingSaved)
                return nil
            }
            guard let slug = selectedRoom, let room = session?.room.room else { return nil }
            return (slug, room)
        }

        func closeBuiltInSheet() {
            builtInSheet = nil
        }

        /// Reads the room's layouts when the sheet has not, and then finds which of them would newly fail a hard rule
        /// after `answer`, both off the main actor. A sheet closed, or an answer changed, meanwhile takes nothing.
        func checkBuiltIns(_ answer: RoomAnswer?) async {
            guard let state = builtInSheet else { return }
            var layouts = state.layouts
            if layouts == nil, let store = try? house.store(forRoom: state.slug) {
                let read = await Task.detached(priority: .userInitiated) { BuiltInChanges.layouts(in: store) }.value
                guard builtInSheet?.id == state.id else { return }
                builtInSheet?.layouts = read
                layouts = read
            }
            guard !Task.isCancelled, let answer, let layouts, state.checked != answer else { return }
            let room = state.room
            let failing = await Task.detached(priority: .userInitiated) {
                BuiltInChanges.newlyFailing(answer, in: room, layouts: layouts)
            }.value
            guard !Task.isCancelled, builtInSheet?.id == state.id, builtInSheet?.room == room else { return }
            builtInSheet?.checked = answer
            builtInSheet?.failing = failing
        }

        /// Says why the sheet `id`'s save was refused, in the window's notice and in the sheet while it is still up.
        private func refuseBuiltIns(_ message: String, sheet id: UUID) {
            notice = Notice(message: message)
            if builtInSheet?.id == id { builtInSheet?.refusal = message }
        }

        /// Writes `answer`, a `setFixedFeatures` or a `removeFixedFeatures`, to the sheet's room, as `saveCloset` writes a
        /// closet's: after every commit queued before it, the room is read from disk off the main actor, and when it is no
        /// longer the room the sheet opened over nothing is written and the room read is taken; the sheet then goes on
        /// over it, unless what it changes is itself another. A layout that would newly fail a hard rule and that the
        /// sheet has not named for this answer is named, and nothing is written. A new built-in takes its ID here.
        ///
        /// True when written, or when there was nothing to write; false with `notice` and the sheet's `refusal` saying
        /// why, or with neither when the sheet may not save now or is gone.
        @discardableResult
        func saveBuiltIns(_ answer: RoomAnswer) async -> Bool {
            guard canEditBuiltIns, !isAnswering, let state = builtInSheet else { return false }
            builtInSheet?.refusal = nil
            isAnswering = true
            defer { isAnswering = false }
            await waitForQueuedCommits()
            // The sheet may have been closed, or its room left, meanwhile.
            guard builtInSheet?.id == state.id else { return false }
            let slug = state.slug
            let store: ProjectStore
            do {
                store = try house.store(forRoom: slug)
            } catch {
                refuseBuiltIns(BuiltInText.cannotReachRoom, sheet: state.id)
                return false
            }
            let variant = activeVariant(ofRoom: slug, store: store)
            let expected = state.room
            let named = state.checked == answer ? Set(state.failing) : []
            let result = await Task.detached(priority: .userInitiated) {
                StudioModel.writeBuiltIns(answer, expecting: expected, variant: variant, named: named, in: store)
            }.value
            switch result {
            case .written(let prepared, let step, let note):
                notice = note.map { Notice(message: $0) }
                await roomChanged(
                    to: prepared, slug: slug, step: step.map { RoomStep(change: .builtIns($0)) })
                if builtInSheet?.id == state.id { closeBuiltInSheet() }
                return true
            case .unchanged:
                notice = nil
                if builtInSheet?.id == state.id { closeBuiltInSheet() }
                return true
            case .unnamedFailures(let layouts, let failing):
                if builtInSheet?.id == state.id {
                    builtInSheet?.layouts = layouts
                    builtInSheet?.checked = answer
                    builtInSheet?.failing = failing
                }
                refuseBuiltIns(BuiltInText.layoutsChanged, sheet: state.id)
                return false
            case .changedElsewhere(let prepared):
                if let prepared {
                    await roomChanged(to: prepared, slug: slug)
                    if builtInSheet?.id == state.id {
                        let room = prepared.room
                        let subjects = state.rowFeatureIDs + state.featureIDs
                        if state.removesAll
                            || subjects.contains(where: { room.placedFeature($0) != expected.placedFeature($0) })
                        {
                            closeBuiltInSheet()
                        } else {
                            builtInSheet?.room = room
                            builtInSheet?.layouts = nil
                            builtInSheet?.checked = nil
                            builtInSheet?.failing = []
                        }
                    }
                }
                refuseBuiltIns(BuiltInText.changedElsewhere, sheet: state.id)
                return false
            case .refused(let message):
                refuseBuiltIns(message, sheet: state.id)
                return false
            }
        }

        /// What a built-in answer's write came to.
        private enum BuiltInWrite: Sendable {
            /// With what an undo takes back, and with a note for the person, and no undo, when its history line may be
            /// missing.
            case written(PreparedRoom, BuiltInStep?, note: String?)
            case unchanged
            /// Layouts that would newly fail, which the person has not been told of for this answer.
            case unnamedFailures([BuiltInChanges.NamedLayout], failing: [String])
            case changedElsewhere(PreparedRoom?)
            case refused(String)
        }

        nonisolated private static func writeBuiltIns(
            _ answer: RoomAnswer, expecting expected: Room, variant: String, named: Set<String>,
            in store: ProjectStore
        ) -> BuiltInWrite {
            do throws(ProjectStoreError) {
                let stored = try store.room()
                guard stored == expected else { return .changedElsewhere(try preparedRoom(in: store)) }
                // Taking something out puts nothing in the way of a layout's furniture.
                if case .setFixedFeatures = answer {
                    let layouts = BuiltInChanges.layouts(in: store)
                    let failing = BuiltInChanges.newlyFailing(answer, in: stored, layouts: layouts)
                    guard named.isSuperset(of: failing) else { return .unnamedFailures(layouts, failing: failing) }
                }
                let answer = BuiltInChanges.named(answer, in: stored, store: store)
                let answered: Room
                do {
                    answered = try stored.answering(answer)
                } catch {
                    if case .noChange = error { return .unchanged }
                    return .refused(BuiltInText.refusal(error))
                }
                try store.replaceRoom(
                    with: answered, expecting: stored,
                    recording: HistoryEntry(timestamp: Date(), variant: variant, roomAnswer: answer, actor: .user))
                let prepared = try preparedRoom(in: store)
                return .written(prepared, BuiltInStep(answer, from: stored, to: prepared.room), note: nil)
            } catch .roomChanged {
                return .changedElsewhere(try? preparedRoom(in: store))
            } catch .layoutInvalidated(let variant, _) {
                return .refused(BuiltInText.layoutNoLongerFits(store.displayName(ofVariant: variant)))
            } catch .unconfirmedSave {
                // The room was written, and only its history was not.
                guard let prepared = try? preparedRoom(in: store) else {
                    return .refused(BuiltInText.savedWithoutHistory)
                }
                return .written(prepared, nil, note: BuiltInText.savedWithoutHistory)
            } catch {
                // The store's words name a file, or a path in it with meters.
                return .refused(BuiltInText.cannotReachRoom)
            }
        }
    }
#endif
