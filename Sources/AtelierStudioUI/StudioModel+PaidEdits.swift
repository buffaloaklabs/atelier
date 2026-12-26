#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// The photo edits paid for and not in the sheet yet (decision 1791): left by a quit, a dropped connection or an
    /// import stopped while Tripo worked, or finished and never generated from. The product's next offer downloads them
    /// for nothing, and each then stands with the edits made in this sheet, brought back by Show the Edit. Nothing here
    /// starts a task: only `editListingPhoto()` does, on the owner's priced press.
    extension StudioModel {
        /// The first edit still to download, in words, and whether it is being downloaded now.
        var listingEditToDownload: (words: String, isFetching: Bool)? {
            guard let id = openListingRowID, let prompt = listingPrompts[id], let first = prompt.unfetched.first
            else { return nil }
            if prompt.fetchingEdit != nil { return (PhotoInstructionText.fetchingEditLine, true) }
            return (PhotoInstructionText.editToDownloadLine(words: first.record.prompt ?? ""), false)
        }

        /// What came of an earlier edit that gave no picture.
        var listingFetchNote: String? { openListingRowID.flatMap { listingPrompts[$0]?.fetchNote } }

        /// Whether the edit the chosen photo and its words ask for may be one already paid for, so its button is off:
        /// the records are still being read, or hold it.
        func mayBePaidAlready(_ edit: ListingEdit, in id: UUID) -> Bool {
            guard let prompt = listingPrompts[id] else { return false }
            return prompt.isReadingEdits
                || prompt.unfetched.contains { $0.photo == edit.photo && $0.record.prompt == edit.instruction }
        }

        /// Downloads the edits on record for row `id`'s product once, when its offer is first open. Not while an edit
        /// runs in any import, whose own record it would find: the next photo chosen looks again.
        func lookForPaidEdits(in id: UUID) {
            guard let services = listingRowServices[id], services.editor != nil, services.spending != nil,
                listingPrompts[id]?.hasLookedForEdits == false, !isEditingAnyListingPhoto, !isStoppingToQuit
            else { return }
            listingPrompts[id]?.hasLookedForEdits = true
            listingPrompts[id]?.isReadingEdits = true
            runListingPrompt(id) { studio in
                await studio.readUnfetchedEdits(in: id, tellingLost: true)
                for pending in studio.listingPrompts[id]?.unfetched ?? [] {
                    guard !Task.isCancelled else { return }
                    await studio.fetchEdit(pending, in: id)
                }
            }
        }

        /// Reads which edits on record the sheet does not hold. With `tellingLost`, one whose answer was lost is said
        /// once and given up at its estimate, since it can never be found.
        func readUnfetchedEdits(in id: UUID, tellingLost: Bool) async {
            guard let job = listingJobs[id] else { return }
            var unfetched: [PendingPhotoEdit] = []
            for pending in await job.pendingEdits() {
                if pending.record.canRetry {
                    unfetched.append(pending)
                } else if tellingLost, await job.discardPending(pending.record) {
                    listingPrompts[id]?.fetchNote = PhotoInstructionText.editLostLine
                }
            }
            let held = Set(listingPrompts[id]?.edits.compactMap { $0.photo.input.edit?.requestID } ?? [])
            listingPrompts[id]?.unfetched = unfetched.filter { !held.contains($0.record.taskID) }
            listingPrompts[id]?.isReadingEdits = false
        }

        /// Download the Edit: tries the first edit still to download again, for nothing.
        func downloadListingEdit() {
            guard let id = openListingRowID, let prompt = listingPrompts[id], prompt.fetchingEdit == nil,
                let first = prompt.unfetched.first
            else { return }
            runListingPrompt(id) { await $0.fetchEdit(first, in: id) }
        }

        /// Discard: gives the first edit still to download up. It stays counted as charged.
        func discardListingEdit() {
            guard let id = openListingRowID, let job = listingJobs[id], let prompt = listingPrompts[id],
                prompt.fetchingEdit == nil, let first = prompt.unfetched.first
            else { return }
            listingPrompts[id]?.unfetched.removeFirst()
            listingPrompts[id]?.fetchNote = nil
            runListingPrompt(id) { studio in
                await job.discardPending(first.record)
                if let month = await job.refreshedMonthToDate() { studio.showMonthToDate(month, in: id) }
            }
        }

        /// Downloads one edit and keeps it with the row's others, shown when the box asks for it and nothing else is in
        /// view. One that failed stays to be tried again, unless Tripo has no picture to give.
        private func fetchEdit(_ pending: PendingPhotoEdit, in id: UUID) async {
            let task = pending.record.taskID
            // Another import of the product may be downloading it.
            guard let job = listingJobs[id], listingPrompts[id] != nil, listingPrompts[id]?.fetchingEdit == nil,
                fetchingEdits.insert(task).inserted
            else { return }
            listingPrompts[id]?.fetchingEdit = task
            listingPrompts[id]?.fetchNote = nil
            defer {
                fetchingEdits.remove(task)
                listingPrompts[id]?.fetchingEdit = nil
            }
            do throws(ListingFailure) {
                let edited = try await job.fetchEdit(pending.record)
                guard case .offer? = listingRow(id)?.phase else { return }
                // Placing it may add its original to the offer, so Generate waits as it does for the owner's photos.
                updateListingRow(id) { $0.addingOwnPhotos += 1 }
                defer { updateListingRow(id) { $0.addingOwnPhotos = max(0, $0.addingOwnPhotos - 1) } }
                let placed = try await job.placeEdit(edited, of: pending.record)
                keep(placed.photo, words: pending.record.prompt ?? "", offer: placed.offer, in: id)
            } catch {
                switch error {
                case .photoEdit(.canceled, _): break
                case .photoEdit(.ended, _), .photoEdit(.expired, _):
                    listingPrompts[id]?.unfetched.removeAll { $0.record.taskID == task }
                    listingPrompts[id]?.fetchNote = error.description
                default: listingPrompts[id]?.fetchNote = error.description
                }
            }
            if let month = await job.refreshedMonthToDate() { showMonthToDate(month, in: id) }
            if listingRow(id)?.addingOwnPhotos == 0 { listingPhotoChosen(in: id) }
        }

        /// Keeps a downloaded edit with the row's, over `offer`, whose photo chosen stays chosen.
        private func keep(_ photo: PreparedPhoto, words: String, offer latest: GenerationOffer, in id: UUID) {
            guard case .offer(let shown, let selected)? = listingRow(id)?.phase, listingPrompts[id] != nil else {
                return
            }
            let task = photo.input.edit?.requestID
            listingPrompts[id]?.unfetched.removeAll { $0.record.taskID == task }
            listingPrompts[id]?.edits.append(
                .init(edit: ListingEdit(photo: photo.source, instruction: words), photo: photo))
            guard latest.photos != shown.photos else { return }
            let chosen = selected.flatMap { shown.photos.indices.contains($0) ? shown.photos[$0] : nil }
            updateListingRow(id) {
                $0.phase = .offer(
                    latest, selected: chosen.flatMap { latest.photos.firstIndex(of: $0) } ?? latest.preselected)
            }
        }

        /// Shows the month's spend read again in row `id`'s offer, wherever the row keeps it.
        func showMonthToDate(_ spent: Money, in id: UUID) {
            updateListingRow(id) {
                $0.phase = $0.phase.withMonthToDate(spent)
                $0.readyPhase = $0.readyPhase?.withMonthToDate(spent)
                $0.offerBeforeRetry = $0.offerBeforeRetry?.withMonthToDate(spent)
                if let before = $0.offerBeforeArt {
                    $0.offerBeforeArt?.phase = before.phase.withMonthToDate(spent)
                }
            }
        }
    }
#endif
