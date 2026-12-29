#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// The instructions with a generation's photo (decision 1335): each photo's own words, filled in for a photo that
    /// needs them, the photo prepared from them before the price is offered, the parts the owner clicks, and the paid
    /// edit (decision 1339). All of it is `ListingJob`'s work (decisions 1334 and 1337); this keeps the words, drops a
    /// preparation that comes too late, and keeps an edit that does.
    extension StudioModel {
        /// What Prepare Photo has made of the chosen photo.
        enum PhotoPreparationState: Equatable {
            case idle
            case preparing
            /// The paid edit running (decision 1339).
            case editing
            case ready(PreparedPhoto)
            case failed(String)
        }

        /// The offer's last button: Generate at its price, or Prepare Photo while the box holds words not yet carried
        /// out.
        enum ListingOfferButton: Equatable {
            case generate(Money)
            case prepare
            /// Preparing now, the prepared image not seen yet, or no offer: nothing to press.
            case preparing
        }

        /// One row's words, by the photo's file, so choosing another photo or adding one loses nothing.
        struct ListingPrompt {
            var texts: [URL: String] = [:]
            /// The photos whose words are the owner's: typed, cleared or prepared. No suggestion replaces them.
            var settled: Set<URL> = []
            var preparation: ListingPreparation?
            /// The paid edit under way or waiting its turn, one at a time in a row.
            var edit: ListingEdit?
            /// The price the owner pressed for that edit; kept while it waits in line, `nil` once it starts.
            var waitingEditPrice: Money?
            /// The edits paid for, oldest first, each kept with its own photo and words.
            var edits: [PaidListingEdit] = []
            /// Why an edit that was not in view failed, by its photo and words, which alone show it.
            var editFailures: [ListingEdit: String] = [:]
            /// The last cut-out made from each photo and its words, which Use the Cut-Out shows again.
            var cutOuts: [ListingEdit: PreparedPhoto] = [:]
            /// The photos an edit was asked of that hold something to cut out.
            var cuttable: Set<URL> = []
            /// An edit has just ended or been canceled in line: its button stays off for `listingSeenDelay`, so a
            /// doubled press pays once, and a doubled Cancel the Edit nothing.
            var editRests = false
            /// Use the Original was just pressed: Generate stays off for `listingSeenDelay`, since it can come up under
            /// the pointer as the sheet shrinks.
            var generateRests = false
            /// The edits paid for earlier and not downloaded yet, oldest first (decision 1791).
            var unfetched: [PendingPhotoEdit] = []
            /// The task of the one being downloaded.
            var fetchingEdit: String?
            /// What came of an earlier edit that gave no picture.
            var fetchNote: String?
            /// Whether the edits on record were looked for, once a row, and whether they are being read now.
            var hasLookedForEdits = false
            var isReadingEdits = false
        }

        /// What one paid edit is made from: the photo and the words, cleaned.
        struct ListingEdit: Hashable {
            var photo: URL
            var instruction: String
        }

        /// An edit paid for, and the image it gave.
        struct PaidListingEdit: Equatable {
            var edit: ListingEdit
            var photo: PreparedPhoto
        }

        /// A preparation of one photo from the words in its box; changing either drops it.
        struct ListingPreparation {
            /// Tells its answer from an earlier one's.
            var serial: Int
            var photo: URL
            var state: PhotoPreparationState
            /// The last image made, which stays in view while a click prepares again or an edit runs.
            var prepared: PreparedPhoto?
            /// The image an edit took the place of, shown again when the edit's cannot be drawn.
            var beforeEdit: PreparedPhoto?
            /// The prepared file the owner has seen: drawn, and in view for `listingSeenDelay`.
            var seen: URL?
            /// The parts asked for, ahead of the image while a click prepares again.
            var kept: Set<Int> = []
            /// Why the last click or edit changed nothing, a sentence.
            var problem: String?
        }

        /// One row's tasks under way.
        struct ListingPromptWork {
            /// The chosen photo's filling-in, which choosing another photo cancels while it waits.
            var filling: Task<Void, Never>?
            /// The suggestion call being made, one at a time in a row; never canceled, since it is already counted.
            var call: Task<PhotoReading?, Never>?
            /// The paid edit under way, which Stop Importing and the quit cancel and wait for.
            var edit: Task<Void, Never>?
            /// The tasks under way, each removed as it ends, for tests and screenshots to wait for.
            var tasks: [Int: Task<Void, Never>] = [:]
        }

        /// How long a photo stays chosen before a model is asked about it: 0.6 s, so passing over photos asks nothing.
        nonisolated static let suggestionDelay: Duration = .milliseconds(600)

        /// How long a prepared image is in view before Generate can send it: 1 s, twice the usual double-click time, so
        /// the second click of a double click on Prepare Photo never lands on Generate.
        nonisolated static let preparedPhotoPause: Duration = .seconds(1)

        // MARK: Reading

        /// Whether the open import's offer shows the box: only where the photo's parts can be found.
        var showsListingInstructions: Bool {
            guard let sheet = listingSheet, case .offer = sheet.phase else { return false }
            return listingRowServices[sheet.id]?.subjects != nil
        }

        /// The words in the box for row `id`'s chosen photo; empty with none chosen.
        func listingInstruction(for id: UUID) -> String {
            chosenListingPhoto(in: id).flatMap { listingPrompts[id]?.texts[$0.photo] } ?? ""
        }

        /// What Prepare Photo has made of the open import's chosen photo.
        var listingPreparation: PhotoPreparationState { currentListingPreparation?.state ?? .idle }

        /// The open import's preparation, with the image in view; `nil` when there is none for the chosen photo.
        var currentListingPreparation: ListingPreparation? {
            openListingRowID.flatMap { preparation(in: $0) }
        }

        /// The open import's last button.
        var listingOfferButton: ListingOfferButton {
            listingSheet.map { listingOfferButton(for: $0) } ?? .preparing
        }

        func listingOfferButton(for row: ListingRow) -> ListingOfferButton {
            guard case .offer(let offer, _) = row.phase else { return .preparing }
            if listingPrompts[row.id]?.generateRests == true { return .preparing }
            let generate = ListingOfferButton.generate(offer.estimate)
            guard listingRowServices[row.id]?.subjects != nil,
                !PhotoInstructionText.cleaned(listingInstruction(for: row.id)).isEmpty
            else { return generate }
            let preparation = preparation(in: row.id)
            // Nothing else is prepared while an edit runs.
            let isEditing = listingPrompts[row.id]?.edit != nil
            switch preparation?.state {
            // An image the owner has not seen is never sent.
            case .ready(let prepared): return preparation?.seen == prepared.file ? generate : .preparing
            case .preparing, .editing: return .preparing
            case .idle, .failed, nil: return isEditing ? .preparing : .prepare
            }
        }

        /// Whether Return presses `row`'s last button. It does not press Generate for a prepared photo: that button
        /// takes Prepare Photo's place, so a held or doubled Return would pay.
        func listingOfferTakesReturn(for row: ListingRow) -> Bool {
            if case .generate = listingOfferButton(for: row) { return preparedListingPhoto(in: row.id) == nil }
            return true
        }

        /// The image Generate sends in place of row `id`'s chosen photo, once it is ready.
        func preparedListingPhoto(in id: UUID) -> PreparedPhoto? {
            guard case .ready(let prepared)? = preparation(in: id)?.state else { return nil }
            return prepared
        }

        /// The photo chosen in row `id`'s offer, and its place in it.
        private func chosenListingPhoto(in id: UUID) -> (photo: URL, index: Int)? {
            guard case .offer(let offer, let selected?)? = listingRow(id)?.phase,
                offer.photos.indices.contains(selected)
            else { return nil }
            return (offer.photos[selected], selected)
        }

        private func preparation(in id: UUID) -> ListingPreparation? {
            guard let preparation = listingPrompts[id]?.preparation,
                preparation.photo == chosenListingPhoto(in: id)?.photo
            else { return nil }
            return preparation
        }

        /// The model that reads instructions in row `id`; `nil` when Settings says Off or none can.
        private func instructionModel(in id: UUID) -> String? {
            photoInstructionSetting.chosenModel(among: listingRowServices[id]?.instructor?.modelNames ?? [])
        }

        // MARK: The words

        /// The owner's words for the open import's chosen photo, at most `GenerationInput.maximumInstructionLength`
        /// characters. A preparation from other words is dropped; the same words again change nothing.
        func setListingInstruction(_ text: String) {
            guard let id = openListingRowID, let chosen = chosenListingPhoto(in: id) else { return }
            let words = String(text.prefix(GenerationInput.maximumInstructionLength))
            guard words != listingInstruction(for: id) else { return }
            listingPrompts[id, default: ListingPrompt()].texts[chosen.photo] = words
            listingPrompts[id]?.settled.insert(chosen.photo)
            listingPrompts[id]?.preparation = nil
            showPaidEdit(in: id)
        }

        /// Use the Original: the box emptied and the preparation dropped, so Generate sends the photo as it is. An edit
        /// of it that only waits its turn is not sent.
        func useOriginalListingPhoto() {
            guard let id = openListingRowID, let chosen = chosenListingPhoto(in: id) else { return }
            if listingPrompts[id]?.edit == wantedEdit(in: id) { withdrawWaitingEdit(in: id) }
            listingPrompts[id, default: ListingPrompt()].texts[chosen.photo] = ""
            listingPrompts[id]?.settled.insert(chosen.photo)
            listingPrompts[id]?.preparation = nil
            rest(\.generateRests, in: id)
        }

        /// Keeps a button that pays off for `listingSeenDelay`, so the second click of a double click never presses it.
        private func rest(_ button: WritableKeyPath<ListingPrompt, Bool> & Sendable, in id: UUID) {
            listingPrompts[id]?[keyPath: button] = true
            runListingPrompt(id) { studio in
                try? await Task.sleep(for: studio.listingSeenDelay)
                studio.listingPrompts[id]?[keyPath: button] = false
            }
        }

        /// Called when a photo becomes the open import's chosen one, by a click, an addition or the sheet opening: a
        /// preparation of another photo is dropped, and the box filled when the photo needs instructions.
        func listingPhotoChosen(in id: UUID) {
            guard openListingRowID == id, listingRowServices[id]?.subjects != nil,
                let chosen = chosenListingPhoto(in: id)
            else { return }
            if listingPrompts[id] == nil { listingPrompts[id] = ListingPrompt() }
            if let preparation = listingPrompts[id]?.preparation, preparation.photo != chosen.photo {
                listingPrompts[id]?.preparation = nil
            }
            showPaidEdit(in: id)
            lookForPaidEdits(in: id)
            listingPromptWork[id]?.filling?.cancel()
            guard mayFill(chosen.photo, in: id) else { return }
            let photo = chosen.photo
            let filling = runListingPrompt(id) { await $0.fillInstruction(for: photo, in: id) }
            listingPromptWork[id]?.filling = filling
        }

        /// Whether `photo` is still the open import's chosen one, with no words of the owner's and no addition of
        /// photos under way, which would move its place in the offer.
        private func mayFill(_ photo: URL, in id: UUID) -> Bool {
            openListingRowID == id && listingRow(id)?.addingOwnPhotos == 0
                && chosenListingPhoto(in: id)?.photo == photo && listingPrompts[id]?.settled.contains(photo) == false
        }

        /// Fills the box for `photo`: the template at once, then, once the photo has stayed chosen for the delay, a
        /// model's words, which replace the template only while the owner has not typed.
        private func fillInstruction(for photo: URL, in id: UUID) async {
            guard let job = listingJobs[id], let index = chosenListingPhoto(in: id)?.index else { return }
            if listingPrompts[id]?.texts[photo] == nil {
                guard let template = await job.templateInstruction(forPhoto: index),
                    listingPrompts[id]?.settled.contains(photo) == false
                else { return }
                listingPrompts[id]?.texts[photo] = template
            }
            guard instructionModel(in: id) != nil else { return }
            try? await Task.sleep(for: listingSuggestionDelay)
            // One call at a time in a row: the call clears itself before its value is given, so this ends.
            while let running = listingPromptWork[id]?.call { _ = await running.value }
            guard !Task.isCancelled, !isStoppingToQuit, mayFill(photo, in: id), let model = instructionModel(in: id),
                let index = chosenListingPhoto(in: id)?.index
            else { return }
            let asked = listingPrompts[id]?.texts[photo]
            let call = Task { [weak self] in
                let reading = await job.suggestedInstruction(forPhoto: index, modelName: model)
                self?.listingPromptWork[id]?.call = nil
                return reading
            }
            listingPromptWork[id]?.call = call
            guard let reading = await call.value, listingPrompts[id]?.settled.contains(photo) == false,
                listingPrompts[id]?.texts[photo] == asked
            else { return }
            let words = PhotoInstructionText.cleaned(reading.instruction)
            if !words.isEmpty { listingPrompts[id]?.texts[photo] = words }
        }

        // MARK: Preparing

        /// Prepare Photo: carries the box's words out on the open import's chosen photo. Free, and before any consent.
        func prepareListingPhoto() {
            guard let id = openListingRowID, case .prepare = listingOfferButton else { return }
            startPreparing(in: id, keeping: nil, from: nil)
        }

        /// A click on the marked original, in shares of its width and height: the part there is kept or dropped.
        func toggleListingPart(atX x: Double, y: Double) {
            guard let number = currentListingPreparation?.prepared?.subjects?.number(at: x, y) else { return }
            toggleListingPart(number)
        }

        /// Keeps or drops part `number` and prepares again, with no model call. The last part kept is never dropped:
        /// there would be nothing to send.
        func toggleListingPart(_ number: Int) {
            guard let id = openListingRowID, let current = preparation(in: id), let prepared = current.prepared,
                prepared.subjects?.numbers.contains(number) == true
            else { return }
            let kept = current.kept.symmetricDifference([number])
            guard !kept.isEmpty else { return }
            startPreparing(in: id, keeping: kept, from: prepared)
        }

        /// Prepares row `id`'s chosen photo, the parts `keeping` when the owner clicked them; `earlier` is the image
        /// that stays in view meanwhile, and again when the parts asked for cannot be prepared.
        private func startPreparing(in id: UUID, keeping: Set<Int>?, from earlier: PreparedPhoto?) {
            guard !isStoppingToQuit, let job = listingJobs[id], listingRow(id)?.addingOwnPhotos == 0,
                listingPrompts[id]?.edit == nil,
                let chosen = chosenListingPhoto(in: id)
            else { return }
            let words = listingInstruction(for: id)
            let model = instructionModel(in: id)
            let seen = earlier == nil ? nil : preparation(in: id)?.seen
            listingPreparationSerial += 1
            let serial = listingPreparationSerial
            // Preparing takes the words as the owner's, so a suggestion still on its way does not change them.
            listingPrompts[id, default: ListingPrompt()].settled.insert(chosen.photo)
            listingPrompts[id]?.preparation = ListingPreparation(
                serial: serial, photo: chosen.photo, state: .preparing, prepared: earlier, seen: seen,
                kept: keeping ?? [])
            runListingPrompt(id) { studio in
                let result: Result<PreparedPhoto, PhotoPreparationError>
                do throws(PhotoPreparationError) {
                    result = .success(
                        try await job.prepare(
                            photo: chosen.index, instruction: words, keeping: keeping, modelName: model))
                } catch {
                    result = .failure(error)
                }
                studio.finishPreparing(in: id, serial: serial, result)
            }
        }

        /// Shows a preparation's result, unless the words, the photo or the parts changed since it was asked for.
        private func finishPreparing(
            in id: UUID, serial: Int, _ result: Result<PreparedPhoto, PhotoPreparationError>
        ) {
            guard var preparation = preparation(in: id), preparation.serial == serial else { return }
            switch result {
            case .success(let prepared):
                guard prepared.source == preparation.photo else {
                    listingPrompts[id]?.preparation = nil
                    return
                }
                preparation.state = .ready(prepared)
                preparation.prepared = prepared
                preparation.kept = prepared.kept
                // The words the box still holds: changing them would have dropped this preparation.
                if let wanted = wantedEdit(in: id) { listingPrompts[id]?.cutOuts[wanted] = prepared }
            case .failure(let error):
                if let earlier = preparation.prepared {
                    preparation.state = .ready(earlier)
                    preparation.kept = earlier.kept
                    preparation.problem = error.description
                } else {
                    preparation.state = .failed(error.description)
                }
            }
            listingPrompts[id]?.preparation = preparation
        }

        /// The sheet has drawn the prepared image `file`: once it has been in view for the pause, Generate can send it.
        /// A drawing of any other image counts for nothing, and neither does one of the same image shown before, since
        /// each showing is drawn again.
        func listingPreparedPhotoShown(_ file: URL) {
            guard let id = openListingRowID, let current = preparation(in: id), current.prepared?.file == file,
                current.seen != file
            else { return }
            let serial = current.serial
            runListingPrompt(id) { studio in
                try? await Task.sleep(for: studio.listingSeenDelay)
                guard !Task.isCancelled, studio.openListingRowID == id, let shown = studio.preparation(in: id),
                    shown.serial == serial, shown.prepared?.file == file
                else { return }
                studio.listingPrompts[id]?.preparation?.seen = file
            }
        }

        /// The sheet could not draw the prepared image `file`: the preparation failed, and nothing is sent. While a
        /// click prepares again or an edit runs, the image is only forgotten, so it cannot come back blank when that
        /// fails. An edit's image gives way to the one before it.
        func listingPreparedPhotoUnreadable(_ file: URL) {
            guard let id = openListingRowID, let current = preparation(in: id), let prepared = current.prepared,
                prepared.file == file
            else { return }
            if case .ready = current.state, prepared.input.method == .edit {
                forgetUndrawableEdit(in: id, current)
                return
            }
            listingPrompts[id]?.preparation?.prepared = nil
            if let wanted = wantedEdit(in: id), listingPrompts[id]?.cutOuts[wanted]?.file == file {
                listingPrompts[id]?.cutOuts[wanted] = nil
            }
            if case .ready = current.state {
                listingPrompts[id]?.preparation?.state = .failed(PhotoPreparationError.unreadable.description)
            }
        }

        // MARK: The paid edit (decision 1339)

        /// What one edit costs, on its button; `nil`, which hides the button, when no editor is available.
        var listingEditEstimate: Money? {
            guard showsListingInstructions, let id = openListingRowID, let services = listingRowServices[id],
                services.spending != nil
            else { return nil }
            return services.editor?.estimate()
        }

        /// Whether the edit's button can be pressed: the box holds words, nothing is being prepared or edited, the
        /// image in view has been seen, an edit has not only just ended, and the same edit is not paid for and still to be
        /// downloaded (decision 1791).
        var canEditListingPhoto: Bool {
            guard listingEditEstimate != nil, let id = openListingRowID, let wanted = wantedEdit(in: id),
                !mayBePaidAlready(wanted, in: id),
                listingRow(id)?.addingOwnPhotos == 0, let prompt = listingPrompts[id], prompt.edit == nil,
                !prompt.editRests
            else { return false }
            let preparation = preparation(in: id)
            switch preparation?.state {
            case .idle, .failed, nil: return true
            case .ready(let prepared): return preparation?.seen == prepared.file
            case .preparing, .editing: return false
            }
        }

        /// Whether the edit is the prominent button: the words ask for what a cut-out cannot do, and no edit of them is
        /// paid for yet.
        var isListingEditProminent: Bool {
            listingEditEstimate != nil && currentListingPreparation?.prepared?.needsEdit == true && !hasPaidListingEdit
        }

        /// Whether an edit of the open import's chosen photo from its words is kept, so another press edits again.
        var hasPaidListingEdit: Bool {
            guard let id = openListingRowID, let wanted = wantedEdit(in: id) else { return false }
            return listingPrompts[id]?.edits.contains { $0.edit == wanted } == true
        }

        /// What the open import says of an edit that is not the one in view: one still running, or why the last one
        /// from the chosen photo and its words failed.
        var listingEditLine: String? {
            guard let id = openListingRowID, let prompt = listingPrompts[id] else { return nil }
            let wanted = wantedEdit(in: id)
            if let edit = prompt.edit, edit != wanted {
                return isEditWaiting(in: id)
                    ? PhotoInstructionText.editWaitingOtherLine : PhotoInstructionText.editingOtherLine
            }
            return wanted.flatMap { prompt.editFailures[$0] }
        }

        /// The open import's edits paid for and not in view, and what Show the Edit brings back; `nil` with none.
        var listingKeptEditLine: String? {
            guard let id = openListingRowID, let chosen = chosenListingPhoto(in: id), let next = nextPaidEdit(in: id)
            else { return nil }
            let holdsWords =
                PhotoInstructionText.cleaned(listingPrompts[id]?.texts[next.paid.edit.photo] ?? "")
                == next.paid.edit.instruction
            return PhotoInstructionText.editKeptLine(
                count: next.hidden, words: holdsWords ? nil : next.paid.edit.instruction,
                otherPhoto: next.paid.edit.photo != chosen.photo)
        }

        /// Whether Show the Edit can be pressed: not while an edit runs or photos are added.
        var canShowListingEdit: Bool {
            guard let id = openListingRowID else { return false }
            return listingPrompts[id]?.edit == nil && listingRow(id)?.addingOwnPhotos == 0
        }

        /// The edit Show the Edit brings back, and how many are not in view: the newest, or with an edit in view the
        /// one before it, and the newest again after the oldest, so pressing on steps through them all.
        private func nextPaidEdit(in id: UUID) -> (paid: PaidListingEdit, hidden: Int)? {
            guard case .offer(let offer, _)? = listingRow(id)?.phase, let prompt = listingPrompts[id] else {
                return nil
            }
            let edits = prompt.edits.filter { offer.photos.contains($0.edit.photo) }
            let inView = preparation(in: id)?.prepared?.file
            guard let shown = edits.firstIndex(where: { $0.photo.file == inView }) else {
                return edits.last.map { ($0, edits.count) }
            }
            guard edits.count > 1 else { return nil }
            return (edits[shown == 0 ? edits.count - 1 : shown - 1], edits.count - 1)
        }

        /// Show the Edit: an edit paid for back in view with its photo and its words, drawn and seen again before
        /// Generate can send it. Nothing is sent or charged.
        func showListingEdit() {
            guard canShowListingEdit, let id = openListingRowID, let paid = nextPaidEdit(in: id)?.paid,
                case .offer(let offer, _)? = listingRow(id)?.phase,
                let index = offer.photos.firstIndex(of: paid.edit.photo)
            else { return }
            listingPrompts[id]?.settled.insert(paid.edit.photo)
            if chosenListingPhoto(in: id)?.index != index { selectListingPhoto(index) }
            if wantedEdit(in: id) != paid.edit { listingPrompts[id]?.texts[paid.edit.photo] = paid.edit.instruction }
            show(paid.photo, of: paid.edit.photo, in: id)
        }

        /// Whether Use the Cut-Out is beside the edit in view: its photo holds something to cut out.
        var offersListingCutOut: Bool {
            guard let id = openListingRowID, let prompt = listingPrompts[id], prompt.edit == nil,
                let current = preparation(in: id), case .ready(let prepared) = current.state
            else { return false }
            return prepared.input.method == .edit && prompt.cuttable.contains(current.photo)
        }

        /// Whether Use the Cut-Out can be pressed: not while photos are added, as Show the Edit is not.
        var canUseListingCutOut: Bool {
            offersListingCutOut && openListingRowID.flatMap { listingRow($0)?.addingOwnPhotos } == 0
        }

        /// Use the Cut-Out, in place of the edit in view: the cut-out these words already have, drawn and seen again
        /// before Generate can send it, else one prepared from them. Nothing is paid to Tripo, and the edit is kept.
        func useListingCutOut() {
            guard canUseListingCutOut, let id = openListingRowID, let wanted = wantedEdit(in: id) else { return }
            if let cutOut = listingPrompts[id]?.cutOuts[wanted] {
                show(cutOut, of: wanted.photo, in: id)
            } else {
                startPreparing(in: id, keeping: nil, from: nil)
            }
        }

        /// Puts an image made earlier in view, not yet seen.
        private func show(_ prepared: PreparedPhoto, of photo: URL, in id: UUID) {
            listingPreparationSerial += 1
            listingPrompts[id]?.preparation = ListingPreparation(
                serial: listingPreparationSerial, photo: photo, state: .ready(prepared), prepared: prepared,
                kept: prepared.kept)
        }

        /// The edit the chosen photo and its words ask for; `nil` with no photo or no words.
        private func wantedEdit(in id: UUID) -> ListingEdit? {
            guard let photo = chosenListingPhoto(in: id)?.photo else { return nil }
            let words = PhotoInstructionText.cleaned(listingInstruction(for: id))
            return words.isEmpty ? nil : ListingEdit(photo: photo, instruction: words)
        }

        /// Whether the open import's edit waits for another import's to end.
        var isListingEditWaiting: Bool { openListingRowID.map { isEditWaiting(in: $0) } ?? false }

        /// Whether row `id`'s edit is confirmed and waits in line, with nothing reserved or sent.
        func isEditWaiting(in id: UUID) -> Bool { listingPrompts[id]?.waitingEditPrice != nil }

        /// Edit with Tripo: the owner's consent to one edit at the price on the button, which starts when no other
        /// import's edit runs (decision 1341). Charged once sent, so it is never sent again on its own, and changing
        /// the words or the photo does not stop it.
        func editListingPhoto() {
            guard canEditListingPhoto, let price = listingEditEstimate, let id = openListingRowID,
                let chosen = chosenListingPhoto(in: id), let edit = wantedEdit(in: id)
            else { return }
            let earlier = preparation(in: id)
            listingPreparationSerial += 1
            listingPrompts[id]?.settled.insert(chosen.photo)
            listingPrompts[id]?.edit = edit
            listingPrompts[id]?.waitingEditPrice = price
            listingPrompts[id]?.editFailures[edit] = nil
            listingPrompts[id]?.preparation = ListingPreparation(
                serial: listingPreparationSerial, photo: chosen.photo, state: .editing, prepared: earlier?.prepared,
                seen: earlier?.seen, kept: earlier?.kept ?? [])
            if photoEditLine.request(id) { startListingEdit(id) }
        }

        /// Starts row `id`'s confirmed edit, which has the line's place. However it ends, it gives the place to the
        /// next; one whose import has gone past its offer is not sent, and none is once the app is quitting.
        private func startListingEdit(_ id: UUID) {
            guard !isStoppingToQuit else { return }
            guard let job = listingJobs[id], let edit = listingPrompts[id]?.edit,
                let price = listingPrompts[id]?.waitingEditPrice
            else { return leaveEditLine(id) }
            guard case .offer(let offer, _)? = listingRow(id)?.phase else {
                withdrawWaitingEdit(in: id)
                return showChargeNotice(PhotoInstructionText.editMovedOnLine, in: id)
            }
            listingPrompts[id]?.waitingEditPrice = nil
            let index = offer.photos.firstIndex(of: edit.photo)
            let task = runListingPrompt(id) { studio in
                let result: Result<PreparedPhoto, ListingFailure>
                do throws(ListingFailure) {
                    // The offer may have moved since the press: only the photo and the price pressed are paid for.
                    guard let index,
                        let consent = await job.confirmEdit(photo: index, instruction: edit.instruction),
                        consent.photo == edit.photo, consent.estimate == price
                    else { throw .catalog(PhotoInstructionText.editNotStartedLine) }
                    guard !Task.isCancelled else { throw .canceled }
                    result = .success(try await job.edit(consent))
                } catch {
                    result = .failure(error)
                }
                let month = await job.refreshedMonthToDate()
                if await job.hasParts(edit.photo) { studio.listingPrompts[id]?.cuttable.insert(edit.photo) }
                studio.finishEditing(in: id, edit, result, monthToDate: month)
                // One Tripo still has can be downloaded, which the sheet then offers (decision 1791).
                if case .failure = result { await studio.readUnfetchedEdits(in: id, tellingLost: false) }
                studio.leaveEditLine(id)
                try? await Task.sleep(for: studio.listingSeenDelay)
                studio.listingPrompts[id]?.editRests = false
            }
            listingPromptWork[id]?.edit = task
        }

        /// Gives up row `id`'s place, running or waiting, and starts the edits that may start now.
        func leaveEditLine(_ id: UUID) {
            for next in photoEditLine.finish(id) { startListingEdit(next) }
        }

        /// Cancel the Edit: takes the open import's waiting edit out of line, for nothing. One already sent goes on.
        func cancelWaitingListingEdit() {
            if let id = openListingRowID, withdrawWaitingEdit(in: id) { rest(\.editRests, in: id) }
        }

        /// Takes row `id`'s edit out of line when it is only waiting, for nothing, and brings back the image it was
        /// asked over. Whether there was one.
        @discardableResult
        func withdrawWaitingEdit(in id: UUID) -> Bool {
            guard isEditWaiting(in: id) else { return false }
            listingPrompts[id]?.edit = nil
            listingPrompts[id]?.waitingEditPrice = nil
            if let preparation = listingPrompts[id]?.preparation, preparation.state == .editing {
                if let earlier = preparation.prepared {
                    listingPrompts[id]?.preparation?.state = .ready(earlier)
                } else {
                    listingPrompts[id]?.preparation = nil
                }
            }
            leaveEditLine(id)
            return true
        }

        /// Takes every waiting edit out of line before the app quits, so the one canceled starts no other.
        func withdrawWaitingEdits() {
            for id in photoEditLine.waiting { withdrawWaitingEdit(in: id) }
        }

        /// Takes an edit's result: kept, and shown when its photo and words are still the ones chosen. Otherwise
        /// `listingEditLine` and `listingKeptEditLine` say so in the sheet, and a notice what the sheet cannot. The
        /// month's spend is shown anew whatever came of the edit.
        private func finishEditing(
            in id: UUID, _ edit: ListingEdit, _ result: Result<PreparedPhoto, ListingFailure>, monthToDate: Money?
        ) {
            guard let row = listingRow(id), listingPrompts[id] != nil, !listingStopping.contains(id) else {
                // The import ended first: only a charge is worth saying.
                switch result {
                case .success: showChargeNotice(PhotoInstructionText.editUnusedLine, in: id)
                case .failure(let error):
                    switch error {
                    case .photoEdit(_, submitted: true), .editedPhotoUnreadable:
                        showChargeNotice(error.description, in: id)
                    default: break
                    }
                }
                if case .offer? = listingRow(id)?.phase { endListingRow(id) }
                return
            }
            if let monthToDate { showMonthToDate(monthToDate, in: id) }
            listingPromptWork[id]?.edit = nil
            listingPrompts[id]?.edit = nil
            listingPrompts[id]?.editRests = true
            if case .success(let edited) = result { listingPrompts[id]?.edits.append(.init(edit: edit, photo: edited)) }
            guard wantedEdit(in: id) == edit, var preparation = preparation(in: id), preparation.state == .editing
            else {
                if listingPrompts[id]?.preparation?.state == .editing { listingPrompts[id]?.preparation = nil }
                switch result {
                case .success:
                    if case .offer = row.phase { return }
                    // Past the offer the sheet has nowhere to say it, but the piece sheet, or Look for a Model Instead
                    // on an offer taken as wall art, may go back to the offer.
                    let returns = if case .offer? = row.readyPhase { true } else { row.offerBeforeArt != nil }
                    showChargeNotice(
                        returns ? PhotoInstructionText.editReturnLine : PhotoInstructionText.editUnusedLine, in: id)
                case .failure(let error):
                    listingPrompts[id]?.editFailures[edit] = error.description
                    showChargeNotice(error.description, in: id)
                }
                return
            }
            switch result {
            case .success(let edited):
                preparation.state = .ready(edited)
                preparation.beforeEdit = preparation.prepared
                preparation.prepared = edited
                preparation.kept = []
            case .failure(let error):
                if let earlier = preparation.prepared {
                    preparation.state = .ready(earlier)
                    preparation.problem = error.description
                } else {
                    preparation.state = .failed(error.description)
                }
            }
            listingPrompts[id]?.preparation = preparation
        }

        /// Shows the edit already paid for, or running, for the chosen photo and its words, when nothing else is in
        /// view: it is drawn and seen again before Generate can send it.
        private func showPaidEdit(in id: UUID) {
            guard let prompt = listingPrompts[id], prompt.preparation == nil, let wanted = wantedEdit(in: id) else {
                return
            }
            let state: PhotoPreparationState
            let edited = prompt.edits.last { $0.edit == wanted }?.photo
            if prompt.edit == wanted {
                state = .editing
            } else if let edited {
                state = .ready(edited)
            } else {
                return
            }
            listingPreparationSerial += 1
            listingPrompts[id]?.preparation = ListingPreparation(
                serial: listingPreparationSerial, photo: wanted.photo, state: state, prepared: edited)
        }

        /// Forgets the edit in view, whose image cannot be drawn: the image before it comes back, to be drawn and seen
        /// again, with the reason; with none before it, the preparation failed.
        private func forgetUndrawableEdit(in id: UUID, _ current: ListingPreparation) {
            var preparation = current
            let reason = ListingFailure.editedPhotoUnreadable.description
            listingPrompts[id]?.edits.removeAll { $0.photo.file == current.prepared?.file }
            let earlier = current.beforeEdit ?? wantedEdit(in: id).flatMap { listingPrompts[id]?.cutOuts[$0] }
            preparation.prepared = earlier
            preparation.beforeEdit = nil
            preparation.kept = earlier?.kept ?? []
            preparation.seen = nil
            preparation.problem = reason
            preparation.state = earlier.map { .ready($0) } ?? .failed(reason)
            listingPrompts[id]?.preparation = preparation
        }

        /// Says what an import's work was charged, after what the notice still in view says of the same import, so a
        /// generation and an edit stopped together both have their sentence.
        func showChargeNotice(_ message: String, in id: UUID) {
            var said = message
            if let last = listingChargeNotice, last.row == id, notice?.message == last.message {
                said = "\(last.message) \(message)"
            }
            listingChargeNotice = (id, said)
            notice = Notice(message: said)
        }

        /// Whether a paid edit runs in any import, which the quit asks about; one waiting costs nothing.
        var isEditingAnyListingPhoto: Bool {
            listingPrompts.values.contains { $0.edit != nil && $0.waitingEditPrice == nil }
        }

        // MARK: Ending

        /// Runs `work` as one of row `id`'s tasks, forgotten when it ends.
        @discardableResult
        func runListingPrompt(_ id: UUID, _ work: @escaping @MainActor (StudioModel) async -> Void)
            -> Task<Void, Never>
        {
            listingPromptTaskSerial += 1
            let serial = listingPromptTaskSerial
            let task = Task { [weak self] in
                guard let self else { return }
                await work(self)
                self.listingPromptWork[id]?.tasks[serial] = nil
            }
            listingPromptWork[id, default: ListingPromptWork()].tasks[serial] = task
            return task
        }

        /// Forgets row `id`'s words and stops what waits for them. A running edit leaves the line as its task ends.
        func endListingPrompt(_ id: UUID) {
            withdrawWaitingEdit(in: id)
            for task in listingPromptWork[id]?.tasks.values.map({ $0 }) ?? [] { task.cancel() }
            listingPromptWork[id] = nil
            listingPrompts[id] = nil
        }

        /// Waits for row `id`'s suggestion and preparation under way, for tests and screenshots.
        func waitForListingPrompt(_ id: UUID) async {
            while let (_, task) = listingPromptWork[id]?.tasks.first { await task.value }
        }
    }

    extension StudioModel.ListingRow.Phase {
        /// An offer's phase with the month's spend read again; any other phase as it is.
        func withMonthToDate(_ spent: Money) -> Self {
            guard case .offer(var offer, let selected) = self else { return self }
            offer.monthToDate = spent
            return .offer(offer, selected: selected)
        }

        /// An offer's phase with its photos' earlier models read again; any other phase as it is (decision 2102).
        func withEarlierModels(_ earlier: [[EarlierPhotoModel]]) -> Self {
            guard case .offer(var offer, let selected) = self, offer.photos.count == earlier.count else { return self }
            offer.earlierModels = earlier
            return .offer(offer, selected: selected)
        }

        /// An offer's phase with the month's spend and cap read again; any other phase as it is (decision 1820).
        func withMonth(_ month: (spent: Money, cap: Money)) -> Self {
            guard case .offer(var offer, let selected) = withMonthToDate(month.spent) else { return self }
            offer.cap = month.cap
            return .offer(offer, selected: selected)
        }
    }
#endif
