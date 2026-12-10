import AtelierCore
import Foundation

extension SceneMessage {
    /// The scene of `layout` in `room`, each item whose piece maps to a file in `pieceModels` (by piece ID) naming
    /// that file's digest; and the files by digest, for answering `needModels`.
    public static func make(
        room: Room, layout: Layout, layoutName: String, invalidSummary: String?, pieceModels: [String: URL],
        digests: ModelDigests, sendID: UUID = UUID()
    ) async throws -> (scene: SceneMessage, files: [String: URL]) {
        var models: [ItemModel] = []
        var files: [String: URL] = [:]
        for item in layout.items {
            guard let pieceID = item.pieceID, let file = pieceModels[pieceID] else { continue }
            let (digest, byteCount) = try await digests.digest(of: file)
            models.append(ItemModel(itemID: item.id, digest: digest, byteCount: byteCount))
            files[digest] = file
        }
        let scene = SceneMessage(
            sendID: sendID, room: room, layout: layout, layoutName: layoutName, invalidSummary: invalidSummary,
            models: models)
        return (scene, files)
    }
}
