import AtelierCore
import Foundation

extension SceneMessage {
    /// What a send's notes say when the scene was built from a copy without floor or tiled images (decision 1186).
    public static let tiledFinishesNote = "Tiled finishes show as their color on the headset."

    /// The scene of `layout` in `room`, built from `HeadsetSurfaces.stripped(room:layout:)`'s copy, so it names no
    /// floor image and no tiled image, and `notes` ends with `tiledFinishesNote` when a finish's image was removed
    /// (decision 1186), never for the ignored findings it also removes (decision 1403) or a designer's finish it sends
    /// as hex (decision 1264); in it, each item whose piece maps to a file in `pieceModels` (by piece ID) naming that
    /// file's digest; and the files by digest, for answering `needModels`. The copy holds no closets, and the items
    /// standing in them are kept (decision 1320). With images (decision 842): each rug item whose piece is in
    /// `pieceImages` (by piece ID) and not in `pieceModels` carries its piece's image, and each image file a proposed
    /// wall finish (`RoomSurfaces.proposedWallFinishes`, never the room's own) or such a rug names is listed when
    /// `imageFiles` (by `SurfaceImage.fileName`) has it, its size read from the file and its digest from its name, as
    /// the Mac stores it; `imageFiles` in the result is by digest. An image larger than `limits.imageBody` is left out,
    /// so the headset never refuses the scene for it, and `notes` says so: its wall is drawn in its color, or not at
    /// all, and its rug as a box (decision 843, as amended). The items' seat heights, which the copy lacks, are the
    /// scene's `seatHeights` (decision 1884). A wall art item whose piece is in `pieceImages` is one of `artImages` when
    /// its file is there and small enough, else a box (decision 2119).
    public static func make(
        room: Room, layout: Layout, layoutName: String, invalidSummary: String?, pieceModels: [String: URL],
        imageFiles: [String: URL] = [:], pieceImages: [String: SurfaceImage] = [:], digests: ModelDigests,
        limits: FrameLimits = .standard, sendID: UUID = UUID()
    ) async throws -> (scene: SceneMessage, files: [String: URL], imageFiles: [String: URL], notes: [String]) {
        let copy = try HeadsetSurfaces.stripped(room: room, layout: layout)
        // The images the copy leaves out. Its other changes, the layout's ignored findings removed (decision 1403) and
        // a designer's finish sent as hex (decision 1264), change nothing the headset shows.
        let removedImage =
            room.surfaces?.hasFloorImageOrTile == true || layout.proposedSurfaces?.hasFloorImageOrTile == true
        let seats = layout.items.compactMap { item in
            item.seatHeight.map { SeatHeight(itemID: item.id, height: $0) }
        }
        let (room, layout) = (copy.room, copy.layout)
        var models: [ItemModel] = []
        var files: [String: URL] = [:]
        var rugs: [RugImage] = []
        var arts: [(itemID: String, image: SurfaceImage)] = []
        for item in layout.items {
            guard let pieceID = item.pieceID else { continue }
            if let file = pieceModels[pieceID] {
                let (digest, byteCount) = try await digests.digest(of: file)
                models.append(ItemModel(itemID: item.id, digest: digest, byteCount: byteCount))
                files[digest] = file
            } else if item.kind == .rug, let image = pieceImages[pieceID], image.tile == nil {
                rugs.append(RugImage(itemID: item.id, image: image))
            } else if item.kind == .wallArt, let image = pieceImages[pieceID], image.tile == nil {
                arts.append((item.id, image))
            }
        }
        var scene = SceneMessage(
            sendID: sendID, room: room, layout: layout, layoutName: layoutName, invalidSummary: invalidSummary,
            models: models, rugImages: rugs, seatHeights: seats)
        var images: [SceneImage] = []
        var imagesByDigest: [String: URL] = [:]
        var notes: [String] = []
        // The file's size when it is there and may be sent; notes one too large.
        func sendable(_ image: SurfaceImage) -> (file: URL, size: Int)? {
            guard let file = imageFiles[image.fileName],
                let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?
                    .intValue, size > 0
            else { return nil }
            guard size <= limits.imageBody else {
                let megabytes = Int((Double(size) / 1_048_576).rounded())
                let limit = limits.imageBody / 1_048_576
                let note =
                    "The image \(image.fileName) is \(megabytes) MB, more than the \(limit) MB a Vision Pro takes, so it is not sent."
                if !notes.contains(note) { notes.append(note) }
                return nil
            }
            return (file, size)
        }
        for image in scene.namedImages where imagesByDigest[image.digest] == nil {
            guard let (file, size) = sendable(image) else { continue }
            images.append(SceneImage(digest: image.digest, fileExtension: image.fileExtension, byteCount: size))
            imagesByDigest[image.digest] = file
        }
        scene.images = images.isEmpty ? nil : images
        let artImages = arts.compactMap { art -> ArtImage? in
            guard let (file, size) = sendable(art.image) else { return nil }
            imagesByDigest[art.image.digest] = file
            return ArtImage(itemID: art.itemID, image: art.image, byteCount: size)
        }
        scene.artImages = artImages.isEmpty ? nil : artImages
        if removedImage { notes.append(tiledFinishesNote) }
        return (scene, files, imagesByDigest, notes)
    }
}
