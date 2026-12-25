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
    /// How far `pose` is raised over a rug under this one, as a model or an image is; 0 for a box, which is made taller
    /// instead (decision 1607).
    public var lift: Double

    public init(
        itemID: String, kind: FurnitureKind, size: ItemSize, pose: ItemPose, model: URL?, lift: Double = 0
    ) {
        self.itemID = itemID
        self.kind = kind
        self.size = size
        self.pose = pose
        self.model = model
        self.lift = lift
    }

    /// The size of the copy of its model that stands on the floor under a raised rug, `lift` below its pose; nil for a
    /// piece that is not raised (decision 1783).
    public var underlay: ItemSize? { lift > 0 ? RugStack.underlay(of: size, lift: lift) : nil }

    /// Where the box drawn in place of a model that did not load starts below the pose, and how high it is: a raised
    /// rug's reaches down to the floor (decision 1783).
    public var fallbackBox: (bottom: Double, height: Double) { (-lift, pose.boxHeight + lift) }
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
            var lift = lifts[item.id] ?? 0
            if modelFiles[item.id] == nil, !paintedRugs.contains(item.id) {
                pose.boxHeight += lift
                lift = 0
            } else {
                pose.translation.y += lift
            }
            return PlacedPiece(
                itemID: item.id, kind: item.kind, size: item.size, pose: pose, model: modelFiles[item.id],
                lift: lift)
        }
    }
}
