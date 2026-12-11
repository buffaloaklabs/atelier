import AtelierCore
import DrawingRoomLink
import Foundation

/// The repo's `Fixtures/`, found from this file.
let visionFixtures = FixtureCatalog(
    root: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Fixtures"))

/// `living-rect/good` as a scene, `armchair-1` naming a made-up model.
func goodScene(sendID: UUID = UUID()) throws -> SceneMessage {
    let room = try visionFixtures.room("living-rect").validated()
    let layout = try visionFixtures.layout(room: "living-rect", variant: "good")
    return SceneMessage(
        sendID: sendID, room: room, layout: layout, layoutName: "living-rect – good", invalidSummary: nil,
        models: [ItemModel(itemID: "armchair-1", digest: String(repeating: "a", count: 64), byteCount: 4_096)])
}

/// A folder of its own under the temporary directory.
func visionFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appending(
        path: "atelier-vision-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}
