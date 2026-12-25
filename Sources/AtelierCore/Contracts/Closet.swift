import Foundation

/// A closet reached from a room: the space behind one of its walls (decision 1310). It is part of its room, stored in
/// `Room.closets`, in the room's own frame; the room's outline, walls and openings do not change for it.
///
/// Its outline is the closet's own inside faces, so the strip between the room's wall line and the closet's facing
/// edge is the wall's thickness, which nothing stores. It names the room's openings that lead into it. It has no
/// walls, openings or finishes of its own, but it may have built-ins (decision 1810).
public struct Closet: Codable, Sendable, Equatable {
    /// `closet-<n>`, unique among the room's closets, openings, walls and fixed features
    /// (`Room.nextClosetID(reserving:)`).
    public var id: String
    /// What the owner calls it, "Linen closet", or MagicPlan's label; `nil` when there is none.
    public var name: String?
    /// Its inside faces, in the room's frame, counterclockwise from above once validated.
    public var outline: [Vec2]
    public var ceilingHeight: Double
    /// The room's openings that lead into it; at least one.
    public var openingIDs: [String]
    /// Detected (from MagicPlan) or annotated (drawn or edited by the owner); `nil` when unknown. Nothing that
    /// measures reads it.
    public var origin: ElementOrigin?
    /// The source's own ID for the closet: for a MagicPlan closet, its `floorRoom`'s `uid`. Nothing that measures
    /// reads it.
    public var sourceUID: String?
    /// What is built into the closet, such as its shelves, in the room's frame (decision 1810); `nil` when nothing is,
    /// and then not written. Inside `outline` and under `ceilingHeight`, and never a fireplace.
    public var fixedFeatures: [FixedFeature]?

    public init(
        id: String, name: String? = nil, outline: [Vec2], ceilingHeight: Double, openingIDs: [String],
        origin: ElementOrigin? = nil, sourceUID: String? = nil, fixedFeatures: [FixedFeature]? = nil
    ) {
        self.id = id
        self.name = name
        self.outline = outline
        self.ceilingHeight = ceilingHeight
        self.openingIDs = openingIDs
        self.origin = origin
        self.sourceUID = sourceUID
        self.fixedFeatures = fixedFeatures
    }

    /// 0.60 m: how far a closet's facing edge may sit behind its door's wall. An interpretation, not a rule threshold:
    /// a bound against a closet drawn on the wrong wall.
    public static let maximumWallGap = 0.60
    /// 5°: how far from parallel to its door's wall the facing edge may be.
    public static let parallelTolerance = 5.0

    public var polygon: Polygon {
        Polygon(vertices: outline)
    }

    /// Square meters, positive whatever the winding.
    public var area: Double {
        polygon.area
    }

    /// The bounding box along and across the wall of its first opening; nil when that opening or wall is unknown.
    public func size(in room: Room) -> (along: Double, across: Double)? {
        guard let openingID = openingIDs.first, let opening = room.opening(openingID),
            let wall = room.wall(opening.wallID), !outline.isEmpty
        else { return nil }
        let direction = wall.segment.direction
        let normal = wall.inwardNormal
        let along = outline.map { $0.dot(direction) }
        let across = outline.map { $0.dot(normal) }
        guard let alongMin = along.min(), let alongMax = along.max(), let acrossMin = across.min(),
            let acrossMax = across.max()
        else { return nil }
        return (alongMax - alongMin, acrossMax - acrossMin)
    }
}

extension Room {
    /// The closet with this ID, if the room has one.
    public func closet(_ id: String) -> Closet? {
        closets?.first { $0.id == id }
    }

    /// The closet one of whose openings is `openingID`, if any.
    public func closet(behind openingID: String) -> Closet? {
        closets?.first { $0.openingIDs.contains(openingID) }
    }

    /// "closet-<n>", the lowest n whose ID no closet, opening, wall or fixed feature of the room uses. A room's closet
    /// door may already be called `closet-1` (decision 1311).
    public var nextClosetID: String {
        nextClosetID(reserving: [])
    }

    /// `nextClosetID`, skipping `reserved` as well: the IDs a room with layouts must not reuse, since a layout's ignored
    /// finding may still name a closet the room no longer has (`ProjectStore.closetIDsNamedByIgnores()`, decision 1432).
    public func nextClosetID(reserving reserved: Set<String>) -> String {
        var used = reserved
        used.formUnion(openings.map(\.id))
        used.formUnion(walls.map(\.id))
        used.formUnion(allFixedFeatures.map(\.id))
        used.formUnion((closets ?? []).map(\.id))
        var number = 1
        while used.contains("closet-\(number)") { number += 1 }
        return "closet-\(number)"
    }
}
