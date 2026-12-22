#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// The instructions with a generation's photo (decision 1335): each photo's own words, filled in for a photo that
    /// needs them, the photo prepared from them before the price is offered, and the parts the owner clicks. All of it
    /// is `ListingJob`'s work (decision 1334); this keeps the words and drops an answer that comes too late.
    extension StudioModel {
        /// What Prepare Photo has made of the chosen photo.
        enum PhotoPreparationState: Equatable {
            case idle
            case preparing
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
        }

        /// A preparation of one photo from the words in its box; changing either drops it.
        struct ListingPreparation {
            /// Tells its answer from an earlier one's.
            var serial: Int
            var photo: URL
            var state: PhotoPreparationState
            /// The last image made, which stays in view while a click prepares again.
            var prepared: PreparedPhoto?
            /// The prepared file the owner has seen: drawn, and in view for `listingSeenDelay`.
            var seen: URL?
            /// The parts asked for, ahead of the image while a click prepares again.
            var kept: Set<Int> = []
            /// Why the last click changed nothing, a sentence.
            var problem: String?
        }

        /// One row's tasks under way.
        struct ListingPromptWork {
            /// The chosen photo's filling-in, which choosing another photo cancels while it waits.
            var filling: Task<Void, Never>?
            /// The suggestion call being made, one at a time in a row; never canceled, since it is already counted.
            var call: Task<PhotoReading?, Never>?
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
            let generate = ListingOfferButton.generate(offer.estimate)
            guard listingRowServices[row.id]?.subjects != nil,
                !PhotoInstructionText.cleaned(listingInstruction(for: row.id)).isEmpty
            else { return generate }
            let preparation = preparation(in: row.id)
            switch preparation?.state {
            // An image the owner has not seen is never sent.
            case .ready(let prepared): return preparation?.seen == prepared.file ? generate : .preparing
            case .preparing: return .preparing
            case .idle, .failed, nil: return .prepare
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
        }

        /// Use the Original: the box emptied and the preparation dropped, so Generate sends the photo as it is.
        func useOriginalListingPhoto() {
            guard let id = openListingRowID, let chosen = chosenListingPhoto(in: id) else { return }
            listingPrompts[id, default: ListingPrompt()].texts[chosen.photo] = ""
            listingPrompts[id]?.settled.insert(chosen.photo)
            listingPrompts[id]?.preparation = nil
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
            guard !Task.isCancelled, mayFill(photo, in: id), let model = instructionModel(in: id),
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
            guard let job = listingJobs[id], listingRow(id)?.addingOwnPhotos == 0,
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
        /// A drawing of any other image counts for nothing.
        func listingPreparedPhotoShown(_ file: URL) {
            guard let id = openListingRowID, let current = preparation(in: id), current.prepared?.file == file,
                current.seen != file
            else { return }
            runListingPrompt(id) { studio in
                try? await Task.sleep(for: studio.listingSeenDelay)
                guard !Task.isCancelled, studio.openListingRowID == id,
                    studio.preparation(in: id)?.prepared?.file == file
                else { return }
                studio.listingPrompts[id]?.preparation?.seen = file
            }
        }

        /// The sheet could not draw the prepared image `file`: the preparation failed, and nothing is sent. While a
        /// click prepares again, the image is only forgotten, so it cannot come back blank when the click fails.
        func listingPreparedPhotoUnreadable(_ file: URL) {
            guard let id = openListingRowID, let current = preparation(in: id), current.prepared?.file == file
            else { return }
            listingPrompts[id]?.preparation?.prepared = nil
            if case .ready = current.state {
                listingPrompts[id]?.preparation?.state = .failed(PhotoPreparationError.unreadable.description)
            }
        }

        // MARK: Ending

        /// Runs `work` as one of row `id`'s tasks, forgotten when it ends.
        @discardableResult
        private func runListingPrompt(_ id: UUID, _ work: @escaping @MainActor (StudioModel) async -> Void)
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

        /// Forgets row `id`'s words and stops what waits for them.
        func endListingPrompt(_ id: UUID) {
            for task in listingPromptWork[id]?.tasks.values.map({ $0 }) ?? [] { task.cancel() }
            listingPromptWork[id] = nil
            listingPrompts[id] = nil
        }

        /// Waits for row `id`'s suggestion and preparation under way, for tests and screenshots.
        func waitForListingPrompt(_ id: UUID) async {
            while let (_, task) = listingPromptWork[id]?.tasks.first { await task.value }
        }
    }
#endif
