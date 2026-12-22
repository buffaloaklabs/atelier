import Foundation

@testable import AtelierCore

/// A floor item in a made-up layout.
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
    try FixtureCatalog(root: fixturesRoot).room("living-rect").validated()
}

/// A layout of `items` in `placementRoom()`, not validated (placement reads poses, not rules).
func placementLayout(_ items: [PlacedItem]) throws -> Layout {
    let room = try placementRoom()
    return Layout(
        id: "placement-test", roomID: room.id, name: "Placement test", items: items, zones: [],
        provenance: LayoutProvenance(path: .handAuthored, createdAt: Date(timeIntervalSince1970: 0)))
}
