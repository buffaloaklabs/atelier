#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation
    import UniformTypeIdentifiers

    /// New Piece from a Photo… (decision 2103): the owner's photos become an import row with no page, offered as a
    /// page's photos are, so consent, the cap, a pending generation and several at once are Add from Product Page's own.
    extension StudioModel {
        /// The sheet that asks for the photos, and why the last ones were refused.
        struct PhotoPieceState: Equatable {
            var problem: String?
        }

        /// The words for a drop or a paste that holds no image.
        static let photoPieceRefused = "That is not a photo. Choose, drop or paste an image."

        /// Opens the sheet.
        func openPhotoPiece() {
            guard canAddFromProductPage else { return }
            photoPiece = PhotoPieceState()
        }

        func cancelPhotoPiece() {
            photoPiece = nil
        }

        /// The files chosen or dropped: adds their row and opens its sheet. Folders and files that are not images are
        /// left out; with none left the sheet says so.
        @discardableResult
        func startPhotoPiece(files: [URL]) -> UUID? {
            let images = files.filter(Self.isImageFile)
            guard let first = images.first else {
                photoPiece?.problem = Self.photoPieceRefused
                return nil
            }
            return startPhotoPiece(name: Self.photoPieceName(first)) { _ in images }
        }

        /// Image data pasted or dropped without a file, written into the row's folder as a PNG first.
        @discardableResult
        func startPhotoPiece(pasted data: Data) -> UUID? {
            startPhotoPiece(name: "Pasted photo") { folder in
                let file = folder.appending(path: "pasted-photo.png")
                return await Task.detached { Self.writePNG(data, to: file) ? [file] : [] }.value
            }
        }

        /// Whether `file` is an image by its type; whether it can be read is the job's to find.
        nonisolated static func isImageFile(_ file: URL) -> Bool {
            let type = (try? file.resourceValues(forKeys: [.contentTypeKey]).contentType) ?? nil
            return (type ?? UTType(filenameExtension: file.pathExtension))?.conforms(to: .image) == true
        }

        /// What a photo's row is called: its file's name without the extension.
        nonisolated static func photoPieceName(_ file: URL) -> String {
            let stem = file.deletingPathExtension().lastPathComponent.trimmingCharacters(in: .whitespacesAndNewlines)
            return stem.isEmpty ? "Photo" : stem
        }

        private func startPhotoPiece(
            name: String, files: @escaping @Sendable (_ folder: URL) async -> [URL]
        ) -> UUID? {
            guard !refusesWhileHouseMoves(), !isStoppingToQuit, let services = listingServices else { return nil }
            let folder = Self.newListingFolder()
            var row = ListingRow(
                url: nil, name: name, phase: .findingModel("Reading the photos…"), workFolder: folder)
            row.review = Self.minimalReview(url: nil, name: nil)
            listingRows.insert(row, at: 0)
            listingRowServices[row.id] = services
            let job = ListingJob(photosNamed: name, services: services, workFolder: folder)
            listingJobs[row.id] = job
            let id = row.id
            photoPiece = nil
            // The owner is choosing now, so the sheet opens at once and goes on to the offer by itself.
            if !isAnySheetOpen { openListingRowID = id }
            runListing(id) { studio in
                let given = await files(folder)
                let search = await job.offerPhotos(given)
                guard studio.listingRow(id) != nil else { return }
                studio.show(search, review: Self.minimalReview(url: nil, name: nil), in: id)
                if case .offerGeneration(let offer) = search.result, offer.photos.count < given.count {
                    studio.updateListingRow(id) {
                        $0.notes.append(PhotoPieceText.leftOut(given.count - offer.photos.count, of: given.count))
                    }
                }
            }
            return id
        }

        // MARK: Models made from the photo before

        /// What the open offer says of the chosen photo's earlier models; `nil` with nothing to say (decision 2102).
        var earlierPhotoModels: PhotoPieceText.Earlier? {
            guard let sheet = listingSheet, sheet.isFromPhotos, case .offer(let offer, let selected?) = sheet.phase,
                offer.photoDigests.indices.contains(selected), let digest = offer.photoDigests[selected]
            else { return nil }
            if isPhotoBeingGenerated(digest, besides: sheet.id) { return .beingMade }
            let earlier = offer.earlierModels.indices.contains(selected) ? offer.earlierModels[selected] : []
            for case .paidFor(let pending) in earlier { return .paidFor(pending) }
            let made = earlier.compactMap { model -> CatalogEntry? in
                if case .made(let entry) = model { return entry }
                return nil
            }
            return made.isEmpty ? nil : .made(made)
        }

        /// Whether another import is generating, or about to, from the photo whose bytes hash to `digest`.
        private func isPhotoBeingGenerated(_ digest: String, besides id: UUID) -> Bool {
            listingRows.contains { row in
                guard row.id != id,
                    row.productKeys.contains(where: { ProductIdentifier(key: $0)?.photoSHA256 == digest })
                else { return false }
                if listingConsents[row.id] != nil { return true }
                switch row.phase {
                case .waitingToGenerate, .generating: return true
                default: return false
                }
            }
        }

        /// What an earlier model is called in the menu: the house's piece that has it, else the words it was made from,
        /// and when it was made.
        func earlierModelTitle(_ entry: CatalogEntry) -> String {
            let name = housePiece(linkedTo: entry.id)?.name ?? entry.generationInput?.instruction ?? entry.name
            return "\(name), \(entry.createdAt.formatted(date: .abbreviated, time: .shortened))"
        }

        /// Use That Model: the earlier model takes the offer's place, for nothing.
        func useEarlierPhotoModel(_ entry: CatalogEntry) {
            setOfferAside(for: ModelSearch(result: .inCatalog(entry), notes: []))
        }

        /// Show It, on a model paid for and not downloaded: the row stops at the record, to download it for nothing or
        /// give it up, as a page's does (decision 453).
        func showPaidPhotoModel(_ pending: PendingGeneration) {
            let reason = pending.canRetry ? "Retry Download costs nothing." : ListingJob.unfinishableReason(pending)
            setOfferAside(for: ModelSearch(result: .pendingGeneration(pending, reason: reason), notes: []))
        }

        private func setOfferAside(for search: ModelSearch) {
            guard let sheet = listingSheet, sheet.isFromPhotos, case .offer = sheet.phase, sheet.addingOwnPhotos == 0,
                listingPrompts[sheet.id]?.edit == nil
            else { return }
            updateListingRow(sheet.id) {
                $0.photoOffer = sheet.phase
                $0.problem = nil
            }
            show(search, review: sheet.review ?? Self.minimalReview(url: nil, name: nil), in: sheet.id)
        }

        /// Whether the open import can go back to its photos: they were offered, and their files are still there.
        var canReturnToPhotos: Bool {
            guard let sheet = listingSheet, sheet.isFromPhotos, !isStoppingToQuit,
                case .offer(let offer, _)? = sheet.photoOffer
            else { return false }
            switch sheet.phase {
            case .review(_, _?), .failed: break
            default: return false
            }
            return offer.photos.allSatisfy { FileManager.default.fileExists(atPath: $0.path) }
        }

        /// Back to the Photos: the offer again, with what was made from each photo by now. A model already made stays
        /// saved.
        func returnToPhotos() {
            guard canReturnToPhotos, let sheet = listingSheet, let job = listingJobs[sheet.id] else { return }
            let id = sheet.id
            updateListingRow(id) {
                $0.problem = nil
                $0.entry = nil
                $0.artCandidates = nil
                $0.offerBeforeArt = nil
                $0.phase = .findingModel("Reading the photos…")
            }
            runListing(id) { studio in
                let search = await job.offerPhotosAgain()
                guard studio.listingRow(id) != nil else { return }
                studio.show(search, review: Self.minimalReview(url: nil, name: nil), in: id)
            }
        }

        // MARK: A rug

        /// Whether the open offer can be taken as a rug's: a photo chosen, none being added and no paid edit under way.
        var canTakeListingAsRug: Bool {
            guard let sheet = listingSheet, sheet.isFromPhotos, case .offer(_, _?) = sheet.phase else { return false }
            return sheet.addingOwnPhotos == 0 && listingPrompts[sheet.id]?.edit == nil
        }

        /// This Is a Rug: a rug is drawn as its picture (decision 827), so the piece sheet opens with the chosen photo as
        /// the image. Nothing is generated or paid for; canceling the sheet brings the offer back.
        func takeListingAsRug() {
            guard canTakeListingAsRug, let sheet = listingSheet, case .offer(let offer, let selected?) = sheet.phase
            else { return }
            let photo = offer.photos[selected]
            openListingRowID = nil
            updateListingRow(sheet.id) {
                $0.readyPhase = $0.phase
                $0.phase = .placing
                $0.problem = nil
            }
            var state = pieceSheetProposing(sheet)
            state.form.kind = .rug
            pieceSheet = state
            rugPhotoTask = Task { await setPieceSheetImage(from: .file(photo)) }
        }
    }

    /// The words of New Piece from a Photo….
    enum PhotoPieceText {
        static let title = "New Piece from a Photo"
        static let command = "New Piece from a Photo…"
        static let explanation =
            "Use a photo of one piece of furniture. You see the price before a 3D model is made. Wall art and rugs need "
            + "only the photo, for free."
        static let dropHere = "Drop photos here"
        /// Beside This Is Wall Art and This Is a Rug.
        static let pictureHint = "Wall art and rugs need only their picture, for free."
        static let waitingForOther =
            "A model is already being made from this photo, so this import waits for it and pays nothing."
        static let failedHint = "Nothing more is paid for unless you confirm a price again."
        static let modelReady = "Next: turn it to face front, then give it a name, a kind and its real size."

        static let typeTheSize =
            "A photo does not show the real size. Type the piece's width, depth and height, and the model is scaled to them."

        /// What was made from the chosen photo before.
        enum Earlier: Equatable {
            case beingMade
            case paidFor(PendingGeneration)
            case made([CatalogEntry])
        }

        static func line(_ earlier: Earlier) -> String {
            switch earlier {
            case .beingMade:
                "A model is being made from this photo now, in another import. Generating the same picture waits for it and "
                    + "pays nothing; a different cut-out or edit is paid for."
            case .paidFor(let pending) where pending.canRetry:
                "A model made from this photo is paid for and not downloaded yet."
            case .paidFor: "An earlier model from this photo may have been paid for, and Tripo's answer was lost."
            case .made(let entries) where entries.count == 1:
                "You already have a model made from this photo. Generating pays for another."
            case .made(let entries):
                "You already have \(entries.count) models made from this photo. Generating pays for another."
            }
        }

        static func leftOut(_ count: Int, of total: Int) -> String {
            "\(count) of the \(total) files could not be used as photos."
        }

        /// The review's line for a model found or made from a photo.
        static func modelLine(_ search: ModelSearch) -> String? {
            switch search.result {
            case .inCatalog: "A model made from this photo is already saved"
            case .generated: "Your model is ready"
            case .generatedEarlier: "The model paid for earlier is downloaded"
            default: nil
            }
        }
    }
#endif
