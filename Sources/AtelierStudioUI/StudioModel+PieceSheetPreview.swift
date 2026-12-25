#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import AtelierUSD
    import CoreGraphics
    import Foundation

    extension StudioModel {
        /// Which model file a drawing is of: its path and its date, so a model written again at the same path, as a
        /// dropped model replaces the piece's, is drawn again.
        struct PieceSheetPreviewKey: Hashable, Sendable {
            var url: URL
            var modified: Date?
        }

        /// The piece sheet's drawing of a model (decision 682): `image` is `nil` while it draws, and when the model
        /// could not be drawn.
        struct PieceSheetPreview: Equatable {
            var key: PieceSheetPreviewKey
            var image: CGImage?
            var isDrawing: Bool

            static func == (lhs: PieceSheetPreview, rhs: PieceSheetPreview) -> Bool {
                lhs.key == rhs.key && lhs.image === rhs.image && lhs.isDrawing == rhs.isDrawing
            }
        }

        /// The size the piece sheet draws its model at, in points.
        nonisolated static let pieceSheetPreviewSize = CGSize(width: 300, height: 190)

        /// The model the piece sheet shows: the pending one, else the piece's attached model; `nil` while a model is
        /// being attached, and when there is none.
        var pieceSheetModelKey: PieceSheetPreviewKey? {
            guard let sheet = pieceSheet, !sheet.isAttaching else { return nil }
            let url: URL?
            if let pending = sheet.pendingModel {
                url = pending.working
            } else if let id = sheet.pieceID, let piece = pieces.first(where: { $0.id == id }), piece.modelFile != nil {
                url = try? pieceCatalog.modelURL(for: piece).get()
            } else {
                url = nil
            }
            guard let url else { return nil }
            let modified = (try? FileManager.default.attributesOfItem(atPath: url.path))?[.modificationDate] as? Date
            return PieceSheetPreviewKey(url: url, modified: modified)
        }

        /// Draws the piece sheet's model off the main actor (decision 682), as the house has it: stood on the floor
        /// with its front arrow, at no turn, through the textured preview (decision 680). A drawing of the same file
        /// is kept; a newer model's drawing replaces an older one's.
        func drawPieceSheetPreview() {
            guard let key = pieceSheetModelKey else {
                pieceSheetPreviewTask?.cancel()
                pieceSheetPreview = nil
                return
            }
            guard pieceSheetPreview?.key != key else { return }
            pieceSheetPreviewTask?.cancel()
            pieceSheetPreview = PieceSheetPreview(key: key, image: nil, isDrawing: true)
            pieceSheetPreviewTask = Task {
                let image = await Self.drawPieceModel(at: key.url)
                guard !Task.isCancelled, pieceSheetPreview?.key == key else { return }
                pieceSheetPreview = PieceSheetPreview(key: key, image: image, isDrawing: false)
            }
        }

        /// Waits until the piece sheet's model is drawn, for a screenshot; at most 30 s.
        func waitForPieceSheetPreview() async {
            for _ in 0..<3000 {
                drawPieceSheetPreview()
                if pieceSheet == nil { return }
                if let key = pieceSheetModelKey {
                    if pieceSheetPreview?.key == key, pieceSheetPreview?.isDrawing == false { return }
                } else if pieceSheet?.isAttaching != true {
                    return
                }
                try? await Task.sleep(for: .milliseconds(10))
            }
        }

        /// `--piece-model`: the made-up textured chair, its materials naming their textures as a generated model's do,
        /// scaled to the piece's size and attached to it (decision 682). For screenshots over the made-up house only.
        func attachMadeUpTexturedModel(to id: String) async {
            guard let piece = pieces.first(where: { $0.id == id }) else { return }
            let folder = FileManager.default.temporaryDirectory
                .appending(path: StudioModel.captureFolderPrefix + "made-up-" + UUID().uuidString)
            defer { try? FileManager.default.removeItem(at: folder) }
            let scaled = await Task.detached(executorPreference: USDWork.executor, priority: .userInitiated) {
                () -> Result<URL, any Error> in
                Result {
                    guard let chair = try ListingScriptAssets.write(into: folder).textured?.model else {
                        throw CocoaError(.fileNoSuchFile)
                    }
                    let target = folder.appending(path: "\(id).usdz")
                    _ = try PieceModelNormalizer.write(modelAt: chair, turnedBy: 0, scaledTo: piece.size, to: target)
                    return target
                }
            }.value
            switch scaled {
            case .success(let url):
                await attachModel(from: url, to: id)
            case .failure(let error):
                // Said in full, on the window and to standard error, so a broken screenshot launch says why.
                let message = "The made-up model could not be written for \(id): \(error)"
                FileHandle.standardError.write(Data((message + "\n").utf8))
                notice = Notice(message: message)
            }
        }

        /// The model at `url` drawn into a scratch folder that is removed after; `nil` when it cannot be drawn.
        nonisolated static func drawPieceModel(at url: URL) async -> CGImage? {
            await Task.detached(executorPreference: USDWork.executor, priority: .userInitiated) { () -> CGImage? in
                let folder = FileManager.default.temporaryDirectory
                    .appending(path: "DrawingRoom-preview-\(UUID().uuidString)", directoryHint: .isDirectory)
                defer { try? FileManager.default.removeItem(at: folder) }
                guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil,
                    let preview = ModelPreview.upright(modelAt: url, in: folder)
                else { return nil }
                return await preview.image(turnedBy: 0, size: pieceSheetPreviewSize, scale: 2)
            }.value
        }
    }
#endif
