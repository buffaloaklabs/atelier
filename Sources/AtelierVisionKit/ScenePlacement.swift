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
    public static func pieces(of scene: SceneMessage, modelFiles: [String: URL]) -> [PlacedPiece] {
        scene.layout.items.map { item in
            PlacedPiece(
                itemID: item.id, kind: item.kind, size: item.size, pose: ItemPose(item: item),
                model: modelFiles[item.id])
        }
    }
}
