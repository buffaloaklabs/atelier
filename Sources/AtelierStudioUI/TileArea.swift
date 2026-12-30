#if os(macOS)
    import AppKit
    import AtelierCore
    import AtelierStudio
    import SwiftUI
    import UniformTypeIdentifiers

    /// The tile area's reads of a page (decision 1190): the read under way and the last one that ended, so a new read
    /// empties the candidates as it starts and a read that ends after a newer one began is never taken, and no
    /// candidate of an earlier read, whose files are gone, is ever proposed.
    struct TileReads: Equatable {
        private(set) var current = 0
        private(set) var read: SurfaceTileRead?
        private(set) var isReading = false

        /// Starts a read: the last read's candidates go at once. Gives the read's number for `finish(_:id:)`.
        mutating func begin() -> Int {
            current += 1
            read = nil
            isReading = true
            return current
        }

        /// Takes a read that ended, when it is the newest begun; else changes nothing and gives false.
        mutating func finish(_ ended: SurfaceTileRead?, id: Int) -> Bool {
            guard id == current, isReading else { return false }
            read = ended
            isReading = false
            return true
        }

        /// Forgets every read, and any under way.
        mutating func discard() {
            current += 1
            read = nil
            isReading = false
        }

        /// Whether `candidate` is one of the newest read's.
        func holds(_ candidate: SwatchCandidate) -> Bool { read?.candidates.contains(candidate) ?? false }
    }

    /// The finish sheet's tile area under the Image row (decision 1190; the tiled-surfaces spec's "Finding the
    /// tiling"): a product page's field and Read; the page's swatch candidates as thumbnails, the best proposed first;
    /// the proposal in words, with the repeat drawn as a box over the swatch, or the planks' seams; Accept for a size
    /// counted from the swatch; Adjust…, which opens `TileCorrectionView`; a drop target when no swatch downloaded; and a
    /// floor's direction. Every proposal is stored as an original and a unit at once and put on the form as its image;
    /// nothing reaches the room or the layout until the sheet's Save.
    struct TileArea: View {
        let model: StudioModel
        let surface: TileSurface
        let kind: SurfaceKind
        let room: Room
        /// The form's image now.
        let image: SurfaceImage?
        /// The form's own, which a tile being made for it is begun with, so Save waits for it (decision 1947).
        let ticket: FinishSheetState.FormTicket
        /// Puts a stored tiled image on the form's row as it stands then; whether the row still took it.
        let enterImage: (SurfaceImage) -> Bool
        /// The page the sheet was opened to read, taken once.
        var takePageAddress: () -> String? = { nil }
        /// The page sent from Safari the sheet was opened to read, taken once (decision 1191).
        var takeSentPageID: () -> UUID? = { nil }
        @State private var address = ""
        @State private var reads = TileReads()
        @State private var thumbnails: [CGImage?] = []
        @State private var chosen: SwatchCandidate?
        @State private var form: TileForm?
        @State private var pixels: SwatchImage?
        @State private var shown: CGImage?
        @State private var problem: String?
        /// How many proposals, stores and reopenings run.
        @State private var working = 0
        @State private var isTargeted = false
        @State private var showsCorrection = false
        /// The direction last chosen, so a wall in line with another reads back as the one chosen.
        @State private var chosenDirection: TileForm.DirectionChoice?
        /// The page sent from Safari the newest read is of, when it is one: a tile stored from it is noted as its.
        @State private var sentID: UUID?
        /// How many proposals have been made, so each new one is scrolled into view.
        @State private var proposals = 0
        @Environment(\.studioColors) private var colors

        private var isWorking: Bool { working > 0 }

        /// The side of a candidate's thumbnail and the swatch preview's longest side, in points.
        nonisolated static let thumbnailSide: CGFloat = 44
        static let previewSize = CGSize(width: 220, height: 130)

        var body: some View {
            ScrollViewReader { proxy in content(proxy) }
        }

        /// The proposal's place, scrolled into view when a proposal is made, since the sheet's editor scrolls.
        static let proposalID = "tile-proposal"

        private func content(_ proxy: ScrollViewProxy) -> some View {
            VStack(alignment: .leading, spacing: 6) {
                if model.canReadSurfacePage || !model.sentSurfacePages.isEmpty { pageField }
                if !reads.isReading, let read = reads.read {
                    if read.candidates.isEmpty {
                        dropWell
                        Button(TileText.chooseSwatch, action: chooseSwatchFile)
                            .controlSize(.small)
                            .disabled(isWorking)
                    } else {
                        candidates(read)
                    }
                }
                if let problem {
                    Text(problem)
                        .font(.caption)
                        .foregroundStyle(colors.hard)
                        .fixedSize(horizontal: false, vertical: true)
                }
                if let form {
                    VStack(alignment: .leading, spacing: 6) { proposal(form) }
                        .id(Self.proposalID)
                }
            }
            .onChange(of: proposals) { proxy.scrollTo(Self.proposalID, anchor: .bottom) }
            .task {
                // A page sent from Safari the sheet was opened for (decision 1191), else `--surface-page`'s address,
                // read once as the sheet shows.
                if let id = takeSentPageID() {
                    await readSent(id)
                } else if model.canReadSurfacePage, let pending = takePageAddress() {
                    address = pending
                    await read()
                } else if form == nil, let tile = image?.tile {
                    await reopen(tile)
                }
                // A launch's read is done, and `--tile-correction` opens the correction view over its proposal
                // (decision 1192).
                if model.finishLaunchTileRead(), form != nil, pixels != nil { showsCorrection = true }
            }
            .onChange(of: image?.tile == nil) { _, untiled in
                // The image removed, or replaced by a stretched one: the tile is gone with it, and any being stored.
                if untiled { forgetProposal() }
            }
            .sheet(isPresented: $showsCorrection) {
                if let form, let pixels {
                    TileCorrectionView(
                        form: form, original: shown, pixelSize: (pixels.width, pixels.height),
                        onDone: { corrected in
                            showsCorrection = false
                            store(corrected)
                        },
                        onCancel: { showsCorrection = false })
                }
            }
        }

        // MARK: Reading the page

        private var pageField: some View {
            VStack(alignment: .leading, spacing: 4) {
                Text("Tile it from a product page")
                    .font(.caption)
                    .foregroundStyle(colors.secondaryText)
                if model.canReadSurfacePage { pageEntry }
                if !model.sentSurfacePages.isEmpty { sentPages }
                if let sentName {
                    Text(TileArea.sentLine(name: sentName))
                        .font(.caption)
                        .foregroundStyle(colors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }

        /// The pages sent from Safari and still waiting, by name and site (decision 1191).
        private var sentPages: some View {
            HStack(spacing: 6) {
                Menu("Choose a Sent Page…") {
                    ForEach(model.sentSurfacePages) { listing in
                        Button(TileArea.sentPageTitle(listing)) { Task { await readSent(listing.id) } }
                    }
                }
                .controlSize(.small)
                .fixedSize()
                .disabled(reads.isReading || isWorking)
                // The field shows the read's progress when there is one.
                if reads.isReading, !model.canReadSurfacePage { ProgressView().controlSize(.small) }
            }
        }

        /// The menu's item for a sent page: its name and its site.
        static func sentPageTitle(_ listing: WaitingListing) -> String { "\(listing.name) · \(listing.site)" }

        /// Under the field while a sent page's read is shown.
        static func sentLine(name: String) -> String {
            "From \(name), sent from Safari. Saving with its tile removes it from Waiting to import."
        }

        /// The sent page the newest read is of, by its name in the waiting list.
        private var sentName: String? {
            guard let sentID else { return nil }
            return model.waitingListings.first { $0.id == sentID }?.name
        }

        private var pageEntry: some View {
            HStack(spacing: 6) {
                TextField("Product page", text: $address, prompt: Text("Paste a product page"))
                    .labelsHidden()
                    .onSubmit { Task { await read() } }
                if reads.isReading {
                    ProgressView().controlSize(.small)
                } else {
                    Button("Read") { Task { await read() } }
                        .controlSize(.small)
                        .disabled(address.trimmingCharacters(in: .whitespaces).isEmpty || isWorking)
                }
            }
            .accessibilityLabel("Product page")
        }

        private func read() async {
            guard !reads.isReading, !isWorking else { return }
            let id = reads.begin()
            begin(sent: nil)
            switch await model.readSurfacePage(address, kind: kind) {
            case .success(let made): await take(made, problem: nil, id: id)
            case .failure(let error): await take(nil, problem: error.description, id: id)
            }
        }

        /// Reads a page sent from Safari from its waiting file, no page loaded (decision 1191).
        private func readSent(_ sent: UUID) async {
            guard !reads.isReading, !isWorking else { return }
            let id = reads.begin()
            begin(sent: sent)
            switch await model.readSentSurfacePage(sent, kind: kind) {
            case .success(let made): await take(made, problem: nil, id: id)
            case .failure(let error): await take(nil, problem: error.description, id: id)
            }
        }

        private func begin(sent: UUID?) {
            sentID = sent
            thumbnails = []
            chosen = nil
            problem = nil
        }

        /// Takes a read that ended, when it is the newest begun, and proposes its best candidate.
        private func take(_ ended: SurfaceTileRead?, problem failure: String?, id: Int) async {
            if let failure, id == reads.current {
                problem = failure
                sentID = nil
            }
            guard reads.finish(ended, id: id), let read = ended else { return }
            let images = read.candidates.map(\.image)
            thumbnails = await Task.detached(priority: .userInitiated) {
                images.map { SwatchImageCoder.cgImage($0.scaled(toFit: Int(TileArea.thumbnailSide * 2))) }
            }.value
            if let best = read.candidates.first { await choose(best) }
        }

        private func candidates(_ read: SurfaceTileRead) -> some View {
            ScrollView(.horizontal) {
                HStack(spacing: 6) {
                    ForEach(Array(read.candidates.enumerated()), id: \.offset) { index, candidate in
                        Button {
                            Task.immediate { await choose(candidate) }
                        } label: {
                            thumbnail(index < thumbnails.count ? thumbnails[index] : nil)
                                .overlay {
                                    RoundedRectangle(cornerRadius: 4)
                                        .strokeBorder(
                                            chosen == candidate ? colors.accent : colors.border,
                                            lineWidth: chosen == candidate ? 2 : 1)
                                }
                        }
                        .buttonStyle(.plain)
                        .disabled(isWorking)
                        .help(candidate.url?.lastPathComponent ?? "Swatch")
                        .accessibilityLabel("Swatch \(index + 1)\(chosen == candidate ? ", chosen" : "")")
                    }
                }
                .padding(2)
            }
            .frame(height: Self.thumbnailSide + 6)
        }

        private func thumbnail(_ image: CGImage?) -> some View {
            RoundedRectangle(cornerRadius: 4)
                .fill(colors.border.opacity(0.3))
                .overlay {
                    if let image {
                        Image(decorative: image, scale: 1).resizable().scaledToFill()
                    }
                }
                .croppedThumbnail(width: Self.thumbnailSide, height: Self.thumbnailSide, cornerRadius: 4)
        }

        private var dropWell: some View {
            RoundedRectangle(cornerRadius: 6)
                .strokeBorder(
                    isTargeted ? colors.accent : colors.border, style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])
                )
                .overlay {
                    Text(TileText.noSwatch)
                        .font(.caption)
                        .foregroundStyle(colors.secondaryText)
                        .multilineTextAlignment(.center)
                        .padding(6)
                }
                .frame(height: 56)
                .onDrop(of: [.fileURL, .image], isTargeted: $isTargeted) { providers in
                    guard !isWorking, let provider = providers.first else { return false }
                    if provider.canLoadObject(ofClass: URL.self) {
                        _ = provider.loadObject(ofClass: URL.self) { url, _ in
                            guard let url else { return }
                            Task { @MainActor in await propose(.file(url)) }
                        }
                        return true
                    }
                    let name = provider.suggestedName
                    provider.loadDataRepresentation(forTypeIdentifier: UTType.image.identifier) { data, _ in
                        guard let data else { return }
                        Task { @MainActor in await propose(.data(data, name: name)) }
                    }
                    return true
                }
                .accessibilityLabel(TileText.noSwatch)
        }

        /// The swatch from a panel, as a drop gives it (decision 1707).
        private func chooseSwatchFile() {
            let panel = NSOpenPanel()
            panel.allowedContentTypes = [.image]
            panel.allowsMultipleSelection = false
            guard !isWorking, panel.runModal() == .OK, let url = panel.url else { return }
            Task.immediate { await propose(.file(url)) }
        }

        // MARK: Proposing and storing

        /// Proposes a tile from one of the newest read's candidates; one from an earlier read is never proposed.
        private func choose(_ candidate: SwatchCandidate) async {
            guard !isWorking, reads.holds(candidate), let read = reads.read else { return }
            await making { work in
                chosen = candidate
                await take(
                    await model.proposeTile(from: candidate, reading: read.reading, page: read.page, surface: surface),
                    as: work)
            }
        }

        /// Proposes a tile from a dropped swatch, read with the page's reading when there is one.
        private func propose(_ source: SurfaceImageSource) async {
            guard !isWorking else { return }
            await making { work in
                chosen = nil
                await take(
                    await model.proposeTile(
                        from: source, reading: reads.read?.reading, page: reads.read?.page, surface: surface),
                    as: work)
            }
        }

        /// Runs `body` as a tile begun for the form, which the sheet's Save waits for; nothing when the form is gone.
        private func making(_ body: (FinishSheetState.ImageWork) async -> Void) async {
            guard let work = model.finishSheet?.beginImage(for: ticket) else { return }
            working += 1
            defer {
                working -= 1
                model.finishSheet?.endImage(work)
            }
            await body(work)
        }

        /// Takes a proposal and stores it.
        private func take(
            _ result: Result<(TileForm, SwatchImage), SurfaceImageError>, as work: FinishSheetState.ImageWork
        ) async {
            switch result {
            case .success(let (proposed, original)):
                // The image was removed, or another chosen, while the swatch was read.
                guard model.finishSheet?.takes(work) == true else { return }
                form = proposed
                pixels = original
                shown = await Self.drawn(original)
                problem = nil
                proposals += 1
                await storeNow(proposed, original: original, as: work)
            case .failure(let error):
                problem = error.description
            }
        }

        /// A stored tile opened again: its form and its original's pixels, so it can be accepted, turned or adjusted.
        private func reopen(_ tile: SurfaceTile) async {
            working += 1
            defer { working -= 1 }
            switch await model.originalPixels(of: tile) {
            case .success(let original):
                let surface = self.surface
                form = await Task.detached(priority: .userInitiated) {
                    TileForm.reopened(tile, pixels: original, surface: surface)
                }.value
                pixels = original
                shown = await Self.drawn(original)
            case .failure(let missing):
                problem = missing.description
            }
        }

        /// Shows `changed`, the form as the owner left it, and stores it. It is begun at once, so a Save pressed next waits
        /// for it, and it is stored though an earlier one still is: the newest stands (decision 1947).
        private func store(_ changed: TileForm) {
            form = changed
            guard let pixels else { return }
            Task.immediate { await making { await storeNow(changed, original: pixels, as: $0) } }
        }

        /// Stores the form's unit and puts the tiled image on the form; a form that makes no tile yet says why and
        /// stores nothing.
        private func storeNow(_ form: TileForm, original: SwatchImage, as work: FinishSheetState.ImageWork) async {
            if case .failure = form.tile() { return }
            switch await model.storeTile(form, original: original, as: work, enter: enterImage) {
            case .success(let image):
                guard let image else {
                    // Removed, or replaced by a stretched image: the proposal goes too, unless it is a newer one.
                    if self.form == form { forgetProposal() }
                    return
                }
                problem = nil
                // A tile from a page sent from Safari: a Save holding it removes the page (decision 1191).
                if let sentID { model.noteSentPageTile(sentID, image: image) }
            case .failure(let error):
                problem = error.description
            }
        }

        private func forgetProposal() {
            form = nil
            pixels = nil
            shown = nil
            chosen = nil
        }

        /// The original drawn for the preview and the correction view, at most 2,048 pixels on its long side, off the
        /// main actor.
        nonisolated private static func drawn(_ original: SwatchImage) async -> CGImage? {
            await Task.detached(priority: .userInitiated) {
                SwatchImageCoder.cgImage(original.scaled(toFit: 2_048))
            }.value
        }

        // MARK: The proposal

        @ViewBuilder
        private func proposal(_ form: TileForm) -> some View {
            if let pixels {
                TileSwatchPreview(form: form, image: shown, pixelSize: (pixels.width, pixels.height))
                    .frame(width: Self.previewSize.width, height: Self.previewSize.height)
            }
            switch form.tile() {
            case .success(let tile):
                Text(TileText.summary(tile)).font(.callout).foregroundStyle(colors.text)
            case .failure(let error):
                Text(error.description).font(.caption).foregroundStyle(colors.hard)
                    .fixedSize(horizontal: false, vertical: true)
                if image?.tile != nil {
                    Text(TileText.earlierTileKept).font(.caption).foregroundStyle(colors.secondaryText)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            if let plank = form.plank {
                Text(TileText.planks(count: plank.count, faceWidth: plank.faceWidth))
                    .font(.caption)
                    .foregroundStyle(colors.secondaryText)
            }
            ForEach(form.notes, id: \.self) { note in
                Text(note).font(.caption).foregroundStyle(colors.secondaryText)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if form.widthSource == .counted || form.heightSource == .counted {
                Text(TileText.unconfirmed).font(.caption).foregroundStyle(colors.soft)
                    .fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 6) {
                if form.widthSource == .counted || form.heightSource == .counted {
                    Button("Accept") {
                        var accepted = form
                        accepted.accept()
                        store(accepted)
                    }
                }
                Button("Adjust…") { showsCorrection = true }
                    .disabled(pixels == nil)
            }
            .controlSize(.small)
            .disabled(isWorking)
            if surface == .floor { direction(form) }
            Text(TileText.headsetShowsColor)
                .font(.caption)
                .foregroundStyle(colors.secondaryText)
                .fixedSize(horizontal: false, vertical: true)
        }

        /// A floor's direction: along the longest wall, the tile's default, or along one wall.
        private func direction(_ form: TileForm) -> some View {
            let choices = TileForm.directionChoices(in: room)
            let degrees = form.directionDegrees ?? SurfaceTile.floorDirection(of: room)
            func same(_ choice: TileForm.DirectionChoice) -> Bool { abs(choice.degrees - degrees) < 1e-9 }
            // The choice made, while the form still runs its way; else the first that runs the same way.
            let selected =
                chosenDirection.flatMap { same($0) ? $0.wallID : nil }
                ?? choices.first(where: same)?.wallID
            return Picker(
                "Runs",
                selection: Binding<String?>(
                    get: { selected },
                    set: { wallID in
                        guard let choice = choices.first(where: { $0.wallID == wallID }) else { return }
                        chosenDirection = choice
                        var turned = form
                        turned.directionDegrees = choice.degrees
                        store(turned)
                    })
            ) {
                ForEach(choices, id: \.wallID) { choice in
                    Text(choice.title).tag(choice.wallID)
                }
            }
            .controlSize(.small)
            .disabled(isWorking)
        }
    }

    /// The swatch with the repeat's box over it, or a plank floor's seams (decision 1190), the swatch fitted whole.
    struct TileSwatchPreview: View {
        let form: TileForm
        let image: CGImage?
        let pixelSize: (width: Int, height: Int)
        @Environment(\.studioColors) private var colors

        var body: some View {
            GeometryReader { proxy in
                let geometry = TileCropGeometry(
                    imageSize: pixelSize, viewSize: (Double(proxy.size.width), Double(proxy.size.height)))
                ZStack(alignment: .topLeading) {
                    if let image {
                        Image(decorative: image, scale: 1)
                            .resizable()
                            .interpolation(.medium)
                            .aspectRatio(contentMode: .fit)
                            .frame(width: proxy.size.width, height: proxy.size.height)
                    } else {
                        ProgressView().controlSize(.small)
                            .frame(width: proxy.size.width, height: proxy.size.height)
                    }
                    TileMarks(form: form, geometry: geometry, pixelSize: pixelSize)
                }
            }
            .background(colors.border.opacity(0.2))
            .clipShape(RoundedRectangle(cornerRadius: 4))
            .accessibilityElement()
            .accessibilityLabel(form.plank == nil ? "The swatch with its repeat marked" : "The swatch with its seams")
        }
    }

    /// The repeat's box, with the swatch outside it dimmed, and a plank floor's seams, drawn over a fitted swatch.
    struct TileMarks: View {
        let form: TileForm
        let geometry: TileCropGeometry
        let pixelSize: (width: Int, height: Int)
        @Environment(\.studioColors) private var colors

        var body: some View {
            let rect = geometry.viewRect(of: form.crop)
            let box = CGRect(x: rect.x, y: rect.y, width: rect.width, height: rect.height)
            let whole = geometry.viewRect(
                of: SurfaceTile.PixelRect(x: 0, y: 0, width: pixelSize.width, height: pixelSize.height))
            ZStack(alignment: .topLeading) {
                Path { path in
                    path.addRect(CGRect(x: whole.x, y: whole.y, width: whole.width, height: whole.height))
                    path.addRect(box)
                }
                .fill(colors.scrim, style: FillStyle(eoFill: true))
                if let plank = form.plank {
                    Path { path in
                        for seam in plank.seams {
                            let line = TileCropGeometry.seamLine(seam, plank: plank, imageSize: pixelSize)
                            path.move(
                                to: CGPoint(
                                    x: geometry.originX + line.start.x * geometry.scale,
                                    y: geometry.originY + line.start.y * geometry.scale))
                            path.addLine(
                                to: CGPoint(
                                    x: geometry.originX + line.end.x * geometry.scale,
                                    y: geometry.originY + line.end.y * geometry.scale))
                        }
                    }
                    .stroke(colors.soft, lineWidth: 1.5)
                }
                Path { $0.addRect(box) }
                    .stroke(colors.accent, lineWidth: 2)
            }
            .allowsHitTesting(false)
        }
    }
#endif
