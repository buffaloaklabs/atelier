#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import SwiftUI
    import UniformTypeIdentifiers

    /// Add from Product Page's address (decisions 448 and 610): only the address; reading it adds a row to "Waiting to
    /// import", which goes on in the background.
    struct ListingAddressSheet: View {
        @Environment(\.studioColors) private var colors
        @Bindable var model: StudioModel
        let state: StudioModel.ListingAddressState
        @State private var address = ""

        var body: some View {
            VStack(alignment: .leading, spacing: 14) {
                Text("Add from Product Page").font(.title2.weight(.semibold))
                TextField("Product page", text: $address, prompt: Text("https://"))
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { model.readListing(address: address) }
                Text("Drawing Room reads the page in the background; it waits in PIECES under Waiting to import.")
                    .font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                if let problem = state.problem {
                    Text(problem).font(.callout).foregroundStyle(colors.hard).fixedSize(
                        horizontal: false, vertical: true)
                }
                HStack {
                    Spacer()
                    Button("Cancel", role: .cancel) { model.cancelListingAddress() }.keyboardShortcut(.cancelAction)
                    Button("Add") { model.readListing(address: address) }
                        .keyboardShortcut(.defaultAction)
                        .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty)
                }
            }
            .padding(20)
            .frame(width: 560, alignment: .leading)
        }
    }

    /// One import's sheet (decisions 448 and 610), opened from its row at its step: the page read, where the model
    /// comes from, the photo and price for a generation the owner confirms, the progress of work under way, and what
    /// failed with the ways on (paste the description, drop photos). Confirming starts the next step in the background
    /// and closes the sheet; Close leaves the row as it is, and Cancel stops it.
    struct ListingSheet: View {
        @Environment(\.studioColors) private var colors
        @Bindable var model: StudioModel
        let state: StudioModel.ListingRow
        @State private var isTargeted = false

        var body: some View {
            FittedSheet {
                VStack(alignment: .leading, spacing: 14) {
                    Text(state.isFromPhotos ? PhotoPieceText.title : "Add from Product Page")
                        .font(.title2.weight(.semibold))
                    Text(state.url?.absoluteString ?? state.name).font(.callout).foregroundStyle(.secondary)
                        .lineLimit(1).truncationMode(.middle)
                    content
                    ForEach(state.notes, id: \.self) { note in
                        Label(note, systemImage: "info.circle").font(.caption).foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if let problem = state.problem {
                        Text(problem).font(.callout).foregroundStyle(colors.hard).fixedSize(
                            horizontal: false, vertical: true)
                    }
                }
            } buttons: {
                buttons
            }
            .frame(width: 560, alignment: .leading)
            .onDrop(of: [.fileURL], isTargeted: $isTargeted) { providers in
                ListingSheet.loadFiles(providers) { urls in model.dropListingPhotos(urls) }
                return true
            }
        }

        @ViewBuilder private var content: some View {
            switch state.phase {
            case .waitingToRead:
                Label(ListingSheetText.waitingToRead, systemImage: "clock").foregroundStyle(.secondary)
            case .reading:
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text("Reading the page…").foregroundStyle(.secondary)
                }
            case .findingModel(let step):
                if let review = state.review { reviewLines(review) }
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(step).foregroundStyle(.secondary)
                }
            case .review(let review, let search):
                reviewLines(review)
                if review.isWallArt {
                    artLines(search)
                } else {
                    if let search { modelLine(search) }
                    if let line = ListingSheetText.houseLine(model.listingHousePiece) {
                        Text(line).font(.callout).fixedSize(horizontal: false, vertical: true)
                    }
                }
            case .offer(let offer, let selected):
                if let review = state.review { reviewLines(review) }
                if state.pageModelMayPass {
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        Text(ListingSheetText.pageModelMayPass).font(.callout)
                            .fixedSize(horizontal: false, vertical: true)
                        Spacer(minLength: 0)
                        Button("Try Again") { model.retryPageModel() }
                            .disabled(!model.canRetryPageModel)
                            .help("Download the page's own model again; nothing is paid for, and this offer is kept")
                    }
                }
                ListingPhotoPicker(
                    offer: offer, selected: selected, choose: { model.selectListingPhoto($0) },
                    addFiles: { model.addOwnListingPhotos($0) }, addData: { model.pasteOwnListingPhoto($0) })
                if selected == nil {
                    Text(ListingSheetText.noCleanPhoto)
                        .font(.callout).foregroundStyle(.secondary)
                }
                if let earlier = model.earlierPhotoModels { EarlierPhotoModelLine(model: model, earlier: earlier) }
                if model.showsListingInstructions { ListingPromptArea(model: model, row: state) }
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(state.isFromPhotos ? PhotoPieceText.pictureHint : ListingSheetText.wallArtHint)
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                    Spacer(minLength: 0)
                    if state.isFromPhotos {
                        Button("This Is a Rug") { model.takeListingAsRug() }
                            .disabled(!model.canTakeListingAsRug)
                            .help("Uses the chosen photo as the rug's picture, for free, in place of a model")
                    }
                    Button("This Is Wall Art") { model.takeListingAsWallArt() }
                        .disabled(!model.canTakeListingAsWallArt)
                        .help("Uses one of these photos as the picture, for free, in place of a model")
                }
                Text(ListingSheetText.footer(offer)).font(.caption).foregroundStyle(.secondary)
            case .waitingToGenerate:
                if let review = state.review { reviewLines(review) }
                Label(ListingSheetText.waitingToGenerate, systemImage: "clock").foregroundStyle(.secondary)
            case .generating(let progress), .retexturing(let progress):
                if let review = state.review { reviewLines(review) }
                if progress.fraction > 0 {
                    ProgressView(value: progress.fraction) { Text(ListingSheetText.progress(state.phase, progress)) }
                } else {
                    HStack(spacing: 8) {
                        ProgressView().controlSize(.small)
                        Text(ListingSheetText.progress(state.phase, progress)).foregroundStyle(.secondary)
                    }
                }
            case .waitingForOther:
                if let review = state.review { reviewLines(review) }
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small)
                    Text(state.isFromPhotos ? PhotoPieceText.waitingForOther : ListingSheetText.waitingForOther)
                        .foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
            case .retextured, .placing:
                if let review = state.review { reviewLines(review) }
            case .failed(_, let reason):
                Label(reason, systemImage: "exclamationmark.triangle.fill")
                    .foregroundStyle(colors.hard)
                    .fixedSize(horizontal: false, vertical: true)
                // A reason that already says what is left needs no hint under it, until photos are dragged over.
                if isTargeted || !reason.hasSuffix(ListingFailure.fallback) {
                    Text(
                        isTargeted
                            ? "Drop to generate from these photos."
                            : state.isFromPhotos ? PhotoPieceText.failedHint : ListingSheetText.dropHint
                    )
                    .font(.callout).foregroundStyle(isTargeted ? colors.accent : .secondary)
                }
            }
        }

        /// What the page says of the product; nothing for the owner's photos, which say nothing (decision 2103).
        @ViewBuilder private func reviewLines(_ review: ListingReview) -> some View {
            if !state.isFromPhotos { pageLines(review) }
        }

        private func pageLines(_ review: ListingReview) -> some View {
            VStack(alignment: .leading, spacing: 4) {
                Text(review.proposal.name ?? review.listing.name ?? "No name found").font(.headline)
                if let maker = review.proposal.maker ?? review.listing.maker { Text(maker).foregroundStyle(.secondary) }
                Text(ListingSheetText.sizeAndPrice(review.proposal)).font(.callout)
                // The page's selection, and what it did not say (decision 542).
                ForEach(
                    Array(SelectionText.lines(review.listing.selection, kind: review.proposal.kind).enumerated()),
                    id: \.offset
                ) { index, line in
                    Text(line).font(.callout).foregroundStyle(index == 0 ? .primary : .secondary)
                }
            }
        }

        /// Wall art's review (decision 1199): no model is looked for, so no model line, offer or generation price; the
        /// best photo's thumbnail, or why there is none.
        @ViewBuilder private func artLines(_ search: ModelSearch?) -> some View {
            Label(ArtText.reviewLine, systemImage: "photo").fixedSize(horizontal: false, vertical: true)
            if let best = state.artCandidates?.first {
                HStack(spacing: 10) {
                    ListingArtThumbnail(bytes: best.prepared.bytes, coder: model.swatchCoder)
                    Text(ListingSheetText.artLine(best, isOwnPhoto: state.isFromPhotos)).font(.callout).fixedSize(
                        horizontal: false, vertical: true)
                }
            } else if case .none(let reason)? = search?.result {
                Label(reason, systemImage: "photo.badge.exclamationmark").font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }

        private func modelLine(_ search: ModelSearch) -> some View {
            VStack(alignment: .leading, spacing: 6) {
                Label(
                    (state.isFromPhotos ? PhotoPieceText.modelLine(search) : nil) ?? ListingSheetText.modelLine(search),
                    systemImage: search.entry == nil ? "cube.transparent" : "cube.fill"
                )
                .foregroundStyle(search.entry == nil ? AnyShapeStyle(.secondary) : AnyShapeStyle(colors.accent))
                .fixedSize(horizontal: false, vertical: true)
                if state.isFromPhotos, search.entry != nil {
                    Text(PhotoPieceText.modelReady).font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }

        @ViewBuilder private var buttons: some View {
            Group {
                switch state.phase {
                case .waitingToRead, .reading, .findingModel, .waitingToGenerate, .waitingForOther, .retextured,
                    .placing:
                    Button("Stop Importing", role: .destructive) { model.cancelListing() }
                    Button("Close") { model.closeListingSheet() }.keyboardShortcut(.cancelAction)
                case .review(_, let search):
                    Button("Stop Importing", role: .destructive) { model.cancelListing() }
                    Button("Close") { model.closeListingSheet() }.keyboardShortcut(.cancelAction)
                    if case .libraryMatch? = search?.result {
                        Button("Use This Model") { model.acceptLibraryOffer() }
                    }
                    if case .samePageEntry? = search?.result {
                        Button("Look Further") { model.lookPastSamePageEntry() }
                        Button("Use This Model") { model.useSamePageEntry() }
                    }
                    if case .pendingGeneration(let pending, _)? = search?.result {
                        DestructiveButton("Discard") { model.discardPendingGeneration() }
                            .help("Counted as charged; the search goes on, and may offer a new generation.")
                        Button("Retry Download") { model.retryPendingGeneration() }
                            .disabled(!pending.canRetry)
                    }
                    if model.canReturnToPhotos, state.review?.isWallArt != true { returnToPhotosButton }
                    if model.canLookAgain {
                        Button("Look Again") { model.lookForModelAgain() }
                            .help("Download the photos and read the month's spend again; nothing is paid for")
                    }
                    if state.review?.isWallArt == true, search != nil {
                        Button("Look for a Model Instead") { model.lookForModelInstead() }
                            .help("For a page that is not wall art: look for its model, as for any other piece")
                    }
                    if state.entry != nil, model.listingHousePiece != nil {
                        Button("Add as New Piece…") { model.continueToPlacing(asNewPiece: true) }
                            .help("Your house has this piece already; add another, or a variant, as a piece of its own")
                    }
                    Button(
                        state.review?.isWallArt == true
                            ? ListingSheetText.artButton(hasPicture: !(state.artCandidates ?? []).isEmpty)
                            : ListingSheetText.placeButton(
                                entry: state.entry, housePiece: model.listingHousePiece,
                                isFromPhotos: state.isFromPhotos)
                    ) {
                        model.continueToPlacing()
                    }
                    .keyboardShortcut(.defaultAction)
                case .offer(_, let selected):
                    Button("Stop Importing", role: .destructive) { model.cancelListing() }
                    Button("Close") { model.closeListingSheet() }.keyboardShortcut(.cancelAction)
                    Button("Add Piece Without a Model") { model.continueToPlacing() }
                    ListingOfferActionButton(model: model, row: state, hasPhoto: selected != nil)
                case .generating, .retexturing:
                    Button("Stop Waiting", role: .destructive) { model.cancelListing() }
                        .help(ListingFailure.canceledAfterCharge.description)
                    Button("Close") { model.closeListingSheet() }.keyboardShortcut(.defaultAction)
                case .failed:
                    Button("Stop Importing", role: .destructive) { model.cancelListing() }
                    Button("Close") { model.closeListingSheet() }.keyboardShortcut(.cancelAction)
                    if model.canReadListingAgain(state.id) {
                        Button("Try Again") { model.readListingAgain(state.id) }
                            .help("Read the page again, once what stopped it is fixed")
                    }
                    if model.canReturnToPhotos { returnToPhotosButton }
                    Button(state.isFromPhotos ? "Add Piece Without a Model" : "Paste a Description…") {
                        model.continueToPlacing()
                    }
                    .keyboardShortcut(.defaultAction)
                }
            }
        }

        private var returnToPhotosButton: some View {
            Button("Back to the Photos") { model.returnToPhotos() }
                .help(
                    "Choose again. A model already made stays saved, and nothing is paid for until you confirm a price."
                )
        }

        /// The file URLs of dropped items.
        static func loadFiles(_ providers: [NSItemProvider], then deliver: @escaping @MainActor ([URL]) -> Void) {
            let group = DispatchGroup()
            let collected = LockedURLs()
            for provider in providers {
                group.enter()
                _ = provider.loadObject(ofClass: URL.self) { url, _ in
                    if let url, url.isFileURL { collected.append(url) }
                    group.leave()
                }
            }
            group.notify(queue: .main) {
                let urls = collected.values
                MainActor.assumeIsolated { deliver(urls) }
            }
        }
    }

    /// On the owner's photo's offer: a model made from it before, being made now, or paid for and waiting, and the way to
    /// it for nothing (decision 2102).
    private struct EarlierPhotoModelLine: View {
        @Environment(\.studioColors) private var colors
        let model: StudioModel
        let earlier: PhotoPieceText.Earlier

        var body: some View {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Label(PhotoPieceText.line(earlier), systemImage: "exclamationmark.circle")
                    .font(.callout).foregroundStyle(colors.soft)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 0)
                switch earlier {
                case .beingMade: EmptyView()
                case .paidFor(let pending): Button("Show It") { model.showPaidPhotoModel(pending) }
                case .made(let entries):
                    if let only = entries.first, entries.count == 1 {
                        Button("Use That Model") { model.useEarlierPhotoModel(only) }
                    } else {
                        Menu("Use a Saved Model") {
                            ForEach(entries) { entry in
                                Button(model.earlierModelTitle(entry)) { model.useEarlierPhotoModel(entry) }
                            }
                        }
                        .fixedSize()
                    }
                }
            }
        }
    }

    /// A wall art photo's thumbnail in the listing sheet, decoded off the main actor (decision 1199).
    private struct ListingArtThumbnail: View {
        let bytes: Data
        let coder: any SwatchImageCoding
        @State private var image: CGImage?

        var body: some View {
            Group {
                if let image {
                    Image(decorative: image, scale: 1).resizable().aspectRatio(contentMode: .fit)
                } else {
                    RoundedRectangle(cornerRadius: 4).fill(.quaternary)
                }
            }
            .frame(width: CGFloat(StudioModel.artThumbnailSide), height: CGFloat(StudioModel.artThumbnailSide))
            .accessibilityLabel("The artwork's photo")
            .task(id: bytes) {
                let coder = coder
                let bytes = bytes
                image = await Task.detached(priority: .userInitiated) {
                    coder.decode(bytes).flatMap {
                        SwatchImageCoder.cgImage($0.scaled(toFit: StudioModel.artThumbnailSide))
                    }
                }.value
            }
        }
    }

    /// URLs gathered from several callbacks.
    private final class LockedURLs: @unchecked Sendable {
        private let lock = NSLock()
        private var stored: [URL] = []

        func append(_ url: URL) {
            lock.lock()
            stored.append(url)
            lock.unlock()
        }

        var values: [URL] {
            lock.lock()
            defer { lock.unlock() }
            return stored
        }
    }

    /// The listing sheet's words.
    enum ListingSheetText {
        static let noCleanPhoto =
            "None of the photos shows the product alone on white. Choose one, or add your own."
        static let dropHint =
            "Paste the product's description into the piece sheet, or drop its photos here to generate a model."

        static func modelLine(_ search: ModelSearch) -> String {
            switch search.result {
            case .inCatalog: "A model for this product is already saved"
            case .samePageEntry(let entry):
                "A model from the same page is already saved, \(entry.name), perhaps another size or color. Use it only "
                    + "if it is this product."
            case .generatedEarlier: "Generated earlier, downloaded now"
            case .generated: "Generated"
            case .fromPage(let entry):
                ListingNotes.isFromIKEAViewer(entry) ? ListingNotes.fromIKEAViewer : "From the page"
            case .libraryMatch(let offer): "Library match: \(offer.name) (\(offer.license))"
            case .pendingGeneration(let pending, let reason):
                "A generation paid for earlier (\(pending.name), \(pending.estimate.words)) is pending. \(reason)"
            case .offerGeneration(let offer): "Generate from this photo (\(offer.estimate.words))"
            case .wallArt: ArtText.reviewLine
            case .none(let reason): "No model: \(reason)"
            }
        }

        /// Beside an offer to generate a model for a page whose own could not be downloaded (decision 1867).
        static let pageModelMayPass =
            "The page has a free 3D model of its own, which could not be downloaded just now."

        /// Whether the house has the product as a piece, and whether that piece has the model (decision 835); `nil`
        /// when no piece is linked to the model found.
        static func houseLine(_ piece: Piece?) -> String? {
            guard let piece else { return nil }
            return piece.modelFile == nil
                ? "Your house has this piece, \(piece.name), without the model. Placing adds the model to it."
                : "Your house has this piece, \(piece.name), with the model."
        }

        /// The review's button on: Add Piece without a model; with one, Open Piece for a piece the house has with
        /// it, Add Model to Piece… for one without, else Confirm Fields… (decision 835).
        static func placeButton(entry: CatalogEntry?, housePiece: Piece?, isFromPhotos: Bool = false) -> String {
            guard entry != nil else { return "Add Piece" }
            guard let housePiece else { return isFromPhotos ? "Continue…" : "Confirm Fields…" }
            return housePiece.modelFile == nil ? "Add Model to Piece…" : "Open Piece"
        }

        /// Wall art's review button (decision 1199): the crop to confirm, else the piece to add with a dropped photo.
        static func artButton(hasPicture: Bool) -> String {
            hasPicture ? "Confirm Picture…" : "Add Piece…"
        }

        /// The best photo of wall art, by its place on the page.
        static func artLine(_ candidate: ArtCandidate, isOwnPhoto: Bool = false) -> String {
            if isOwnPhoto { return "Confirm the picture's crop and its size in the piece sheet." }
            return
                "Photo \(candidate.pageIndex + 1) of the page shows the artwork best. Confirm its crop in the piece sheet."
        }

        /// Beside This Is Wall Art, on an offer (decision 1493).
        static let wallArtHint = "A framed print or a painting needs only its picture."

        static func footer(_ offer: GenerationOffer) -> String {
            "This month: \(offer.monthToDate.words) of \(offer.cap.words)"
        }

        static let waitingToRead = "Waiting while other pages are read; it is read by itself."
        static let waitingToGenerate =
            "Confirmed. It starts when one of the generations under way ends; at most eight run at once."
        static let waitingForOther =
            "Drawing Room is already finding or making this product's model, so this import waits for it and pays nothing."

        static func progress(_ phase: StudioModel.ListingRow.Phase, _ progress: GenerationProgress) -> String {
            let verb = if case .retexturing = phase { "Retexturing" } else { "Generating" }
            guard progress.fraction > 0 else { return "\(verb)…" }
            return "\(verb)… \(ImportRowText.percent(progress.fraction))"
        }

        static func sizeAndPrice(_ proposal: PieceFormProposal) -> String {
            var parts: [String] = []
            if let width = proposal.width?.meters, let depth = proposal.depth?.meters,
                let height = proposal.height?.meters
            {
                parts.append(PieceText.size(ItemSize(width: width, depth: depth, height: height)))
            } else {
                parts.append("Size not found")
            }
            parts.append(proposal.price?.money.words ?? "no price")
            return parts.joined(separator: " · ")
        }
    }
#endif
