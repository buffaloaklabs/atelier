#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import CoreGraphics
    import Foundation

    /// A wall art photo in the piece sheet and its proposed crop (decision 1198): the photos read, best first, the one
    /// chosen and its crop in that photo's prepared pixels. Nothing is written until Save.
    struct ArtCropState: Equatable {
        /// Best first; one for a dropped photo.
        var candidates: [ArtCandidate]
        var chosen: Int
        /// In `candidates[chosen].prepared`'s pixels.
        var crop: SurfaceTile.PixelRect
    }

    /// The wall art crop's photos drawn for the sheet (decision 1198): the chosen photo, and a thumbnail of each when
    /// there are several, for the sheet whose `id` is `sheet`.
    struct ArtImages {
        var sheet: UUID
        var chosen: Int
        var preview: CGImage?
        var thumbnails: [CGImage]
    }

    /// The piece sheet's wall art image (decision 1198). A photo entered on wall art is read off the main actor by
    /// `ArtImageReader`, which finds the artwork and proposes its crop; the sheet shows the crop to correct, and Save
    /// crops the photo and stores only the crop, then saves the piece. The photo is held in memory until then: Cancel
    /// or Remove writes nothing. A stored image is shown as a rug's is, with Turn, and is never cropped again.
    extension StudioModel {
        /// The long side, in pixels, the chosen photo is drawn at for the sheet.
        nonisolated static let artPreviewSide = 1024
        /// The long side, in pixels, of each candidate's thumbnail.
        nonisolated static let artThumbnailSide = 96

        // MARK: Entering a photo

        /// A photo for a wall art piece: read off the main actor by `ArtImageReader`, its crop proposed; a failure sets
        /// `imageProblem` in the file's words.
        func setPieceSheetArt(from source: SurfaceImageSource) async {
            guard var asked = pieceSheet, !asked.isSaving else { return }
            let sheet = asked.id
            // Only the latest photo entered is kept: an older one read more slowly is dropped when it lands.
            let request = UUID()
            asked.artRequest = request
            asked.artSource = source
            pieceSheet = asked
            let reader = ArtImageReader(preparer: surfaceImagePreparer, coder: swatchCoder)
            let result = await Task.detached(priority: .userInitiated) {
                await reader.candidate(from: source)
            }.value
            guard var state = pieceSheet, state.id == sheet, state.artRequest == request else { return }
            state.artRequest = nil
            state.artSource = nil
            pieceSheet = state
            switch result {
            case .success(let candidate):
                proposePieceSheetArt([candidate])
            case .failure(let error):
                state.imageProblem = error.description
                state.saveProblem = nil
                pieceSheet = state
            }
        }

        /// The piece sheet back from a capture (decisions 1199 and 2009): a photo, wall art's or a rug's, whose read the
        /// capture set aside is read again, and a crop's photos are drawn again for the sheet as it now is, so neither is
        /// left waiting.
        func resumePieceSheetArt() {
            guard let state = pieceSheet else { return }
            if state.artRequest != nil, let source = state.artSource {
                artResumeTask = Task { await self.setPieceSheetImage(from: source) }
            } else if state.art != nil {
                drawPieceSheetArt(thumbnails: true)
            }
        }

        /// Waits for a photo read again after a capture, for tests.
        func waitForResumedPieceSheetArt() async {
            await artResumeTask?.value
            await waitForPieceSheetArtPreview()
        }

        /// Opens the crop on `candidates`, best first, the first chosen with its finding's crop. The piece takes the
        /// first photo's name when it has none; its size is never changed.
        func proposePieceSheetArt(_ candidates: [ArtCandidate]) {
            guard var state = pieceSheet, let first = candidates.first, !state.isSaving else { return }
            state.art = ArtCropState(candidates: candidates, chosen: 0, crop: first.finding.crop)
            state.imageProblem = nil
            state.saveProblem = nil
            if state.form.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let name = first.name {
                state.form.name = name
            }
            pieceSheet = state
            drawPieceSheetArt(thumbnails: true)
        }

        /// Another candidate, with its own finding's crop.
        func choosePieceSheetArt(_ index: Int) {
            guard var state = pieceSheet, var art = state.art, art.candidates.indices.contains(index),
                index != art.chosen, !state.isSaving
            else { return }
            art.chosen = index
            art.crop = art.candidates[index].finding.crop
            state.art = art
            pieceSheet = state
            drawPieceSheetArt(thumbnails: false)
        }

        /// The crop dragged by hand, held inside the photo and at least `TileCropGeometry.minimumSide` pixels on each
        /// side, so a crop that would keep nothing is never stored as the whole photo without a word.
        func dragPieceSheetArtCrop(_ crop: SurfaceTile.PixelRect) {
            guard var state = pieceSheet, var art = state.art, !state.isSaving else { return }
            let prepared = art.candidates[art.chosen].prepared
            art.crop = Self.held(crop, width: prepared.pixelWidth, height: prepared.pixelHeight)
            state.art = art
            state.saveProblem = nil
            pieceSheet = state
        }

        /// Takes the photo off the sheet; nothing was stored.
        func removePieceSheetArt() {
            guard var state = pieceSheet, state.art != nil, !state.isSaving else { return }
            state.art = nil
            state.imageProblem = nil
            state.saveProblem = nil
            pieceSheet = state
            clearPieceSheetArtImages()
        }

        /// `crop` inside a `width` × `height` photo, at least `TileCropGeometry.minimumSide` pixels on each side (or
        /// the photo's side, when it is smaller); as it is when the photo's size is unknown.
        static func held(_ crop: SurfaceTile.PixelRect, width: Int, height: Int) -> SurfaceTile.PixelRect {
            guard width > 0, height > 0 else { return crop }
            let cropWidth = min(max(crop.width, min(TileCropGeometry.minimumSide, width)), width)
            let cropHeight = min(max(crop.height, min(TileCropGeometry.minimumSide, height)), height)
            let x = min(max(crop.x, 0), width - cropWidth)
            let y = min(max(crop.y, 0), height - cropHeight)
            return SurfaceTile.PixelRect(x: x, y: y, width: cropWidth, height: cropHeight)
        }

        // MARK: Saving

        /// With `art` set: crops and stores it (`ArtImageReader.cropped`, then `SurfaceImageLibrary.store`) off the
        /// main actor, sets `surfaceImage`, clears `art`, then `savePieceForm()`. A storing failure sets `imageProblem` and
        /// saves nothing. Without `art`: `savePieceForm()`. A form that does not validate stores nothing either, and
        /// says so as `savePiece()` does. While a photo is still being read nothing is saved, since the piece would be
        /// left without it, or with the picture it replaces (decision 2009).
        func savePieceSheet() async {
            guard var state = pieceSheet, !state.isAttaching, !state.isSaving else { return }
            guard state.artRequest == nil else {
                state.saveProblem = PieceSheetText.photoStillRead
                pieceSheet = state
                return
            }
            guard let art = state.art else {
                await savePieceForm()
                return
            }
            guard case .success = state.form.validated() else {
                await savePieceForm()
                return
            }
            let sheet = state.id
            state.isSaving = true
            state.saveProblem = nil
            pieceSheet = state
            let reader = ArtImageReader(preparer: surfaceImagePreparer, coder: swatchCoder)
            let library = surfaceImageLibrary
            let candidate = art.candidates[art.chosen]
            let crop = art.crop
            let result = await Task.detached(priority: .userInitiated) {
                () -> Result<SurfaceImage, SurfaceImageError> in
                switch reader.cropped(candidate, to: crop) {
                case .failure(let error): return .failure(error)
                case .success(let prepared):
                    do throws(SurfaceImageError) {
                        return .success(try library.store(prepared))
                    } catch {
                        return .failure(error)
                    }
                }
            }.value
            guard var current = pieceSheet, current.id == sheet else { return }
            current.isSaving = false
            switch result {
            case .success(let image):
                current.surfaceImage = image
                current.art = nil
                current.imageProblem = nil
                pieceSheet = current
                clearPieceSheetArtImages()
                await savePieceForm()
            case .failure(let error):
                current.imageProblem = error.description
                pieceSheet = current
            }
        }

        /// `savePiece()`, and after a change of kind once more with where the piece stands now, read from every layout
        /// of the house off the main actor, after the edits queued have landed (decision 1539).
        private func savePieceForm() async {
            do {
                try savePiece()
            } catch PieceSheetSaveRefusal.kindChanged {
                guard let sheet = pieceSheet?.id, let id = pieceSheet?.pieceID else { return }
                pieceSheet?.isSaving = true
                pieceSheet?.saveProblem = nil
                await waitForQueuedCommits()
                let house = house
                let read = placementReader
                let placements = await Task.detached(priority: .userInitiated) { read(house)[id] ?? [] }.value
                guard pieceSheet?.id == sheet else { return }
                pieceSheet?.isSaving = false
                try? savePiece(placements: placements)
            } catch {
                // `savePiece()` said why in the sheet.
            }
        }

        // MARK: What the sheet says

        /// The finding's words for the chosen photo: cropped to the artwork, or kept whole and why.
        var pieceSheetArtFindingLine: String? {
            guard let art = pieceSheet?.art else { return nil }
            return art.candidates[art.chosen].finding.whole.map(ArtText.whole) ?? ArtText.found
        }

        /// The crop's size in pixels and its share of the photo, so a crop that is the whole photo is plain to see.
        var pieceSheetArtCropLine: String? {
            guard let art = pieceSheet?.art else { return nil }
            let prepared = art.candidates[art.chosen].prepared
            return Self.artCropLine(art.crop, photoWidth: prepared.pixelWidth, photoHeight: prepared.pixelHeight)
        }

        /// "The whole photo, 600 × 650 pixels." or "The crop is 300 × 450 pixels, 35% of the photo."; the crop alone
        /// when the photo's size is unknown.
        static func artCropLine(_ crop: SurfaceTile.PixelRect, photoWidth: Int, photoHeight: Int) -> String {
            guard photoWidth > 0, photoHeight > 0 else {
                return "The crop is \(crop.width) × \(crop.height) pixels."
            }
            if crop == SurfaceTile.PixelRect(x: 0, y: 0, width: photoWidth, height: photoHeight) {
                return "The whole photo, \(photoWidth) × \(photoHeight) pixels."
            }
            let share = Double(crop.width * crop.height) / Double(photoWidth * photoHeight)
            let percent = Int((share * 100).rounded())
            let words = percent < 1 ? "under 1%" : "\(percent)%"
            return "The crop is \(crop.width) × \(crop.height) pixels, \(words) of the photo."
        }

        /// `ArtText.typeTheSize` while a crop is proposed and the form has no width or height.
        var pieceSheetArtSizeNote: String? {
            guard let state = pieceSheet, state.art != nil else { return nil }
            let form = state.form
            return form.meters(.width) == nil || form.meters(.height) == nil ? ArtText.typeTheSize : nil
        }

        /// `ArtText.aspectDisagrees` when the crop (or the stored image, turned) disagrees with the form's width and
        /// height by more than `ArtAspect.tolerance`; else nil. A stored image is measured as the sheet decodes it.
        var pieceSheetArtAspectNote: String? {
            guard let state = pieceSheet else { return nil }
            let width = state.form.meters(.width)
            let height = state.form.meters(.height)
            let pixels: (width: Int, height: Int, quarterTurns: Int)
            if let art = state.art {
                pixels = (art.crop.width, art.crop.height, 0)
            } else if state.form.kind == .wallArt, let image = state.surfaceImage,
                let decoded = surfaceImageCache.image(for: image, in: surfaceImageLibrary)
            {
                pixels = (decoded.width, decoded.height, image.quarterTurns)
            } else {
                return nil
            }
            guard
                let disagreement = ArtAspect.disagreement(
                    pixelWidth: pixels.width, pixelHeight: pixels.height, quarterTurns: pixels.quarterTurns,
                    width: width, height: height),
                abs(disagreement) > ArtAspect.tolerance
            else { return nil }
            return ArtText.aspectDisagrees(disagreement)
        }

        /// `ArtText.imageIsDrawn` for wall art with a picture, stored or being cropped, and a model, kept or pending.
        var pieceSheetModelNote: String? {
            guard let state = pieceSheet, state.form.kind == .wallArt, state.surfaceImage != nil || state.art != nil
            else { return nil }
            let stored = state.pieceID.flatMap { id in pieces.first { $0.id == id } }
            return stored?.modelFile != nil || state.pendingModel != nil ? ArtText.imageIsDrawn : nil
        }

        // MARK: Launch (decision 1200)

        /// The piece `--art-photo` and `--art-image` make, and its name.
        nonisolated static let launchArtPieceName = "Made-up art"

        /// `--art-photo` or `--art-image` on wall art item `photo` or `image`: the item is given a new wall art piece,
        /// `made-up-art`, under consideration, in one undoable step. With `photo`, the piece has the item's size, and
        /// its sheet opens with `SampleSurfaceImages.artPhoto()` entered as if dropped, its crop proposed, and nothing
        /// else is written; with `image`, the piece has the item's height and depth and the picture's shape, as an owner
        /// would set it after the sheet's aspect note, so the 3D view draws the print unstretched, and
        /// `SampleSurfaceImages.artImage()` is stored and set as its image, as Save stores a crop. An item the layout
        /// lacks, or one that is not wall art, is refused with the notice.
        func applyLaunchArt(photo: String?, image: String?) async {
            guard let itemID = photo ?? image else { return }
            let flag = photo != nil ? "--art-photo" : "--art-image"
            guard let item = session?.layout.item(itemID), item.kind == .wallArt else {
                notice = Notice(message: "\(flag): \(itemID) is not wall art in this layout.")
                return
            }
            var size = item.size
            if image != nil {
                let picture = SampleSurfaceImages.artPhotoArt
                size.width = size.height * Double(picture.width) / Double(picture.height)
            }
            let piece: Piece
            do {
                piece = try pieceCatalog.add(
                    PieceDraft(name: Self.launchArtPieceName, kind: .wallArt, size: size, status: .considering))
            } catch {
                notice = Notice(message: error.description)
                return
            }
            reloadPieces(readingPlacements: false)
            await apply(.setPiece(itemID: item.id, piece: PieceAssignment(piece)))
            await waitForQueuedCommits()
            if let selectedRoom { refreshPlacements(ofRoom: selectedRoom) }
            if photo != nil {
                openPiece(piece.id)
                await setPieceSheetArt(from: .data(SampleSurfaceImages.artPhoto(), name: "made-up-art.png"))
                await waitForPieceSheetArtPreview()
                return
            }
            switch await storeSurfaceImage(from: .data(SampleSurfaceImages.artImage(), name: "made-up-art.png")) {
            case .failure(let error):
                notice = Notice(message: error.description)
            case .success(let stored):
                do {
                    try pieceCatalog.setSurfaceImage(stored, of: piece.id)
                } catch {
                    notice = Notice(message: error.description)
                }
                reloadPieces(readingPlacements: false)
                anchoredPiecesChanged()
            }
        }

        // MARK: Drawing

        /// The chosen candidate decoded for the view, at most `artPreviewSide` pixels on its long side, off the main
        /// actor; nil while it draws.
        var pieceSheetArtPreview: CGImage? {
            guard let images = pieceSheetArtImages, let state = pieceSheet, let art = state.art,
                images.sheet == state.id, images.chosen == art.chosen
            else { return nil }
            return images.preview
        }

        /// Each candidate's thumbnail, in the candidates' order, when there are several; empty while they draw.
        var pieceSheetArtThumbnails: [CGImage] {
            guard let images = pieceSheetArtImages, let state = pieceSheet, state.art != nil,
                images.sheet == state.id
            else { return [] }
            return images.thumbnails
        }

        /// Waits for the photos being drawn, for tests.
        func waitForPieceSheetArtPreview() async {
            await pieceSheetArtImagesTask?.value
        }

        /// Lets the drawn photos go.
        func clearPieceSheetArtImages() {
            pieceSheetArtImagesTask?.cancel()
            pieceSheetArtImagesTask = nil
            pieceSheetArtImages = nil
        }

        /// Draws the chosen photo, and with `thumbnails` every candidate's thumbnail when there are several, off the
        /// main actor.
        private func drawPieceSheetArt(thumbnails: Bool) {
            guard let state = pieceSheet, let art = state.art else {
                clearPieceSheetArtImages()
                return
            }
            let sheet = state.id
            let chosen = art.chosen
            let coder = swatchCoder
            let bytes = art.candidates[chosen].prepared.bytes
            let kept = !thumbnails && pieceSheetArtImages?.sheet == sheet ? pieceSheetArtImages?.thumbnails ?? [] : []
            // Thumbnails a choice canceled before they were drawn are drawn again.
            let all = art.candidates.count > 1 && kept.isEmpty ? art.candidates.map(\.prepared.bytes) : nil
            pieceSheetArtImagesTask?.cancel()
            pieceSheetArtImages = ArtImages(sheet: sheet, chosen: chosen, preview: nil, thumbnails: kept)
            pieceSheetArtImagesTask = Task {
                let drawn = await Task.detached(priority: .userInitiated) { () -> (CGImage?, [CGImage]?) in
                    let preview = coder.decode(bytes).flatMap {
                        SwatchImageCoder.cgImage($0.scaled(toFit: StudioModel.artPreviewSide))
                    }
                    let thumbnails = all?.compactMap { data in
                        coder.decode(data).flatMap {
                            SwatchImageCoder.cgImage($0.scaled(toFit: StudioModel.artThumbnailSide))
                        }
                    }
                    return (preview, thumbnails)
                }.value
                guard !Task.isCancelled, pieceSheet?.id == sheet, pieceSheet?.art?.chosen == chosen else { return }
                pieceSheetArtImages = ArtImages(
                    sheet: sheet, chosen: chosen, preview: drawn.0, thumbnails: drawn.1 ?? kept)
            }
        }
    }
#endif
