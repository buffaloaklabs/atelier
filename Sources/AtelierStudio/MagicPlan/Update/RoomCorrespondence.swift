import AtelierCore
import Foundation

/// How close a new wall must lie to an old one to be the same wall (decision 1042): made-up starting values, changeable,
/// each with a test at its edge.
public enum WallMatchTolerance {
    /// Degrees between the two walls' lines: a wall whose end moved a few centimeters turns a degree or two.
    public static let maximumAngle = 8.0
    /// Meters: how far the new wall may lie from the old wall's line, at both ends of their overlap.
    public static let lineDistance = 0.15
    /// The share of the shorter wall the two must overlap along the old wall's line: half, so each piece of a split
    /// wall matches it, and a merged wall matches each wall it took in.
    public static let minimumOverlap = 0.5
}

/// What corresponds between a house room and the room a newer plan found for it (decision 1042): the frame, the walls
/// and the openings. The new room is brought into the old room's frame and given the names the old room's references
/// use; the rest of an update (`RoomUpdatePlan`) carries the owner's answers onto it.
public struct RoomCorrespondence: Sendable, Equatable {
    /// Added to a point of the new room to reach the old room's frame: the difference of the two rooms'
    /// `worldFromRoom` translations, each its outline's minimum corner on the floor (zero when the old room has none),
    /// or the openings' mean offset when the room moved on its floor.
    public var shift: Vec2
    /// How the frames were brought together.
    public var alignment: Alignment = .floor
    /// The new room in the old room's frame, its walls and openings named as below, with the old room's
    /// `worldFromRoom`. Nothing else of the old room is on it yet.
    public var aligned: Room
    /// Each new wall's ID as the importer named it, to its name in `aligned`.
    public var wallIDs: [String: String]
    /// Each old wall's ID to the walls of `aligned` that correspond to it, greatest overlap first: one for a wall moved
    /// or rotated, several for a wall split, none for a wall gone.
    public var wallSources: [String: [String]]
    /// Each wall of `aligned` to the old walls that correspond to it, greatest overlap first: several for walls merged.
    public var wallTargets: [String: [String]]
    /// Each new opening's ID as the importer named it, to its name in `aligned`: a matched opening takes the old one's ID.
    public var openingIDs: [String: String]
    /// The old openings with a partner, by ID (the same in both rooms), in the old room's order.
    public var matchedOpenings: [String]
    /// How each matched opening was paired: by its `sourceUID`, or by position through `SourceUIDMatcher` for an older
    /// opening without one.
    public var matchedByPosition: Set<String>
    /// The old openings with no partner, in the old room's order.
    public var removedOpenings: [String]
    /// The openings of `aligned` with no old partner, in its order.
    public var addedOpenings: [String]

    /// Meters: when the openings both rooms name by uid sit this far from where the floor's frame puts them on average,
    /// the room moved on its floor in MagicPlan, and the openings align it (decision 1055).
    public static let roomMoved = 0.30
    /// How far each opening's own offset may be from their mean, as a share of the mean, for less than `roomMoved` to be
    /// the room's: an interpretation. Where one opening stayed and another moved with its wall, neither is near the
    /// mean (decision 1956).
    public static let slideAgreement = 0.5

    /// How the frames were brought together.
    public enum Alignment: String, Sendable, Equatable {
        /// By the two rooms' `worldFromRoom` translations.
        case floor
        /// By the openings both rooms name by uid, which pair more walls than the floor's frame does: the room moved on
        /// its floor in MagicPlan (decisions 1055, 1059 and 1956).
        case openings
        /// No wall matched and no opening could align them; the update is refused.
        case none
    }

    /// The correspondence of `old`, a validated house room, and `new`, a validated room the importer found for it. New
    /// walls and openings are numbered above every number the old room and `usedIDs` hold (decision 1054). When the
    /// floor's frame leaves walls unmatched, the rooms may be aligned by the mean offset of the openings both name by uid
    /// instead, and `alignment` says which held.
    public static func make(old: Room, new: Room, usedIDs: Set<String> = []) -> RoomCorrespondence {
        let byFloor = translation(of: new).flatMap { newT in translation(of: old).map { newT - $0 } } ?? .zero
        var result = make(old: old, new: new, usedIDs: usedIDs, shift: byFloor)
        var offsets: [Vec2] = []
        let oldUIDs = uniqueUIDs(old.openings)
        let newUIDs = uniqueUIDs(new.openings)
        for (uid, oldOpening) in oldUIDs {
            guard let newOpening = newUIDs[uid], let a = oldOpening.segment(in: old),
                let b = newOpening.segment(in: new)
            else { continue }
            offsets.append(a.midpoint - b.midpoint)
        }
        let mean = offsets.isEmpty ? nil : offsets.reduce(Vec2.zero, +) * (1 / Double(offsets.count))
        // The floor's frame holds unless its walls match nothing, or the openings both rooms name by uid sit elsewhere
        // than it puts them and their own frame pairs strictly more walls: an opening moved along its wall is not a room
        // moved on its floor (decision 1059, amending 1055). They sit elsewhere when they are on average more than
        // `roomMoved` away, or when an old wall is unmatched and all of them moved alike (decision 1956).
        let moved =
            mean.map { mean in
                let slide = mean.distance(to: byFloor)
                return slide > roomMoved
                    || result.wallSources.count < old.walls.count
                        && offsets.allSatisfy { $0.distance(to: mean) <= slideAgreement * slide }
            } ?? false
        guard result.wallTargets.isEmpty || moved else { return result }
        guard let mean else {
            result.alignment = .none
            return result
        }
        var aligned = make(old: old, new: new, usedIDs: usedIDs, shift: mean)
        if !result.wallTargets.isEmpty {
            guard aligned.pairedWalls > result.pairedWalls else { return result }
        }
        aligned.alignment = aligned.wallTargets.isEmpty ? .none : .openings
        return aligned
    }

    /// How many walls of `aligned` correspond to an old wall.
    var pairedWalls: Int { wallTargets.count }

    /// The openings of `openings` whose `sourceUID` no other holds, by uid: a uid two openings share matches neither
    /// (decision 1055).
    static func uniqueUIDs(_ openings: [Opening]) -> [String: Opening] {
        let counts = Dictionary(grouping: openings.compactMap(\.sourceUID), by: { $0 }).mapValues(\.count)
        var result: [String: Opening] = [:]
        for opening in openings {
            if let uid = opening.sourceUID, counts[uid] == 1 { result[uid] = opening }
        }
        return result
    }

    static func make(old: Room, new: Room, usedIDs: Set<String>, shift: Vec2) -> RoomCorrespondence {
        var aligned = new
        aligned.outline = new.outline.map { $0 + shift }
        for index in aligned.walls.indices {
            aligned.walls[index].start = aligned.walls[index].start + shift
            aligned.walls[index].end = aligned.walls[index].end + shift
        }
        for index in aligned.fixedFeatures.indices {
            aligned.fixedFeatures[index].footprint.center = aligned.fixedFeatures[index].footprint.center + shift
        }
        aligned.provenance.worldFromRoom = old.provenance.worldFromRoom ?? new.provenance.worldFromRoom

        // Walls: pairs by overlap, IDs one to one, greatest overlap first.
        let pairs = wallPairs(old: old.walls, new: aligned.walls)
        var assigned: [String: String] = [:]
        var usedOld = Set<String>()
        for pair in pairs.sorted(by: { ($1.overlap, $0.old, $0.new) < ($0.overlap, $1.old, $1.new) })
        where assigned[pair.new] == nil && !usedOld.contains(pair.old) {
            assigned[pair.new] = pair.old
            usedOld.insert(pair.old)
        }
        let usedWallIDs = Set(old.walls.map(\.id)).union(usedIDs)
        var nextWall = (usedWallIDs.compactMap { number(in: $0, kind: "wall") }.max() ?? 0) + 1
        var wallIDs: [String: String] = [:]
        for wall in aligned.walls {
            if let oldID = assigned[wall.id] {
                wallIDs[wall.id] = oldID
            } else {
                wallIDs[wall.id] = "wall-\(nextWall)"
                nextWall += 1
            }
        }
        var wallSources: [String: [String]] = [:]
        var wallTargets: [String: [String]] = [:]
        for pair in pairs.sorted(by: { $0.overlap > $1.overlap }) {
            let final = wallIDs[pair.new]!
            wallSources[pair.old, default: []].append(final)
            wallTargets[final, default: []].append(pair.old)
        }
        for index in aligned.walls.indices { aligned.walls[index].id = wallIDs[aligned.walls[index].id]! }
        for index in aligned.openings.indices {
            aligned.openings[index].wallID = wallIDs[aligned.openings[index].wallID] ?? aligned.openings[index].wallID
        }

        // Openings: by `sourceUID`, then an older opening without one by position.
        var newByUID: [String: String] = [:]
        let uidCounts = Dictionary(grouping: aligned.openings.compactMap(\.sourceUID), by: { $0 }).mapValues(\.count)
        for opening in aligned.openings {
            if let uid = opening.sourceUID, uidCounts[uid] == 1 { newByUID[uid] = opening.id }
        }
        var partner: [String: String] = [:]  // new raw ID to old ID
        var byPosition = Set<String>()
        // A uid two old openings share matches neither (decision 1055).
        let oldUnique = uniqueUIDs(old.openings)
        for opening in old.openings {
            guard let uid = opening.sourceUID, oldUnique[uid]?.id == opening.id, let newID = newByUID[uid],
                partner[newID] == nil
            else { continue }
            partner[newID] = opening.id
        }
        let olderOpenings = old.openings.filter { $0.sourceUID == nil }
        if !olderOpenings.isEmpty {
            var reference = aligned
            reference.openings.removeAll { partner[$0.id] != nil || $0.sourceUID.map { uidCounts[$0] != 1 } ?? true }
            var older = old
            older.openings = olderOpenings
            for pair in SourceUIDMatcher.match(room: older, reference: reference).pairs {
                guard let newID = newByUID[pair.sourceUID], partner[newID] == nil else { continue }
                partner[newID] = pair.openingID
                byPosition.insert(pair.openingID)
            }
        }
        // Above every number of the kind any old opening's ID uses, whatever that opening's kind is now (a door made
        // a closet door keeps `door-1`, decision 862).
        var numbers: [Opening.Kind: Int] = [:]
        let usedOpeningIDs = Set(old.openings.map(\.id)).union(usedIDs)
        for kind in Opening.Kind.allCases {
            numbers[kind] = usedOpeningIDs.compactMap { number(in: $0, kind: kind.rawValue) }.max() ?? 0
        }
        var openingIDs: [String: String] = [:]
        var added: [String] = []
        for index in aligned.openings.indices {
            let rawID = aligned.openings[index].id
            let final: String
            if let oldID = partner[rawID] {
                final = oldID
            } else {
                let kind = aligned.openings[index].kind
                let n = (numbers[kind] ?? 0) + 1
                numbers[kind] = n
                final = "\(kind.rawValue)-\(n)"
                added.append(final)
            }
            openingIDs[rawID] = final
            aligned.openings[index].id = final
        }
        let matchedOld = Set(partner.values)
        return RoomCorrespondence(
            shift: shift, aligned: aligned, wallIDs: wallIDs, wallSources: wallSources, wallTargets: wallTargets,
            openingIDs: openingIDs, matchedOpenings: old.openings.map(\.id).filter(matchedOld.contains),
            matchedByPosition: byPosition, removedOpenings: old.openings.map(\.id).filter { !matchedOld.contains($0) },
            addedOpenings: added)
    }

    /// `room` with itself: every wall and opening is its own partner.
    static func identity(of room: Room) -> RoomCorrespondence {
        let walls = room.walls.map(\.id)
        let openings = room.openings.map(\.id)
        let own = Dictionary(walls.map { ($0, [$0]) }, uniquingKeysWith: { first, _ in first })
        return RoomCorrespondence(
            shift: .zero, aligned: room,
            wallIDs: Dictionary(walls.map { ($0, $0) }, uniquingKeysWith: { first, _ in first }), wallSources: own,
            wallTargets: own,
            openingIDs: Dictionary(openings.map { ($0, $0) }, uniquingKeysWith: { first, _ in first }),
            matchedOpenings: openings, matchedByPosition: [], removedOpenings: [], addedOpenings: [])
    }

    /// Where a point `offset` meters along the old wall `wallID` of `old` lies on `aligned`: on the corresponding wall
    /// nearest it, at its projection, kept on that wall. `nil` when the old wall has no partner.
    public func project(wallID: String, offset: Double, in old: Room) -> (wallID: String, offset: Double)? {
        guard let oldWall = old.wall(wallID), let candidates = wallSources[wallID], !candidates.isEmpty else {
            return nil
        }
        let point = oldWall.segment.point(at: offset)
        let walls = candidates.compactMap { aligned.wall($0) }
        guard let wall = walls.min(by: { $0.segment.distance(to: point) < $1.segment.distance(to: point) }) else {
            return nil
        }
        let along = (point - wall.start).dot(wall.segment.direction)
        return (wall.id, min(max(along, 0), wall.length))
    }

    /// Whether the old wall `wallID` corresponds to exactly one wall of `aligned`, and that wall to no other old wall:
    /// moved or rotated, but neither split nor merged. Only such a wall keeps its finish (decision 1044).
    public func isOneToOne(_ wallID: String) -> Bool {
        guard let sources = wallSources[wallID], sources.count == 1 else { return false }
        return wallTargets[sources[0]]?.count == 1 && sources[0] == wallID
    }

    // MARK: Pairs

    /// One old wall and one new wall that lie along the same line, and how far they overlap along the old wall.
    public struct WallPair: Sendable, Equatable {
        public var old: String
        public var new: String
        public var overlap: Double
    }

    /// Every pair of an old and a new wall within `WallMatchTolerance`: parallel within `maximumAngle`, the new wall
    /// within `lineDistance` of the old wall's line at both ends of their overlap, which is at least `minimumOverlap` of
    /// the shorter wall. Either may run either way, but where one of the two also has a pair running its own way, that
    /// one is the wall itself and this one the other face of a thin partition, so it is no pair (decision 1575).
    public static func wallPairs(old: [Wall], new: [Wall]) -> [WallPair] {
        let cosine = cos(WallMatchTolerance.maximumAngle * .pi / 180)
        var pairs: [(pair: WallPair, isReversed: Bool)] = []
        for o in old where o.length > 1e-9 {
            let direction = o.segment.direction
            for n in new where n.length > 1e-9 {
                guard abs(direction.dot(n.segment.direction)) >= cosine - 1e-12 else { continue }
                let t1 = (n.start - o.start).dot(direction)
                let t2 = (n.end - o.start).dot(direction)
                let low = max(0, min(t1, t2))
                let high = min(o.length, max(t1, t2))
                let overlap = high - low
                guard overlap > 0, overlap >= WallMatchTolerance.minimumOverlap * min(o.length, n.length) - 1e-9
                else { continue }
                let near = [low, high].allSatisfy { along in
                    n.segment.distance(to: o.start + direction * along) <= WallMatchTolerance.lineDistance + 1e-9
                }
                guard near else { continue }
                pairs.append(
                    (WallPair(old: o.id, new: n.id, overlap: overlap), direction.dot(n.segment.direction) < 0))
            }
        }
        let sameWay = pairs.filter { !$0.isReversed }.map(\.pair)
        let pairedOld = Set(sameWay.map(\.old))
        let pairedNew = Set(sameWay.map(\.new))
        return pairs.filter { candidate in
            !candidate.isReversed
                || !pairedOld.contains(candidate.pair.old) && !pairedNew.contains(candidate.pair.new)
        }.map(\.pair)
    }

    // MARK: Helpers

    /// A room's `worldFromRoom` translation in plan, when it has the sixteen values.
    static func translation(of room: Room) -> Vec2? {
        guard let matrix = room.provenance.worldFromRoom, matrix.count == 16 else { return nil }
        return Vec2(x: matrix[12], z: matrix[14])
    }

    /// `n` in an ID `<kind>-<n>`.
    static func number(in id: String, kind: String) -> Int? {
        guard id.hasPrefix("\(kind)-") else { return nil }
        return Int(id.dropFirst(kind.count + 1))
    }
}
