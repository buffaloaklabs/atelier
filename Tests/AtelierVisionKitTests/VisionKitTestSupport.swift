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

/// A floor item in a made-up layout, as Core's placement tests make them.
func placementItem(
    _ id: String, _ kind: FurnitureKind, width: Double, depth: Double, height: Double = 0.8,
    x: Double, z: Double, yaw: Double = 0, elevation: Double = 0, mount: Mount = .floor, pieceID: String? = nil
) -> PlacedItem {
    PlacedItem(
        id: id, kind: kind, name: id, size: ItemSize(width: width, depth: depth, height: height),
        position: Vec2(x: x, z: z), yawDegrees: yaw, elevation: elevation, mount: mount, placedBy: .user,
        pieceID: pieceID)
}

/// `living-rect` (4.27 m along x, 4.88 m along z; wall-1 x = 0, wall-2 z = 4.88, wall-3 x = 4.27, wall-4 z = 0),
/// validated.
func placementRoom() throws -> Room {
    try visionFixtures.room("living-rect").validated()
}

/// A layout of `items` in `placementRoom()`, not validated (placement reads poses, not rules).
func placementLayout(_ items: [PlacedItem]) throws -> Layout {
    let room = try placementRoom()
    return Layout(
        id: "placement-test", roomID: room.id, name: "Placement test", items: items, zones: [],
        provenance: LayoutProvenance(path: .handAuthored, createdAt: Date(timeIntervalSince1970: 0)))
}
