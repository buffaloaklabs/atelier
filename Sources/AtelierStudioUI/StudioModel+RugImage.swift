#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation

    /// A rug's image (decision 827): its piece's, set from the inspector's row or the piece sheet. On a rug that names
    /// a piece, entering, turning or removing the image is a catalog edit, with no undo, as any edit of a piece is. On
    /// a rug that names none, entering an image makes it a piece in one step: a rug piece of the item's size, under
    /// consideration, named for the image's file, is added to the catalog, and the item is given it by `setPiece`, the
    /// one undoable step; undo leaves the piece in the catalog.
    extension StudioModel {
        /// What the inspector says under a rug that names no piece.
        static let rugImageMakesAPiece = "Adding an image makes this rug a piece in the catalog."
        /// What the inspector says on a locked rug that names no piece.
        static let unlockToAddAnImage = "Unlock to add an image."
        /// What the piece sheet says when a rug piece with a model has an image.
        static let rugModelIsDrawn = "The rug's model is drawn, so this image is kept but not shown."
        /// A rug piece's name when the image has none.
        static let unnamedRugImage = "Rug image"

        /// The selected item, when it is a rug.
        var selectedRug: PlacedItem? {
            guard let id = selectedItemID, let item = session?.layout.item(id), item.kind == .rug else { return nil }
            return item
        }

        /// The selected rug's piece's image.
        var selectedRugImage: SurfaceImage? {
            guard selectedRug != nil else { return nil }
            return selectedPiece?.surfaceImage
        }

        /// Whether the selected rug may take an image: it names a piece the catalog holds, or a piece may be chosen
        /// for it now.
        var canSetRugImage: Bool {
            guard let item = selectedRug, !isWritingHouse else { return false }
            if item.pieceID != nil { return selectedPiece != nil }
            return canChoosePiece
        }

        /// Stores the image `source` holds and gives it to the selected rug: to its piece, or, for a rug that names
        /// none, to a new rug piece the item is then given in one undoable step.
        func setRugImage(from source: SurfaceImageSource) async {
            guard canSetRugImage, let item = selectedRug, let variant = activeVariant, let room = selectedRoom else {
                return
            }
            rugImagesUnderWay += 1
            defer { rugImagesUnderWay -= 1 }
            let image: SurfaceImage
            switch await storeSurfaceImage(from: source) {
            case .success(let stored): image = stored
            case .failure(let error):
                rugImageProblem = error.description
                return
            }
            // The rug as it stands now, after every edit queued while the image was prepared (the review's finding
            // 6): gone, nothing; given a piece meanwhile, that piece takes the image; still plain, a new piece.
            await waitForQueuedCommits()
            guard selectedRoom == room, activeVariant == variant, let current = session?.layout.item(item.id),
                current.kind == .rug
            else { return }
            if let pieceID = current.pieceID {
                setRugPieceImage(image, of: pieceID)
                return
            }
            guard !current.locked else {
                rugImageProblem = Self.unlockToAddAnImage
                return
            }
            let draft = PieceDraft(
                name: source.baseName ?? Self.unnamedRugImage, kind: .rug, size: current.size, status: .considering,
                surfaceImage: image)
            let piece: Piece
            do {
                piece = try pieceCatalog.add(draft)
            } catch {
                rugImageProblem = error.description
                return
            }
            rugImageProblem = nil
            reloadPieces(readingPlacements: false)
            await apply(.setPiece(itemID: item.id, piece: PieceAssignment(piece)))
            if let selectedRoom { refreshPlacements(ofRoom: selectedRoom) }
        }

        /// Turns the selected rug's image a quarter turn clockwise: a catalog edit.
        func turnRugImage() async {
            guard let pieceID = selectedRug?.pieceID, let image = selectedRugImage else { return }
            setRugPieceImage(image.turned(), of: pieceID)
        }

        /// Removes the selected rug's image from its piece: a catalog edit. The file stays in `images/`.
        func removeRugImage() async {
            guard let pieceID = selectedRug?.pieceID, selectedRugImage != nil else { return }
            setRugPieceImage(nil, of: pieceID)
        }

        private func setRugPieceImage(_ image: SurfaceImage?, of id: String) {
            guard !refusesWhileHouseMoves() else { return }
            do {
                try pieceCatalog.setSurfaceImage(image, of: id)
                rugImageProblem = nil
            } catch {
                rugImageProblem = error.description
            }
            reloadPieces(readingPlacements: false)
        }

        // MARK: The canvas (decision 828)

        /// Each rug item's image in `layout`, by item ID: the image of the piece it names, when that piece has one and
        /// no model, since a model is drawn in its place.
        func rugImages(for layout: Layout) -> [String: SurfaceImage] {
            PlanPieces.rugImages(in: layout, pieces: pieces)
        }

        /// The rugs' images the main canvas draws, for the layout the drawn scene shows: each decoded one; one still
        /// decoding is left out until it is, and a missing one draws its rug plainly and asks iCloud Drive for
        /// `images/` once per file this launch, then is tried again.
        func canvasRugImages() -> [String: PlanCanvas.RugImage] {
            guard let layout = dragSceneLayout ?? session?.layout else { return [:] }
            var drawn: [String: PlanCanvas.RugImage] = [:]
            for (id, image) in rugImages(for: layout) {
                guard let item = layout.item(id) else { continue }
                if let decoded = surfaceImageCache.image(for: image, in: surfaceImageLibrary) {
                    imagesAskedFor.remove(image.fileName)
                    drawn[id] = PlanCanvas.RugImage(image: decoded, quarterTurns: image.quarterTurns, item: item)
                } else if surfaceImageCache.isMissing(image) {
                    askForImage(image)
                }
            }
            return drawn
        }

        /// Asks iCloud Drive for `image`'s file once while it is missing, then lets the cache try it again. A file
        /// this Mac does not know of yet asks for nothing; the cache looks for it again until it arrives (the review's
        /// finding 1), and once it is drawn it may be asked for again should it go missing.
        private func askForImage(_ image: SurfaceImage) {
            guard imagesAskedFor.insert(image.fileName).inserted else { return }
            let cloud = houseCloud
            let file = surfaceImageLibrary.url.appending(path: image.fileName)
            imageDownloads.append(
                Task {
                    try? await cloud.download(files: [file], timeout: Self.imageDownloadWait)
                    surfaceImageCache.forgetMissing(image)
                })
        }

        /// What a sheet or the inspector shows for an image whose file is not on this Mac yet, in place of a spinner.
        func surfaceImageProblem(_ image: SurfaceImage?) -> String? {
            guard let image, surfaceImageCache.isMissing(image) else { return nil }
            return SurfaceImageProblem.missing(fileName: image.fileName).description
        }

        /// Waits for the images' decodes and iCloud asks started so far, and the decodes those lead to.
        func waitForSurfaceImages() async {
            while true {
                await surfaceImageCache.waitForDecodes()
                guard !imageDownloads.isEmpty else { return }
                let started = imageDownloads
                imageDownloads = []
                for download in started { await download.value }
            }
        }

        /// Starts decoding every image the window shows now, the canvas's rugs and the open sheets', and waits for
        /// them, for `--screenshot`.
        func prepareSurfaceImages() async {
            var shown: [SurfaceImage] = []
            if let state = finishSheet {
                let surfaces = state.target == .room ? roomSurfaces : proposedSurfaces
                shown += [surfaces?.walls?.image].compactMap { $0 }
                shown += surfaces?.wallFinishes.compactMap(\.finish.image) ?? []
            }
            if let image = pieceSheet?.surfaceImage { shown.append(image) }
            if let image = selectedRugImage { shown.append(image) }
            for image in shown { _ = surfaceImageCache.image(for: image, in: surfaceImageLibrary) }
            _ = canvasRugImages()
            await waitForSurfaceImages()
            // A missing file asked for again after the download: its second look.
            _ = canvasRugImages()
            await waitForSurfaceImages()
        }

        // MARK: Launch (decision 829)

        /// Gives the room's walls (`"walls"`) or one wall a made-up wallpaper, and the rug `rug` a made-up rug image,
        /// both drawn by `SampleSurfaceImages`, as `--wall-image` and `--rug-image` ask. The wall's image is a room
        /// answer; the rug's goes through `setRugImage`, so a plain rug becomes the piece `made-up-rug`, and the
        /// selection is put back after. A wall or item the layout lacks, or an item that is not a rug, is refused with
        /// the notice.
        func applyLaunchImages(wall: String?, rug: String?) async {
            if let wall {
                guard let room = session?.room.room, wall == "walls" || room.wall(wall) != nil else {
                    notice = Notice(message: "--wall-image: the room has no wall \(wall).")
                    return
                }
                switch await storeSurfaceImage(from: .data(SampleSurfaceImages.wallpaper(), name: "made-up-wallpaper"))
                {
                case .failure(let error):
                    notice = Notice(message: error.description)
                    return
                case .success(let image):
                    let finish = SurfaceFinish(kind: .paint, name: "Made-up wallpaper", source: .image, image: image)
                    let start = roomSurfaces
                    var surfaces = start ?? RoomSurfaces()
                    if wall == "walls" {
                        surfaces.walls = finish
                    } else {
                        var own = surfaces.wallFinishes.filter { $0.wallID != wall }
                        own.append(WallFinish(wallID: wall, finish: finish))
                        let order = room.walls.map(\.id)
                        surfaces.wallFinishes = own.sorted {
                            (order.firstIndex(of: $0.wallID) ?? 0) < (order.firstIndex(of: $1.wallID) ?? 0)
                        }
                    }
                    await setRoomSurfaces(surfaces, replacing: start)
                }
            }
            if let rug {
                guard let item = session?.layout.item(rug), item.kind == .rug else {
                    notice = Notice(message: "--rug-image: \(rug) is not a rug in this layout.")
                    return
                }
                let kept = selection
                selectedItemID = item.id
                await setRugImage(from: .data(SampleSurfaceImages.rug(), name: "made-up-rug.png"))
                await waitForQueuedCommits()
                selection = kept
                if let problem = rugImageProblem { notice = Notice(message: problem) }
            }
        }

        // MARK: The piece sheet

        /// What the piece sheet says under a rug's image: the rug's model is drawn in its place. Wall art says the
        /// reverse, in the model area (`pieceSheetModelNote`, decision 1198).
        var pieceSheetImageNote: String? {
            guard let state = pieceSheet, state.form.kind == .rug, state.surfaceImage != nil else { return nil }
            let stored = state.pieceID.flatMap { id in pieces.first { $0.id == id } }
            return stored?.modelFile != nil || state.pendingModel != nil ? Self.rugModelIsDrawn : nil
        }

        /// Stores the image `source` holds as the piece sheet's, written to the piece on Save. On wall art it opens
        /// the crop instead, and nothing is stored until Save (`setPieceSheetArt`, decision 1198).
        func setPieceSheetImage(from source: SurfaceImageSource) async {
            guard let sheet = pieceSheet?.id, pieceSheet?.isSaving != true else { return }
            if pieceSheet?.form.kind == .wallArt {
                await setPieceSheetArt(from: source)
                return
            }
            // Save waits for it, and only the latest photo entered is kept, as wall art's is (decision 2009).
            let request = UUID()
            pieceSheet?.artRequest = request
            pieceSheet?.artSource = source
            let result = await storeSurfaceImage(from: source)
            guard var state = pieceSheet, state.id == sheet, state.artRequest == request else { return }
            state.artRequest = nil
            state.artSource = nil
            switch result {
            case .success(let image):
                state.surfaceImage = image
                state.imageProblem = nil
                // A crop left open from wall art gives way to the image stored now.
                if state.art != nil {
                    state.art = nil
                    clearPieceSheetArtImages()
                }
            case .failure(let error):
                state.imageProblem = error.description
            }
            state.saveProblem = nil
            pieceSheet = state
        }

        /// Turns the sheet's image a quarter turn clockwise.
        func turnPieceSheetImage() {
            guard var state = pieceSheet, let image = state.surfaceImage else { return }
            state.surfaceImage = image.turned()
            pieceSheet = state
        }

        /// Takes the image off the sheet; the piece loses it on Save.
        func removePieceSheetImage() {
            guard var state = pieceSheet else { return }
            state.surfaceImage = nil
            state.imageProblem = nil
            state.saveProblem = nil
            pieceSheet = state
        }
    }
#endif
