import AtelierCore
import DrawingRoomLink
import Foundation

/// A wall the headset paints over the real one (decision 844): a layout's proposal carrying a color or an image.
public struct PaintedWall: Sendable, Equatable {
    public var wallID: String
    /// The proposal's own color, never a kind's default; nil when it has an image alone.
    public var color: LabColor?
    /// The finish's kind's roughness (`SurfaceKind.roughness`).
    public var roughness: Double
    /// Set only when its file is in the cache.
    public var image: SurfaceImage?
    public var imageFile: URL?

    public init(wallID: String, color: LabColor?, roughness: Double, image: SurfaceImage?, imageFile: URL?) {
        self.wallID = wallID
        self.color = color
        self.roughness = roughness
        self.image = image
        self.imageFile = imageFile
    }
}

/// A rug whose piece's image the headset lays on the real floor (decision 844).
public struct PaintedRug: Sendable, Equatable {
    public var itemID: String
    public var image: SurfaceImage
    public var imageFile: URL

    public init(itemID: String, image: SurfaceImage, imageFile: URL) {
        self.itemID = itemID
        self.image = image
        self.imageFile = imageFile
    }
}

/// What the headset paints of a scene (decision 844): the walls the layout proposes changing, to a color or an image,
/// and the rugs whose piece carries an image and no model. Only proposals are painted: the room's recorded finishes
/// say what is there, and the real wall already shows it. A proposal of a kind alone is not painted, since its color
/// would be the kind's made-up default. The floor is not painted.
public struct ScenePaint: Sendable, Equatable {
    /// How far in front of the real wall the paint stands, at first, in meters (the spec's first guess; the owner's
    /// device check settles it).
    public static let defaultPaintDepth = 0.06
    /// The paint depth the headset's − and + reach.
    public static let paintDepthRange = 0.02...0.15
    public static let paintDepthStep = 0.01
    /// How far above the floor a drawn rug's top lies, so a real rug or a threshold under it is covered; one over
    /// another lies a little higher (`ScenePlacement`, decision 1601).
    public static let rugLift = 0.03
    /// How much wider and taller than an opening its gap in the paint is, so a casing stays visible.
    public static let openingMargin = 0.08
    /// The most the scene's textures may take decoded, 4 bytes a pixel plus a third for mipmaps.
    public static let textureBudget = 512 * 1024 * 1024
    /// The longest side each texture is reduced to when the scene's would pass the budget.
    public static let reducedSide = 2048

    public var walls: [PaintedWall]
    public var rugs: [PaintedRug]
    /// Whether the scene proposes anything to paint, drawn now or not: the switch shows when true.
    public var hasProposals: Bool
    /// Whether an image the scene names is not in the cache.
    public var isMissingImages: Bool

    public init(walls: [PaintedWall], rugs: [PaintedRug], hasProposals: Bool, isMissingImages: Bool) {
        self.walls = walls
        self.rugs = rugs
        self.hasProposals = hasProposals
        self.isMissingImages = isMissingImages
    }

    /// Nothing painted.
    public static let none = ScenePaint(walls: [], rugs: [], hasProposals: false, isMissingImages: false)

    /// What `scene` paints with the image files in `imageFiles` (by `SurfaceImage.fileName`). A wall is painted when
    /// its proposed finish (`RoomSurfaces.proposedWallFinishes`) carries a color, or an image whose file is there; an
    /// image whose file is absent leaves the wall in its color, or unpainted when it has none. A rug is painted when
    /// `scene.rugImages` names it and its file is there. An older Mac's scene names no images (`images` is nil) and
    /// can never send them, so its images are never counted missing.
    public static func make(scene: SceneMessage, imageFiles: [String: URL]) -> ScenePaint {
        var walls: [PaintedWall] = []
        var hasProposals = false
        var isMissingImages = false
        let sendsImages = scene.images != nil
        for entry in RoomSurfaces.proposedWallFinishes(room: scene.room, layout: scene.layout)
        where entry.finish.isPainted {
            hasProposals = true
            let finish = entry.finish
            let file = finish.image.flatMap { imageFiles[$0.fileName] }
            if finish.image != nil && file == nil && sendsImages { isMissingImages = true }
            guard finish.color != nil || file != nil else { continue }
            walls.append(
                PaintedWall(
                    wallID: entry.wallID, color: finish.color, roughness: finish.kind.roughness,
                    image: file == nil ? nil : finish.image, imageFile: file))
        }
        var rugs: [PaintedRug] = []
        for rug in scene.rugImages ?? [] where scene.layout.item(rug.itemID)?.kind == .rug {
            hasProposals = true
            guard let file = imageFiles[rug.image.fileName] else {
                if sendsImages { isMissingImages = true }
                continue
            }
            rugs.append(PaintedRug(itemID: rug.itemID, image: rug.image, imageFile: file))
        }
        return ScenePaint(walls: walls, rugs: rugs, hasProposals: hasProposals, isMissingImages: isMissingImages)
    }

    /// The longest side to load each texture at: nil (as stored) while the images' decoded sizes, 4 bytes a pixel
    /// plus a third for mipmaps, total at most `textureBudget`; else `reducedSide`.
    public static func maximumTextureSide(pixelSizes: [(width: Int, height: Int)]) -> Int? {
        let bytes = pixelSizes.reduce(0.0) { $0 + Double($1.width) * Double($1.height) * 4 * 4 / 3 }
        return bytes <= Double(textureBudget) ? nil : reducedSide
    }
}

/// The surface a rug's image is drawn on, in its item's frame: a quad `ScenePaint.rugLift` up, front toward +z, and,
/// for a rug raised over another, its four sides down to the floor, so that it does not float past the rug under it
/// (decision 1783).
public struct PaintedRugSurface: Sendable, Equatable {
    public var positions: [SIMD3<Double>] = []
    public var normals: [SIMD3<Double>] = []
    public var coordinates: [SIMD2<Double>] = []
    /// Three a triangle, counterclockwise as seen from outside.
    public var indices: [UInt32] = []

    /// The image's top lies at the rug's back (local −z) and its left at local −x, turned by `quarterTurns`. A side shows
    /// the color of the image's edge above it, drawn straight down. `lift` is how far the item's pose is raised.
    public init(size: ItemSize, lift: Double, quarterTurns: Int) {
        let (x, z) = (size.width / 2, size.depth / 2)
        // Front left, front right, back right, back left, with (u, v) as the image reads from above.
        let corners: [(x: Double, z: Double, u: Double, v: Double)] = [
            (-x, z, 0, 0), (x, z, 1, 0), (x, -z, 1, 1), (-x, -z, 0, 1),
        ]
        let top = ScenePaint.rugLift
        func add(_ quad: [(corner: Int, y: Double)], normal: SIMD3<Double>) {
            let first = UInt32(positions.count)
            for (index, y) in quad {
                let corner = corners[index]
                let st = WallFaces.coordinate(u: corner.u, v: corner.v, quarterTurns: quarterTurns)
                positions.append(SIMD3(corner.x, y, corner.z))
                normals.append(normal)
                coordinates.append(SIMD2(st.s, st.t))
            }
            indices += [0, 1, 2, 0, 2, 3].map { first + $0 }
        }
        add((0..<4).map { ($0, top) }, normal: SIMD3(0, 1, 0))
        guard lift > 0 else { return }
        for (side, normal) in [SIMD3<Double>(0, 0, 1), SIMD3(1, 0, 0), SIMD3(0, 0, -1), SIMD3(-1, 0, 0)].enumerated() {
            let next = (side + 1) % 4
            add([(side, -lift), (next, -lift), (next, top), (side, top)], normal: normal)
        }
    }
}
