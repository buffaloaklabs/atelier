import Foundation

/// One problem found in a contract. `path` is a JSON Pointer to the offending value, such as `/items/2/size/width`.
public struct ValidationIssue: Codable, Sendable, Equatable, CustomStringConvertible {
    public var path: String
    public var problem: String

    public init(path: String, problem: String) {
        self.path = path
        self.problem = problem
    }

    public var description: String {
        "\(path): \(problem)"
    }
}

/// Every problem found while validating a contract, not only the first.
public struct ValidationError: Error, Sendable, Equatable, CustomStringConvertible {
    public var issues: [ValidationIssue]

    public init(issues: [ValidationIssue]) {
        self.issues = issues
    }

    public var description: String {
        let count = issues.count == 1 ? "1 problem" : "\(issues.count) problems"
        return (["\(count):"] + issues.map { "  \($0)" }).joined(separator: "\n")
    }
}

/// How far a wall's ends may sit from its outline edge, and how far a feature may poke through the outline.
private let geometryTolerance = 0.01

/// How far from the origin an outline vertex may lie, in meters along either axis. Measurements snap points to a grid
/// counted from the room's corner, and past this rounding noise could start to move a point between grid cells, so a
/// room's results would depend on where it sits in the frame.
private let maximumCoordinate = 1000.0

// MARK: - Room

extension Room {
    /// This room checked and normalized.
    ///
    /// The outline loses a repeated closing vertex and collinear vertices and is turned counterclockwise as seen from
    /// above. Walls are rebuilt to match its edges in order: walls split by a dropped collinear vertex merge under the
    /// first piece's ID, and openings move onto the merged or reversed walls with their offsets and hinges adjusted.
    /// Everything else wrong is reported: an outline with fewer than three vertices or crossing edges, walls off the
    /// outline, openings that do not fit their wall or overlap, unknown IDs, and non-finite or non-positive numbers.
    public func validated() throws(ValidationError) -> Room {
        let (room, issues) = normalized()
        guard issues.isEmpty else { throw ValidationError(issues: issues) }
        return room
    }

    /// This room normalized as `validated()` normalizes it, with every issue `validated()` would throw; `validated()`
    /// is this, throwing when the issues are not empty. For a room found in an import that does not validate yet
    /// (decision 357). When the outline itself is unusable the room comes back as it was; an opening that cannot be
    /// placed on its wall (an unknown wall, a bad number, a span past the wall's end) is left out of the room returned,
    /// and its issue says why.
    public func normalized() -> (room: Room, issues: [ValidationIssue]) {
        var issues = IssueList()
        issues.checkSchemaVersion(schemaVersion, current: Room.currentSchemaVersion)
        issues.checkID(id, at: "/id")
        issues.checkPositive(ceilingHeight, at: "/ceilingHeight")
        if let ceilingPeakHeight, issues.checkPositive(ceilingPeakHeight, at: "/ceilingPeakHeight"),
            ceilingPeakHeight < ceilingHeight
        {
            issues.add(
                "/ceilingPeakHeight",
                "is \(meters(ceilingPeakHeight)), below the ceiling height \(meters(ceilingHeight)); the highest point "
                    + "is at least the ceiling")
        }
        issues.checkTransform(provenance.worldFromRoom, at: "/provenance/worldFromRoom")

        let polygon = validatedOutline(into: &issues)
        let usableWalls = validatedWallIndices(into: &issues)
        var rebuiltWalls: [Wall] = []
        var placements: [String: WallPlacement] = [:]
        if let polygon {
            (rebuiltWalls, placements) = rebuildWalls(along: polygon, using: usableWalls, into: &issues)
        }
        let movedOpenings = validatedOpenings(
            usableWalls: usableWalls, placements: placements, rebuiltWalls: rebuiltWalls, into: &issues)
        let validClosets = validatedClosets(
            outline: polygon, openings: movedOpenings, walls: rebuiltWalls, into: &issues)
        let features = validatedFeatures(inside: polygon, into: &issues)
        if let mainEntryID,
            !openings.contains(where: { $0.id == mainEntryID && ($0.kind == .door || $0.kind == .passage) })
        {
            issues.add("/mainEntryID", "names unknown door or passage '\(mainEntryID)'")
        } else if let mainEntryID, opening(mainEntryID)?.kind == .passage, let closet = closet(behind: mainEntryID) {
            // A passage into a closet leads only into the closet (decisions 1311 and 1313).
            issues.add(
                "/mainEntryID", "names passage '\(mainEntryID)', which leads only into closet '\(closet.id)'")
        }

        surfaces?.check(at: "/surfaces", walls: walls, proposal: false, into: &issues)
        if let surfaces, polygon != nil {
            let rebuiltIDs = Set(rebuiltWalls.map(\.id))
            let writtenIDs = Set(walls.map(\.id))
            for (index, entry) in surfaces.wallFinishes.enumerated()
            where writtenIDs.contains(entry.wallID) && !rebuiltIDs.contains(entry.wallID) {
                issues.add(
                    "/surfaces/wallFinishes/\(index)/wallID",
                    "names wall '\(entry.wallID)', which is no longer a wall of the room once its outline is "
                        + "normalized")
            }
        }

        coverings?.check(at: "/coverings", openings: openings, into: &issues)
        if let sourceUID, sourceUID.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            issues.add("/sourceUID", "is empty; leave it out instead")
        }
        if let about {
            if RoomAbout.tidied(about) == nil {
                issues.add("/about", "is empty; leave it out instead")
            } else if about.count > RoomAbout.maximumLength {
                issues.add("/about", "has \(about.count) characters, more than \(RoomAbout.maximumLength)")
            }
        }

        guard let polygon else { return (self, issues.items) }
        var room = self
        room.outline = polygon.vertices
        room.walls = rebuiltWalls
        // Each finish stays on the wall it names, in the rebuilt walls' order (decision 761).
        room.surfaces = surfaces?.sorted(by: rebuiltWalls)
        room.openings = movedOpenings
        // Each closet in the written order, its outline normalized; an empty list is none (decision 1311).
        room.closets = validClosets
        // Each covering stays on the opening it names, in the openings' order (decision 881).
        room.coverings = coverings?.sorted(by: movedOpenings)
        room.fixedFeatures = features
        // Written at the lowest version that holds it (decisions 364, 761, 860, 881, 1311, 1361 and 1810), once a
        // too-new version has been reported.
        if schemaVersion >= 1 && schemaVersion <= Room.currentSchemaVersion {
            room.schemaVersion = room.lowestSchemaVersion
        }
        return (room, issues.items)
    }

    private func validatedOutline(into issues: inout IssueList) -> Polygon? {
        let nonFinite = outline.indices.filter { !outline[$0].isFinite }
        for index in nonFinite {
            issues.add("/outline/\(index)", "is not finite")
        }
        guard nonFinite.isEmpty else { return nil }
        for (index, vertex) in outline.enumerated() where max(abs(vertex.x), abs(vertex.z)) > maximumCoordinate {
            issues.add(
                "/outline/\(index)",
                "lies more than \(Int(maximumCoordinate)) m from the origin; re-center the room near the origin")
        }
        let normalized = outlinePolygon.normalized()
        if normalized.vertices.count < 3 {
            issues.add("/outline", "has fewer than three distinct, non-collinear vertices")
            return nil
        }
        if !normalized.isSimple {
            issues.add("/outline", "is self-intersecting: two of its edges cross or touch")
            return nil
        }
        return normalized
    }

    private func validatedWallIndices(into issues: inout IssueList) -> [Int] {
        if walls.isEmpty {
            issues.add("/walls", "is empty; every outline edge needs a wall")
        }
        var seen = Set<String>()
        var usable: [Int] = []
        for (index, wall) in walls.enumerated() {
            let path = "/walls/\(index)"
            var ok = issues.checkID(wall.id, at: "\(path)/id")
            if ok && !seen.insert(wall.id).inserted {
                issues.add("\(path)/id", "duplicates wall '\(wall.id)'")
                ok = false
            }
            ok = issues.checkFinite(wall.start, at: "\(path)/start") && ok
            ok = issues.checkFinite(wall.end, at: "\(path)/end") && ok
            ok = issues.checkPositive(wall.height, at: "\(path)/height") && ok
            if ok && wall.length <= 1e-6 {
                issues.add(path, "has zero length")
                ok = false
            }
            if ok { usable.append(index) }
        }
        return usable
    }

    private func rebuildWalls(
        along polygon: Polygon,
        using usableWalls: [Int],
        into issues: inout IssueList
    ) -> ([Wall], [String: WallPlacement]) {
        var rebuilt: [Wall] = []
        var placements: [String: WallPlacement] = [:]
        var placed = Set<Int>()
        // A wall whose ends are an edge's ends is that edge's alone: one shorter than the tolerance also lies along its
        // neighbors, and would leave its own edge without a wall (decision 1684).
        let edges = polygon.edges
        var edgeOfWall: [Int: Int] = [:]
        for index in usableWalls {
            let wall = walls[index]
            func matches(_ a: Vec2, _ b: Vec2) -> Bool {
                a.distance(to: wall.start) <= 1e-6 && b.distance(to: wall.end) <= 1e-6
            }
            edgeOfWall[index] = edges.firstIndex { matches($0.a, $0.b) || matches($0.b, $0.a) }
        }
        for (edgeIndex, edge) in edges.enumerated() {
            func along(_ wall: Wall) -> Double {
                min((wall.start - edge.a).dot(edge.direction), (wall.end - edge.a).dot(edge.direction))
            }
            let pieces = usableWalls.filter { index in
                !placed.contains(index) && (edgeOfWall[index] ?? edgeIndex) == edgeIndex
                    && edge.distance(to: walls[index].start) <= geometryTolerance
                    && edge.distance(to: walls[index].end) <= geometryTolerance
            }
            .sorted { along(walls[$0]) < along(walls[$1]) }
            guard let first = pieces.first else {
                issues.add(
                    "/walls", "has no wall along the outline edge from \(describe(edge.a)) to \(describe(edge.b))")
                continue
            }
            let covered = pieces.map { walls[$0].length }.reduce(0, +)
            if abs(covered - edge.length) > 2 * geometryTolerance {
                issues.add(
                    "/walls",
                    "covers \(meters(covered)) of the \(meters(edge.length)) outline edge from \(describe(edge.a)) "
                        + "to \(describe(edge.b))")
            }
            let id = walls[first].id
            // A merged wall keeps its first piece's origin, unless a piece was inferred: merging must not hide a wall
            // a person still has to confirm.
            let origin = pieces.contains { walls[$0].origin == .inferred } ? .inferred : walls[first].origin
            rebuilt.append(Wall(id: id, start: edge.a, end: edge.b, height: walls[first].height, origin: origin))
            for index in pieces {
                placed.insert(index)
                let wall = walls[index]
                placements[wall.id] = WallPlacement(
                    wallID: id,
                    startAlong: along(wall),
                    reversed: (wall.end - wall.start).dot(edge.direction) < 0,
                    length: wall.length)
            }
        }
        for index in usableWalls where !placed.contains(index) {
            issues.add("/walls/\(index)", "does not run along an edge of the outline")
        }
        return (rebuilt, placements)
    }

    private func validatedOpenings(
        usableWalls: [Int],
        placements: [String: WallPlacement],
        rebuiltWalls: [Wall],
        into issues: inout IssueList
    ) -> [Opening] {
        var seen = Set<String>()
        var moved: [(index: Int, opening: Opening)] = []
        for (index, opening) in openings.enumerated() {
            let path = "/openings/\(index)"
            var ok = issues.checkID(opening.id, at: "\(path)/id")
            if ok && !seen.insert(opening.id).inserted {
                issues.add("\(path)/id", "duplicates opening '\(opening.id)'")
                ok = false
            }
            ok = issues.checkNonNegative(opening.offset, at: "\(path)/offset") && ok
            ok = issues.checkPositive(opening.width, at: "\(path)/width") && ok
            ok = issues.checkNonNegative(opening.sillHeight, at: "\(path)/sillHeight") && ok
            ok = issues.checkPositive(opening.height, at: "\(path)/height") && ok
            if opening.glazed != nil && !opening.isDoor {
                issues.add(
                    "\(path)/glazed", "is only allowed on doors and closet doors, not on a \(opening.kind.rawValue)")
            }
            if let sourceUID = opening.sourceUID, sourceUID.trimmingCharacters(in: .whitespaces).isEmpty {
                issues.add("\(path)/sourceUID", "is empty")
            }
            if opening.swing != nil && !opening.isDoor {
                issues.add(
                    "\(path)/swing", "is only allowed on doors and closet doors, not on a \(opening.kind.rawValue)")
            }
            if let swing = opening.swing, swing.style == .hinged {
                // A hinged pair is hinged at both ends, so it needs no hinge (decision 860).
                if swing.hinge == nil && !swing.isPair {
                    issues.add(
                        "\(path)/swing/hinge",
                        "is missing: opening '\(opening.id)' is a hinged door, which needs a hinge (nearStart or nearEnd)"
                    )
                }
                if swing.direction == nil {
                    issues.add(
                        "\(path)/swing/direction",
                        "is missing: opening '\(opening.id)' is a hinged door, which needs a direction (inward or "
                            + "outward)")
                }
            }
            guard let wallIndex = walls.firstIndex(where: { $0.id == opening.wallID }) else {
                issues.add("\(path)/wallID", "names unknown wall '\(opening.wallID)'")
                continue
            }
            let wall = walls[wallIndex]
            guard ok, usableWalls.contains(wallIndex) else { continue }
            if opening.offset + opening.width > wall.length + 1e-6 {
                issues.add(
                    path,
                    "runs past the end of wall '\(wall.id)': offset \(meters(opening.offset)) plus width "
                        + "\(meters(opening.width)) is more than the wall's \(meters(wall.length))")
                continue
            }
            if let peak = ceilingPeakHeight, peak.isFinite {
                // Under a vault a window may rise to the peak; a door or passage still stops at the wall's height.
                let limit = opening.kind == .window ? peak : wall.height
                if opening.sillHeight + opening.height > limit + 1e-6 {
                    issues.add(
                        "\(path)/height",
                        "reaches \(meters(opening.sillHeight + opening.height)) above the floor, higher than "
                            + (opening.kind == .window
                                ? "the room's highest point (\(meters(peak)))"
                                : "wall '\(wall.id)' (\(meters(wall.height))); a door or passage stops at the walls"))
                }
            } else if opening.sillHeight + opening.height > wall.height + 1e-6 {
                issues.add(
                    "\(path)/height",
                    "reaches \(meters(opening.sillHeight + opening.height)) above the floor, higher than wall "
                        + "'\(wall.id)' (\(meters(wall.height)))")
            }
            guard let placement = placements[wall.id] else { continue }
            var relocated = opening
            relocated.wallID = placement.wallID
            let offsetOnPiece = placement.reversed ? wall.length - opening.offset - opening.width : opening.offset
            // An opening flush with its wall's end may run past it by the tolerance above; reversed, that rounding
            // would leave an offset a hair below zero, which the check of the result refuses (decision 706).
            relocated.offset = max(placement.startAlong + offsetOnPiece, 0)
            if placement.reversed, var swing = relocated.swing, let hinge = swing.hinge {
                swing.hinge = hinge == .nearStart ? .nearEnd : .nearStart
                relocated.swing = swing
            }
            moved.append((index, relocated))
        }

        for wall in rebuiltWalls {
            let onWall = moved.filter { $0.opening.wallID == wall.id }
            for (position, later) in onWall.enumerated() {
                for earlier in onWall[..<position] {
                    let (a, b) = (earlier.opening, later.opening)
                    if a.offset < b.offset + b.width - 1e-6 && b.offset < a.offset + a.width - 1e-6 {
                        issues.add("/openings/\(later.index)", "overlaps opening '\(a.id)' on wall '\(wall.id)'")
                    }
                }
            }
        }
        return moved.map(\.opening)
    }

    private func validatedFeatures(inside polygon: Polygon?, into issues: inout IssueList) -> [FixedFeature] {
        var seen = Set<String>()
        var featureOfUID: [String: String] = [:]
        var result: [FixedFeature] = []
        for (index, feature) in fixedFeatures.enumerated() {
            let path = "/fixedFeatures/\(index)"
            var ok = issues.checkID(feature.id, at: "\(path)/id")
            if ok && !seen.insert(feature.id).inserted {
                issues.add("\(path)/id", "duplicates fixed feature '\(feature.id)'")
                ok = false
            }
            ok = issues.checkFootprint(feature.footprint, at: "\(path)/footprint") && ok
            ok = issues.checkPositive(feature.height, at: "\(path)/height") && ok
            ok = issues.checkYaw(feature.footprint.yawDegrees, at: "\(path)/footprint/yawDegrees") && ok
            if ok, let polygon, !polygon.contains(feature.footprint.shape, tolerance: geometryTolerance) {
                issues.add("\(path)/footprint", "lies outside the room outline")
            } else if ok, let polygon, feature.kind == .fireplace {
                // The strip just in front of the opening must be in the room.
                let front = feature.footprint.zone(inFront: 0.1).shape
                if polygon.clipped(to: front).area < front.area / 2 {
                    issues.add(
                        "\(path)/footprint/yawDegrees",
                        "faces a wall; a fireplace's front (local +z) must face into the room")
                }
            }
            checkCabinetry(of: feature, at: path, under: openingLimit, into: &issues)
            if let sourceUID = feature.sourceUID?.trimmingCharacters(in: .whitespacesAndNewlines) {
                if sourceUID.isEmpty {
                    issues.add("\(path)/sourceUID", "is empty")
                } else if let earlier = featureOfUID[sourceUID] {
                    issues.add("\(path)/sourceUID", "duplicates fixed feature '\(earlier)'")
                } else {
                    featureOfUID[sourceUID] = feature.id
                }
            }
            result.append(feature)
        }
        return result
    }

    /// What is built into the room's closets, checked under `/closets/<i>/fixedFeatures/<j>` (decision 1810): each as
    /// one of the room's own is, inside its closet's normalized outline (`nil` for one that is unusable) and under its
    /// ceiling, no fireplace, and with an ID and a `sourceUID` used nowhere else in the room. A problem of place names
    /// the feature, since a closet's change may be what caused it.
    func checkClosetFeatures(outlines: [Polygon?], usedIDs: Set<String>, into issues: inout IssueList) {
        var used = usedIDs
        var uids = Set(
            fixedFeatures.compactMap { $0.sourceUID?.trimmingCharacters(in: .whitespacesAndNewlines) })
        for (position, closet) in (closets ?? []).enumerated() {
            for (index, feature) in (closet.fixedFeatures ?? []).enumerated() {
                let path = "/closets/\(position)/fixedFeatures/\(index)"
                if issues.checkID(feature.id, at: "\(path)/id"), !used.insert(feature.id).inserted {
                    issues.add("\(path)/id", "is '\(feature.id)', already the ID of something else in the room")
                }
                if feature.kind == .fireplace {
                    issues.add("\(path)/kind", "is a fireplace, which a closet cannot hold")
                }
                var ok = issues.checkFootprint(feature.footprint, at: "\(path)/footprint")
                ok = issues.checkYaw(feature.footprint.yawDegrees, at: "\(path)/footprint/yawDegrees") && ok
                if ok, let outline = outlines[position],
                    !outline.contains(feature.footprint.shape, tolerance: geometryTolerance)
                {
                    issues.add("\(path)/footprint", "puts '\(feature.id)' outside the closet's outline")
                }
                if issues.checkPositive(feature.height, at: "\(path)/height"), feature.bottom.isFinite,
                    closet.ceilingHeight.isFinite, feature.top > closet.ceilingHeight + geometryTolerance
                {
                    issues.add("\(path)/height", "puts the top of '\(feature.id)' above the closet's ceiling")
                }
                checkCabinetry(of: feature, at: path, under: nil, into: &issues)
                if let sourceUID = feature.sourceUID?.trimmingCharacters(in: .whitespacesAndNewlines) {
                    if sourceUID.isEmpty {
                        issues.add("\(path)/sourceUID", "is empty")
                    } else if !uids.insert(sourceUID).inserted {
                        issues.add("\(path)/sourceUID", "is already the source's ID of another fixed feature")
                    }
                }
            }
        }
    }

    /// A feature's elevation and finishes (decision 1362). Its top is checked against the ceiling only when it has an
    /// elevation, so a room from before cabinetry gains no issue, and only when its height is valid, so a bad height is
    /// reported once. With no `limit` the top is the caller's to check.
    private func checkCabinetry(
        of feature: FixedFeature, at path: String, under limit: Double?, into issues: inout IssueList
    ) {
        if let elevation = feature.elevation, issues.checkFinite(elevation, at: "\(path)/elevation") {
            if elevation < 0 {
                issues.add("\(path)/elevation", "is negative")
            } else if let limit, feature.height.isFinite, feature.height > 0, feature.top > limit + geometryTolerance {
                issues.add("\(path)/elevation", "puts the feature's top above the ceiling")
            }
        }
        if feature.counterFinish != nil, !feature.kind.takesCounter {
            let kind = feature.kind.rawValue
            issues.add("\(path)/counterFinish", "\(article(kind)) \(kind) takes no counter finish")
        }
        for (name, finish) in [("bodyFinish", feature.bodyFinish), ("counterFinish", feature.counterFinish)] {
            guard let finish else { continue }
            finish.check(at: "\(path)/\(name)", into: &issues)
            if let image = finish.image, image.tile == nil {
                issues.add("\(path)/\(name)/image", "a feature's image must be tiled")
            }
        }
    }
}

/// Where an original wall ended up after the outline was normalized.
private struct WallPlacement {
    /// The rebuilt wall it is now part of.
    var wallID: String
    /// Meters from the rebuilt wall's start to the original wall's nearer end.
    var startAlong: Double
    /// Whether the original wall ran against the rebuilt wall's direction.
    var reversed: Bool
    var length: Double
}

// MARK: - Layout

extension Layout {
    /// This layout checked against `room` (which must already be validated). A valid layout comes back unchanged, but
    /// for its `schemaVersion`, lowered to the lowest that holds it (decision 762).
    ///
    /// Reports duplicate IDs, sizes that are not greater than zero, non-finite numbers, a yaw outside [0, 360), zone
    /// IDs and focal points that name nothing, a zone whose focal point is one of its own seats, a layout made for
    /// another room, a `pieceID` no piece can have (`Piece.isValidID`), a `seatHeight` that is not above zero or passes
    /// the item's height, malformed palette colors, and a malformed ignore (`IgnoredFinding`, decision 1403), whose
    /// empty list it turns into `nil`. In a room with closets, also an item standing in a closet that names a zone, and
    /// a zone's focal point naming such an item: a closet is storage and belongs to no zone (decision 1314). An empty
    /// layout is valid. Use `Angle.normalized(_:)` on a model's yaw before building the layout.
    public func validated(in room: Room) throws(ValidationError) -> Layout {
        var issues = IssueList()
        issues.checkSchemaVersion(schemaVersion, current: Layout.currentSchemaVersion)
        issues.checkID(id, at: "/id")
        if roomID != room.id {
            issues.add("/roomID", "is '\(roomID)' but the room's id is '\(room.id)'")
        }

        var zoneIDs = Set<String>()
        for (index, zone) in zones.enumerated() where issues.checkID(zone.id, at: "/zones/\(index)/id") {
            if !zoneIDs.insert(zone.id).inserted {
                issues.add("/zones/\(index)/id", "duplicates zone '\(zone.id)'")
            }
        }

        // Which closet each item stands in, only for a room with closets (decision 1314).
        let closetOfItem: [String: String] =
            room.closets?.isEmpty == false
            ? Dictionary(
                items.compactMap { item in ClosetRegions.closetID(of: item, in: room).map { (item.id, $0) } },
                uniquingKeysWith: { first, _ in first })
            : [:]

        var itemIDs = Set<String>()
        for (index, item) in items.enumerated() {
            let path = "/items/\(index)"
            if issues.checkID(item.id, at: "\(path)/id") && !itemIDs.insert(item.id).inserted {
                issues.add("\(path)/id", "duplicates item '\(item.id)'")
            }
            issues.checkPositive(item.size.width, at: "\(path)/size/width")
            issues.checkPositive(item.size.depth, at: "\(path)/size/depth")
            issues.checkPositive(item.size.height, at: "\(path)/size/height")
            issues.checkFinite(item.position, at: "\(path)/position")
            issues.checkYaw(item.yawDegrees, at: "\(path)/yawDegrees")
            issues.checkNonNegative(item.elevation, at: "\(path)/elevation")
            if let seatHeight = item.seatHeight, issues.checkPositive(seatHeight, at: "\(path)/seatHeight"),
                item.size.height.isFinite, item.size.height > 0, seatHeight > item.size.height + 1e-9
            {
                issues.add("\(path)/seatHeight", "is above the item's own height")
            }
            if let zoneID = item.zoneID, !zoneIDs.contains(zoneID) {
                issues.add("\(path)/zoneID", "names unknown zone '\(zoneID)'")
            }
            if item.zoneID != nil, let closetID = ClosetRegions.closetID(of: item, in: room) {
                issues.add("\(path)/zoneID", "stands in closet '\(closetID)'; an item in a closet belongs to no zone")
            }
            if let pieceID = item.pieceID, !Piece.isValidID(pieceID) {
                issues.add("\(path)/pieceID", "is '\(pieceID)', an ID no piece can have")
            }
        }

        for (index, zone) in zones.enumerated() {
            if let focalPoint = zone.focalPoint {
                issues.checkReference(focalPoint, at: "/zones/\(index)/focalPoint", room: room, itemIDs: itemIDs)
            }
            if case .item(let id) = zone.focalPoint, let closetID = closetOfItem[id] {
                issues.add("/zones/\(index)/focalPoint", "names '\(id)', which stands in closet '\(closetID)'")
            }
            // A seat faces the focal point of its zone, so it cannot be that focal point itself.
            if case .item(let id) = zone.focalPoint,
                items.contains(where: { $0.id == id && $0.zoneID == zone.id && $0.kind.isSeating })
            {
                issues.add(
                    "/zones/\(index)/focalPoint", "names '\(id)', a seat of this zone; a seat cannot face itself")
            }
        }

        if let style {
            for (name, color) in [
                ("dominant", style.palette.dominant), ("secondary", style.palette.secondary),
                ("accent", style.palette.accent),
            ] where !color.hasValidHex {
                issues.add("/style/palette/\(name)/hex", "is '\(color.hex)', not a #RRGGBB color")
            }
        }

        proposedSurfaces?.check(at: "/proposedSurfaces", walls: room.walls, proposal: true, into: &issues)
        proposedCoverings?.check(at: "/proposedCoverings", openings: room.openings, into: &issues)

        // An ignore naming an item, opening or feature the layout lacks is inert, not an error (decision 1403).
        var ignored = Set<FindingIdentity>()
        for (index, ignore) in (ignoredFindings ?? []).enumerated() {
            let path = "/ignoredFindings/\(index)"
            ignore.check(at: path, into: &issues)
            if !ignored.insert(ignore.identity).inserted {
                issues.add("\(path)/identity", "duplicates an earlier ignore's identity")
            }
        }

        guard issues.isEmpty else { throw ValidationError(issues: issues.items) }
        // Written at the lowest version that holds it (decisions 762, 882, 1403 and 1871), with no empty list of
        // ignores.
        var layout = self
        if layout.ignoredFindings?.isEmpty == true { layout.ignoredFindings = nil }
        layout.schemaVersion = lowestSchemaVersion
        return layout
    }
}

// MARK: - Design intent

extension DesignIntent {
    /// This intent checked against a validated `room` and the items the user keeps (`keptItems`, placed and locked). A
    /// valid intent comes back unchanged.
    ///
    /// Reports every problem at once: zone and item IDs that are empty or not unique (item IDs across the intent and the
    /// kept items); an item's `zoneID` naming no zone; a range with a bound that is not finite or not greater than zero,
    /// or whose `min` is above its `max`; a relation naming an item that is neither in the intent nor kept; a focal point
    /// or target naming no item, opening, feature or wall; a zone whose focal point is one of its own seats; `againstWall`
    /// naming an unknown wall; `inCorner` whose `wallIDs` are not two adjacent walls meeting at an interior angle under
    /// 180°; `seatedAt` whose item is not a desk chair or whose desk is not a desk; `facesFocalPoint` on an item whose zone
    /// has no focal point; and relations on one item whose senses contradict (`againstWall` with `inRoom`, `inCorner`
    /// with `inRoom`, `againstWall` naming two different walls, `faces` or `facesFocalPoint` toward two different
    /// targets, `beside` left and right of the same target), reported at the later relation. Also a relation whose item
    /// is its own target (or desk, or rug), the same item twice in `flanking`, `around` or `onRug`, an `onRug` whose rug
    /// is not a rug, and a kept item whose `zoneID` names no zone of the intent (at `/keptItems/<i>/zoneID`, the kept
    /// items being the case's, not the intent's).
    public func validated(in room: Room, keptItems: [PlacedItem]) throws(ValidationError) -> DesignIntent {
        var issues = IssueList()
        issues.checkSchemaVersion(schemaVersion, current: DesignIntent.currentSchemaVersion)

        var zoneIDs = Set<String>()
        for (index, zone) in zones.enumerated() where issues.checkID(zone.id, at: "/zones/\(index)/id") {
            if !zoneIDs.insert(zone.id).inserted {
                issues.add("/zones/\(index)/id", "duplicates zone '\(zone.id)'")
            }
        }

        var kinds: [String: FurnitureKind] = [:]
        var itemZones: [String: String] = [:]
        for (index, kept) in keptItems.enumerated() {
            kinds[kept.id] = kept.kind
            if let zoneID = kept.zoneID {
                itemZones[kept.id] = zoneID
                if !zoneIDs.contains(zoneID) {
                    issues.add("/keptItems/\(index)/zoneID", "names unknown zone '\(zoneID)'")
                }
            }
        }
        for (index, item) in items.enumerated() {
            let path = "/items/\(index)"
            if issues.checkID(item.id, at: "\(path)/id") {
                if keptItems.contains(where: { $0.id == item.id }) {
                    issues.add("\(path)/id", "duplicates kept item '\(item.id)'")
                } else if kinds[item.id] != nil {
                    issues.add("\(path)/id", "duplicates item '\(item.id)'")
                }
                kinds[item.id] = kinds[item.id] ?? item.kind
                itemZones[item.id] = itemZones[item.id] ?? item.zoneID
            }
            if !zoneIDs.contains(item.zoneID) {
                issues.add("\(path)/zoneID", "names unknown zone '\(item.zoneID)'")
            }
            issues.checkRange(item.widthRange, at: "\(path)/widthRange")
            issues.checkRange(item.depthRange, at: "\(path)/depthRange")
            issues.checkRange(item.heightRange, at: "\(path)/heightRange")
        }
        let itemIDs = Set(kinds.keys)

        for (index, zone) in zones.enumerated() {
            guard let focalPoint = zone.focalPoint else { continue }
            issues.checkReference(focalPoint, at: "/zones/\(index)/focalPoint", room: room, itemIDs: itemIDs)
            if case .item(let id) = focalPoint, itemZones[id] == zone.id, kinds[id]?.isSeating == true {
                issues.add(
                    "/zones/\(index)/focalPoint", "names '\(id)', a seat of this zone; a seat cannot face itself")
            }
        }

        func focalPoint(ofZoneOf item: String) -> FocalPoint? {
            itemZones[item].flatMap { id in zones.first { $0.id == id } }?.focalPoint
        }

        for (index, relationship) in relationships.enumerated() {
            let path = "/relationships/\(index)"
            func checkItem(_ id: String, at field: String) {
                if !itemIDs.contains(id) { issues.add("\(path)/\(field)", "names unknown item '\(id)'") }
            }
            switch relationship {
            case .faces(let item, _, let range), .inFrontOf(let item, _, let range), .beside(let item, _, _, let range):
                checkItem(item, at: "item")
                if let range {
                    let field = if case .faces = relationship { "distanceRange" } else { "gapRange" }
                    issues.checkRange(range, at: "\(path)/\(field)")
                }
            case .againstWall(let item, let wallID):
                checkItem(item, at: "item")
                if let wallID, room.wall(wallID) == nil {
                    issues.add("\(path)/wallID", "names unknown wall '\(wallID)'")
                }
            case .centeredOn(let item, _), .inRoom(let item):
                checkItem(item, at: "item")
            case .flanking(let members, _), .around(let members, _):
                for (position, id) in members.enumerated() { checkItem(id, at: "items/\(position)") }
            case .onRug(let members, let rug, _):
                for (position, id) in members.enumerated() { checkItem(id, at: "items/\(position)") }
                checkItem(rug, at: "rug")
            case .near(let item, _, let distance), .awayFrom(let item, _, let distance):
                checkItem(item, at: "item")
                let field = if case .near = relationship { "maxDistance" } else { "minDistance" }
                issues.checkPositive(distance, at: "\(path)/\(field)")
            case .inCorner(let item, let wallIDs):
                checkItem(item, at: "item")
                if let wallIDs, RoomCorner.named(wallIDs, in: room) == nil {
                    issues.add(
                        "\(path)/wallIDs",
                        "names \(wallIDs.map { "'\($0)'" }.joined(separator: " and ")), not two adjacent walls meeting "
                            + "at an interior angle under 180°")
                }
            case .facesFocalPoint(let item, let range):
                checkItem(item, at: "item")
                if let range { issues.checkRange(range, at: "\(path)/distanceRange") }
                if itemIDs.contains(item), focalPoint(ofZoneOf: item) == nil {
                    issues.add("\(path)/item", "'\(item)' is in a zone with no focal point to face")
                }
            case .seatedAt(let item, let desk):
                checkItem(item, at: "item")
                checkItem(desk, at: "desk")
                if let kind = kinds[item], kind != .deskChair {
                    issues.add(
                        "\(path)/item", "'\(item)' is \(article(kind.rawValue)) \(kind.rawValue), not a desk chair")
                }
                if let kind = kinds[desk], kind != .desk {
                    issues.add("\(path)/desk", "'\(desk)' is \(article(kind.rawValue)) \(kind.rawValue), not a desk")
                }
            }
            if let target = relationship.target {
                issues.checkReference(target, at: "\(path)/target", room: room, itemIDs: itemIDs)
                if case .item(let id) = target, relationship.subjects.contains(id) {
                    issues.add("\(path)/target", "names '\(id)', the relation's own item")
                }
            }
            switch relationship {
            case .flanking(let members, _), .around(let members, _), .onRug(let members, _, _):
                for (position, id) in members.enumerated() where members[..<position].contains(id) {
                    issues.add("\(path)/items/\(position)", "duplicates '\(id)'")
                }
            default:
                break
            }
            if case .onRug(let members, let rug, _) = relationship {
                if members.contains(rug) {
                    issues.add("\(path)/rug", "names '\(rug)', one of the items on it")
                }
                if let kind = kinds[rug], kind != .rug {
                    issues.add("\(path)/rug", "'\(rug)' is \(article(kind.rawValue)) \(kind.rawValue), not a rug")
                }
            }
            if case .seatedAt(let chair, let desk) = relationship, chair == desk {
                issues.add("\(path)/desk", "names '\(desk)', the relation's own item")
            }
            if let conflict = contradiction(of: relationship, before: index, focalPoint: focalPoint(ofZoneOf:)) {
                issues.add(path, conflict)
            }
        }

        guard issues.isEmpty else { throw ValidationError(issues: issues.items) }
        // Written at the lowest version that holds it (decisions 836 and 837).
        var intent = self
        intent.schemaVersion = DesignIntent.schemaVersion(for: items)
        return intent
    }

    /// Why `relationship` contradicts an earlier relation on the same item, or `nil`.
    private func contradiction(
        of relationship: Relationship,
        before index: Int,
        focalPoint: (String) -> FocalPoint?
    ) -> String? {
        /// What one relation says about its item, reduced to what can contradict.
        enum Claim: Equatable {
            case wall(String?)
            case corner
            case room
            case facing(FocalPoint?)
            case side(Relationship.Side, FocalPoint)
        }
        func claim(_ relationship: Relationship) -> (item: String, claim: Claim)? {
            switch relationship {
            case .againstWall(let item, let wallID): (item, .wall(wallID))
            case .inCorner(let item, _): (item, .corner)
            case .inRoom(let item): (item, .room)
            case .faces(let item, let target, _): (item, .facing(target))
            case .facesFocalPoint(let item, _): (item, .facing(focalPoint(item)))
            case .beside(let item, let target, let side, _): (item, .side(side, target))
            default: nil
            }
        }
        guard let (item, current) = claim(relationship) else { return nil }
        for (earlierIndex, earlier) in relationships[..<index].enumerated() {
            guard let (earlierItem, previous) = claim(earlier), earlierItem == item else { continue }
            let conflict: Bool
            switch (previous, current) {
            case (.wall, .room), (.room, .wall), (.corner, .room), (.room, .corner):
                conflict = true
            case (.wall(let a?), .wall(let b?)):
                conflict = a != b
            case (.facing(let a?), .facing(let b?)):
                conflict = a != b
            case (.side(let a, let first), .side(let b, let second)):
                conflict = first == second && Set([a, b]) == [.left, .right]
            default:
                conflict = false
            }
            if conflict {
                return "\(relationship.tag.rawValue) on '\(item)' contradicts relationship \(earlierIndex) "
                    + "(\(earlier.tag.rawValue))"
            }
        }
        return nil
    }
}

// MARK: - Helpers

private func meters(_ value: Double) -> String {
    String(format: "%.2f m", value)
}

/// "an" before a word that starts with a vowel, else "a".
private func article(_ word: String) -> String {
    word.first.map { "aeiou".contains($0) } == true ? "an" : "a"
}

private func describe(_ point: Vec2) -> String {
    String(format: "(%.2f, %.2f)", point.x, point.z)
}

/// Accumulates issues so validation reports all of them.
struct IssueList {
    private(set) var items: [ValidationIssue] = []

    var isEmpty: Bool { items.isEmpty }

    mutating func add(_ path: String, _ problem: String) {
        items.append(ValidationIssue(path: path, problem: problem))
    }

    mutating func checkSchemaVersion(_ version: Int, current: Int) {
        if version < 1 {
            add("/schemaVersion", "is \(version); it must be at least 1")
        } else if version > current {
            add("/schemaVersion", "is \(version), newer than version \(current), the newest this build reads")
        }
    }

    @discardableResult
    mutating func checkID(_ id: String, at path: String) -> Bool {
        guard id.isEmpty else { return true }
        add(path, "is empty")
        return false
    }

    @discardableResult
    mutating func checkFinite(_ value: Double, at path: String) -> Bool {
        guard value.isFinite else {
            add(path, "is not finite")
            return false
        }
        return true
    }

    @discardableResult
    mutating func checkFinite(_ point: Vec2, at path: String) -> Bool {
        guard point.isFinite else {
            add(path, "is not finite")
            return false
        }
        return true
    }

    @discardableResult
    mutating func checkPositive(_ value: Double, at path: String) -> Bool {
        guard checkFinite(value, at: path) else { return false }
        guard value > 0 else {
            add(path, "must be greater than zero (got \(value))")
            return false
        }
        return true
    }

    /// Checks that a yaw is finite and in [0, 360), the range contract files store.
    @discardableResult
    mutating func checkYaw(_ degrees: Double, at path: String) -> Bool {
        guard checkFinite(degrees, at: path) else { return false }
        guard degrees >= 0 && degrees < 360 else {
            add(path, "is \(degrees); yaw must be in [0, 360)")
            return false
        }
        return true
    }

    @discardableResult
    mutating func checkNonNegative(_ value: Double, at path: String) -> Bool {
        guard checkFinite(value, at: path) else { return false }
        guard value >= 0 else {
            add(path, "must not be negative (got \(value))")
            return false
        }
        return true
    }

    /// Checks that an optional 4 × 4 matrix has sixteen finite values.
    mutating func checkTransform(_ matrix: [Double]?, at path: String) {
        guard let matrix else { return }
        if matrix.count != 16 {
            add(path, "has \(matrix.count) values; a 4 × 4 matrix needs 16")
        } else if !matrix.allSatisfy(\.isFinite) {
            add(path, "has a value that is not finite")
        }
    }

    @discardableResult
    mutating func checkFootprint(_ box: OrientedBox, at path: String) -> Bool {
        var ok = checkFinite(box.center, at: "\(path)/center")
        ok = checkPositive(box.width, at: "\(path)/width") && ok
        ok = checkPositive(box.depth, at: "\(path)/depth") && ok
        return ok
    }

    /// Checks that both bounds of `range` are finite and greater than zero and that `min` is not above `max`.
    mutating func checkRange(_ range: LengthRange, at path: String) {
        let lower = checkPositive(range.min, at: "\(path)/min")
        let upper = checkPositive(range.max, at: "\(path)/max")
        if lower && upper && range.min > range.max {
            add(path, "has min \(range.min) above max \(range.max)")
        }
    }

    /// Checks that `reference` names an item in the layout or an opening, feature or wall of the room.
    mutating func checkReference(_ reference: FocalPoint, at path: String, room: Room, itemIDs: Set<String>) {
        switch reference {
        case .item(let id):
            if !itemIDs.contains(id) { add(path, "names unknown item '\(id)'") }
        case .opening(let id):
            if room.opening(id) == nil { add(path, "names unknown opening '\(id)'") }
        case .feature(let id):
            if room.fixedFeature(id) == nil { add(path, "names unknown fixed feature '\(id)'") }
        case .wallPoint(let wallID, let offset):
            guard let wall = room.wall(wallID) else {
                add(path, "names unknown wall '\(wallID)'")
                return
            }
            if !offset.isFinite || offset < 0 || offset > wall.length + 1e-6 {
                add(path, "has offset \(offset), outside wall '\(wallID)' (\(meters(wall.length)) long)")
            }
        }
    }
}
