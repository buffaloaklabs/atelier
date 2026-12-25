import AtelierCore
import DrawingRoomLink
import Foundation

/// One item of a received scene as the headset draws it: Core's pose, and its model's file in the cache, or nil for a
/// box (decision 528).
public struct PlacedPiece: Sendable, Equatable {
    public var itemID: String
    public var kind: FurnitureKind
    public var size: ItemSize
    public var pose: ItemPose
    /// The model's file in the cache; nil when the item is drawn as a box.
    public var model: URL?

    public init(itemID: String, kind: FurnitureKind, size: ItemSize, pose: ItemPose, model: URL?) {
        self.itemID = itemID
        self.kind = kind
        self.size = size
        self.pose = pose
        self.model = model
    }
}

/// A scene's items placed through Core's `ItemPose`, the same pose the USDZ exporter uses (decision 522).
public enum ScenePlacement {
    /// Every item of `scene`, in the layout's order, each with its file from `modelFiles` (by item ID) when it has one.
    /// A rug over another is raised to lie on it (`RugStack`, decision 1601), those in `paintedRugs` counted as high as
    /// their image is drawn. A rug drawn as its box is made taller instead, so that its bottom stays on the floor where
    /// it reaches past the rug under it (decision 1607).
    public static func pieces(
        of scene: SceneMessage, modelFiles: [String: URL], paintedRugs: Set<String> = []
    ) -> [PlacedPiece] {
        let lifts = RugStack.lifts(of: scene.layout.items) { rug in
            if paintedRugs.contains(rug.id) { return ScenePaint.rugLift }
            return modelFiles[rug.id] == nil ? ItemPose.rugHeight : rug.size.height
        }
        return scene.layout.items.map { item in
            var pose = ItemPose(item: item)
            let lift = lifts[item.id] ?? 0
            if modelFiles[item.id] == nil, !paintedRugs.contains(item.id) {
                pose.boxHeight += lift
            } else {
                pose.translation.y += lift
            }
            return PlacedPiece(
                itemID: item.id, kind: item.kind, size: item.size, pose: pose, model: modelFiles[item.id])
        }
    }
}
