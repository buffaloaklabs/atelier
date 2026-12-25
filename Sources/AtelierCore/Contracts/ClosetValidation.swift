import Foundation

// MARK: - Closets (decision 1311)

extension Room {
    /// The room's closets checked and normalized, in the written order: each outline turned counterclockwise as seen
    /// from above with repeated and collinear vertices dropped. `nil` for none, and an empty list becomes `nil`.
    ///
    /// `outline` is the room's normalized outline (`nil` when it is unusable, and then nothing reaches into it);
    /// `openings` and `walls` are the openings and walls normalization moved and rebuilt. A closet's ID must be unique
    /// among the room's closets, openings, walls and fixed features. Each opening it names must exist, be a closet door
    /// or a passage, be named by no other closet, and face the closet: an edge of the closet parallel to the opening's
    /// wall within `Closet.parallelTolerance`, which both ends of the opening, moved straight out through the wall,
    /// meet, or miss by at most `containmentTolerance` past its corner, from `containmentTolerance` in front of the wall
    /// line to `Closet.maximumWallGap` behind it. What is built into each is checked last (`checkClosetFeatures`), and an
    /// empty list of it becomes `nil`.
    func validatedClosets(
        outline: Polygon?, openings movedOpenings: [Opening], walls rebuiltWalls: [Wall],
        into issues: inout IssueList
    ) -> [Closet]? {
        guard let closets, !closets.isEmpty else { return nil }
        let tolerance = RuleConstants.standard.containmentTolerance
        var otherIDs = Set(openings.map(\.id))
        otherIDs.formUnion(walls.map(\.id))
        otherIDs.formUnion(rebuiltWalls.map(\.id))
        otherIDs.formUnion(fixedFeatures.map(\.id))

        var seenIDs = Set<String>()
        var namedOpenings: [String: Int] = [:]
        var earlier: [(id: String, polygon: Polygon)] = []
        var result: [Closet] = []
        var polygons: [Polygon?] = []
        for (index, closet) in closets.enumerated() {
            let path = "/closets/\(index)"
            if issues.checkID(closet.id, at: "\(path)/id") {
                if !seenIDs.insert(closet.id).inserted {
                    issues.add("\(path)/id", "duplicates closet '\(closet.id)'")
                } else if otherIDs.contains(closet.id) {
                    issues.add(
                        "\(path)/id",
                        "is '\(closet.id)', already the ID of an opening, wall or fixed feature of the room")
                }
            }
            if issues.checkPositive(closet.ceilingHeight, at: "\(path)/ceilingHeight"),
                closet.ceilingHeight > RoomAnswer.highestCeiling
            {
                issues.add(
                    "\(path)/ceilingHeight",
                    "is \(closetMeters(closet.ceilingHeight)), above the highest ceiling a room may have "
                        + "(\(closetMeters(RoomAnswer.highestCeiling)))")
            }

            var normalized = closet
            if normalized.fixedFeatures?.isEmpty == true { normalized.fixedFeatures = nil }
            let polygon = validatedClosetOutline(closet, at: path, into: &issues)
            polygons.append(polygon)
            if let polygon {
                normalized.outline = polygon.vertices
                if let outline, Self.reachesInto(polygon, outline, tolerance: tolerance) {
                    issues.add("\(path)/outline", "reaches into the room by more than \(closetMeters(tolerance))")
                } else if let other = earlier.first(where: {
                    Self.reachesInto(polygon, $0.polygon, tolerance: tolerance)
                }) {
                    issues.add(
                        "\(path)/outline", "reaches into closet '\(other.id)' by more than \(closetMeters(tolerance))")
                }
                earlier.append((closet.id, polygon))
            }

            if closet.openingIDs.isEmpty {
                issues.add("\(path)/openingIDs", "is empty; a closet is reached through at least one opening")
            }
            for (position, openingID) in closet.openingIDs.enumerated() {
                let openingPath = "\(path)/openingIDs/\(position)"
                guard let opening = openings.first(where: { $0.id == openingID }) else {
                    issues.add(openingPath, "names unknown opening '\(openingID)'")
                    continue
                }
                guard opening.kind == .closetDoor || opening.kind == .passage else {
                    issues.add(
                        openingPath,
                        "names \(opening.kind == .window ? "window" : "door") '\(openingID)'; a closet is reached "
                            + "through a closet door or a passage")
                    continue
                }
                if let owner = namedOpenings[openingID] {
                    issues.add(
                        openingPath,
                        owner == index
                            ? "names opening '\(openingID)' twice"
                            : "names opening '\(openingID)', which closet '\(closets[owner].id)' already names")
                    continue
                }
                namedOpenings[openingID] = index
                guard let polygon, let moved = movedOpenings.first(where: { $0.id == openingID }),
                    let wall = rebuiltWalls.first(where: { $0.id == moved.wallID })
                else { continue }
                if !Self.opening(moved, on: wall, faces: polygon, tolerance: tolerance) {
                    issues.add(
                        openingPath,
                        "names opening '\(openingID)' on wall '\(wall.id)', which does not face the closet: no edge "
                            + "of the closet parallel to the wall lies behind the whole opening, at most "
                            + "\(closetMeters(Closet.maximumWallGap)) from it")
                }
            }
            result.append(normalized)
        }
        checkClosetFeatures(
            outlines: polygons, usedIDs: otherIDs.union(closets.map(\.id)), into: &issues)
        return result
    }

    /// The closet's outline normalized, or `nil` (with its issues) when it is unusable.
    private func validatedClosetOutline(_ closet: Closet, at path: String, into issues: inout IssueList) -> Polygon? {
        let nonFinite = closet.outline.indices.filter { !closet.outline[$0].isFinite }
        for index in nonFinite {
            issues.add("\(path)/outline/\(index)", "is not finite")
        }
        guard nonFinite.isEmpty else { return nil }
        for (index, vertex) in closet.outline.enumerated() where max(abs(vertex.x), abs(vertex.z)) > 1000 {
            issues.add("\(path)/outline/\(index)", "lies more than 1000 m from the origin")
        }
        let polygon = closet.polygon.normalized()
        if polygon.vertices.count < 3 {
            issues.add("\(path)/outline", "has fewer than three distinct, non-collinear vertices")
            return nil
        }
        if !polygon.isSimple {
            issues.add("\(path)/outline", "is self-intersecting: two of its edges cross or touch")
            return nil
        }
        return polygon
    }

    /// Whether either polygon reaches into the other by more than `tolerance`: a point of one's boundary (a vertex, or
    /// the middle of a stretch of an edge between its crossings with the other's edges) lies inside the other farther
    /// than `tolerance` from its boundary, or the two are the same shape (decision 1311).
    ///
    /// Two edges crossing count only through the stretches they cut off, so a corner poking `tolerance` or less
    /// through a wall is allowed, as an item's is.
    static func reachesInto(_ first: Polygon, _ second: Polygon, tolerance: Double) -> Bool {
        func deeplyInside(_ point: Vec2, _ polygon: Polygon) -> Bool {
            polygon.contains(point) && polygon.distanceToBoundary(from: point) > tolerance
        }
        func boundaryReaches(_ a: Polygon, into b: Polygon) -> Bool {
            if a.vertices.contains(where: { deeplyInside($0, b) }) { return true }
            for edge in a.edges {
                var cuts: [Double] = [0, 1]
                for other in b.edges where edge.properlyCrosses(other) {
                    if let cut = crossing(edge, other) { cuts.append(cut) }
                }
                cuts.sort()
                for (from, to) in zip(cuts, cuts.dropFirst()) where to - from > 1e-12 {
                    let middle = edge.a + (edge.b - edge.a) * ((from + to) / 2)
                    if deeplyInside(middle, b) { return true }
                }
            }
            return false
        }
        if boundaryReaches(first, into: second) || boundaryReaches(second, into: first) { return true }
        // Every point of each boundary lies on or near the other's: the same shape, or one inside the other's rim.
        return first.vertices.allSatisfy { second.distanceToBoundary(from: $0) <= tolerance }
            && second.vertices.allSatisfy { first.distanceToBoundary(from: $0) <= tolerance }
            && min(first.area, second.area) > 0
    }

    /// What a closet's outline reaches into, as validation judges it (decision 1311).
    public enum ClosetConflict: Sendable, Equatable {
        case room
        case closet(id: String)
    }

    /// What `outline` would reach into as a closet of this room, the closet `replacing` left out: the room first, then
    /// each closet in the room's order; `nil` for nothing, or for an outline with no area (decision 1436).
    /// An outline that crosses itself is not reported as such; `validated()` refuses it.
    public func closetConflict(of outline: [Vec2], replacing closetID: String?) -> ClosetConflict? {
        let polygon = Polygon(vertices: outline).normalized()
        guard polygon.vertices.count >= 3 else { return nil }
        let tolerance = RuleConstants.standard.containmentTolerance
        if Self.reachesInto(polygon, outlinePolygon.normalized(), tolerance: tolerance) { return .room }
        return (closets ?? [])
            .first { $0.id != closetID && Self.reachesInto(polygon, $0.polygon.normalized(), tolerance: tolerance) }
            .map { .closet(id: $0.id) }
    }

    /// The fraction along `edge` at which it meets `other`, when the two lines are not parallel.
    private static func crossing(_ edge: Segment, _ other: Segment) -> Double? {
        let d = edge.b - edge.a
        let e = other.b - other.a
        let denominator = d.cross(e)
        guard abs(denominator) > 1e-15 else { return nil }
        return (other.a - edge.a).cross(e) / denominator
    }

    /// Whether `opening`, on `wall`, faces the closet `polygon` (decision 1311).
    static func opening(_ opening: Opening, on wall: Wall, faces polygon: Polygon, tolerance: Double) -> Bool {
        facingEdge(of: opening, on: wall, in: polygon, tolerance: tolerance) != nil
    }

    /// The index in `polygon.edges` of the first edge `opening`, on `wall`, faces (decision 1311), or `nil` when it
    /// faces none. `Closet.asRoom(in:)` places the opening on it (decision 1314). `tolerance`, in meters, is how far in
    /// front of the wall the edge may lie and how far past the edge's corners an end of the opening may reach, since an
    /// importer rounds the closet's outline and the opening apart.
    static func facingEdge(of opening: Opening, on wall: Wall, in polygon: Polygon, tolerance: Double) -> Int? {
        let direction = wall.segment.direction
        let outward = -wall.inwardNormal
        let start = wall.segment.point(at: opening.offset)
        let ends = [start, start + direction * opening.width]
        let parallel = sin(Closet.parallelTolerance * .pi / 180)
        for (index, edge) in polygon.edges.enumerated() where edge.length > 1e-9 {
            guard abs(edge.direction.cross(direction)) <= parallel else { continue }
            let meets = ends.allSatisfy { end in
                let d = edge.b - edge.a
                let denominator = outward.cross(d)
                guard abs(denominator) > 1e-12 else { return false }
                let offset = edge.a - end
                let distance = offset.cross(d) / denominator
                let along = offset.cross(outward) / denominator
                let slack = tolerance / edge.length + 1e-9
                return distance >= -tolerance && distance <= Closet.maximumWallGap + 1e-9
                    && along >= -slack && along <= 1 + slack
            }
            if meets { return index }
        }
        return nil
    }
}

// MARK: - A closet's ceiling and its doors (decision 1430)

extension Closet {
    /// 1e-6 m: how far an opening's top may rise above the closet's ceiling and still count as under it.
    static let ceilingSlack = 1e-6

    /// The first opening this closet names whose top is above its ceiling, or `nil` when it holds them all. An opening
    /// `room` does not have is passed over.
    ///
    /// `Room.validated()` does not ask this: a room stored with such a closet keeps opening, and `asRoom(in:)` cuts the
    /// door to the ceiling. Only what adds or changes a closet refuses it.
    public func openingAboveCeiling(in room: Room) -> Opening? {
        openingIDs.lazy.compactMap { room.opening($0) }.first(where: reachesAboveCeiling)
    }

    /// Whether `opening`'s top is above the closet's ceiling by more than `ceilingSlack`.
    func reachesAboveCeiling(_ opening: Opening) -> Bool {
        opening.sillHeight + opening.height > ceilingHeight + Closet.ceilingSlack
    }
}

extension Room {
    /// What is wrong with the ceiling of the closet `closetID` when an opening it names rises above it, at
    /// `/closets/<index>/ceilingHeight`; `nil` when nothing is.
    public func closetCeilingIssue(_ closetID: String) -> ValidationIssue? {
        guard let index = closets?.firstIndex(where: { $0.id == closetID }), let closet = closets?[index],
            let opening = closet.openingAboveCeiling(in: self)
        else { return nil }
        return ValidationIssue(
            path: "/closets/\(index)/ceilingHeight",
            problem: "is \(closetMeters(closet.ceilingHeight)), below the top of opening '\(opening.id)' "
                + "(\(closetMeters(opening.sillHeight + opening.height))); a closet's ceiling is at least as high as its "
                + "doors")
    }
}

private func closetMeters(_ value: Double) -> String {
    String(format: "%.2f m", value)
}
