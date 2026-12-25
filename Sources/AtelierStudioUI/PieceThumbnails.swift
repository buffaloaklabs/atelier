#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import AtelierUSD
    import CoreGraphics
    import Foundation
    import ImageIO
    import Observation

    /// Where a piece's sidebar thumbnail comes from (decision 1395), in the order it is looked for.
    enum PieceThumbnailSource: Hashable, Sendable {
        /// The image the piece draws in the room: a rug's with no model, wall art's.
        case image(URL)
        /// The piece's working model, drawn by SceneKit; never the full one.
        case model(URL)
        /// The main photo of the catalog entry the piece came from, on this Mac.
        case photo(URL)

        enum Kind: Sendable { case image, model, photo }

        var kind: Kind {
            switch self {
            case .image: .image
            case .model: .model
            case .photo: .photo
            }
        }

        var file: URL {
            switch self {
            case .image(let url), .model(let url), .photo(let url): url
            }
        }
    }

    /// What a thumbnail was made from: the piece, its source and the source file's size and modification date, so a
    /// model written again at the same path, as a dropped model replaces the piece's, gives a new key.
    struct PieceThumbnailKey: Hashable, Sendable {
        /// Changes when a drawing changes, so every file drawn before is drawn again.
        static let drawingVersion = 1

        var pieceID: String
        var source: PieceThumbnailSource
        var stamp: String
        /// Eight hex digits from the house's `pieces/` folder, so two houses' pieces of one ID keep their own files.
        var houseTag: String

        /// What every drawn file of this piece in this house begins with: `<house tag>-<piece-id>`.
        var diskPrefix: String { "\(houseTag)-\(pieceID)" }

        /// The drawn model's file under the disk folder: `<house tag>-<piece-id>-<16 hex digits>.png`, the digits from
        /// the source's path, its stamp and the drawing's version.
        var diskName: String {
            let text = "\(Self.drawingVersion)\n\(source.file.standardizedFileURL.path)\n\(stamp)"
            return "\(diskPrefix)-\(SHA256Digest.hex(of: Data(text.utf8)).prefix(16)).png"
        }
    }

    /// The places a piece's thumbnail is looked for: the house's pieces and images, and the product catalog on this
    /// Mac when the window has one.
    struct PieceThumbnailSources: Sendable {
        var pieces: PieceCatalog
        var images: SurfaceImageLibrary
        var catalog: (any ProductCatalogStoring)?

        /// The image a piece draws in the room, as `Piece.drawnImage` gives it on the wall art branch: wall art's
        /// whenever it has one, a rug's only when it has no model (decision 821).
        static func drawnImage(of piece: Piece) -> SurfaceImage? {
            guard let image = piece.surfaceImage else { return nil }
            switch piece.kind {
            case .wallArt: return image
            case .rug: return piece.modelFile == nil ? image : nil
            default: return nil
            }
        }

        /// The piece's thumbnail source and its key, the first of its drawn image, its working model and its catalog
        /// entry's main photo whose file is on this Mac; `nil` when none is, and the row shows the kind symbol.
        /// `skippingModel` passes over the model, after it could not be drawn. Reads the file system, so call it off
        /// the main actor.
        func key(for piece: Piece, skippingModel: Bool = false) -> PieceThumbnailKey? {
            guard let source = source(for: piece, skippingModel: skippingModel),
                let stamp = Self.stamp(of: source.file)
            else { return nil }
            let tag = String(SHA256Digest.hex(of: Data(pieces.url.standardizedFileURL.path.utf8)).prefix(8))
            return PieceThumbnailKey(pieceID: piece.id, source: source, stamp: stamp, houseTag: tag)
        }

        private func source(for piece: Piece, skippingModel: Bool) -> PieceThumbnailSource? {
            if let image = Self.drawnImage(of: piece), case .success(let url) = images.fileURL(for: image) {
                return .image(url)
            }
            if !skippingModel, piece.modelFile != nil, case .success(let url) = pieces.modelURL(for: piece) {
                return .model(url)
            }
            if let entryID = piece.catalogEntryID, let catalog, let entry = Self.entry(entryID, in: catalog),
                let photo = catalog.photoURLs(for: entry).first
            {
                return .photo(photo)
            }
            return nil
        }

        /// Entry `id`, read alone from a local catalog rather than reading every entry.
        private static func entry(_ id: String, in catalog: any ProductCatalogStoring) -> CatalogEntry? {
            if let local = catalog as? LocalProductCatalog { return try? local.entry(id: id) }
            return (try? catalog.entries())?.first { $0.id == id }
        }

        /// A file's size and modification date, read from the file system each time.
        private static func stamp(of url: URL) -> String? {
            guard let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
                let size = attributes[.size] as? Int, let modified = attributes[.modificationDate] as? Date
            else { return nil }
            return "\(size) \(modified.timeIntervalSince1970)"
        }
    }

    /// The sidebar's piece thumbnails (decision 1395), kept in memory for the window's life by piece, each with the key
    /// it was made from. A row asks with `load(_:from:)` while it is on screen; the thumbnail is decoded, or the model
    /// drawn, off the main actor, and the row shows the kind symbol until it is ready, since the cache is observed.
    ///
    /// A drawn model is also written to `diskFolder`, when there is one, as `PieceThumbnailKey.diskName`, through a
    /// temporary file and a rename, and the piece's earlier files there for the same house are removed; the next window
    /// reads it rather than drawing again. At most `maximumDrawings` models are drawn at once. A source that cannot be
    /// decoded or drawn is not tried again for the same key, and a model that cannot be drawn gives way to the catalog
    /// photo, else the symbol.
    ///
    /// Rows asking for the same key share one load. Each row is a waiter; a row that leaves (scrolled away, its task
    /// cancelled) stops waiting, and the shared load is cancelled only when its last waiter leaves. A cancelled load is
    /// never joined: the next row to ask starts a new one. A cancelled load is not a failure.
    @MainActor @Observable
    final class PieceThumbnails {
        /// A model drawn into a thumbnail; `nil` when it cannot be.
        typealias ModelDrawing = @Sendable (URL) async -> CGImage?

        /// A thumbnail's long side in pixels: the row's 32 points at 2x, and twice that for a drag's preview.
        nonisolated static let pixels = 128
        /// The models drawn at once.
        nonisolated static let maximumDrawings = 2

        struct Thumbnail {
            var key: PieceThumbnailKey
            var image: CGImage
            var kind: PieceThumbnailSource.Kind { key.source.kind }
        }

        private(set) var thumbnails: [String: Thumbnail] = [:]
        /// Bumped when the pieces are read again, so each row on screen asks again and a changed source is seen.
        private(set) var revision = 0
        /// Where drawn models are kept between launches; `nil` keeps them in memory only.
        @ObservationIgnored var diskFolder: URL?
        /// How many files were decoded, the disk's drawn models included: for tests.
        @ObservationIgnored private(set) var decodes = 0
        @ObservationIgnored private let draw: ModelDrawing
        /// A load under way and the rows waiting for it.
        private struct Load {
            var id: UUID
            var task: Task<Void, Never>
            var waiters: Set<UUID>
        }

        @ObservationIgnored private var loads: [PieceThumbnailKey: Load] = [:]
        @ObservationIgnored private var failed: Set<PieceThumbnailKey> = []
        /// Each piece's newest key asked for, so an older load finishing late never replaces a newer thumbnail.
        @ObservationIgnored private var latest: [String: PieceThumbnailKey] = [:]
        @ObservationIgnored private var drawing = 0
        @ObservationIgnored private var drawingLine: [CheckedContinuation<Void, Never>] = []

        init(diskFolder: URL? = nil, draw: @escaping ModelDrawing = PieceThumbnails.drawModel) {
            self.diskFolder = diskFolder
            self.draw = draw
        }

        /// The piece's thumbnail, or `nil` while it loads and when it has none.
        func thumbnail(for pieceID: String) -> Thumbnail? { thumbnails[pieceID] }

        /// How many loads wait for a turn to draw: for tests.
        var waitingForDrawingTurn: Int { drawingLine.count }

        /// Has each row on screen ask again, after the catalog was read, and forgets the pieces not in `ids`.
        func invalidate(keeping ids: Set<String>) {
            revision &+= 1
            for id in thumbnails.keys where !ids.contains(id) { thumbnails[id] = nil }
            for id in latest.keys where !ids.contains(id) { latest[id] = nil }
            failed = failed.filter { ids.contains($0.pieceID) }
        }

        /// Finds the piece's source and makes its thumbnail, unless it is already made from the same key; returns when
        /// it is done. A piece with no source loses any thumbnail it had.
        func load(_ piece: Piece, from sources: PieceThumbnailSources) async {
            var key = await Task.detached(priority: .utility) { sources.key(for: piece) }.value
            if let found = key, found.source.kind == .model, failed.contains(found) {
                key = await Task.detached(priority: .utility) { sources.key(for: piece, skippingModel: true) }.value
            }
            guard !Task.isCancelled else { return }
            guard let key else {
                latest[piece.id] = nil
                thumbnails[piece.id] = nil
                return
            }
            latest[piece.id] = key
            if thumbnails[piece.id]?.key == key || failed.contains(key) { return }
            await wait(for: key)
            // A model that could not be drawn: the photo, else the symbol, asked for at once.
            if key.source.kind == .model, failed.contains(key), !Task.isCancelled {
                await load(piece, from: sources)
            }
        }

        /// Joins the load of `key` under way, unless it was cancelled, else starts one, and waits for it as one of its
        /// waiters; leaving cancels it when no other waiter is left.
        private func wait(for key: PieceThumbnailKey) async {
            let waiter = UUID()
            let load: Load
            if var running = loads[key], !running.task.isCancelled {
                running.waiters.insert(waiter)
                loads[key] = running
                load = running
            } else {
                let id = UUID()
                let task = Task {
                    await self.make(key)
                    if self.loads[key]?.id == id { self.loads[key] = nil }
                }
                load = Load(id: id, task: task, waiters: [waiter])
                loads[key] = load
            }
            await withTaskCancellationHandler {
                await load.task.value
            } onCancel: {
                Task { @MainActor in self.leave(key, load: load.id, waiter: waiter) }
            }
            leave(key, load: load.id, waiter: waiter, cancelling: false)
        }

        /// The waiter stops waiting for the load; the last to leave a load still under way cancels it.
        private func leave(_ key: PieceThumbnailKey, load id: UUID, waiter: UUID, cancelling: Bool = true) {
            guard var load = loads[key], load.id == id else { return }
            load.waiters.remove(waiter)
            if load.waiters.isEmpty, cancelling {
                load.task.cancel()
                loads[key] = nil
            } else {
                loads[key] = load
            }
        }

        /// Waits for every load started so far.
        func waitForLoads() async {
            while let entry = loads.first {
                await entry.value.task.value
                if loads[entry.key]?.id == entry.value.id { loads[entry.key] = nil }
            }
        }

        private func make(_ key: PieceThumbnailKey) async {
            let image: CGImage?
            switch key.source {
            case .image(let url), .photo(let url):
                decodes += 1
                image = await Task.detached(priority: .utility) { PieceThumbnails.decode(url) }.value
            case .model(let url):
                image = await drawnModel(url, key: key)
            }
            if Task.isCancelled, image == nil { return }
            guard let image else {
                failed.insert(key)
                return
            }
            guard latest[key.pieceID] == key else { return }
            thumbnails[key.pieceID] = Thumbnail(key: key, image: image)
        }

        /// The model's thumbnail from the disk folder, else drawn and written there.
        private func drawnModel(_ url: URL, key: PieceThumbnailKey) async -> CGImage? {
            let file = diskFolder?.appending(path: key.diskName)
            if let file, FileManager.default.fileExists(atPath: file.path) {
                decodes += 1
                if let kept = await Task.detached(priority: .utility, operation: { PieceThumbnails.decode(file) }).value
                {
                    return kept
                }
            }
            await takeDrawingTurn()
            defer { endDrawingTurn() }
            // A row that scrolled away while it waited draws nothing.
            guard !Task.isCancelled else { return nil }
            guard let image = await draw(url) else { return nil }
            if let folder = diskFolder {
                let name = key.diskName
                let prefix = key.diskPrefix
                await Task.detached(priority: .utility) {
                    PieceThumbnails.keep(image, named: name, prefix: prefix, in: folder)
                }.value
            }
            return image
        }

        private func takeDrawingTurn() async {
            if drawing < Self.maximumDrawings {
                drawing += 1
                return
            }
            await withCheckedContinuation { drawingLine.append($0) }
        }

        private func endDrawingTurn() {
            if drawingLine.isEmpty {
                drawing -= 1
            } else {
                drawingLine.removeFirst().resume()
            }
        }

        // MARK: Files

        /// The image at `url`, upright, its long side at most `pixels`.
        nonisolated static func decode(_ url: URL) -> CGImage? {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            let options: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: pixels,
            ]
            return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
        }

        /// How old a temporary file left in the disk folder must be before `keep` removes it: a day.
        nonisolated static let partialFileAge: TimeInterval = 24 * 3600

        /// Writes `image` as `folder/name` through a temporary file and a rename, then removes the piece's other drawn
        /// files there in the same house, `<prefix>-<16 hex digits>.png`, and any temporary file a crash left more than
        /// a day ago. A failure leaves the thumbnail in memory only.
        nonisolated static func keep(_ image: CGImage, named name: String, prefix: String, in folder: URL) {
            let manager = FileManager.default
            guard (try? manager.createDirectory(at: folder, withIntermediateDirectories: true)) != nil else { return }
            let partial = folder.appending(path: ".partial-\(UUID().uuidString).png")
            defer { try? manager.removeItem(at: partial) }
            guard ModelPreview.writePNG(image, to: partial),
                rename(partial.path, folder.appending(path: name).path) == 0
            else { return }
            let now = Date()
            for other in (try? manager.contentsOfDirectory(atPath: folder.path)) ?? [] where other != name {
                let file = folder.appending(path: other)
                if other.hasPrefix(".partial-") {
                    let modified = (try? manager.attributesOfItem(atPath: file.path))?[.modificationDate] as? Date
                    if let modified, now.timeIntervalSince(modified) > partialFileAge {
                        try? manager.removeItem(at: file)
                    }
                    continue
                }
                guard other.hasPrefix("\(prefix)-"), other.hasSuffix(".png") else { continue }
                let digits = other.dropFirst(prefix.count + 1).dropLast(4)
                guard digits.count == 16, digits.allSatisfy(\.isHexDigit) else { continue }
                try? manager.removeItem(at: file)
            }
        }

        /// The working model at `url` drawn for the sidebar (decision 1395): stood up with its textures through the
        /// preview's copy (decision 680), seen in three-quarter view from the front on a clear background, `pixels`
        /// square, in a scratch folder removed after; `nil` when it cannot be drawn.
        nonisolated static func drawModel(_ url: URL) async -> CGImage? {
            await Task.detached(executorPreference: USDWork.executor, priority: .utility) { () -> CGImage? in
                let folder = FileManager.default.temporaryDirectory
                    .appending(path: "DrawingRoom-thumbnail-\(UUID().uuidString)", directoryHint: .isDirectory)
                defer { try? FileManager.default.removeItem(at: folder) }
                guard (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)) != nil,
                    let preview = ModelPreview.upright(modelAt: url, in: folder)
                else { return nil }
                return await preview.image(
                    turnedBy: 0, size: CGSize(width: pixels, height: pixels), scale: 1, sidebar: true)
            }.value
        }
    }
#endif
