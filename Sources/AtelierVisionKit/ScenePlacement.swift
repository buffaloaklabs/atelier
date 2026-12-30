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
    /// The picture on wall art's front, drawn on its box; nil without one, or when its file is not in the cache
    /// (decision 2119).
    public var picture: PiecePicture?
    /// How far `pose` is raised over a rug under this one, as a model or an image is; 0 for a box, which is made taller
    /// instead (decision 1607).
    public var lift: Double
    /// The seat a sofa, chair or bed that things stand on shows when it is drawn as a box; nil for any other piece
    /// (decision 1884).
    public var seat: SeatFinder.Seat?

    public init(
        itemID: String, kind: FurnitureKind, size: ItemSize, pose: ItemPose, model: URL?, lift: Double = 0,
        seat: SeatFinder.Seat? = nil, picture: PiecePicture? = nil
    ) {
        self.itemID = itemID
        self.kind = kind
        self.size = size
        self.pose = pose
        self.model = model
        self.lift = lift
        self.seat = seat
        self.picture = picture
    }

    /// The size of the copy of its model that stands on the floor under a raised rug, `lift` below its pose; nil for a
    /// piece that is not raised (decision 1783).
    public var underlay: ItemSize? { lift > 0 ? RugStack.underlay(of: size, lift: lift) : nil }

    /// Where the box drawn in place of a model that did not load starts below the pose, and how high it is: a raised
    /// rug's reaches down to the floor (decision 1783).
    public var fallbackBox: (bottom: Double, height: Double) { (-lift, pose.boxHeight + lift) }

    /// The boxes drawn in place of the model, the one whose front carries the dark strip first: the whole piece, or its
    /// seat and then its back, so that what stands on the seat shows, as `USDExporter` draws it (decisions 1877 and
    /// 1884).
    public var fallbackBoxes: [PieceBox] {
        let (bottom, height) = fallbackBox
        return PieceBox.boxes(bottom: bottom, height: height, depth: size.depth, seat: seat)
    }
}

/// A picture in the cache, and how far it is turned.
public struct PiecePicture: Sendable, Equatable {
    public var file: URL
    public var quarterTurns: Int

    public init(file: URL, quarterTurns: Int) {
        self.file = file
        self.quarterTurns = quarterTurns
    }

    /// The image coordinates at the front's corners as the owner sees them: bottom left, bottom right, top right, top
    /// left. The art's left is local −x, as `USDExporter` draws it (decision 1194).
    public var corners: [SIMD2<Double>] {
        [(0.0, 0.0), (1, 0), (1, 1), (0, 1)].map { u, v in
            let st = WallFaces.coordinate(u: u, v: v, quarterTurns: quarterTurns)
            return SIMD2(st.s, st.t)
        }
    }
}

/// One box of a piece drawn without its model, as wide as the piece, in the piece's frame, its front toward +z.
public struct PieceBox: Sendable, Equatable {
    public var bottom: Double
    public var height: Double
    public var depth: Double
    public var centerZ: Double

    public init(bottom: Double, height: Double, depth: Double, centerZ: Double) {
        self.bottom = bottom
        self.height = height
        self.depth = depth
        self.centerZ = centerZ
    }

    /// A piece `depth` deep as one box, or, with a `seat` clearly below its top, as the seat and then the back behind it.
    static func boxes(bottom: Double, height: Double, depth: Double, seat: SeatFinder.Seat?) -> [PieceBox] {
        guard let seat, seat.height < height - 0.05 else {
            return [PieceBox(bottom: bottom, height: height, depth: depth, centerZ: 0)]
        }
        let back = seat.backDepth
        return [
            PieceBox(bottom: bottom, height: seat.height, depth: depth - back, centerZ: back / 2),
            PieceBox(bottom: bottom, height: height, depth: back, centerZ: (back - depth) / 2),
        ]
    }
}

extension SceneMessage {
    /// Each seat height the scene carries, by its item's ID.
    var seatHeightsByItem: [String: Double] {
        Dictionary((seatHeights ?? []).map { ($0.itemID, $0.height) }, uniquingKeysWith: { first, _ in first })
    }
}

/// A scene's items placed through Core's `ItemPose`, the same pose the USDZ exporter uses (decision 522).
public enum ScenePlacement {
    /// Every item of `scene`, in the layout's order, each with its file from `modelFiles` (by item ID) when it has one.
    /// A rug over another is raised to lie on it (`RugStack`, decision 1601), those in `paintedRugs` counted as high as
    /// their image is drawn. A rug drawn as its box is made taller instead, so that its bottom stays on the floor where
    /// it reaches past the rug under it (decision 1607). Wall art's picture is found in `imageFiles`, by `SurfaceImage.fileName`.
    public static func pieces(
        of scene: SceneMessage, modelFiles: [String: URL], imageFiles: [String: URL] = [:],
        paintedRugs: Set<String> = []
    ) -> [PlacedPiece] {
        let lifts = RugStack.lifts(of: scene.layout.items) { rug in
            if paintedRugs.contains(rug.id) { return ScenePaint.rugLift }
            return modelFiles[rug.id] == nil ? ItemPose.rugHeight : rug.size.height
        }
        let seats = scene.seatHeightsByItem
        let art = Dictionary(
            (scene.artImages ?? []).map { ($0.itemID, $0.image) }, uniquingKeysWith: { first, _ in first })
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
                lift: lift,
                seat: seats[item.id].map {
                    SeatFinder.Seat(height: $0, backDepth: Stacking.defaultBackDepth(of: item))
                },
                picture: art[item.id].flatMap { image in
                    imageFiles[image.fileName].map { PiecePicture(file: $0, quarterTurns: image.quarterTurns) }
                })
        }
    }
}
