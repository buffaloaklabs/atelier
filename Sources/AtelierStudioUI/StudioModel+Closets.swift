#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// What Attach to a Room as a Closet… asks about (decision 1323): the room, the rooms it can be a closet of and what
    /// it holds.
    struct ClosetAttachRequest: Identifiable, Equatable {
        var id: String { slug }
        var slug: String
        var name: String
        var candidates: [HouseClosetAttach.Candidate]
        var contents: HouseClosetAttach.Contents
        /// What becomes of its built-ins in each candidate's room, by that room's slug (decision 1818).
        var builtIns: [String: HouseClosetAttach.BuiltIns] = [:]
    }

    /// What Attach as a Closet to… asks before attaching a found closet whose plan has built-ins (decision 1815): which to bring in.
    struct FoundClosetRequest: Identifiable, Equatable {
        var id: String { "\(importID)/\(index)/\(slug)" }
        var importID: String
        /// The found room, by its index in the import.
        var index: Int
        var slug: String
        var parentName: String
        var features: ClosetFeatures
    }

    extension ClosetAttachRequest {
        /// What the house and its imports say now, read from disk.
        init(slug: String, name: String, house: House, imports: ImportLibrary) {
            let candidates = HouseClosetAttach.candidates(for: slug, house: house, imports: imports)
            self.init(
                slug: slug, name: name, candidates: candidates,
                contents: HouseClosetAttach.contents(of: slug, house: house),
                builtIns: Dictionary(
                    candidates.map {
                        ($0.parentSlug, HouseClosetAttach.builtIns(of: $0, house: house, imports: imports))
                    }, uniquingKeysWith: { first, _ in first }))
        }
    }

    /// A room's closets in the studio (decision 1325): attached in the import mode and from the sidebar, their ceilings
    /// and removal on the checklist. All of these are answers about the room, which no undo step holds.
    extension StudioModel {
        /// What an import's closets show, read when the import opens and after each change to it.
        struct FoundClosets: Equatable {
            /// The rooms each found room can still be attached to, by its index in the record.
            var targets: [Int: [ClosetAttachTarget]] = [:]
            /// "Closet of …" for each found room that is one already, or that adding its parent makes one.
            var marks: [Int: String] = [:]
            /// The size of each found room marked a closet, along its door's wall by across it, as its parent's line says
            /// it (decision 1434).
            var sizes: [Int: String] = [:]
            /// The found rooms that are a closet of a house room already, which are not offered as rooms to add.
            var attached: Set<Int> = []
            /// The adjoining rooms checked for a found room, as indices into its `adjoining`; the recognized closets
            /// for a room not listed.
            var checked: [Int: Set<Int>] = [:]
            /// What is said of each found room that can be a closet when the plan cannot be read for its built-ins, by
            /// its index (decision 1380); it is read again when the import changes.
            var unreadBuiltIns: [Int: String] = [:]
        }

        // MARK: The import mode

        /// The rooms the found room `index` of the import shown can be attached to as a closet.
        func attachTargets(forFound index: Int) -> [ClosetAttachTarget] {
            foundClosets.targets[index] ?? []
        }

        /// Works out what the import shown says of closets again, from what the model holds and with nothing read from
        /// disk: `refreshUpdateMatches` reads `updatableRooms` and `updateMatches` before it.
        func refreshFoundClosets() {
            guard let review = importReview, review.record.kind == .magicPlan else {
                foundClosets = FoundClosets()
                return
            }
            let record = review.record
            let roomNames = Dictionary(rooms.map { ($0.id, $0.name) }, uniquingKeysWith: { first, _ in first })
            var read = FoundClosets(
                checked: foundClosets.checked, unreadBuiltIns: foundClosets.unreadBuiltIns)
            read.marks = RoomUpdateMatcher.attachedClosets(record: record, rooms: updatableRooms)
            read.attached = Set(read.marks.keys)
            let recorded = imports.flatMap(\.rooms).flatMap { $0.attachments ?? [] }
            for index in record.rooms.indices {
                let found = record.rooms[index]
                let parents = (found.attachments ?? []).compactMap { attachment in
                    rooms.first { $0.id == attachment.slug }?.name
                }
                if read.marks[index] == nil, !parents.isEmpty {
                    read.marks[index] = ClosetText.closetOf(parents)
                    if !found.isAdded { read.attached.insert(index) }
                }
                let targets = ImportLibrary.attachTargets(
                    for: index, in: record, roomNames: roomNames, matches: updateMatches)
                func heldCloset(_ target: ClosetAttachTarget) -> Closet? {
                    updatableRooms.first { $0.slug == target.slug }?.room.closets?.first {
                        $0.sourceUID != nil && $0.sourceUID == target.proposal.closet.sourceUID
                    }
                }
                func isRecorded(_ target: ClosetAttachTarget) -> Bool {
                    (found.attachments ?? []).contains { $0.slug == target.slug }
                }
                read.targets[index] = targets.filter { target in
                    // A room is no closet of its own closet, whose door opens into it too.
                    if record.rooms[target.parentIndex].isCloset == true, found.isCloset != true { return false }
                    // A closet in its room but in no record stays offered: attaching again records it.
                    guard let slug = target.slug else { return record.rooms[target.parentIndex].canAdd }
                    guard let held = heldCloset(target) else { return !isRecorded(target) }
                    return !recorded.contains { $0.slug == slug && $0.closetID == held.id }
                }
                let recognizing = targets.filter(\.proposal.recognized).map(\.parentName)
                if read.marks[index] == nil, !found.isAdded, !recognizing.isEmpty {
                    read.marks[index] = ClosetText.closetOf(recognizing)
                }
                // The first parent, in the import's order, that has it already; else that would be added with it; else
                // whose door opens into it.
                if read.marks[index] != nil,
                    let parent = targets.first(where: { heldCloset($0) != nil || isRecorded($0) })
                        ?? targets.first(where: \.proposal.recognized) ?? targets.first
                {
                    read.sizes[index] = ClosetText.size(
                        parent.proposal.closet, in: record.rooms[parent.parentIndex].room)
                }
            }
            foundClosets = read
            // The plan may be there by now.
            if !read.unreadBuiltIns.isEmpty { startReadingClosetBuiltIns(record) }
        }

        /// Reads whether the plan of `record` says what is built into its closets, after any read already started, which
        /// `importFurnitureRead` is.
        private func startReadingClosetBuiltIns(_ record: ImportRecord) {
            let previous = importFurnitureRead
            importFurnitureRead = Task { [weak self] in
                await previous?.value
                await self?.readClosetBuiltIns(record)
            }
        }

        /// Reads, off the main actor, whether the plan of `record` says what is built into its rooms that can be
        /// closets.
        func readClosetBuiltIns(_ record: ImportRecord) async {
            guard record.kind == .magicPlan else { return }
            let library = importLibrary
            let indices = Set(record.rooms.flatMap { ($0.adjoining ?? []).map(\.foundIndex) }).sorted()
            let unread = await Task.detached(priority: .userInitiated) {
                library.unreadBuiltIns(in: record, at: indices)
            }.value
            guard importReview?.record.id == record.id else { return }
            foundClosets.unreadBuiltIns = unread
        }

        /// The found rooms at `positions` of the found room `index`'s `adjoining`.
        func closetRooms(_ positions: [Int], forFound index: Int) -> Set<Int> {
            guard let record = importReview?.record, record.rooms.indices.contains(index) else { return [] }
            let adjoining = record.rooms[index].adjoining ?? []
            return Set(positions.filter(adjoining.indices.contains).map { adjoining[$0].foundIndex })
        }

        /// The adjoining rooms checked for the found room `index`, as indices into its `adjoining`, in order: the
        /// closets Add as New Room… attaches and the canvas draws.
        func checkedClosets(forFound index: Int) -> [Int] {
            guard let record = importReview?.record, record.rooms.indices.contains(index) else { return [] }
            return StudioModel.checkedClosets(record.rooms[index], chosen: foundClosets.checked[index])
        }

        static func checkedClosets(_ found: FoundRoom, chosen: Set<Int>?) -> [Int] {
            let adjoining = found.adjoining ?? []
            return adjoining.indices.filter { chosen?.contains($0) ?? adjoining[$0].recognized }
        }

        /// Checks or unchecks the adjoining room `position` of the found room `index`.
        func setCloset(_ position: Int, checked: Bool, forFound index: Int) {
            guard let review = importReview, review.record.rooms.indices.contains(index),
                (review.record.rooms[index].adjoining ?? []).indices.contains(position)
            else { return }
            var chosen = Set(checkedClosets(forFound: index))
            if checked { chosen.insert(position) } else { chosen.remove(position) }
            foundClosets.checked[index] = chosen
            if index == review.selectedRoom {
                importReview = StudioModel.review(
                    review.record, selecting: index, closets: shownClosets(of: index, in: review.record))
            }
        }

        /// The closets the import's canvas draws for the found room `index`: those checked, until the room is added.
        func shownClosets(of index: Int, in record: ImportRecord) -> [Closet] {
            guard record.rooms.indices.contains(index), !record.rooms[index].isAdded else { return [] }
            let found = record.rooms[index]
            return StudioModel.checkedClosets(found, chosen: foundClosets.checked[index]).compactMap {
                found.adjoining?[$0].closet
            }
        }

        /// Whether adding the found room `index` with its checked closets leaves it no way in, a warning in the sheet.
        func leavesNoWayIn(_ index: Int) -> Bool {
            guard let record = importReview?.record, record.rooms.indices.contains(index) else { return false }
            return (try? ImportLibrary.leavesNoWayIn(record.rooms[index], closets: checkedClosets(forFound: index)))
                ?? false
        }

        /// Checks, on the pending parent of `target`, the closet it proposes, and selects the parent, whose Add sheet
        /// the view then opens.
        func checkCloset(of target: ClosetAttachTarget) {
            guard let review = importReview, review.record.rooms.indices.contains(target.parentIndex),
                let position = review.record.rooms[target.parentIndex].adjoining?.firstIndex(where: {
                    $0.foundIndex == target.proposal.foundIndex
                })
            else { return }
            selectFoundRoom(target.parentIndex)
            setCloset(position, checked: true, forFound: target.parentIndex)
        }

        /// What heads the rooms in Attach as a Closet to…: that a closet's built-ins cannot be read (decision 1380).
        /// Nothing over a room MagicPlan does not call a closet, whose owner may be there for something else.
        func attachMenuHeading(forFound index: Int) -> String? {
            guard attachTargets(forFound: index).contains(where: \.proposal.recognized) else { return nil }
            return foundClosets.unreadBuiltIns[index]
        }

        /// Attach as a Closet to…: asks which of the built-ins in the found room `index`'s plan to bring into the house room `slug`
        /// with it, or attaches it at once when the plan has none there.
        func requestAttach(_ index: Int, to target: ClosetAttachTarget) async {
            guard let slug = target.slug else { return }
            await requestAttach(index, toRoom: slug)
        }

        /// The same, of a house room by its slug.
        func requestAttach(_ index: Int, toRoom slug: String) async {
            guard let review = importReview, !isPresentingSheet, !isWritingHouse else { return }
            let library = importLibrary
            let id = review.record.id
            let features = await Task.detached(priority: .userInitiated) {
                library.closetFeatures(of: index, in: id, attachingTo: slug)
            }.value
            guard importReview?.record.id == id, !isPresentingSheet else { return }
            guard let features else { return await attachFoundRoom(index, toRoom: slug) }
            foundClosetRequest = FoundClosetRequest(
                importID: id, index: index, slug: slug, parentName: rooms.first { $0.id == slug }?.name ?? slug,
                features: features)
        }

        /// Attaches what `request`'s sheet asked about with the built-ins `features`; nothing when another import is open
        /// by then.
        func attachFoundRoom(_ request: FoundClosetRequest, features: Set<String>) async {
            foundClosetRequest = nil
            guard importReview?.record.id == request.importID else {
                notice = Notice(message: "Another import is open now, so the closet was not attached.")
                return
            }
            await attachFoundRoom(request.index, toRoom: request.slug, features: features)
        }

        /// Attaches the found room `index` of the import shown to the house room `slug` (`ImportLibrary.attach`) with the
        /// built-ins `features` names, then shows that room's checklist, with the closet's ceiling to measure. A refusal
        /// becomes the notice.
        func attachFoundRoom(_ index: Int, toRoom slug: String, features: Set<String> = []) async {
            guard let review = importReview, !isWritingHouse else { return }
            isAnswering = true
            defer { isAnswering = false }
            await waitForQueuedCommits()
            let library = importLibrary
            let house = house
            let id = review.record.id
            let result = await Task.detached(priority: .userInitiated) {
                () -> Result<(parent: PreparedRoom?, note: String?), ImportLibraryError> in
                Result { () throws(ImportLibraryError) -> (parent: PreparedRoom?, note: String?) in
                    let note = try library.attachReporting(index, of: id, toRoom: slug, features: features).note
                    return (StudioModel.prepared(slug, in: house), note)
                }
            }.value
            switch result {
            case .success(let attached):
                notice = attached.note.map { Notice(message: $0) }
                if let parent = attached.parent { await roomChanged(to: parent, slug: slug) } else { reloadRooms() }
                reloadImports()
                // The person may have left the import, or opened another, meanwhile.
                guard mode == .importing, importReview?.record.id == id else { return }
                annotateRoom(slug)
            case .failure(let error):
                // The room may hold the closet though its record could not be saved.
                if let parent = StudioModel.prepared(slug, in: house) { await roomChanged(to: parent, slug: slug) }
                reloadImports()
                refreshUpdateMatches()
                notice = Notice(message: error.description)
            }
        }

        // MARK: The checklist

        /// Removes the closet `closetID` of the annotated room `slug` (a `removeCloset` answer), unless any layout has
        /// an item in it, which the notice then says. Not undoable, as no answer about a room is.
        func removeCloset(_ closetID: String, ofRoom slug: String) async {
            guard let state = annotation, state.slug == slug, let closet = state.room.closet(closetID) else { return }
            await waitForQueuedCommits()
            let held = closetItems(ofRoom: slug, in: state.room)[closetID] ?? 0
            guard held == 0 else {
                if annotation?.slug == slug { refreshAnnotation(slug: slug, keeping: annotation?.selectedRow) }
                notice = Notice(message: ClosetText.holdsItems(closet, held))
                return
            }
            guard annotation?.slug == slug else { return }
            await answer(.removeCloset(closetID: closetID))
        }

        /// Sets the ceiling of the closet `closetID` of the annotated room `slug`, which settles it; the ceiling it has
        /// already is confirmed as measured.
        func setClosetCeiling(_ closetID: String, to height: Double, ofRoom slug: String) async {
            guard let state = annotation, state.slug == slug, var closet = state.room.closet(closetID) else { return }
            guard abs(closet.ceilingHeight - height) > 1e-9 else {
                confirmClosetCeiling(closetID, ofRoom: slug)
                return
            }
            closet.ceilingHeight = height
            await answer(.setCloset(closet.withoutFixedFeatures))
        }

        /// Marks the ceiling of the closet `closetID` of the room `slug` measured as it is.
        func confirmClosetCeiling(_ closetID: String, ofRoom slug: String) {
            guard !isAnswering, !refusesWhileHouseMoves() else { return }
            do {
                try importLibrary.confirm(.closetCeiling(closetID: closetID), forRoom: slug)
                notice = nil
            } catch {
                notice = Notice(message: error.description)
            }
            reloadImports()
            if annotation?.slug == slug { refreshAnnotation(slug: slug, keeping: annotation?.selectedRow) }
        }

        /// How many items stand in each closet of `room`, over all the layouts of the house room `slug`.
        func closetItems(ofRoom slug: String, in room: Room) -> [String: Int] {
            guard room.closets?.isEmpty == false, let store = try? house.store(forRoom: slug) else { return [:] }
            return RoomUpdater.closetItems(store, in: room)
        }

        // MARK: A room already in the house (decision 1323)

        /// Asks what to attach the room `slug` to: the sheet lists the rooms it opens into, or the notice says why it
        /// cannot be attached now. Offered for a MagicPlan room, whose plan says which rooms adjoin it; the plan, the
        /// records and the room's layouts are read off the main actor, and nothing opens when the window got busy
        /// meanwhile.
        func requestClosetAttach(_ slug: String) async {
            guard canDeleteRoom(slug), let entry = rooms.first(where: { $0.id == slug }), entry.isMagicPlan else {
                return
            }
            if let refusal = closetAttachRefusal(slug, removing: false) {
                notice = Notice(message: refusal)
                return
            }
            let house = house
            let library = importLibrary
            let name = entry.name
            let request = await Task.detached(priority: .userInitiated) {
                ClosetAttachRequest(slug: slug, name: name, house: house, imports: library)
            }.value
            guard canDeleteRoom(slug) else { return }
            if let refusal = closetAttachRefusal(slug, removing: false) {
                notice = Notice(message: refusal)
                return
            }
            closetAttachRequest = request
        }

        /// Attaches `request`'s room to `candidate`'s as a closet and, with `removingRoom`, moves the room to the Trash
        /// (`HouseClosetAttach.attach`); then selects the parent. A refusal, or what failed after the closet was
        /// attached, becomes the notice. `features` are the built-ins of its plan to bring in besides the room's own.
        ///
        /// The sheet may have been up for a while: a run, or another Mac, may have written since. The room and its
        /// candidates are read again first, and when `candidate` is no longer one as the sheet showed it, what becomes of
        /// the built-ins has changed, or a room to remove holds something else, nothing is written and the notice says so (decision 1325).
        func attachRoomAsCloset(
            _ request: ClosetAttachRequest, to candidate: HouseClosetAttach.Candidate, removingRoom: Bool,
            features: Set<String> = []
        ) async {
            closetAttachRequest = nil
            guard canDeleteRoom(request.slug) else {
                let isListed = rooms.contains { $0.id == request.slug }
                notice = Notice(
                    message: isListed
                        ? closetAttachRefusal(request.slug, removing: removingRoom)
                            ?? ClosetText.attachIsBlocked(request.name) : ClosetText.attachRoomIsGone(request.name))
                return
            }
            await waitForQueuedCommits()
            if let refusal = closetAttachRefusal(request.slug, removing: removingRoom) {
                notice = Notice(message: refusal)
                return
            }
            if removingRoom && roomTrash == nil {
                notice = Notice(message: StudioModel.noTrashMessage)
                return
            }
            let trash = roomTrash ?? NoTrash()
            isDeletingRoom = true
            defer { isDeletingRoom = false }
            cancelDrag()
            let house = house
            let library = importLibrary
            let parentSlug = candidate.parentSlug
            typealias Attached = (outcome: HouseClosetAttach.Outcome, parent: PreparedRoom?)
            // `nil` when the room is not as the sheet showed it, and nothing was written.
            let result = await Task.detached(priority: .userInitiated) { () -> Result<Attached?, ImportLibraryError> in
                Result { () throws(ImportLibraryError) -> Attached? in
                    let now = ClosetAttachRequest(
                        slug: request.slug, name: request.name, house: house, imports: library)
                    guard now.candidates.contains(candidate), !removingRoom || now.contents == request.contents,
                        now.builtIns[parentSlug] == request.builtIns[parentSlug]
                    else { return nil }
                    let outcome = try HouseClosetAttach.attach(
                        request.slug, to: candidate, removingRoom: removingRoom, features: features, house: house,
                        imports: library, trash: trash)
                    return (outcome, StudioModel.prepared(parentSlug, in: house))
                }
            }.value
            switch result {
            case .failure(let error):
                reloadRooms()
                notice = Notice(message: error.description)
            case .success(nil):
                reloadRooms()
                notice = Notice(message: ClosetText.attachIsStale(request.name))
            case .success(let (outcome, parent)?):
                if let parent { await roomChanged(to: parent, slug: parentSlug) }
                if outcome.removed { forgetRoom(request.slug) }
                reloadRooms()
                reloadImports()
                if selectedRoom != parentSlug { selectRoom(parentSlug) }
                if outcome.removed {
                    reloadPieces()
                    await forgetProductChoices(room: request.slug)
                }
                let words = outcome.warnings + [outcome.builtInsLeft].compactMap(\.self)
                if !words.isEmpty { notice = Notice(message: words.joined(separator: " ")) }
            }
        }

        /// Why the room `slug` cannot be attached now, or `nil`: with `removing`, a run writing to it; an edit still
        /// being saved, or another write to the house under way.
        private func closetAttachRefusal(_ slug: String, removing: Bool) -> String? {
            let name = rooms.first { $0.id == slug }?.name ?? slug
            if removing, let run = designRun, run.roomSlug == slug, !run.isFinished {
                let kind = run.kind == .design ? "A designer run" : "A critique"
                return "\(kind) is writing to “\(name)”. Stop it or let it finish, then attach the room."
            }
            if queuedCommitCount > 0 || !pendingReleases.isEmpty {
                return "An edit is still being saved. Attach “\(name)” again in a moment."
            }
            return isWritingHouse ? "The house is being written. Attach “\(name)” again in a moment." : nil
        }

        /// The house room `slug` as its file now is, ready for its sessions to take; `nil` when it cannot be read.
        nonisolated private static func prepared(_ slug: String, in house: House) -> PreparedRoom? {
            guard let room = try? house.store(forRoom: slug).room() else { return nil }
            return try? PreparedRoom(room)
        }

        /// Refuses, where the app set no Trash: an attach that keeps the room asks for nothing to be moved there.
        private struct NoTrash: Trashing {
            func trash(_ url: URL) throws -> URL? {
                throw CocoaError(.featureUnsupported)
            }
        }
    }
#endif
