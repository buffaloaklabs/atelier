import AtelierCore
import Foundation

extension SceneMessage {
    /// The scene of `layout` in `room`, each item whose piece maps to a file in `pieceModels` (by piece ID) naming
    /// that file's digest; and the files by digest, for answering `needModels`. With images (decision 842): each rug
    /// item whose piece is in `rugImages` (by piece ID) and not in `pieceModels` carries its piece's image, and each
    /// image file a proposed wall finish (`RoomSurfaces.proposedWallFinishes`, never the room's own) or such a rug
    /// names is listed when `imageFiles` (by `SurfaceImage.fileName`) has it, its size read from the file and its
    /// digest from its name, as the Mac stores it; `imageFiles` in the result is by digest.
    public static func make(
        room: Room, layout: Layout, layoutName: String, invalidSummary: String?, pieceModels: [String: URL],
        imageFiles: [String: URL] = [:], rugImages: [String: SurfaceImage] = [:], digests: ModelDigests,
        sendID: UUID = UUID()
    ) async throws -> (scene: SceneMessage, files: [String: URL], imageFiles: [String: URL]) {
        var models: [ItemModel] = []
        var files: [String: URL] = [:]
        var rugs: [RugImage] = []
        for item in layout.items {
            guard let pieceID = item.pieceID else { continue }
            if let file = pieceModels[pieceID] {
                let (digest, byteCount) = try await digests.digest(of: file)
                models.append(ItemModel(itemID: item.id, digest: digest, byteCount: byteCount))
                files[digest] = file
            } else if item.kind == .rug, let image = rugImages[pieceID] {
                rugs.append(RugImage(itemID: item.id, image: image))
            }
        }
        var scene = SceneMessage(
            sendID: sendID, room: room, layout: layout, layoutName: layoutName, invalidSummary: invalidSummary,
            models: models, rugImages: rugs)
        var images: [SceneImage] = []
        var imagesByDigest: [String: URL] = [:]
        for image in scene.namedImages where imagesByDigest[image.digest] == nil {
            guard let file = imageFiles[image.fileName],
                let size = (try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? NSNumber)?
                    .intValue, size > 0
            else { continue }
            images.append(SceneImage(digest: image.digest, fileExtension: image.fileExtension, byteCount: size))
            imagesByDigest[image.digest] = file
        }
        scene.images = images.isEmpty ? nil : images
        return (scene, files, imagesByDigest)
    }
}
