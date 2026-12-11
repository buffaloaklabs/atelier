import AtelierCore
import Foundation

@testable import DrawingRoomLink

/// The repo's `Fixtures/`, found from this file.
let linkFixtures = FixtureCatalog(
    root: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
        .deletingLastPathComponent().appendingPathComponent("Fixtures"))

/// A made-up digest: `character` 64 times.
func madeUpDigest(_ character: Character = "a") -> String {
    String(repeating: character, count: 64)
}

/// The `living-rect` room and its `good` layout as a scene, `armchair-1` naming a made-up model.
func sampleScene(sendID: UUID = UUID(uuidString: "00000000-0000-0000-0000-000000000001")!) throws -> SceneMessage {
    let room = try linkFixtures.room("living-rect")
    let layout = try linkFixtures.layout(room: "living-rect", variant: "good")
    return SceneMessage(
        sendID: sendID, room: room, layout: layout, layoutName: "living-rect – good", invalidSummary: nil,
        models: [ItemModel(itemID: "armchair-1", digest: madeUpDigest(), byteCount: 4_096)])
}

/// A folder of its own under the temporary directory.
func temporaryFolder() throws -> URL {
    let folder = FileManager.default.temporaryDirectory.appending(
        path: "drawing-room-link-\(UUID().uuidString)", directoryHint: .isDirectory)
    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    return folder
}
