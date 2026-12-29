#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// Importing rooms and answering their gaps: the import mode (decisions 360 to 363).
    extension StudioModel {
        /// A record shown in the import mode, with the found room selected and its plan.
        struct ImportReview: Equatable {
            var record: ImportRecord
            var selectedRoom: Int
            var scene: PlanScene
            var marks: AnnotationMarks
            var checklist: AnnotationChecklist
            /// The room's checked closets, drawn dashed until it is added (decision 1325).
            var closets: [Closet] = []

            var found: FoundRoom { record.rooms[selectedRoom] }
        }

        /// A house room whose gaps are being answered beside its plan.
        struct AnnotationState: Equatable {
            var slug: String
            /// The import record that added the room, read once when the room is annotated (the review's M4).
            var recordID: String?
            var room: Room
            /// `ImportLibrary.pending(forRoom:)`: MagicPlan's proposals and the values still to measure.
            var proposals: MagicPlanProposals
            var unconfirmed: [UnconfirmedValue]
            var checklist: AnnotationChecklist
            var selectedRow: String?
            /// The room with the editor's answer applied, drawn but not saved.
            var preview: Room?
            var scene: PlanScene
            var marks: AnnotationMarks
            /// How many items stand in each closet, over all the room's layouts (decision 1325).
            var closetItems: [String: ClosetHoldings] = [:]
        }

        /// The import a room's checklist was reached from, by adding or updating one of its rooms (decision 2061).
        struct ImportReturn: Equatable {
            var id: String
            var sourceName: String
            var selectedRoom: Int
            /// How many other rooms of it update a room of the house.
            var updatable: Int
        }

        /// Whether a file may be imported: no drag, repair or improvement under way, not in Compare All, and no import
        /// being read.
        var canImport: Bool {
            !isDragging && repairProposal == nil && improvementProposal == nil && mode != .compareAll
                && !isReadingImport && piecePicker == nil && pieceSheet == nil && !showsStyleGallery
                && sendState == nil && finishSheet == nil && coveringSheet == nil
                && closetAttachRequest == nil && closetSheet == nil && builtInSheet == nil
                && addRoomForm == nil && foundClosetRequest == nil && !isMovingHouse
        }

        var importLibrary: ImportLibrary { ImportLibrary(house: house) }

        /// The house's import records, newest first, read again.
        func reloadImports() {
            let listing = importLibrary.records()
            imports = listing.records
            importProblems = listing.problems
            refreshFloorGroups()
            refreshBuiltInsProblems()
        }

        /// Reads `url` (a `plan.xml`, its folder, or a capture) off the main actor into a new record and shows it. With
        /// `updating`, a house room's slug, the found room that updates it is selected, or the notice says that none does
        /// for certain (decision 2060).
        func importFile(at url: URL, updating slug: String? = nil) async {
            guard canImport else { return }
            leaveEditing()
            isReadingImport = true
            let library = importLibrary
            let date = importClock()
            let result = await Task.detached(priority: .userInitiated) {
                Result { () throws(ImportLibraryError) -> ImportRecord in try library.create(from: url, at: date) }
            }.value
            isReadingImport = false
            switch result {
            case .success(let record):
                reloadImports()
                openImport(record.id)
                if let slug, importReview?.record.id == record.id {
                    if let match = updateMatches.first(where: { $0.slug == slug }) {
                        selectFoundRoom(match.foundIndex)
                    } else {
                        notice = Notice(message: ImportText.noMatch(roomName(slug)))
                    }
                }
                await importFurnitureRead?.value
            case .failure(let error):
                notice = Notice(message: "The file could not be imported: \(error.description)")
            }
        }

        /// Shows the record `id` in the import mode, its first room selected; nothing while the Add sheet is up over
        /// another import's room.
        func openImport(_ id: String) {
            guard addRoomForm == nil else { return }
            let record: ImportRecord
            do {
                record = try importLibrary.record(id)
            } catch {
                notice = Notice(message: error.description)
                return
            }
            guard !record.rooms.isEmpty else {
                notice = Notice(message: "The import found no rooms.")
                return
            }
            leaveEditing()
            annotation = nil
            mode = .importing
            foundClosets = FoundClosets()
            importReview = foundReview(record, selecting: 0)
            refreshUpdateMatches()
            if importFurniture?.recordID != record.id { importFurniture = nil }
            startReadingImportFurniture(record)
        }

        /// Selects the found room `index` of the record shown.
        func selectFoundRoom(_ index: Int) {
            guard let review = importReview, review.record.rooms.indices.contains(index) else { return }
            importReview = foundReview(review.record, selecting: index)
            importFurniture?.isShown = false
        }

        /// Opens Add as New Room… for the found room `index`; nothing while another sheet is up, or while an import is read
        /// or a room answered, which may open another import when done.
        func openAddRoomForm(_ index: Int) {
            guard let review = importReview, !isPresentingSheet, !isReadingImport, !isAnswering else { return }
            let rooms = review.record.rooms
            guard rooms.indices.contains(index) else { return }
            addRoomForm = AddRoomForm(importID: review.record.id, index: index, found: rooms[index])
        }

        /// The fixed objects the import's plan has in the found room `index` under `ceilingHeight`, and in each room it
        /// opens into as a closet of it, read off the main actor; none for a capture.
        func foundFeatures(
            _ index: Int, ceilingHeight: Double
        ) async -> (room: FeatureReading, closets: [ClosetFeatures]) {
            guard let id = importReview?.record.id else { return (.none, []) }
            let library = importLibrary
            return await Task.detached(priority: .userInitiated) {
                (
                    library.features(of: index, in: id, ceilingHeight: ceilingHeight),
                    library.closetFeatures(of: index, in: id)
                )
            }.value
        }

        /// Adds the found room `index` to the house (`ImportLibrary.add`) and shows its checklist. `closets` are the
        /// adjoining rooms to attach, as indices into the found room's `adjoining`: the recognized ones for `nil`, none
        /// for an empty list (decision 1322); `features` the fixed objects to bring in, by their proposals' IDs (decision
        /// 1374), those of the closets among them (decision 1815). Returns why the room was not added, which the notice
        /// says too.
        @discardableResult
        func addFoundRoom(
            _ index: Int, name: String, ceilingHeight: Double, roomType: RoomType, closets: [Int]? = nil,
            features: Set<String> = []
        ) async -> String? {
            guard !refusesWhileHouseMoves() else { return StudioModel.houseMoving }
            // A rename's write to `house.json` finishes first (decision 418).
            guard let review = importReview, !isAnswering, !isRenamingHouse else { return nil }
            isAnswering = true
            defer { isAnswering = false }
            let library = importLibrary
            let id = review.record.id
            let result = await Task.detached(priority: .userInitiated) {
                Result {
                    () throws(ImportLibraryError) -> (room: HouseRoom, notAttached: [String], builtInNotes: [String]) in
                    try library.addReporting(
                        index, of: id, name: name, ceilingHeight: ceilingHeight, roomType: roomType, closets: closets,
                        features: features)
                }
            }.value
            switch result {
            case .success(let added):
                // The sheet closes even when the checklist cannot open, and an earlier refusal is over (decision 1825).
                addRoomForm = nil
                notice = nil
                reloadRooms()
                reloadImports()
                annotateRoom(added.room.slug)
                // The room was added without a closet that was checked, or without a closet's built-ins: its log says
                // so, and so does this.
                let words = added.notAttached + added.builtInNotes
                if !words.isEmpty { notice = Notice(message: words.joined(separator: " ")) }
                return nil
            case .failure(let error):
                notice = Notice(message: error.description)
                return error.description
            }
        }

        /// Adds what the Add sheet's `form` holds; refused with a notice when another import is open by then, since
        /// `form.index` would name one of its rooms. The sheet stays up until the room is added, so a refusal, which is
        /// returned for it to say, leaves what was filled in (decision 1825).
        @discardableResult
        func addFoundRoom(_ form: AddRoomForm, closets: [Int]) async -> String? {
            guard let height = form.ceiling.value else { return nil }
            guard importReview?.record.id == form.importID else {
                let words = "Another import is open now, so the room was not added."
                notice = Notice(message: words)
                return words
            }
            return await addFoundRoom(
                form.index, name: form.name, ceilingHeight: height, roomType: form.roomType, closets: closets,
                features: form.chosenFeatures(inClosets: closetRooms(closets, forFound: form.index)))
        }

        /// Marks the found room `index` skipped.
        func skipFoundRoom(_ index: Int) {
            guard let review = importReview, !refusesWhileHouseMoves() else { return }
            do {
                try importLibrary.skip(index, of: review.record.id)
                reloadImports()
                if let record = try? importLibrary.record(review.record.id) {
                    importReview = foundReview(record, selecting: index)
                }
                refreshUpdateMatches()
            } catch {
                notice = Notice(message: error.description)
            }
        }

        /// Fixes a pending found room that does not validate (decision 357) with `answer`; Add to House follows.
        func fixFoundRoom(_ index: Int, with answer: RoomAnswer) async {
            guard let review = importReview, !isAnswering, !refusesWhileHouseMoves() else { return }
            isAnswering = true
            defer { isAnswering = false }
            let library = importLibrary
            let id = review.record.id
            let result = await Task.detached(priority: .userInitiated) {
                Result { () throws(ImportLibraryError) -> FoundRoom in try library.fix(index, of: id, with: answer) }
            }.value
            switch result {
            case .success:
                notice = nil
                if let record = try? importLibrary.record(id) {
                    importReview = foundReview(record, selecting: index)
                }
                reloadImports()
                refreshUpdateMatches()
            case .failure(let error):
                notice = Notice(message: error.description)
            }
        }

        /// Shows the house room `slug`'s checklist beside its plan, with `row` selected.
        func annotateRoom(_ slug: String, row: String? = nil) {
            let room: Room
            do {
                room = try house.store(forRoom: slug).room()
            } catch {
                notice = Notice("Room '\(slug)' cannot be opened: ", unread: error)
                return
            }
            if mode != .importing {
                importEntryRoom = selectedRoom
                importReturn = nil
            } else if let review = importReview {
                importReturn = ImportReturn(
                    id: review.record.id, sourceName: review.record.sourceName, selectedRoom: review.selectedRoom,
                    updatable: updateMatches.filter {
                        $0.slug != slug && review.record.rooms[$0.foundIndex].status == .pending
                    }.count)
            }
            leaveEditing()
            importReview = nil
            addRoomForm = nil
            mode = .importing
            let recordID = importLibrary.recordAdding(slug)
            let pending = recordID.map { importLibrary.pending(forRoom: slug, in: $0) } ?? (.none, [])
            annotation = StudioModel.annotationState(
                slug: slug, recordID: recordID, room: room, proposals: pending.proposals,
                unconfirmed: pending.unconfirmed, selectedRow: nil, preview: nil,
                closetItems: closetItems(ofRoom: slug, in: room))
            if let row { selectRow(row) }
        }

        /// Back to Import: shows the import the checklist was reached from, with the room selected there then.
        func returnToImport() {
            guard let importReturn, annotation != nil, !isAnswering else { return }
            openImport(importReturn.id)
            guard importReview?.record.id == importReturn.id else { return }
            selectFoundRoom(importReturn.selectedRoom)
        }

        /// Selects the checklist's row `id`, whose editor opens; a door MagicPlan proposed a swing for is drawn with it.
        func selectRow(_ id: String?) {
            guard let state = annotation else { return }
            annotation = StudioModel.annotationState(
                slug: state.slug, recordID: state.recordID, room: state.room, proposals: state.proposals,
                unconfirmed: state.unconfirmed, selectedRow: id,
                preview: StudioModel.proposedPreview(state.room, checklist: state.checklist, row: id),
                closetItems: state.closetItems)
        }

        /// The room with the proposal of the door row `id` applied, which the door editor opens on.
        static func proposedPreview(_ room: Room, checklist: AnnotationChecklist, row id: String?) -> Room? {
            guard let id, let row = checklist.row(id), case .swing(let swing) = row.proposal,
                case .door(let openingID) = row.editor
            else { return nil }
            // A door into a closet stays a closet door.
            let kind = room.closet(behind: openingID) == nil ? Opening.Kind.door : .closetDoor
            return try? room.answering(.door(openingID: openingID, kind: kind, swing: swing))
        }

        /// Draws the room with `answer` applied, without saving: the door editor's swing before Save.
        func previewAnswer(_ answer: RoomAnswer?) {
            guard let state = annotation else { return }
            let preview = answer.flatMap { try? state.room.answering($0) }
            annotation = StudioModel.annotationState(
                slug: state.slug, recordID: state.recordID, room: state.room, proposals: state.proposals,
                unconfirmed: state.unconfirmed, selectedRow: state.selectedRow, preview: preview,
                closetItems: state.closetItems)
        }

        /// Writes `answer` to the annotated room: `Room.answering`, then `ProjectStore.replaceRoom` off the main actor,
        /// after every commit queued before it, then every open layout of the room takes the room
        /// (`roomChanged(to:slug:)`). A refusal becomes the notice; a room changed on disk is read again. After a lower
        /// ceiling, the notice names each layout of the room that now fails a hard rule it did not fail before. An
        /// answer leaves `lastDelta` alone, as a room-type change does.
        func answer(_ answer: RoomAnswer) async {
            guard let state = annotation, !isAnswering, !refusesWhileHouseMoves() else { return }
            isAnswering = true
            defer { isAnswering = false }
            let answered: Room
            do {
                answered = try state.room.answering(answer)
            } catch {
                // A closet's ceiling, from its To Measure row, in words with no path and no meters (decision 1430).
                let words =
                    if case .setCloset(let closet) = answer {
                        ClosetText.refusal(error, of: closet, in: state.room)
                    } else { error.description }
                notice = Notice(message: words)
                return
            }
            await waitForQueuedCommits()
            let slug = state.slug
            let store: ProjectStore
            do {
                store = try house.store(forRoom: slug)
            } catch {
                notice = Notice(message: error.description)
                return
            }
            let variant = activeVariant(ofRoom: slug, store: store)
            let entry = HistoryEntry(timestamp: Date(), variant: variant, roomAnswer: answer, actor: .user)
            let expected = state.room
            let lowered = if case .ceilingHeight(let height) = answer { height < expected.ceilingHeight } else { false }
            let result = await Task.detached(priority: .userInitiated) {
                () -> Result<(PreparedRoom, [String]), ProjectStoreError> in
                do throws(ProjectStoreError) {
                    let before = lowered ? StudioModel.hardFailing(store: store, room: expected) : []
                    try store.replaceRoom(with: answered, expecting: expected, recording: entry)
                    let stored = try store.room()
                    let after = lowered ? StudioModel.hardFailing(store: store, room: stored) : []
                    let prepared: PreparedRoom
                    do {
                        prepared = try PreparedRoom(stored)
                    } catch {
                        throw .invalid(file: "room.json", reason: String(describing: error))
                    }
                    return .success((prepared, after.filter { !before.contains($0) }))
                } catch {
                    return .failure(error)
                }
            }.value
            switch result {
            case .success(let (prepared, broken)):
                if let recordID = state.recordID {
                    for value in state.unconfirmed where ImportLibrary.answer(answer, settles: value, in: expected) {
                        try? importLibrary.confirm(value, forRoom: slug, in: recordID)
                    }
                }
                // The next closet takes the ID, and must not find this one's attachment (decision 1322).
                var detachFailure: String?
                if case .removeCloset(let closetID) = answer {
                    do {
                        try importLibrary.detach([closetID], fromRoom: slug)
                    } catch {
                        detachFailure = error.description
                    }
                }
                await roomChanged(to: prepared, slug: slug)
                await afterAnswerWritten?()
                // The person may have left the mode or opened another room meanwhile; then this room's checklist is
                // not brought back over theirs.
                guard mode == .importing, annotation?.slug == slug else { return }
                refreshAnnotation(slug: slug, keeping: state.selectedRow)
                notice =
                    broken.isEmpty
                    ? detachFailure.map { Notice(message: $0) }
                    : Notice(
                        message: "The lower ceiling leaves \(broken.count) layout\(broken.count == 1 ? "" : "s") "
                            + "failing: \(broken.joined(separator: ", ")).")
            case .failure(.roomChanged):
                guard mode == .importing, annotation?.slug == slug else { return }
                refreshAnnotation(slug: slug, keeping: state.selectedRow)
                notice = Notice(message: ProjectStoreError.roomChanged.description)
            case .failure(let error):
                notice = Notice(message: error.description)
            }
        }

        /// The checklist's Room type row: `setRoomType` on a session of the room when one is open, an undoable step on
        /// it; else `ProjectStore.setRoomType(_:expecting:)` with a `RoomTypeChange` line naming the active variant
        /// (decision 290).
        func setRoomType(_ roomType: RoomType, ofRoom slug: String) async {
            guard let state = annotation, state.slug == slug, !isAnswering, !refusesWhileHouseMoves() else { return }
            isAnswering = true
            defer { isAnswering = false }
            if let target = openTarget(ofRoom: slug) {
                await commit(to: target) { session throws(EditSessionError) in
                    _ = try session.setRoomType(roomType)
                    return nil
                }
            } else {
                let store: ProjectStore
                do {
                    store = try house.store(forRoom: slug)
                } catch {
                    notice = Notice(message: error.description)
                    return
                }
                let expected = state.room.roomType
                guard expected != roomType else { return }
                let variant = activeVariant(ofRoom: slug, store: store)
                let result = await Task.detached(priority: .userInitiated) {
                    () -> Result<Void, ProjectStoreError> in
                    do throws(ProjectStoreError) {
                        try store.setRoomType(roomType, expecting: expected)
                        do throws(ProjectStoreError) {
                            try store.append(
                                HistoryEntry(
                                    timestamp: Date(), variant: variant,
                                    roomType: RoomTypeChange(from: expected, to: roomType), actor: .user))
                        } catch {
                            let failure = error
                            do throws(ProjectStoreError) {
                                try store.setRoomType(expected, expecting: roomType)
                            } catch _ {
                                throw .unconfirmedSave(failure)
                            }
                            throw failure
                        }
                        return .success(())
                    } catch {
                        return .failure(error)
                    }
                }.value
                if case .failure(let error) = result { notice = Notice(message: error.description) }
                reloadRooms()
            }
            guard mode == .importing, annotation?.slug == slug else { return }
            refreshAnnotation(slug: slug, keeping: state.selectedRow)
        }

        /// Back to editing: the annotated room when one was, else the room selected before the import mode. The room
        /// already open is read again when its files changed meanwhile, on another Mac or by an update from a plan, and
        /// its layout is opened again when its session was dropped (decision 1560).
        func endImport() {
            let slug = annotation?.slug ?? importEntryRoom
            mode = .edit
            importReview = nil
            importReturn = nil
            annotation = nil
            addRoomForm = nil
            closeClosetSheet()
            importEntryRoom = nil
            if let slug, slug != selectedRoom, rooms.contains(where: { $0.id == slug }) {
                selectRoom(slug)
            } else if selectedRoom == nil, let first = rooms.first {
                selectRoom(first.id)
            } else if let selectedRoom {
                if houseChangesWait {
                    // An answer still landing is the window's own: the files are compared once it is in.
                    houseChanged(.room(slug: selectedRoom))
                } else if openRoomChangedOnDisk, !openRoomCannotBeRead() {
                    readOpenRoomAgain()
                }
                if session == nil, let activeVariant { selectVariant(activeVariant) }
            }
        }

        // MARK: Helpers

        /// Cancels what the edit mode had under way, as entering Compare All does.
        private func leaveEditing() {
            recordActiveLayout()
            closePiecePicker()
            cancelDrag()
            cancelAdding()
            dismissRepair()
            cancelImprovement()
            dismissImprovement()
            cancelFindingRoom()
        }

        /// The room and variant whose session takes a room-type step for `slug`: the active one when the room is open,
        /// else the last opened variant of it with a session.
        private func openTarget(ofRoom slug: String) -> CommitTarget? {
            if selectedRoom == slug, let activeVariant, sessions[StudioModel.key(slug, activeVariant)] != nil {
                return CommitTarget(room: slug, variant: activeVariant)
            }
            let prefix = "\(slug)/"
            guard let key = sessions.keys.sorted().first(where: { $0.hasPrefix(prefix) }) else { return nil }
            return CommitTarget(room: slug, variant: String(key.dropFirst(prefix.count)))
        }

        /// The variant an answer's history line names: the one edited when the room is open, else the manifest's.
        func activeVariant(ofRoom slug: String, store: ProjectStore) -> String {
            if selectedRoom == slug, let activeVariant { return activeVariant }
            return (try? store.manifest().activeVariant) ?? "main"
        }

        /// Reads the annotated room again from disk, keeping the row selected.
        func refreshAnnotation(slug: String, keeping row: String?) {
            guard let room = try? house.store(forRoom: slug).room() else { return }
            let recordID = annotation?.slug == slug ? annotation?.recordID : importLibrary.recordAdding(slug)
            let pending = recordID.map { importLibrary.pending(forRoom: slug, in: $0) } ?? (.none, [])
            let rowStillThere = row.flatMap { id in
                AnnotationChecklist(
                    room: room, unconfirmed: pending.unconfirmed, proposals: pending.proposals
                ).row(id) != nil ? id : nil
            }
            annotation = StudioModel.annotationState(
                slug: slug, recordID: recordID, room: room, proposals: pending.proposals,
                unconfirmed: pending.unconfirmed, selectedRow: rowStillThere, preview: nil,
                closetItems: closetItems(ofRoom: slug, in: room))
        }

        /// The variants of the room whose stored layouts fail a hard rule in `room`.
        nonisolated static func hardFailing(store: ProjectStore, room: Room) -> [String] {
            guard let manifest = try? store.manifest(), let prepared = try? PreparedRoom(room) else { return [] }
            return manifest.variants.compactMap { info in
                guard let layout = try? store.layout(variant: info.name) else { return nil }
                let report = RuleCatalog.standard.evaluate(prepared: prepared, layout: layout, mode: .hardOnly)
                return report.isValid ? nil : info.name
            }
        }

        /// The import mode's plan: the canvas's options with no clearances, since no layout is drawn.
        nonisolated static let annotationPlanOptions = PlanOptions(
            showClearances: .none, showCoordinateTicks: false, pixelsPerMeter: 65, margin: 1.7, showTitle: false,
            showLegend: false, look: .blueprint)

        /// The review of `record` with the found room `index` selected and its checked closets.
        func foundReview(_ record: ImportRecord, selecting index: Int) -> ImportReview {
            StudioModel.review(record, selecting: index, closets: shownClosets(of: index, in: record))
        }

        static func review(_ record: ImportRecord, selecting index: Int, closets: [Closet] = []) -> ImportReview {
            let found = record.rooms[index]
            var scene = PlanSceneBuilder.build(
                room: drawn(found.room, with: closets), layout: nil, report: nil, options: annotationPlanOptions)
            // `MarksLayer` draws the outlines dashed: the closets are not in the room yet.
            scene.elements.removeAll { $0.style == .closetWall }
            return ImportReview(
                record: record, selectedRoom: index, scene: scene,
                marks: AnnotationMarks(
                    room: found.room, issues: found.issues, unconfirmed: found.unconfirmed, proposals: found.proposals),
                checklist: AnnotationChecklist(
                    room: found.room, issues: found.issues, unconfirmed: found.unconfirmed, proposals: found.proposals),
                closets: closets)
        }

        /// The found room `room` with `closets` as the plan places its labels around them, each under an ID of its own.
        /// Not an answer, so its doors stay as MagicPlan has them.
        nonisolated static func drawn(_ room: Room, with closets: [Closet]) -> Room {
            var drawn = room
            for var closet in closets {
                closet.id = drawn.nextClosetID
                drawn.closets = (drawn.closets ?? []) + [closet]
            }
            return drawn
        }

        static func annotationState(
            slug: String, recordID: String?, room: Room, proposals: MagicPlanProposals,
            unconfirmed: [UnconfirmedValue], selectedRow: String?, preview: Room?,
            closetItems: [String: ClosetHoldings] = [:]
        ) -> AnnotationState {
            let drawn = preview ?? room
            return AnnotationState(
                slug: slug, recordID: recordID, room: room, proposals: proposals, unconfirmed: unconfirmed,
                checklist: AnnotationChecklist(room: room, unconfirmed: unconfirmed, proposals: proposals),
                selectedRow: selectedRow, preview: preview,
                scene: PlanSceneBuilder.build(room: drawn, layout: nil, report: nil, options: annotationPlanOptions),
                marks: AnnotationMarks(room: room, unconfirmed: unconfirmed, proposals: proposals),
                closetItems: closetItems)
        }
    }
#endif
