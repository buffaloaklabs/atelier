import Foundation

/// One wall's own finish, where it differs from the room's walls as a whole.
public struct WallFinish: Codable, Sendable, Equatable {
    public var wallID: String
    public var finish: SurfaceFinish

    public init(wallID: String, finish: SurfaceFinish) {
        self.wallID = wallID
        self.finish = finish
    }
}

/// A room's floor and wall finishes (decision 761): on a `Room`, what is there; on a `Layout`, what the variant
/// proposes instead (decision 762). A finish covers a whole wall, floor to ceiling, or the whole floor. No rule,
/// solver, repair, improve or plan reads one (decision 765), and a prompt only as `AppearanceNotes`, when asked
/// (decision 1266).
public struct RoomSurfaces: Codable, Sendable, Equatable {
    /// The whole floor.
    public var floor: SurfaceFinish?
    /// Every wall without its own entry in `wallFinishes`.
    public var walls: SurfaceFinish?
    /// The walls that differ, in wall order.
    public var wallFinishes: [WallFinish]

    public init(floor: SurfaceFinish? = nil, walls: SurfaceFinish? = nil, wallFinishes: [WallFinish] = []) {
        self.floor = floor
        self.walls = walls
        self.wallFinishes = wallFinishes
    }

    private enum CodingKeys: String, CodingKey {
        case floor, walls, wallFinishes
    }

    public init(from decoder: any Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        floor = try container.decodeIfPresent(SurfaceFinish.self, forKey: .floor)
        walls = try container.decodeIfPresent(SurfaceFinish.self, forKey: .walls)
        wallFinishes = try container.decodeIfPresent([WallFinish].self, forKey: .wallFinishes) ?? []
    }

    public func encode(to encoder: any Encoder) throws {
        var container = encoder.container(keyedBy: CodingKeys.self)
        try container.encodeIfPresent(floor, forKey: .floor)
        try container.encodeIfPresent(walls, forKey: .walls)
        try container.encode(wallFinishes, forKey: .wallFinishes)
    }

    /// Nothing in it: written as absent instead.
    public var isEmpty: Bool { floor == nil && walls == nil && wallFinishes.isEmpty }

    /// Whether any finish here carries an image, the floor's included (decisions 820 and 1183): what raises a room to
    /// version 4 and a layout to 3, unless `hasFloorImageOrTile` raises them further.
    public var hasImage: Bool {
        floor?.image != nil || walls?.image != nil || wallFinishes.contains { $0.finish.image != nil }
    }

    /// Whether the floor carries an image or any image here is tiled (decision 1183): what raises a room to version 9,
    /// a layout to 7 and a finishes history line to 13 (decision 1184).
    public var hasFloorImageOrTile: Bool {
        floor?.image != nil || walls?.image?.tile != nil || wallFinishes.contains { $0.finish.image?.tile != nil }
    }

    /// Whether any finish here is the designer's (`FinishSource.designer`), which only a layout's proposal may hold:
    /// what raises a layout to version 9 and a `setSurfaces` history line to 19 (decision 1263).
    public var hasDesignerFinish: Bool {
        floor?.source == .designer || walls?.source == .designer
            || wallFinishes.contains { $0.finish.source == .designer }
    }

    /// `nil` when empty, else these surfaces: how an answer or an edit stores them.
    var nonEmpty: RoomSurfaces? { isEmpty ? nil : self }

    /// A wall's finish here: its own entry, else `walls`.
    public func finish(ofWall id: String) -> SurfaceFinish? {
        wallFinishes.first { $0.wallID == id }?.finish ?? walls
    }

    /// Problems with these surfaces against `walls`, each with its JSON Pointer path under `path`: an entry naming
    /// no wall, a wall listed twice, entries out of wall order, nothing in it, a tiled floor image turned by quarters, a
    /// wall's tile with a direction (decision 1183), and each finish's own problems. `proposal` says these are a
    /// layout's, whose finishes may be the designer's; a room's may not (decision 1263).
    func check(at path: String, walls: [Wall], proposal: Bool, into issues: inout IssueList) {
        if isEmpty { issues.add(path, "is empty; leave it out instead") }
        floor?.check(at: "\(path)/floor", allowsDesigner: proposal, into: &issues)
        if let image = floor?.image, image.tile != nil, image.quarterTurns != 0 {
            issues.add(
                "\(path)/floor/image/quarterTurns",
                "is \(image.quarterTurns); a tiled floor image is turned by its tile's directionDegrees")
        }
        self.walls?.check(at: "\(path)/walls", allowsDesigner: proposal, into: &issues)
        Self.checkWallTile(self.walls, at: "\(path)/walls", into: &issues)
        let order = Dictionary(walls.enumerated().map { ($1.id, $0) }, uniquingKeysWith: { first, _ in first })
        var seen = Set<String>()
        var lastIndex = -1
        var inOrder = true
        for (index, entry) in wallFinishes.enumerated() {
            let entryPath = "\(path)/wallFinishes/\(index)"
            if let wallIndex = order[entry.wallID] {
                if !seen.insert(entry.wallID).inserted {
                    issues.add("\(entryPath)/wallID", "lists wall '\(entry.wallID)' again")
                } else {
                    if wallIndex < lastIndex { inOrder = false }
                    lastIndex = wallIndex
                }
            } else {
                issues.add("\(entryPath)/wallID", "names unknown wall '\(entry.wallID)'")
            }
            entry.finish.check(at: "\(entryPath)/finish", allowsDesigner: proposal, into: &issues)
            Self.checkWallTile(entry.finish, at: "\(entryPath)/finish", into: &issues)
        }
        if !inOrder { issues.add("\(path)/wallFinishes", "is not in wall order") }
    }

    /// A wall finish's tile has no direction: only a floor's tile is laid in one (decision 1183).
    private static func checkWallTile(_ finish: SurfaceFinish?, at path: String, into issues: inout IssueList) {
        if finish?.image?.tile?.directionDegrees != nil {
            issues.add("\(path)/image/tile/directionDegrees", "is set; only a floor's tile has a direction")
        }
    }

    /// These surfaces with `wallFinishes` in the order of `walls`, entries naming none of them left out.
    public func sorted(by walls: [Wall]) -> RoomSurfaces {
        var copy = self
        copy.wallFinishes = walls.compactMap { wall in wallFinishes.first { $0.wallID == wall.id } }
        return copy
    }

    /// What each surface is drawn in, the one reader every export and view uses (decision 762): `walls` always
    /// `nil`; `floor` the layout's proposal, else the room's; `wallFinishes` one entry per wall that has a finish, in
    /// wall order, from the layout's entry for it, else the layout's `walls`, else the room's entry, else the room's
    /// `walls`. A `nil` floor or a wall without an entry is drawn in today's neutral color.
    public static func effective(room: Room, layout: Layout?) -> RoomSurfaces {
        let proposed = layout?.proposedSurfaces
        let existing = room.surfaces
        var result = RoomSurfaces(floor: proposed?.floor ?? existing?.floor)
        for wall in room.walls {
            let finish =
                proposed?.wallFinishes.first { $0.wallID == wall.id }?.finish ?? proposed?.walls
                ?? existing?.finish(ofWall: wall.id)
            if let finish { result.wallFinishes.append(WallFinish(wallID: wall.id, finish: finish)) }
        }
        return result
    }

    /// Whether wall `wallID`'s effective finish, by `effective(room:layout:)`'s precedence, comes from an entry of its
    /// own in `wallFinishes`, the layout's or the room's, rather than from a `walls` finish the room's walls share. A
    /// tiled image on a wall with its own finish starts its repeat at the wall's start; one shared by the walls runs on
    /// around the room (decision 1185).
    public static func wallHasOwnFinish(_ wallID: String, room: Room, layout: Layout?) -> Bool {
        let proposed = layout?.proposedSurfaces
        if proposed?.wallFinishes.contains(where: { $0.wallID == wallID }) == true { return true }
        if proposed?.walls != nil { return false }
        return room.surfaces?.wallFinishes.contains { $0.wallID == wallID } == true
    }

    /// One entry per wall the layout proposes a finish for, in wall order: the layout's own entry for the wall, else
    /// its proposal's `walls` (decision 844). Never reads `room.surfaces`: what the room records is what is there, and
    /// the anchored viewer paints only what a layout proposes changing.
    public static func proposedWallFinishes(room: Room, layout: Layout) -> [WallFinish] {
        guard let proposed = layout.proposedSurfaces else { return [] }
        return room.walls.compactMap { wall in
            proposed.finish(ofWall: wall.id).map { WallFinish(wallID: wall.id, finish: $0) }
        }
    }
}
