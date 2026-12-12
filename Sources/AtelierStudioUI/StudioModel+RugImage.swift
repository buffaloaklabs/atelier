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
            guard canSetRugImage, let item = selectedRug else { return }
            let image: SurfaceImage
            switch await storeSurfaceImage(from: source) {
            case .success(let stored): image = stored
            case .failure(let error):
                rugImageProblem = error.description
                return
            }
            // The selection may have changed while the image was prepared.
            guard selectedRug?.id == item.id, canSetRugImage else { return }
            if let pieceID = item.pieceID {
                setRugPieceImage(image, of: pieceID)
                return
            }
            let draft = PieceDraft(
                name: source.baseName ?? Self.unnamedRugImage, kind: .rug, size: item.size, status: .considering,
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
            do {
                try pieceCatalog.setSurfaceImage(image, of: id)
                rugImageProblem = nil
            } catch {
                rugImageProblem = error.description
            }
            reloadPieces(readingPlacements: false)
        }

        // MARK: The piece sheet

        /// What the piece sheet says under its image: the rug's model is drawn in its place.
        var pieceSheetImageNote: String? {
            guard let state = pieceSheet, state.surfaceImage != nil else { return nil }
            let stored = state.pieceID.flatMap { id in pieces.first { $0.id == id } }
            return stored?.modelFile != nil || state.pendingModel != nil ? Self.rugModelIsDrawn : nil
        }

        /// Stores the image `source` holds as the piece sheet's, written to the piece on Save.
        func setPieceSheetImage(from source: SurfaceImageSource) async {
            guard let sheet = pieceSheet?.id else { return }
            let result = await storeSurfaceImage(from: source)
            guard var state = pieceSheet, state.id == sheet else { return }
            switch result {
            case .success(let image):
                state.surfaceImage = image
                state.imageProblem = nil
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
