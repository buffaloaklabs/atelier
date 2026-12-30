import AtelierCore
import Foundation

/// What the headset shows: a room, a layout in it, and the models of the items whose piece has one (decision 523);
/// and the image files its proposed walls and its rugs may draw (decision 842).
public struct SceneMessage: Codable, Sendable, Equatable {
    /// Names this send, so the headset's `shown` or `refused` answers it.
    public var sendID: UUID
    public var room: Room
    public var layout: Layout
    /// The room and layout in words, "living-rect – good".
    public var layoutName: String
    /// What makes the layout invalid, in words, when it is.
    public var invalidSummary: String?
    /// One per item whose piece has a model, naming the model by its SHA-256.
    public var models: [ItemModel]
    /// One per image file the scene's proposed walls and drawn rugs name and the Mac has, each once (decision 842);
    /// nil, never empty, so a scene without images encodes as an older build's did. An older headset ignores it.
    public var images: [SceneImage]?
    /// One per rug item whose piece carries an image and no model (decision 842); nil, never empty.
    public var rugImages: [RugImage]?
    /// One per wall art item whose piece carries an image the Mac has (decision 2119); nil, never empty. Each lists its own
    /// file, never in `images`, since an older headset refuses a scene listing an image it finds no use for.
    public var artImages: [ArtImage]?
    /// One per seat or bed that has a seat's height, which `layout` is sent without (decision 1876), so that one drawn
    /// as a box shows what stands on it (decision 1884); nil, never empty. An older headset ignores it.
    public var seatHeights: [SeatHeight]?
    /// The items whose piece is a change the owner has not kept (decision 2107); nil, never empty.
    public var proposed: [String]?
    /// Whether the Mac takes changes asked for in the headset (decision 2107); nil, never false.
    public var takesChanges: Bool?

    public init(
        sendID: UUID, room: Room, layout: Layout, layoutName: String, invalidSummary: String?, models: [ItemModel],
        images: [SceneImage] = [], rugImages: [RugImage] = [], artImages: [ArtImage] = [],
        seatHeights: [SeatHeight] = [],
        proposed: [String] = [], takesChanges: Bool = false
    ) {
        self.sendID = sendID
        self.room = room
        self.layout = layout
        self.layoutName = layoutName
        self.invalidSummary = invalidSummary
        self.models = models
        self.images = images.isEmpty ? nil : images
        self.rugImages = rugImages.isEmpty ? nil : rugImages
        self.artImages = artImages.isEmpty ? nil : artImages
        self.seatHeights = seatHeights.isEmpty ? nil : seatHeights
        self.proposed = proposed.isEmpty ? nil : proposed
        self.takesChanges = takesChanges ? true : nil
    }

    /// Every image file the scene may draw, each once by file name, in order: its proposed wall finishes' images
    /// (`RoomSurfaces.proposedWallFinishes`, never the room's own) and then its rug images'. A wall's or a rug's
    /// `quarterTurns` is its own; the first naming a file is kept.
    public var namedImages: [SurfaceImage] {
        var seen: Set<String> = []
        let walls = RoomSurfaces.proposedWallFinishes(room: room, layout: layout).compactMap(\.finish.image)
        let rugs = (rugImages ?? []).map(\.image)
        return (walls + rugs).filter { seen.insert($0.fileName).inserted }
    }

    /// Every image file the scene lists, each once: `images`, then its wall art's.
    public var listedImages: [SceneImage] {
        var seen: Set<String> = []
        return ((images ?? []) + (artImages ?? []).map(\.file)).filter { seen.insert($0.digest).inserted }
    }

    /// This scene with its room and layout validated, its models naming items of the layout, once each, by valid
    /// digests and sizes within `limits`; `.malformed` with the reason otherwise.
    public func checked(limits: FrameLimits = .standard) throws(LinkError) -> SceneMessage {
        let room: Room
        let layout: Layout
        do {
            room = try self.room.validated()
            layout = try self.layout.validated(in: room)
        } catch {
            throw .malformed("the scene's room or layout is invalid: \(error.description)")
        }
        var seen: Set<String> = []
        for model in models {
            guard layout.item(model.itemID) != nil else {
                throw .malformed("a model names \(model.itemID), which is not an item of the layout")
            }
            guard seen.insert(model.itemID).inserted else {
                throw .malformed("\(model.itemID) is given two models")
            }
            guard LinkFrame.isDigest(model.digest) else {
                throw .malformed("\(model.itemID)'s model digest is not 64 lowercase hex digits")
            }
            guard model.byteCount > 0, model.byteCount <= limits.modelBody else {
                throw .malformed("\(model.itemID)'s model is \(model.byteCount) bytes")
            }
        }
        var checked = self
        checked.room = room
        checked.layout = layout
        try checked.checkImages(limits: limits)
        try checked.checkArtImages(limits: limits)
        try checked.checkSeatHeights()
        let proposed = self.proposed ?? []
        guard Set(proposed).count == proposed.count, proposed.allSatisfy({ layout.item($0) != nil }) else {
            throw .malformed("a proposed item is not in the layout, or is named twice")
        }
        return checked
    }

    /// The seat heights (decision 1884): each a seat or bed of the layout, listed once, above the floor and no higher
    /// than the item.
    private func checkSeatHeights() throws(LinkError) {
        var seen: Set<String> = []
        for seat in seatHeights ?? [] {
            guard let item = layout.item(seat.itemID) else {
                throw .malformed("a seat height names \(seat.itemID), which is not an item of the layout")
            }
            guard Stacking.seatKinds.contains(item.kind) else {
                throw .malformed("a seat height names \(seat.itemID), which is not a seat or bed")
            }
            guard seen.insert(seat.itemID).inserted else {
                throw .malformed("\(seat.itemID) is given two seat heights")
            }
            guard seat.height > 0, seat.height <= item.size.height + 1e-9 else {
                throw .malformed("\(seat.itemID)'s seat height is \(seat.height) m")
            }
        }
    }

    /// The wall art's images (decision 2119): each a wall art item of the layout without a model, listed once, its image
    /// never tiled and its file within `limits`.
    private func checkArtImages(limits: FrameLimits) throws(LinkError) {
        var seen: Set<String> = []
        for art in artImages ?? [] {
            guard layout.item(art.itemID)?.kind == .wallArt else {
                throw .malformed("an art image names \(art.itemID), which is not wall art of the layout")
            }
            guard seen.insert(art.itemID).inserted else { throw .malformed("\(art.itemID) is given two art images") }
            guard !models.contains(where: { $0.itemID == art.itemID }) else {
                throw .malformed("\(art.itemID) is given a model and an art image")
            }
            guard LinkFrame.isDigest(art.image.digest) else {
                throw .malformed("\(art.itemID)'s image digest is not 64 lowercase hex digits")
            }
            guard art.image.tile == nil else { throw .malformed("\(art.itemID)'s image is tiled") }
            guard art.byteCount > 0, art.byteCount <= limits.imageBody else {
                throw .malformed("\(art.itemID)'s image is \(art.byteCount) bytes")
            }
        }
    }

    /// The images and rug images (decision 842): each image a valid digest of a file the scene names, of a size
    /// within `limits`, listed once; each rug image a rug of the layout without a model, listed once, and never tiled
    /// (decision 1186).
    private func checkImages(limits: FrameLimits) throws(LinkError) {
        var rugs: Set<String> = []
        let modelled = Set(models.map(\.itemID))
        for rug in rugImages ?? [] {
            guard let item = layout.item(rug.itemID) else {
                throw .malformed("a rug image names \(rug.itemID), which is not an item of the layout")
            }
            guard item.kind == .rug else { throw .malformed("a rug image names \(rug.itemID), which is not a rug") }
            guard rugs.insert(rug.itemID).inserted else { throw .malformed("\(rug.itemID) is given two rug images") }
            guard !modelled.contains(rug.itemID) else {
                throw .malformed("\(rug.itemID) is given a model and a rug image")
            }
            guard LinkFrame.isDigest(rug.image.digest) else {
                throw .malformed("\(rug.itemID)'s image digest is not 64 lowercase hex digits")
            }
            guard rug.image.tile == nil else { throw .malformed("\(rug.itemID)'s image is tiled") }
        }
        let named = Set(namedImages.map(\.fileName))
        var digests: Set<String> = []
        for image in images ?? [] {
            guard LinkFrame.isDigest(image.digest) else {
                throw .malformed("an image digest is not 64 lowercase hex digits")
            }
            guard image.byteCount > 0, image.byteCount <= limits.imageBody else {
                throw .malformed("the image \(image.fileName) is \(image.byteCount) bytes")
            }
            guard digests.insert(image.digest).inserted else {
                throw .malformed("the image \(image.digest) is listed twice")
            }
            guard named.contains(image.fileName) else {
                throw .malformed("the image \(image.fileName) is not named by a proposed wall or a rug of the scene")
            }
        }
    }
}

/// An image file a scene may draw, named by the SHA-256 of its bytes, which is its name on the Mac (decisions 822
/// and 842).
public struct SceneImage: Codable, Sendable, Equatable {
    /// 64 lowercase hex digits.
    public var digest: String
    public var fileExtension: SurfaceImage.FileExtension
    public var byteCount: Int

    public init(digest: String, fileExtension: SurfaceImage.FileExtension, byteCount: Int) {
        self.digest = digest
        self.fileExtension = fileExtension
        self.byteCount = byteCount
    }

    /// `<digest>.<ext>`, as `SurfaceImage.fileName` names it.
    public var fileName: String { "\(digest).\(fileExtension.rawValue)" }
}

/// A rug item's image, its piece's (decision 821), carried with the scene so the headset need not know pieces.
public struct RugImage: Codable, Sendable, Equatable {
    public var itemID: String
    public var image: SurfaceImage

    public init(itemID: String, image: SurfaceImage) {
        self.itemID = itemID
        self.image = image
    }
}

/// A wall art item's image, its piece's (decision 1193), with its file's size (decision 2119).
public struct ArtImage: Codable, Sendable, Equatable {
    public var itemID: String
    public var image: SurfaceImage
    public var byteCount: Int

    public init(itemID: String, image: SurfaceImage, byteCount: Int) {
        self.itemID = itemID
        self.image = image
        self.byteCount = byteCount
    }

    var file: SceneImage {
        SceneImage(digest: image.digest, fileExtension: image.fileExtension, byteCount: byteCount)
    }
}

/// How high a seat or bed holds what stands on it, above its own bottom, in meters (decision 1884).
public struct SeatHeight: Codable, Sendable, Equatable {
    public var itemID: String
    public var height: Double

    public init(itemID: String, height: Double) {
        self.itemID = itemID
        self.height = height
    }
}

/// The JSON header of an image frame (decision 842); the image's bytes follow as the frame's body.
public struct ImageHeader: Codable, Sendable, Equatable {
    public var digest: String
    public var fileExtension: SurfaceImage.FileExtension
    public var byteCount: Int

    public init(digest: String, fileExtension: SurfaceImage.FileExtension, byteCount: Int) {
        self.digest = digest
        self.fileExtension = fileExtension
        self.byteCount = byteCount
    }

    /// `<digest>.<ext>`.
    public var fileName: String { "\(digest).\(fileExtension.rawValue)" }
}

/// An item's model, named by the SHA-256 of its USDZ file.
public struct ItemModel: Codable, Sendable, Equatable {
    public var itemID: String
    /// 64 lowercase hex digits.
    public var digest: String
    public var byteCount: Int

    public init(itemID: String, digest: String, byteCount: Int) {
        self.itemID = itemID
        self.digest = digest
        self.byteCount = byteCount
    }
}

/// The JSON header of a model frame; the model's bytes follow as the frame's body.
public struct ModelHeader: Codable, Sendable, Equatable {
    public var digest: String
    public var byteCount: Int

    public init(digest: String, byteCount: Int) {
        self.digest = digest
        self.byteCount = byteCount
    }
}
