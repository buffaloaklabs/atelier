#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import AtelierUSD
    import CoreGraphics
    import Foundation

    extension StudioModel {
        /// The capture sheet (decision 427): processing a capture into models, then turning the working model so its
        /// front faces +z, then the piece sheet with the model pending.
        struct CaptureSheetState: Equatable {
            enum Phase: Equatable {
                /// Building the models; Cancel stops it.
                case processing(CaptureProgress)
                /// Processing failed: why, and the phone's own model to fall back on, when the capture holds one.
                case failed(String, fallback: URL?)
                /// Turning the working model; the preview draws it.
                case placing(Placing)
                /// Writing the turned models and tracing the outline.
                case finishing
            }

            struct Placing: Equatable {
                /// The working model as made, before the turn, and the full one when processing made it.
                var working: URL
                var full: URL?
                var footprint: ModelFootprint
                /// The turn, counterclockwise from above, in [0, 360).
                var yawDegrees: Double = 0
                /// Set when the working model is the phone's own reduced-detail one.
                var isPhoneModel = false
                var skippedPhotos = 0
                /// How many triangles the working model draws (decision 1782).
                var triangles = 0
                /// The preview at `yawDegrees`, once drawn.
                var preview: CGImage?
                /// A listing's model before its finishes at `yawDegrees`, once drawn (decision 547).
                var before: CGImage?

                /// The size after the turn: width along x, depth along z, height.
                var size: ItemSize { footprint.size(turnedBy: yawDegrees) }

                static func == (lhs: Placing, rhs: Placing) -> Bool {
                    lhs.working == rhs.working && lhs.full == rhs.full && lhs.footprint == rhs.footprint
                        && lhs.yawDegrees == rhs.yawDegrees && lhs.isPhoneModel == rhs.isPhoneModel
                        && lhs.skippedPhotos == rhs.skippedPhotos && lhs.triangles == rhs.triangles
                        && (lhs.preview === rhs.preview)
                        && (lhs.before === rhs.before)
                }
            }

            var id = UUID()
            var source: PieceCapture
            var phase: Phase
            /// The piece sheet to return to with the model, or `nil` to open a new piece's.
            var returnTo: PieceSheetState?
            /// Where the job's files are written; removed when the sheet closes.
            var workFolder: URL
            var problem: String?
            /// What finishing a listing's model said (decision 545), shown under the hand line.
            var notes: [String] = []
            /// Set when the model came from a product page: the placing step's title asks for the front, and the turn
            /// is saved back to the catalog entry (decision 448).
            var listing: ListingAttachment?

            /// The size a listing's piece is saved at, which its models are scaled to when it is (decision 439): the
            /// piece sheet's width, depth and height where it has them, the page's, else the model's at the turn shown,
            /// as saving fills them (decision 681). `nil` off a listing, whose model keeps its own size.
            func pieceSize(for placing: Placing) -> ItemSize? {
                guard listing != nil else { return nil }
                let form = returnTo?.form
                return StudioModel.listingSize(
                    width: form?.meters(.width), depth: form?.meters(.depth), height: form?.meters(.height),
                    model: placing.size)
            }
        }

        /// A listing's piece size: the page's width, depth and height where it gives them, and the model's measure
        /// elsewhere, scaled evenly by how the given ones scale the model (their geometric mean), since a generated
        /// model is not to scale (decision 835). A page that gave only a bed's 38-inch height once left the generated
        /// model's 1 m length beside it, a stretch that saving refused after the piece was written.
        nonisolated static func listingSize(width: Double?, depth: Double?, height: Double?, model: ItemSize)
            -> ItemSize
        {
            let ratios = [(width, model.width), (depth, model.depth), (height, model.height)].compactMap {
                given, measured -> Double? in
                guard let given, given > 0, measured > 1e-9 else { return nil }
                return given / measured
            }
            let scale = ratios.isEmpty ? 1 : exp(ratios.map { log($0) }.reduce(0, +) / Double(ratios.count))
            return ItemSize(
                width: width ?? model.width * scale, depth: depth ?? model.depth * scale,
                height: height ?? model.height * scale)
        }

        /// A model imported for the piece sheet, attached when the piece is saved (decision 427).
        struct PendingModel: Equatable {
            /// The working model, turned, centered and on the floor; and the full one, the same, when there is one.
            var working: URL
            var full: URL?
            /// The working model's measured size after the turn.
            var size: ItemSize
            /// The plan outline in the model's own frame, before it is fitted to the piece's size; `nil` when none
            /// could be traced.
            var outline: [Vec2]?
            var outlineBounds: BoundsBox?
            var isPhoneModel: Bool
            var workFolder: URL
            /// How many triangles the working model draws (decision 1782).
            var triangles = 0
            /// Set for a model from a product page, whose house copies are written scaled to the saved piece's size.
            var listing: ListingAttachment? = nil
            /// Made from the owner's photo, so its measure is not the piece's size (decision 2103).
            var isFromPhoto = false

            struct BoundsBox: Equatable {
                var min: Vec2
                var max: Vec2
            }

            var workingBytes: Int64 { StudioModel.fileSize(working) }
            var fullBytes: Int64? { full.map(StudioModel.fileSize) }
        }

        nonisolated static func fileSize(_ url: URL) -> Int64 {
            ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.size] as? Int64) ?? 0
        }

        /// Whether Import Capture… may start: no capture sheet is up, nor another sheet that holds the window, no
        /// capture is being processed (one job at a time), and the piece sheet is not adding a model, which would end with
        /// the sheet away (decision 2007).
        var canImportCapture: Bool {
            // Not while the piece sheet's Save stores a crop, which a sheet set aside would leave unnamed (decision 1198).
            captureSheet == nil && captureTask == nil && sendState == nil && piecePicker == nil && designerSheet == nil
                && critiqueSheet == nil && !showsStyleGallery && pieceSheet?.isSaving != true
                && pieceSheet?.isAttaching != true && !isMovingHouse
        }

        /// Opens the capture sheet over `url`, from the piece sheet when one is up (whose form it returns to), else for
        /// a new piece. A source that cannot be read says why in a notice, or in the piece sheet.
        func importCapture(from url: URL) {
            guard canImportCapture else { return }
            let source: PieceCapture
            do {
                source = try PieceCapture.read(url)
            } catch {
                if pieceSheet != nil {
                    pieceSheet?.modelProblem = error.description
                } else {
                    notice = Notice(message: error.description)
                }
                return
            }
            let returnTo = closePieceSheetForCapture()
            let folder = FileManager.default.temporaryDirectory
                .appending(path: StudioModel.captureFolderPrefix + UUID().uuidString, directoryHint: .isDirectory)
            try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            switch source {
            case .model(let model):
                captureSheet = CaptureSheetState(
                    source: source, phase: .finishing, returnTo: returnTo, workFolder: folder)
                beginPlacing(working: model, full: nil, isPhoneModel: false, skippedPhotos: 0)
            case .objectCapture, .photos:
                captureSheet = CaptureSheetState(
                    source: source, phase: .processing(CaptureProgress()), returnTo: returnTo, workFolder: folder)
                startProcessing()
            }
        }

        /// The piece sheet closed as the capture takes its place, and the sheet to come back to. A description being read
        /// stops, and the sheet says so when it is back (decision 2007).
        @discardableResult
        func closePieceSheetForCapture() -> PieceSheetState? {
            extractionTask?.cancel()
            extractionTask = nil
            var returnTo = pieceSheet
            pieceSheet = nil
            if returnTo?.isExtracting == true {
                returnTo?.isExtracting = false
                returnTo?.extractionNotes = [PieceSheetText.readingStopped]
            }
            return returnTo
        }

        /// Processes the sheet's photos off the main actor into a medium and a full model, in one session.
        func startProcessing() {
            guard let sheet = captureSheet, let images = sheet.source.images else { return }
            guard let processor = captureProcessor else {
                captureSheet?.phase = .failed(
                    "Drawing Room was built without Object Capture.", fallback: sheet.source.phoneModel)
                return
            }
            let id = sheet.id
            let folder = sheet.workFolder
            let outputs: [CaptureDetail: URL] = [
                .medium: sheet.workFolder.appending(path: "medium.usdz"),
                .full: sheet.workFolder.appending(path: "full.usdz"),
            ]
            let progress: @Sendable (CaptureProgress) -> Void = { [weak self] update in
                Task { @MainActor in
                    guard let self, self.captureSheet?.id == id, case .processing = self.captureSheet?.phase else {
                        return
                    }
                    self.captureSheet?.phase = .processing(update)
                }
            }
            let task = Task.detached(priority: .userInitiated) {
                () -> Result<CaptureOutputs, CaptureProcessingError> in
                do throws(CaptureProcessingError) {
                    return .success(try await processor.process(images: images, outputs: outputs, progress: progress))
                } catch {
                    return .failure(error)
                }
            }
            captureTask = task
            captureWatcher = Task {
                let result = await task.value
                if captureTask == task { captureTask = nil }
                // A sheet closed while the session ran leaves its folder to be removed here, once the session can no
                // longer write to it.
                guard captureSheet?.id == id else {
                    try? FileManager.default.removeItem(at: folder)
                    return
                }
                switch result {
                case .success(let made):
                    guard let medium = made.models[.medium] else { return }
                    beginPlacing(
                        working: medium, full: made.models[.full], isPhoneModel: false,
                        skippedPhotos: made.skippedPhotos)
                case .failure(.canceled):
                    break
                case .failure(let error):
                    let fallback = captureSheet?.source.phoneModel
                    captureSheet?.phase = .failed(error.description, fallback: fallback)
                }
            }
        }

        /// Waits for the processing under way and what follows it (the measuring and the preview), for tests and
        /// screenshots; while a capture is processing this waits until it ends or is canceled.
        func waitForCapture() async {
            await captureWatcher?.value
            // A listing's finishing task starts the placing task in its place, so wait until the task stays the same.
            while let task = capturePlacingTask {
                await task.value
                if capturePlacingTask == task { break }
            }
            await capturePreviewTask?.value
        }

        /// Waits until processing reports some progress, for a screenshot of the sheet mid-run; at most 5 s.
        func waitForCaptureProgress() async {
            for _ in 0..<500 {
                if case .processing(let progress)? = captureSheet?.phase, progress.fraction > 0 { return }
                try? await Task.sleep(for: .milliseconds(10))
            }
        }

        /// Takes the phone's own model, after processing failed.
        func useFallbackModel() {
            guard let sheet = captureSheet, case .failed(_, let fallback?) = sheet.phase else { return }
            beginPlacing(working: fallback, full: nil, isPhoneModel: true, skippedPhotos: 0)
        }

        /// Measures the working model off the main actor and shows it for turning, at its starting turn
        /// (`ModelFootprint.startingTurn`).
        func beginPlacing(
            working: URL, full: URL?, isPhoneModel: Bool, skippedPhotos: Int, startingYaw: Double? = nil,
            before: URL? = nil
        ) {
            guard let id = captureSheet?.id else { return }
            captureSheet?.phase = .finishing
            capturePlacingTask = Task {
                let shape = await Task.detached(executorPreference: USDWork.executor, priority: .userInitiated) {
                    () -> Result<PieceModelShape, PieceModelError> in
                    do throws(PieceModelError) {
                        return .success(try PieceModelCheck.shape(modelAt: working))
                    } catch {
                        return .failure(error)
                    }
                }.value
                guard captureSheet?.id == id else { return }
                switch shape {
                case .success(let shape):
                    var placing = CaptureSheetState.Placing(
                        working: working, full: full, footprint: shape.footprint, isPhoneModel: isPhoneModel,
                        skippedPhotos: skippedPhotos, triangles: shape.triangles.count)
                    placing.yawDegrees = startingYaw.map(Angle.normalized) ?? shape.footprint.startingTurn()
                    captureSheet?.phase = .placing(placing)
                    // The preview shows the model as the normalizer will stand it, Z up turned to Y up and in meters,
                    // not as SceneKit reads the source's axis; at no turn, so the sheet's turn is the only one; and
                    // with its textures where SceneKit reads them (decision 680).
                    let folder = captureSheet?.workFolder ?? FileManager.default.temporaryDirectory
                    let previews = await Task.detached(executorPreference: USDWork.executor, priority: .userInitiated) {
                        () -> (ModelPreview?, ModelPreview?) in
                        (
                            ModelPreview.upright(modelAt: working, in: folder),
                            before.flatMap { ModelPreview.upright(modelAt: $0, in: folder) }
                        )
                    }.value
                    guard captureSheet?.id == id else { return }
                    capturePreview = previews.0
                    captureBeforePreview = previews.1
                    redrawCapturePreview()
                case .failure(let error):
                    let fallback = isPhoneModel ? nil : captureSheet?.source.phoneModel
                    captureSheet?.phase = .failed(error.description, fallback: fallback)
                }
            }
        }

        /// Turns the model by `degrees` more, counterclockwise from above.
        func turnCapture(by degrees: Double) {
            guard case .placing(var placing)? = captureSheet?.phase else { return }
            placing.yawDegrees = Angle.normalized(placing.yawDegrees + degrees)
            captureSheet?.phase = .placing(placing)
            redrawCapturePreview()
        }

        /// Turns the model back to how it was captured.
        func resetCaptureTurn() {
            guard case .placing(var placing)? = captureSheet?.phase else { return }
            placing.yawDegrees = 0
            captureSheet?.phase = .placing(placing)
            redrawCapturePreview()
        }

        /// Sets the turn to the nearest one that squares the model up with its box.
        func squareUpCapture() {
            guard case .placing(var placing)? = captureSheet?.phase else { return }
            placing.yawDegrees = placing.footprint.squaredUp(near: placing.yawDegrees)
            captureSheet?.phase = .placing(placing)
            redrawCapturePreview()
        }

        /// Draws the preview at the turn shown, off the main actor; a newer turn's drawing replaces an older one's.
        func redrawCapturePreview() {
            guard let preview = capturePreview, case .placing(let placing)? = captureSheet?.phase else { return }
            let yaw = placing.yawDegrees
            let id = captureSheet?.id
            let previous = capturePreviewTask
            capturePreviewTask = Task {
                await previous?.value
                guard captureSheet?.id == id, case .placing(var current)? = captureSheet?.phase,
                    current.yawDegrees == yaw
                else { return }
                let image = await preview.image(
                    turnedBy: yaw, size: CGSize(width: 440, height: 300), scale: 2)
                let before = await captureBeforePreview?.image(
                    turnedBy: yaw, size: CGSize(width: 150, height: 100), scale: 2)
                guard captureSheet?.id == id, case .placing(let latest)? = captureSheet?.phase,
                    latest.yawDegrees == yaw
                else { return }
                current = latest
                current.preview = image
                current.before = before
                captureSheet?.phase = .placing(current)
            }
        }

        /// Writes the turned models and traces the outline off the main actor, then returns to the piece sheet with the
        /// model pending: a new piece's sheet takes the measured size.
        func finishCapture() async {
            guard let sheet = captureSheet, case .placing(let placing) = sheet.phase else { return }
            captureSheet?.phase = .finishing
            let folder = sheet.workFolder
            let outcome = await Task.detached(executorPreference: USDWork.executor, priority: .userInitiated) {
                () -> Result<PendingModel, PieceModelNormalizeError> in
                do throws(PieceModelNormalizeError) {
                    let working = folder.appending(path: "piece.usdz")
                    let measured = try PieceModelNormalizer.write(
                        modelAt: placing.working, turnedBy: placing.yawDegrees, to: working)
                    var full: URL?
                    if let source = placing.full {
                        let target = folder.appending(path: "piece-full.usdz")
                        _ = try PieceModelNormalizer.write(modelAt: source, turnedBy: placing.yawDegrees, to: target)
                        full = target
                    }
                    let shape = try? PieceModelCheck.shape(modelAt: working)
                    let outline = shape.flatMap { PlanOutline.trace(triangles: $0.triangles) }
                    let bounds = shape.map { PendingModel.BoundsBox(min: $0.bounds.min, max: $0.bounds.max) }
                    return .success(
                        PendingModel(
                            working: working, full: full, size: measured.bounds, outline: outline,
                            outlineBounds: bounds, isPhoneModel: placing.isPhoneModel, workFolder: folder,
                            triangles: placing.triangles))
                } catch {
                    return .failure(error)
                }
            }.value
            guard captureSheet?.id == sheet.id else { return }
            switch outcome {
            case .failure(let error):
                captureSheet?.phase = .placing(placing)
                captureSheet?.problem = error.description
            case .success(var pending):
                captureSheet = nil
                capturePreview = nil
                if var listing = sheet.listing {
                    // The owner's turn and the outline in the turned frame go back to the catalog entry once the
                    // piece is saved, never before (decision 835).
                    listing.yawDegrees = placing.yawDegrees
                    pending.listing = listing
                }
                var state = sheet.returnTo ?? PieceSheetState(pieceID: nil, form: PieceForm(unit: preferredPieceUnit))
                // A model made from the owner's photo has a size of its own making, so the fields stay empty for the
                // owner's (decision 2103).
                let fromPhoto = state.listingRowID.flatMap(listingRow)?.isFromPhotos == true
                if fromPhoto {
                    pending.isFromPhoto = true
                    state.extractionNotes = [PhotoPieceText.typeTheSize]
                }
                if state.pieceID == nil, !fromPhoto {
                    let unit = state.form.unit
                    // A page's dimensions stand over the model's measure, which the piece's size then scales; a size
                    // the page did not give is the model's scaled as the given ones scale it (decision 835).
                    let size =
                        pending.listing == nil
                        ? pending.size
                        : StudioModel.listingSize(
                            width: state.form.meters(.width), depth: state.form.meters(.depth),
                            height: state.form.meters(.height), model: pending.size)
                    for (field, value) in [
                        (PieceForm.Field.width, size.width), (.depth, size.depth), (.height, size.height),
                    ] where pending.listing == nil || state.form.text(field).isEmpty {
                        state.form.set(field, to: PieceForm.format(value, in: unit))
                    }
                }
                if let old = state.pendingModel, old.workFolder != pending.workFolder {
                    try? FileManager.default.removeItem(at: old.workFolder)
                }
                state.pendingModel = pending
                state.modelProblem = nil
                state.id = UUID()
                pieceSheet = state
                resumePieceSheetArt()
            }
        }

        /// Closes the capture sheet: stops the processing, removes its files, and goes back to the piece sheet it
        /// came from, if any.
        func cancelCapture() {
            let ending = retexture?.target == .placing ? dismissRetexture() : nil
            let processing = captureTask
            processing?.cancel()
            guard let sheet = captureSheet else { return }
            captureSheet = nil
            capturePreview = nil
            // While the session winds down the watcher removes the folder; otherwise it goes now.
            if processing == nil {
                if let ending {
                    // A retexture still ending works in the sheet's folder (decision 1610).
                    Task {
                        await ending.value
                        try? FileManager.default.removeItem(at: sheet.workFolder)
                    }
                } else {
                    try? FileManager.default.removeItem(at: sheet.workFolder)
                }
            }
            if let returnTo = sheet.returnTo {
                pieceSheet = returnTo
                resumePieceSheetArt()
            }
        }

        /// Removes the work folders of the capture sheet and of a piece sheet's pending model, for the quit (decision
        /// 427); a folder being written by a session still running is left to the next launch's sweep.
        func removeCaptureFolders() {
            if captureTask == nil, let folder = captureSheet?.workFolder {
                try? FileManager.default.removeItem(at: folder)
            }
            for row in listingRows where listingTasks[row.id] == nil && row.phase != .placing {
                try? FileManager.default.removeItem(at: row.workFolder)
            }
            if let folder = pieceSheet?.pendingModel?.workFolder { try? FileManager.default.removeItem(at: folder) }
            for id in attachRetries.keys { discardAttachRetry(of: id) }
        }

        /// Lets go of the model kept for `id`'s Try Again, with its work folder.
        func discardAttachRetry(of id: String) {
            guard let kept = attachRetries.removeValue(forKey: id) else { return }
            try? FileManager.default.removeItem(at: kept.workFolder)
        }

        /// Try Again: attaches the model a capture left for `id` once more, fitted to the piece as it is now (decision
        /// 1852). Nothing while another model is being attached.
        func retryAttach(of id: String) {
            guard !refusesWhileHouseMoves() else { return }
            guard attachesUnderWay == 0, let piece = pieces.first(where: { $0.id == id }),
                let kept = attachRetries.removeValue(forKey: id)
            else { return }
            startAttach(kept, to: piece)
        }

        /// Starts attaching `pending` to `piece`, in place of a model kept for it, once any model still being added to
        /// the piece is in, so the newest is the one it keeps (decision 2012).
        func startAttach(_ pending: PendingModel, to piece: Piece) {
            discardAttachRetry(of: piece.id)
            attachProblems[piece.id] = nil
            pendingAttach = attach(to: piece.id) { [self] in
                // The attach waited for may have kept its own model, and the piece may have been saved again meanwhile.
                discardAttachRetry(of: piece.id)
                attachProblems[piece.id] = nil
                await attachPending(pending, to: pieces.first { $0.id == piece.id } ?? piece)
            }
        }

        /// Whether a model is being added to piece `id`, by a save or a drop, whether or not its sheet is up.
        func isAttachingModel(to id: String) -> Bool { attaches[id] != nil }

        /// Runs `work`, which adds a model to piece `id`, after the one under way for it.
        func attach(to id: String, _ work: @escaping @MainActor () async -> Void) -> Task<Void, Never> {
            let token = UUID()
            let earlier = attaches[id]?.task
            attachesUnderWay += 1
            let task = Task {
                await earlier?.value
                await work()
                attachesUnderWay -= 1
                if attaches[id]?.token == token { attaches[id] = nil }
            }
            attaches[id] = (token, task)
            return task
        }

        /// The prefix of every capture's work folder in the temporary directory.
        nonisolated static let captureFolderPrefix = "DrawingRoom-capture-"

        /// Removes work folders an earlier launch left (a crash, a quit during processing) once they are older than
        /// `age`, so another running copy's folder is never taken (decision 427).
        nonisolated static func sweepCaptureFolders(
            in directory: URL = FileManager.default.temporaryDirectory, olderThan age: TimeInterval = 6 * 3600,
            now: Date = Date()
        ) {
            let names = (try? FileManager.default.contentsOfDirectory(atPath: directory.path)) ?? []
            for name in names where name.hasPrefix(captureFolderPrefix) || name.hasPrefix(listingFolderPrefix) {
                let url = directory.appending(path: name, directoryHint: .isDirectory)
                guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                    attributes[.type] as? FileAttributeType == .typeDirectory,
                    let modified = attributes[.modificationDate] as? Date, now.timeIntervalSince(modified) > age
                else { continue }
                try? FileManager.default.removeItem(at: url)
            }
        }

        /// Attaches a pending model to the piece just saved: the working model, the full one, and the outline fitted to
        /// the piece's size; off the main actor, as `attachModel` copies.
        func attachPending(_ pending: PendingModel, to piece: Piece) async {
            let catalog = pieceCatalog
            let services = listingServices
            let outcome = await Task.detached(executorPreference: USDWork.executor, priority: .userInitiated) {
                () -> String? in
                guard var listing = pending.listing else {
                    return StudioModel.attach(pending, to: piece.id, in: catalog)
                }
                // A finished model is baked again at the piece's size, so its fabric tiles at its real width
                // (decision 552); a bake that fails keeps the one placed.
                if !listing.applied.isEmpty, let services {
                    let finish = await ListingJob.finish(
                        listing.entry, selection: listing.selection, listing: listing.listing, kind: listing.kind,
                        mirror: listing.mirrored, parts: listing.parts, services: services,
                        workFolder: pending.workFolder,
                        placement: FinishRequest.Placement(yawDegrees: listing.yawDegrees, size: piece.size))
                    if let model = finish.model, finish.applied == listing.applied {
                        listing.sourceWorking = model.working
                        listing.sourceFull = model.full
                    }
                }
                // A listing's house copies are the entry's models turned and scaled to the piece's size (decision 439).
                let copies: (working: URL, full: URL?, fullProblem: String?)
                do throws(PieceModelNormalizeError) {
                    copies = try StudioModel.scaledCopies(of: listing, size: piece.size, into: pending.workFolder)
                } catch {
                    return "The model was not attached to \(piece.id): \(error.description)"
                }
                var scaled = pending
                scaled.working = copies.working
                scaled.full = copies.full
                let shape = try? PieceModelCheck.shape(modelAt: copies.working)
                scaled.outline = shape.flatMap { PlanOutline.trace(triangles: $0.triangles) }
                scaled.outlineBounds = shape.map { PendingModel.BoundsBox(min: $0.bounds.min, max: $0.bounds.max) }
                let attached = StudioModel.attach(scaled, to: piece.id, in: catalog)
                if attached == nil, let problem = copies.fullProblem {
                    return "The model was attached to \(piece.id), but not its full-detail model (\(problem))."
                }
                return attached
            }.value
            // A capture's model is minutes of work, so its folder stays for Try Again (decision 1852); a product page's
            // is in the product catalog.
            if outcome != nil, pending.listing == nil, FileManager.default.fileExists(atPath: pending.working.path) {
                attachRetries[piece.id] = pending
            } else {
                let folder = pending.workFolder
                await Task.detached { try? FileManager.default.removeItem(at: folder) }.value
            }
            // A model that did not attach, or attached without its full-detail model, is said in the piece's sheet
            // until a model attaches again, as well as in the notice (decision 835).
            if let outcome {
                let isKept = attachRetries[piece.id] != nil
                notice = Notice(message: isKept ? "\(outcome) \(PieceSheetText.attachKept)" : outcome)
            }
            attachProblems[piece.id] = outcome
            // The house has the retexture kept, so it need not be downloaded again (decision 1610).
            if outcome == nil, let paid = pending.listing?.retexturePending { services?.catalog.forgetPending(paid) }
            reloadPieces(readingPlacements: false)
            await waitForModelChecks()
        }

        /// Attaches the working model, then the outline fitted to the piece's size (cheap, and traced from that
        /// model), then the full model; `nil` when all went in, else a sentence saying what did and did not. The
        /// working model replacing an earlier one clears the earlier outline and full model (decision 421), so a
        /// trace that failed leaves the box drawn, never an earlier model's outline.
        nonisolated static func attach(_ pending: PendingModel, to id: String, in catalog: PieceCatalog) -> String? {
            let attached: Piece
            do {
                attached = try catalog.attachModel(from: pending.working, to: id)
            } catch {
                return "The model was not attached to \(id): \(error.description)"
            }
            var missing: [String] = []
            if let outline = pending.outline, let bounds = pending.outlineBounds {
                let fitted = PlanOutline.fitted(outline, from: (bounds.min, bounds.max), to: attached.size)
                do {
                    try catalog.setPlanOutline(fitted, of: id)
                } catch {
                    missing.append("its plan outline (\(error.description))")
                }
            }
            if let full = pending.full {
                do {
                    try catalog.attachFullModel(from: full, to: id)
                } catch {
                    missing.append("its full-detail model (\(error.description))")
                }
            }
            guard !missing.isEmpty else { return nil }
            return "The model was attached to \(id), but not "
                + missing.joined(separator: " or ") + "."
                + (pending.listing == nil ? "" : " Import it again to add them.")
        }
    }
#endif
