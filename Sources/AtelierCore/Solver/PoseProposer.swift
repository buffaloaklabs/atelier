import Foundation

/// Where and which way an item stands: its footprint's center and its yaw, one of the room's allowed directions.
public struct Pose: Sendable, Equatable {
    public var position: Vec2
    public var yawDegrees: Double

    public init(position: Vec2, yawDegrees: Double) {
        self.position = position
        self.yawDegrees = yawDegrees
    }
}

/// What `PoseProposer.propose` found: the poses, best first, and why there are none when there are none.
public struct PoseProposal: Sendable, Equatable {
    public var poses: [Pose]
    /// Why no pose was found, for a person, in feet and inches; `nil` when there are poses.
    public var reason: String?
}

/// Proposes poses for one item of a design intent from its relations (`ARCHITECTURE.md`, "Proposing poses").
///
/// Each of the item's relations has a generator of candidate poses; an item with none, or whose generators yield too
/// few, also gets poses against free wall runs and then a seeded sample of free floor. A candidate is kept only when
/// `QuickChecks` accepts it among the placed items and every relation naming the item whose other items are placed
/// holds (`RelationGeometry.check` gives `holds` or `pending`). Every yaw is one of `RoomDirections.yaws`: facing takes
/// `facing(from:toward:)` and everything else the allowed yaw nearest what it wants. The kept poses are ordered: those
/// of shelving, dressers, side tables and nightstands facing a wall or another piece closer than `frontIsOpen`'s use
/// depth, and those whose line to what they face crosses a placed seat, go last; before that, those meeting more
/// preferences go first; otherwise the generators' order stands. A surface item is kept only where `Resting.supports`
/// reads it as resting on the piece it was set on.
///
/// Under a design profile (none of this runs without one): poses with equal preferences are ordered by the search's
/// miss of the profile's pose measures (`TendencyMeasure.isPoseMeasure`, `ProfileFit.searchMiss`) on the placed items
/// with the pose added, before the generators' order. Extra poses follow the generators' own, so their order is kept:
///
/// - Under a profile that `allowsAngledFurniture`, for floor furniture with a front whose only turning relations are
///   `faces` and `facesFocalPoint` (whose senses then accept the item's `ProfileYaws`), each pose turned to the two
///   yaws of its set beside its own (`ProfileYaws.neighboringYaws`, the 15° steps) and, for a lounge seat whose zone
///   has a focal point, to the yaw of its set nearest the bearing to that point. An item that `around`, `seatedAt`,
///   `flanking`, `againstWall` or `inCorner` places, or that is the target of `around`, `flanking` or `seatedAt`,
///   keeps the room's yaws, since those senses read them.
/// - Under a profile without it that targets `angledPieces` above 0, for such an item with no relation that sets its
///   facing at all, each pose turned to the room's two neighboring allowed yaws.
/// - For a rug under a profile that `allowsRugsOffDirections`, each pose turned `RuleConstants.profileRugTurn` either
///   way about its center.
///
/// Every extra pose is checked as any other.
public enum PoseProposer {
    /// How far a back stands off the wall it is placed against, and the gap between pieces placed side by side:
    /// 0.02 m (about ¾″). Source: the plan (Task 8), inside `anchoredBackGapIdeal` and `nightstandGapIdeal`.
    public static let wallGap = 0.02

    /// How far apart the distances past a facing relation's range are: 0.25 m (about 10″). Source: interpretation.
    public static let distanceStep = 0.25

    /// How many floor points a seeded sample draws.
    public static let floorSamples = 64

    /// The poses for `item` at `size`, best first, at most `limit`. See `propose` for the reason when there are none.
    public static func poses(
        for item: ItemIntent,
        size: ItemSize,
        relationships: [Relationship],
        zones: [ZoneIntent] = [],
        placed: [PlacedItem],
        in room: PreparedRoom,
        directions: RoomDirections,
        generator: inout SeededGenerator,
        limit: Int,
        profile: DesignProfile? = nil
    ) -> [Pose] {
        propose(
            for: item, size: size, relationships: relationships, zones: zones, placed: placed, in: room,
            directions: directions, generator: &generator, limit: limit, profile: profile
        ).poses
    }

    /// The poses for `item` at `size`, best first, at most `limit`, and why there are none when there are none.
    ///
    /// `relationships` may be the whole intent's: only those naming the item are read. `zones` are the intent's, for
    /// `facesFocalPoint` and for facing a zone's focal point from open floor. `placed` are the items already standing,
    /// kept items among them. `profile` is the solve's design profile, `nil` for none.
    public static func propose(
        for item: ItemIntent,
        size: ItemSize,
        relationships: [Relationship],
        zones: [ZoneIntent] = [],
        placed: [PlacedItem],
        in room: PreparedRoom,
        directions: RoomDirections,
        generator: inout SeededGenerator,
        limit: Int,
        profile: DesignProfile? = nil
    ) -> PoseProposal {
        let context = Proposer(
            item: item, size: size, relationships: relationships, zones: zones, placed: placed, room: room,
            directions: directions, constants: room.constants, profile: profile)
        let own = relationships.filter { $0.subjects.contains(item.id) }
        let naming = relationships.filter { $0.itemIDs.contains(item.id) }
        var candidates: [Pose] = []
        var notes: [String] = []
        for relationship in own {
            let (poses, note) = context.candidates(for: relationship, generator: &generator)
            candidates += poses
            if let note { notes.append(note) }
        }
        if relationships.contains(where: { relationship in
            if case .around(_, .item(let id)) = relationship { return id == item.id }
            return false
        }) {
            candidates += context.clearOfTheWalls(generator: &generator)
        }
        candidates += context.profileExtras(candidates)
        var accepted = context.accept(candidates, checking: naming)
        // A chair around a table with no clear seat on the sides the even plan uses tries the sides it left empty.
        if accepted.poses.isEmpty {
            let lastResort = own.flatMap { relationship -> [Pose] in
                guard case .around(let ids, let focal) = relationship, let target = context.target(focal) else {
                    return []
                }
                return context.around(target, members: ids).lastResort
            }
            if !lastResort.isEmpty {
                let more = context.accept(lastResort + context.profileExtras(lastResort), checking: naming)
                accepted.poses = more.poses
                accepted.rejections.merge(more.rejections)
            }
        }
        // An item placed only beside or flanking another stays by it: no pose elsewhere in the room is offered, and
        // when every pose by it is rejected the item goes unplaced. Standing on a rug (`onRug` naming the item as a
        // member) places nothing, so it does not count against that.
        let placing = own.filter { relationship in
            if case .onRug(_, let rug, _) = relationship { return rug == item.id }
            return true
        }
        let placedOnlyBeside =
            !placing.isEmpty
            && placing.allSatisfy { relationship in
                switch relationship {
                case .beside, .flanking: true
                default: false
                }
            }
        if placedOnlyBeside && accepted.poses.isEmpty {
            let names = placing.compactMap { relationship -> String? in
                guard case .item(let id) = relationship.target else { return nil }
                return "\(relationship.tag.rawValue) \(id)"
            }
            notes.append("only \(names.joined(separator: " and ")) places it, and no pose there is clear")
        }
        // Demoted poses rank after the fallback's, so they do not count toward the limit that stops it: asked for
        // fewer poses, the proposer returns the first of the same ranking.
        if accepted.poses.filter({ !$0.demoted }).count < limit && !placedOnlyBeside {
            let fallback = context.fallback(generator: &generator)
            let more = context.accept(
                fallback + context.profileExtras(fallback), checking: naming, after: accepted.poses)
            accepted.poses += more.poses
            accepted.rejections.merge(more.rejections)
        }
        // Demoted poses (a front blocked, a view through a seat) go after every other, fallback's included.
        let ordered = accepted.poses.filter { !$0.demoted } + accepted.poses.filter(\.demoted)
        let poses = Array(ordered.prefix(limit)).map(\.pose)
        guard poses.isEmpty else { return PoseProposal(poses: poses, reason: nil) }
        return PoseProposal(poses: [], reason: context.reason(notes: notes, rejections: accepted.rejections))
    }

    /// `item` at `size` standing at `pose` among `placed`, as the proposer builds it: on the floor at elevation 0; a
    /// wall-mounted item centered `RuleConstants.wallMountCenterHeight` up; a ceiling light under the ceiling; any
    /// other surface item on the top of the highest placed floor or surface item whose footprint holds its center.
    /// `nil` for a surface item with nothing there to rest on, and for one that `Resting.supports`, which the rules
    /// read, would put on another piece than the one it was set on.
    public static func placedItem(
        _ item: ItemIntent, size: ItemSize, at pose: Pose, placed: [PlacedItem], in room: PreparedRoom
    ) -> PlacedItem? {
        Proposer(
            item: item, size: size, relationships: [], zones: [], placed: placed, room: room,
            directions: room.directions, constants: room.constants
        ).placedItem(at: pose)
    }
}

/// What one proposal reads, and the candidate generators.
struct Proposer {
    let item: ItemIntent
    let size: ItemSize
    let relationships: [Relationship]
    let zones: [ZoneIntent]
    let placed: [PlacedItem]
    let room: PreparedRoom
    let directions: RoomDirections
    let constants: RuleConstants
    /// The solve's design profile; `nil` for none.
    let profile: DesignProfile?

    private var c: RuleConstants { constants }

    init(
        item: ItemIntent, size: ItemSize, relationships: [Relationship], zones: [ZoneIntent], placed: [PlacedItem],
        room: PreparedRoom, directions: RoomDirections, constants: RuleConstants, profile: DesignProfile? = nil
    ) {
        self.profile = profile
        self.item = item
        self.size = size
        self.relationships = relationships
        self.zones = zones
        self.placed = placed
        self.room = room
        self.directions = directions
        self.constants = constants
    }

    /// The yaw allowed nearest `yaw`.
    func allowed(_ yaw: Double) -> Double {
        directions.nearest(to: Angle.normalized(yaw)).yaw
    }

    /// The layout the checks read: the placed items and the candidate, with the intent's zones.
    func layout(with candidate: PlacedItem) -> Layout {
        Layout(
            id: "proposal", roomID: room.room.id, name: "Proposal", items: placed + [candidate],
            zones: zones.map { Zone(id: $0.id, purpose: $0.purpose, focalPoint: $0.focalPoint) },
            provenance: LayoutProvenance(path: .intent, createdAt: Date(timeIntervalSince1970: 0)))
    }

    /// The item at `pose`, or `nil` for a surface item with nothing under it to rest on, or one that the rules would
    /// read as resting on another piece than the one it was set on (`Resting.supports`, which `windowBlocking` and
    /// repair read).
    func placedItem(at pose: Pose) -> PlacedItem? {
        guard let elevation = elevation(at: pose.position) else { return nil }
        let candidate = PlacedItem(
            id: item.id, kind: item.kind, name: item.id, size: size, position: pose.position,
            yawDegrees: pose.yawDegrees, elevation: elevation, mount: item.mount, placedBy: .solver,
            zoneID: item.zoneID)
        if item.mount == .surface && item.kind != .ceilingLight {
            let read = Resting.supports(of: placed + [candidate], tolerance: c.restingTolerance)[item.id]
            guard let read, read == support(at: pose.position)?.id else { return nil }
        }
        return candidate
    }

    /// The placed piece a surface item set at `point` stands on: the highest floor or surface item (not a rug or
    /// ceiling light) whose footprint holds the point; the lower ID on a tie.
    func support(at point: Vec2) -> PlacedItem? {
        placed.filter { support in
            support.kind != .rug && support.kind != .ceilingLight
                && (support.mount == .floor || support.mount == .surface)
                && support.footprint.shape.contains(point)
        }
        .max { a, b in
            let (ta, tb) = (a.elevation + a.size.height, b.elevation + b.size.height)
            return ta < tb - 1e-9 || (abs(ta - tb) <= 1e-9 && a.id > b.id)
        }
    }

    /// The elevation of the item's bottom at `point`: 0 on the floor; a wall-mounted item centered at
    /// `RuleConstants.wallMountCenterHeight`; a ceiling light under the ceiling; any other surface item on the top of
    /// the highest placed floor or surface item (not a rug or ceiling light) whose footprint holds the point, or `nil`
    /// for none.
    func elevation(at point: Vec2) -> Double? {
        switch item.mount {
        case .floor:
            return 0
        case .wall:
            return max(0, c.wallMountCenterHeight - size.height / 2)
        case .surface:
            if item.kind == .ceilingLight { return max(0, room.room.ceilingHeight - size.height) }
            return support(at: point).map { $0.elevation + $0.size.height }
        }
    }

    // MARK: Accepting candidates

    struct Accepted {
        var poses: [(pose: Pose, preferences: Int, demoted: Bool, miss: Double, order: Int)] = []
        var rejections = Rejections()
    }

    /// Why candidates were turned down, counted.
    struct Rejections {
        var rules: [RuleID: Int] = [:]
        var relations: [String: Int] = [:]
        /// Surface poses with nothing under them to rest on.
        var unsupported = 0
        /// Surface poses the rules would read as resting on another piece than the one they were set on.
        var misread = 0

        mutating func merge(_ other: Rejections) {
            rules.merge(other.rules, uniquingKeysWith: +)
            relations.merge(other.relations, uniquingKeysWith: +)
            unsupported += other.unsupported
            misread += other.misread
        }
    }

    /// The candidates that pass `QuickChecks` and break none of `relations`, deduplicated against each other and
    /// `earlier`, ordered.
    func accept(
        _ candidates: [Pose], checking relations: [Relationship],
        after earlier: [(pose: Pose, preferences: Int, demoted: Bool, miss: Double, order: Int)] = []
    ) -> Accepted {
        var result = Accepted()
        var seen = earlier.map(\.pose)
        let facedPoints = facedPoints()
        for (order, pose) in candidates.enumerated() {
            guard !seen.contains(where: { Self.same($0, pose) }) else { continue }
            seen.append(pose)
            guard let candidate = placedItem(at: pose) else {
                if elevation(at: pose.position) == nil {
                    result.rejections.unsupported += 1
                } else {
                    result.rejections.misread += 1
                }
                continue
            }
            if let rule = QuickChecks.rejects(candidate, among: placed, in: room) {
                result.rejections.rules[rule, default: 0] += 1
                continue
            }
            let layout = layout(with: candidate)
            if let crowded = ChairSpacing.crowded(
                candidate, in: layout, relationships: relationships, room: room.room, gap: c.diningChairGap)
            {
                let reason =
                    "\(item.id) stands \(feetAndInches(max(crowded.gap, 0))) from \(crowded.neighbor) beside it, "
                    + "less than \(feetAndInches(c.diningChairGap))."
                result.rejections.relations[reason, default: 0] += 1
                continue
            }
            var preferences = 0
            var broken: String?
            for relationship in relations {
                let check = RelationGeometry.check(
                    relationship, in: layout, room: room, directions: directions, constants: c,
                    angledFurniture: profile?.allowsAngledFurniture == true)
                if check.status == .broken {
                    broken = check.reason ?? relationship.tag.rawValue
                    break
                }
                preferences += check.preferencesMet
            }
            if let broken {
                result.rejections.relations[broken, default: 0] += 1
                continue
            }
            let demoted = frontBlocked(candidate) || viewBlocked(candidate, toward: facedPoints)
            result.poses.append((pose, preferences, demoted, poseMiss(layout), earlier.count + order))
        }
        result.poses.sort { a, b in
            if a.demoted != b.demoted { return !a.demoted }
            if a.preferences != b.preferences { return a.preferences > b.preferences }
            if a.miss != b.miss { return a.miss < b.miss }
            return a.order < b.order
        }
        return result
    }

    /// The search's miss of the profile's pose measures on `layout` (`ProfileFit.searchMiss` with every other reading
    /// left out, as the beam reads a partial layout); 0 with no profile, or one that targets no pose measure.
    func poseMiss(_ layout: Layout) -> Double {
        guard let profile, profile.tendencies.contains(where: \.measure.isPoseMeasure) else { return 0 }
        let readings = TendencyReadings.measure(layout, in: room).poseMeasuresOnly()
        return ProfileFit.fit(readings, profile: profile, constants: c).searchMiss(constants: c)
    }

    /// Whether a relation keeps the item on the room's yaws under a profile that allows angled furniture: one of its
    /// own that `around`, `seatedAt`, `flanking`, `againstWall` or `inCorner` places it by, or one whose members are
    /// squared to it as their target. `faces` and `facesFocalPoint` do not, since their senses then accept its
    /// `ProfileYaws`.
    var keepsTheRoomsYaws: Bool {
        relationships.contains { relationship in
            if relationship.subjects.contains(item.id) {
                switch relationship {
                case .around, .seatedAt, .flanking, .againstWall, .inCorner: return true
                default: break
                }
            }
            return isSquaredTarget(relationship)
        }
    }

    /// Whether `relationship`'s members are squared to the item as their target (the table chairs go `around`, the
    /// bed nightstands flank, the desk a chair is `seatedAt`).
    func isSquaredTarget(_ relationship: Relationship) -> Bool {
        switch relationship {
        case .around(_, .item(let target)), .flanking(_, .item(let target)): target == item.id
        case .seatedAt(_, let desk): desk == item.id
        default: false
        }
    }

    /// Whether a relation sets which way the item faces: one of its own (`faces`, `facesFocalPoint`, `around`,
    /// `seatedAt`, `flanking`, `againstWall`, `inCorner`), or one whose members are squared to it as their target
    /// (the table chairs go `around`, the bed nightstands flank, the desk a chair is `seatedAt`).
    var facingIsSet: Bool {
        relationships.contains { relationship in
            if relationship.subjects.contains(item.id) {
                switch relationship {
                case .faces, .facesFocalPoint, .around, .seatedAt, .flanking, .againstWall, .inCorner: return true
                default: break
                }
            }
            return isSquaredTarget(relationship)
        }
    }

    /// The poses a profile adds to `poses`, in their order, none already among them (see `PoseProposer`).
    func profileExtras(_ poses: [Pose]) -> [Pose] {
        guard let profile, !poses.isEmpty else { return [] }
        var extra: [Pose] = []
        func add(_ position: Vec2, _ yaw: Double) {
            let pose = Pose(position: position, yawDegrees: RoomDirections.clean(yaw))
            guard !poses.contains(where: { Self.same($0, pose) }), !extra.contains(where: { Self.same($0, pose) })
            else { return }
            extra.append(pose)
        }
        if item.kind == .rug {
            guard profile.allowsRugsOffDirections else { return [] }
            for pose in poses {
                add(pose.position, pose.yawDegrees + c.profileRugTurn)
                add(pose.position, pose.yawDegrees - c.profileRugTurn)
            }
            return extra
        }
        // `around` and `seatedAt` hold only on the room's yaw toward their target, and `againstWall`, `inCorner` and
        // `flanking` only square to it, so a turned pose would break them, or leave one pending and break it once its
        // target is placed; a table chairs go around, a bed nightstands flank or a desk turned would leave its members
        // no pose. Under a profile that allows angled furniture `faces` and `facesFocalPoint` accept the item's set.
        guard ProfileYaws.gainsExtraYaws(item) else { return [] }
        if profile.allowsAngledFurniture {
            guard !keepsTheRoomsYaws else { return [] }
            let zone = zones.first { $0.id == item.zoneID }.map {
                Zone(id: $0.id, purpose: $0.purpose, focalPoint: $0.focalPoint)
            }
            for pose in poses {
                guard let candidate = placedItem(at: pose) else { continue }
                let layout = layout(with: candidate)
                for yaw in ProfileYaws.neighboringYaws(of: pose.yawDegrees, for: candidate, in: room, layout: layout) {
                    add(pose.position, yaw)
                }
                guard item.kind.isLoungeSeat, zone?.focalPoint != nil else { continue }
                guard let focal = ProfileYaws.focalYaw(for: candidate, zone: zone, in: room, layout: layout) else {
                    continue
                }
                let yaws = ProfileYaws.yaws(for: candidate, zone: zone, in: room, layout: layout, angled: true)
                if let nearest = ProfileYaws.nearest(to: focal, in: yaws) {
                    add(pose.position, nearest)
                }
            }
        } else if (profile.target(.angledPieces)?.minimum ?? 0) > 0, !facingIsSet {
            let yaws = directions.yaws
            guard yaws.count > 1 else { return [] }
            for pose in poses {
                guard
                    let index = yaws.firstIndex(where: {
                        RoomDirections.difference($0, pose.yawDegrees, period: 360) < 1e-6
                    })
                else { continue }
                add(pose.position, yaws[(index + 1) % yaws.count])
                add(pose.position, yaws[(index + yaws.count - 1) % yaws.count])
            }
        }
        return extra
    }

    static func same(_ a: Pose, _ b: Pose) -> Bool {
        a.position.distance(to: b.position) <= 1e-6
            && RoomDirections.difference(a.yawDegrees, b.yawDegrees, period: 360) <= 1e-6
    }

    /// The points the item's `faces` and `facesFocalPoint` relations turn it toward, among the placed items.
    func facedPoints() -> [Vec2] {
        let layout = layout(with: placeholder)
        return relationships.compactMap { relationship -> Vec2? in
            switch relationship {
            case .faces(let id, let focal, _) where id == item.id:
                return RelationTarget.resolve(focal, layout: layout, room: room.room)?.point
            case .facesFocalPoint(let id, _) where id == item.id:
                guard let focal = zones.first(where: { $0.id == item.zoneID })?.focalPoint else { return nil }
                return focalPosition(of: focal, layout: layout, room: room.room)
            default:
                return nil
            }
        }
    }

    /// Whether the line from the candidate's center to a point it faces crosses a placed seat: an armchair set
    /// straight behind another, facing the same table through it.
    func viewBlocked(_ candidate: PlacedItem, toward points: [Vec2]) -> Bool {
        let seats = placed.filter { $0.kind.isSeating && $0.mount == .floor && $0.id != item.id }
        return points.contains { point in
            let line = Segment(a: candidate.position, b: point)
            return seats.contains { distance(from: $0.footprint.shape, to: line) <= 1e-9 }
        }
    }

    /// Whether a piece used from its front (shelving, a dresser, a side table or nightstand) faces a wall, a
    /// floor-blocking feature or a placed piece closer than `frontIsOpen`'s use depth for its kind; for shelving and a
    /// dresser, the knee of their two tiers, the depth before decision 272, so a pose `frontIsOpen` scores at
    /// `twoTierKneeScore` or better is not demoted and the search, not the proposer, weighs the book's figure.
    func frontBlocked(_ candidate: PlacedItem) -> Bool {
        let depth: Double
        switch candidate.kind {
        case .bookshelf: depth = c.frontUseDepthShelvingKnee
        case .dresser: depth = c.frontUseDepthDresserKnee
        case .sideTable, .nightstand: depth = c.frontUseDepthSmallTable
        default: return false
        }
        let zone = candidate.footprint.zone(inFront: depth).shape
        if !room.outline.contains(zone, tolerance: c.containmentTolerance) { return true }
        if room.blockingFeatures.contains(where: { $0.footprint.shape.overlaps(zone) }) { return true }
        return placed.contains { $0.occupiesFloor && $0.footprint.shape.overlaps(zone) }
    }

    /// Why nothing was accepted.
    func reason(notes: [String], rejections: Rejections) -> String {
        let dimensions = "\(feetAndInches(size.width)) × \(feetAndInches(size.depth))"
        var parts: [String] = notes
        // Every rule that rejected poses, with its count, most first (a tie by the rule's name).
        let rules = rejections.rules.sorted {
            $0.value > $1.value || ($0.value == $1.value && $0.key.rawValue < $1.key.rawValue)
        }
        for (rule, count) in rules {
            parts.append("\(count) pose\(count == 1 ? "" : "s") broke \(rule.rawValue)")
        }
        if let (relation, count) = rejections.relations.max(by: { ($0.value, $1.key) < ($1.value, $0.key) }) {
            // A relation's reason is a sentence of its own; the list ends with one period.
            let text = relation.hasSuffix(".") ? String(relation.dropLast()) : relation
            parts.append("\(count) pose\(count == 1 ? "" : "s") broke a relation: \(text)")
        }
        if rejections.unsupported > 0 {
            let count = rejections.unsupported
            parts.append("\(count) pose\(count == 1 ? " has" : "s have") nothing placed to rest on")
        }
        if rejections.misread > 0 {
            let count = rejections.misread
            parts.append(
                "\(count) pose\(count == 1 ? " would read" : "s would read") as resting on another piece than the one "
                    + "under the center")
        }
        if parts.isEmpty { parts.append("no pose was proposed") }
        return "No pose for \(item.id) at \(dimensions): " + parts.joined(separator: "; ") + "."
    }

    // MARK: Generators

    /// The candidate poses one relation proposes for the item, and a note when it can propose none.
    func candidates(for relationship: Relationship, generator: inout SeededGenerator) -> ([Pose], String?) {
        switch relationship {
        case .againstWall(_, let wallID):
            let poses = againstWall(wallID)
            let note =
                poses.isEmpty
                ? "no free run along \(wallID ?? "any wall") is \(feetAndInches(size.width)) long" : nil
            return (poses, note)
        case .inRoom:
            return (inRoom(generator: &generator), nil)
        case .inCorner(_, let wallIDs):
            let poses = inCorner(wallIDs)
            return (poses, poses.isEmpty ? "the room has no corner to stand in" : nil)
        case .faces(_, let focal, let range):
            guard let target = target(focal) else { return ([], nil) }
            return (facing(target, focal: focal, range: range), nil)
        case .facesFocalPoint(_, let range):
            guard let zone = zones.first(where: { $0.id == item.zoneID }), let focal = zone.focalPoint else {
                return ([], "its zone has no focal point")
            }
            guard let target = target(focal) else { return ([], nil) }
            return (facing(target, focal: focal, range: range), nil)
        case .seatedAt(_, let deskID):
            guard let desk = placed.first(where: { $0.id == deskID }) else { return ([], nil) }
            return (seatedAt(desk), nil)
        case .centeredOn(_, let focal):
            guard let target = target(focal) else { return ([], nil) }
            return (centeredOn(target), nil)
        case .inFrontOf(_, let focal, let range):
            guard let target = target(focal) else { return ([], nil) }
            return (inFrontOf(target, focal: focal, range: range), nil)
        case .beside(_, let focal, let side, let range):
            guard let target = target(focal) else { return ([], nil) }
            return (beside(target, side: side, range: range), nil)
        case .flanking(let ids, let focal):
            guard let target = target(focal) else { return ([], nil) }
            return (flanking(target, members: ids), nil)
        case .around(let ids, let focal):
            guard let target = target(focal) else { return ([], nil) }
            return (around(target, members: ids).seats, nil)
        case .onRug(_, let rugID, _):
            guard rugID == item.id else { return ([], nil) }
            return (onRug(), nil)
        case .near(_, let focal, let maxDistance):
            guard let target = target(focal) else { return ([], nil) }
            return (near(target, maxDistance: maxDistance), nil)
        case .awayFrom(_, let focal, let minDistance):
            guard let target = target(focal) else { return ([], nil) }
            return (
                freeFloor(generator: &generator).filter { pose in
                    let shape = OrientedBox(
                        center: pose.position, width: size.width, depth: size.depth, yawDegrees: pose.yawDegrees
                    )
                    .shape
                    return target.gap(from: shape) >= minDistance - 1e-9
                }, nil
            )
        }
    }

    func target(_ focal: FocalPoint) -> RelationTarget? {
        RelationTarget.resolve(focal, layout: layout(with: placeholder), room: room.room)
    }

    /// A stand-in for the item, far away, so the target layout reads the placed items and the zones.
    private var placeholder: PlacedItem {
        PlacedItem(
            id: "\u{0}placeholder", kind: .other, name: "", size: ItemSize(width: 0.01, depth: 0.01, height: 0.01),
            position: .zero, yawDegrees: 0, placedBy: .solver)
    }

    /// The pose with the item's back `wallGap` off `wall` at `along` meters from the wall's start (its center there).
    func onWall(_ wall: Wall, along: Double) -> Pose {
        let point = wall.start + wall.segment.direction * along
        return Pose(
            position: point + wall.inwardNormal * (PoseProposer.wallGap + size.depth / 2),
            yawDegrees: allowed(RoomDirections.yaw(backTo: wall)))
    }

    /// The free runs along the walls for the item's depth and height, among the placed items. A floor item's runs keep
    /// clear of the floor-occupying items and of every floor blocker (`WallSlots.find`); a wall-mounted item's keep clear
    /// only of what `containment` and `noOverlap` read for it at its height: the placed items whose height range meets
    /// its own, whatever they stand or hang on, and the openings in the wall it would hang across
    /// (`WallSlots.findForWallMount`).
    func slots() -> [WallSlot] {
        let depth = size.depth + PoseProposer.wallGap
        guard item.mount == .wall, let bottom = elevation(at: Vec2(x: 0, z: 0)) else {
            let occupied = placed.filter(\.occupiesFloor).map(\.footprint)
            return WallSlots.find(in: room, occupied: occupied, depth: depth, height: size.height)
        }
        let top = bottom + size.height
        // `noOverlap` reads two items of kinds that occupy the floor (not rugs) whose height ranges intersect.
        let occupied =
            item.kind.occupiesFloor
            ? placed.filter { other in
                other.kind.occupiesFloor && other.elevation < top - 1e-9
                    && bottom < other.elevation + other.size.height - 1e-9
            }.map(\.footprint)
            : []
        return WallSlots.findForWallMount(in: room, occupied: occupied, depth: depth, bottom: bottom, top: top)
    }

    /// Against a wall: centered in each free run that holds the item, longest run first, then, beside a door or
    /// passage, with the nearest edge `doorwayClearIdeal` from the opening's edge, then at each end of each run.
    func againstWall(_ wallID: String?) -> [Pose] {
        // The longest runs first, so a piece starts with the most room around it; ties keep wall order.
        let runs = slots().filter { wallID == nil || $0.wallID == wallID }.enumerated()
            .sorted {
                $0.element.length > $1.element.length + 1e-9
                    || (abs($0.element.length - $1.element.length) <= 1e-9 && $0.offset < $1.offset)
            }
            .map(\.element)
        var centers: [Pose] = []
        var doorways: [Pose] = []
        var ends: [Pose] = []
        let half = size.width / 2
        let clear = c.doorwayClearIdeal.lowerBound
        for run in runs where run.length >= size.width - 1e-9 {
            guard let wall = room.room.wall(run.wallID) else { continue }
            centers.append(onWall(wall, along: (run.start + run.end) / 2))
            for opening in room.room.openings where opening.wallID == wall.id && opening.kind != .window {
                for along in [opening.offset - clear - half, opening.offset + opening.width + clear + half]
                where along - half >= run.start - 1e-9 && along + half <= run.end + 1e-9 {
                    doorways.append(onWall(wall, along: along))
                }
            }
            ends.append(onWall(wall, along: run.start + half))
            ends.append(onWall(wall, along: run.end - half))
        }
        return centers + doorways + ends
    }

    /// Out in the room: a seeded sample of floor points, nearest the zone's placed items first, on each allowed yaw
    /// facing the zone's focal point or its placed items, kept where the footprint at that yaw is at least
    /// `minimumPassageWidth` from every wall and floor-blocking feature.
    func inRoom(generator: inout SeededGenerator) -> [Pose] {
        // A loose bound first (no footprint reaches less than half its shorter side from its center), then the sense's
        // own reading: the footprint at each yaw, `minimumPassageWidth` from every wall and floor-blocking feature.
        let loose = c.minimumPassageWidth + min(size.width, size.depth) / 2
        let points = samplePoints(generator: &generator).filter { point in
            room.outline.contains(point) && room.outline.distanceToBoundary(from: point) >= loose - 1e-9
        }
        return posesFacingZone(at: points).filter { pose in
            let shape = OrientedBox(
                center: pose.position, width: size.width, depth: size.depth, yawDegrees: pose.yawDegrees
            ).shape
            return room.room.walls.allSatisfy { distance(from: shape, to: $0.segment) >= c.minimumPassageWidth - 1e-9 }
                && room.blockingFeatures.allSatisfy {
                    shape.distance(to: $0.footprint.shape) >= c.minimumPassageWidth - 1e-9
                }
        }
    }

    /// For a table that chairs go `around`: a seeded sample of floor points where the table stands at least
    /// `diningClearanceAcceptable`'s lower bound (0.76 m) from every wall, on the yaws facing its zone, so its chairs
    /// have room on every side.
    func clearOfTheWalls(generator: inout SeededGenerator) -> [Pose] {
        let clearance = c.diningClearanceAcceptable.lowerBound + max(size.width, size.depth) / 2
        let points = samplePoints(generator: &generator).filter { point in
            room.outline.contains(point) && room.outline.distanceToBoundary(from: point) >= clearance - 1e-9
        }
        return posesFacingZone(at: points)
    }

    /// `points` ordered nearest the zone's placed items first, each on the yaws facing the zone's focal point and its
    /// placed items (or the room's main four when the zone has neither).
    func posesFacingZone(at points: [Vec2]) -> [Pose] {
        let members = placed.filter { $0.zoneID == item.zoneID && $0.mount == .floor }
        var anchors = members.map(\.position)
        if let focal = zones.first(where: { $0.id == item.zoneID })?.focalPoint,
            let point = focalPosition(of: focal, layout: layout(with: placeholder), room: room.room)
        {
            anchors.insert(point, at: 0)
        }
        let center = anchors.isEmpty ? room.outline.centroid : anchors.reduce(.zero, +) * (1 / Double(anchors.count))
        let ordered = points.enumerated().sorted { a, b in
            let da = a.element.distance(to: center)
            let db = b.element.distance(to: center)
            return da < db - 1e-12 || (abs(da - db) <= 1e-12 && a.offset < b.offset)
        }
        .map(\.element)
        let main = (0..<4).map { allowed(90 - directions.mainDirection + Double($0) * 90) }
        return ordered.flatMap { point -> [Pose] in
            var yaws: [Double] = []
            for anchor in anchors where anchor.distance(to: point) > 1e-6 {
                let yaw = directions.facing(from: point, toward: anchor)
                if !yaws.contains(yaw) { yaws.append(yaw) }
            }
            return (yaws.isEmpty ? main : yaws).map { Pose(position: point, yawDegrees: $0) }
        }
    }

    /// A seeded sample of `floorSamples` points in the room's bounding box.
    func samplePoints(generator: inout SeededGenerator) -> [Vec2] {
        let box = room.outline.boundingBox
        return (0..<PoseProposer.floorSamples).map { _ in
            Vec2(x: box.min.x + box.width * generator.unit(), z: box.min.z + box.depth * generator.unit())
        }
    }

    /// In a corner under 180° (of the named walls, when given): back `wallGap` off one wall, side `wallGap` off the
    /// other, both ways round.
    func inCorner(_ wallIDs: [String]?) -> [Pose] {
        let corners =
            wallIDs.map { RoomCorner.named($0, in: room.room).map { [$0] } ?? [] } ?? RoomCorner.convex(in: room.room)
        var poses: [Pose] = []
        for corner in corners {
            // Back to the incoming wall, which ends at the vertex: slide from its end back toward its start.
            if let pose = cornerPose(back: corner.incoming, side: corner.outgoing, fromEnd: true) { poses.append(pose) }
            // Back to the outgoing wall, which starts at the vertex.
            if let pose = cornerPose(back: corner.outgoing, side: corner.incoming, fromEnd: false) {
                poses.append(pose)
            }
        }
        return poses
    }

    /// The pose with its back on `back`, as near the corner as keeps its footprint `wallGap` off `side`.
    func cornerPose(back: Wall, side: Wall, fromEnd: Bool) -> Pose? {
        let half = size.width / 2
        var offset = half + PoseProposer.wallGap
        while offset + half <= back.length + 1e-9 {
            let pose = onWall(back, along: fromEnd ? back.length - offset : offset)
            let shape = OrientedBox(
                center: pose.position, width: size.width, depth: size.depth, yawDegrees: pose.yawDegrees
            )
            .shape
            let gap = distance(from: shape, to: side.segment)
            if gap >= PoseProposer.wallGap - 1e-6 {
                return gap <= c.anchoredBackGapIdeal.upperBound + 1e-9 ? pose : nil
            }
            offset += 0.005
        }
        return nil
    }

    /// Facing a target: on rays from it (along its facing, and for a table, rug, plant or lamp along its other three
    /// sides too) at the middle and ends of the distance range; with none, at `tvViewingIdeal` screen diagonals from a
    /// TV's screen, else with the centers at the middle and ends of `conversationDistanceIdeal`; then further out in
    /// steps of `distanceStep` toward the wall the ray meets; and against that wall when it lies within the range. The
    /// rays are interleaved: each ray's first pose, then each ray's second, and so on.
    func facing(_ target: RelationTarget, focal: FocalPoint, range: LengthRange?) -> [Pose] {
        var fromAnySide = false
        if case .item = focal, let kind = target.kind { fromAnySide = Self.facedFromAnySide.contains(kind) }
        return facing(target, fromAnySide: fromAnySide, range: range)
    }

    /// `facing(_:focal:range:)` with the choice of rays made.
    func facing(_ target: RelationTarget, fromAnySide: Bool, range: LengthRange?) -> [Pose] {
        let depth = size.depth
        var rays = [target.forward]
        if fromAnySide {
            rays += [-target.forward, target.right, -target.right]
        }
        let isTV = target.kind == .tv && range == nil
        // The origin distances run from, and the distances from the origin to the item's center.
        let origin = isTV ? target.front.midpoint : target.point
        let centers: [Double]
        let accepts: (Double) -> Bool
        if let range {
            centers = [(range.min + range.max) / 2, range.min, range.max].map { $0 + depth / 2 }
            accepts = { range.contains($0 - depth / 2, slack: 1e-9) }
        } else if isTV, let box = target.box {
            let diagonal = box.width / c.tvWidthPerDiagonal
            let ideal = c.tvViewingIdeal
            centers = [(ideal.lowerBound + ideal.upperBound) / 2, ideal.lowerBound, ideal.upperBound].map {
                $0 * diagonal + depth / 2
            }
            accepts = { ideal.contains(($0 - depth / 2) / diagonal) }
        } else {
            let ideal = c.conversationDistanceIdeal
            centers = [(ideal.lowerBound + ideal.upperBound) / 2, ideal.lowerBound, ideal.upperBound]
            accepts = { ideal.contains($0) }
        }
        var byRay: [[Pose]] = []
        for ray in rays {
            var poses: [Pose] = []
            // Past the range, in steps of `distanceStep` out to the wall the ray meets, so a coffee table or a
            // fireplace's clear floor can come between.
            var further: [Double] = []
            if let wall = wallHit(from: origin, along: ray), let last = centers.max() {
                var distance = last + PoseProposer.distanceStep
                while distance + depth / 2 <= wall - PoseProposer.wallGap + 1e-9 && further.count < 8 {
                    further.append(distance)
                    distance += PoseProposer.distanceStep
                }
            }
            for distance in centers + further {
                let position = origin + ray * distance
                poses.append(
                    Pose(position: position, yawDegrees: directions.facing(from: position, toward: target.point)))
            }
            if let wall = wallHit(from: origin, along: ray) {
                let distance = wall - PoseProposer.wallGap - depth / 2
                if distance > 0, accepts(distance) {
                    let position = origin + ray * distance
                    poses.append(
                        Pose(position: position, yawDegrees: directions.facing(from: position, toward: target.point)))
                }
            }
            byRay.append(poses)
        }
        // Interleaved by distance: every ray's first pose, then every ray's second, so no one side is used up first.
        let longest = byRay.map(\.count).max() ?? 0
        return (0..<longest).flatMap { index in byRay.compactMap { index < $0.count ? $0[index] : nil } }
    }

    /// Kinds a seat may face from any side: they have no front a person looks at.
    static let facedFromAnySide: Set<FurnitureKind> = [
        .coffeeTable, .diningTable, .sideTable, .ottoman, .rug, .plant, .floorLamp, .other,
    ]

    /// How far a ray from `origin` along the unit `direction` runs before it meets a wall.
    func wallHit(from origin: Vec2, along direction: Vec2) -> Double? {
        var nearest: Double?
        for wall in room.room.walls {
            let span = wall.end - wall.start
            let denominator = direction.cross(span)
            guard abs(denominator) > 1e-12 else { continue }
            let offset = wall.start - origin
            let t = offset.cross(span) / denominator
            let u = offset.cross(direction) / denominator
            if t > 1e-9 && u >= -1e-9 && u <= 1 + 1e-9 { nearest = min(nearest ?? .infinity, t) }
        }
        return nearest
    }

    /// At a desk: at the middle and both ends of its seat line, facing the desk.
    func seatedAt(_ desk: PlacedItem) -> [Pose] {
        let chair = PlacedItem(
            id: item.id, kind: item.kind, name: item.id, size: size, position: .zero, yawDegrees: 0, placedBy: .solver)
        let line = DeskChairAtDeskRule.seatLine(of: desk, for: chair)
        let yaw = allowed(desk.yawDegrees + 180)
        return [line.midpoint, line.a, line.b].map { Pose(position: $0, yawDegrees: yaw) }
    }

    /// On the target's center line: on an item or feature, at its center, turned as it is (a quarter turn too for a
    /// floor item); before an opening or wall point, back against the wall.
    func centeredOn(_ target: RelationTarget) -> [Pose] {
        let yaw = allowed(yawDegrees(of: target.forward))
        if target.box != nil {
            var poses = [Pose(position: target.point, yawDegrees: yaw)]
            if item.mount == .floor { poses.append(Pose(position: target.point, yawDegrees: allowed(yaw + 90))) }
            return poses
        }
        return [
            Pose(position: target.point + target.forward * (PoseProposer.wallGap + size.depth / 2), yawDegrees: yaw)
        ]
    }

    /// Ahead of the target's front on its center line, facing it, at the middle and ends of the gap range (by default
    /// `coffeeTableGapIdeal` for a coffee table before a sofa; else `minimumPassageWidth` and `primaryWalkwayIdeal`'s
    /// lower bound), and against the wall ahead; then the same shifted a quarter of the front's length either way.
    func inFrontOf(_ target: RelationTarget, focal: FocalPoint, range: LengthRange?) -> [Pose] {
        let yaw = allowed(yawDegrees(of: -target.forward))
        let facingDepth = Self.extent(size, yaw: yaw, along: target.forward)
        let gaps: [Double]
        if let range {
            gaps = [(range.min + range.max) / 2, range.min, range.max]
        } else if item.kind == .coffeeTable, target.kind?.isSofa == true {
            let ideal = c.coffeeTableGapIdeal
            gaps = [(ideal.lowerBound + ideal.upperBound) / 2, ideal.lowerBound, ideal.upperBound]
        } else {
            gaps = [c.minimumPassageWidth, c.primaryWalkwayIdeal.lowerBound]
        }
        let front = target.front.midpoint
        var poses = gaps.map { Pose(position: front + target.forward * ($0 + facingDepth / 2), yawDegrees: yaw) }
        if let wall = wallHit(from: front, along: target.forward) {
            let distance = wall - PoseProposer.wallGap - facingDepth / 2
            if distance > facingDepth / 2 {
                poses.append(Pose(position: front + target.forward * distance, yawDegrees: yaw))
            }
        }
        // Then shifted a quarter of the front's length either way, still in line with it.
        let along = target.front.direction * (target.front.length / 4)
        let centered = poses
        for shift in [along, -along] where target.front.length > 1e-9 {
            poses += centered.map { Pose(position: $0.position + shift, yawDegrees: $0.yawDegrees) }
        }
        return poses
    }

    /// How far a footprint of `size` at `yaw` reaches along the unit `direction`, edge to edge.
    static func extent(_ size: ItemSize, yaw: Double, along direction: Vec2) -> Double {
        let box = OrientedBox(center: .zero, width: size.width, depth: size.depth, yawDegrees: yaw)
        return abs(box.right.dot(direction)) * size.width + abs(box.forward.dot(direction)) * size.depth
    }

    /// Beyond the target's side edge (both for `either`), turned as the target is, at the middle and ends of the gap
    /// range (with none, `wallGap` and `besideDefaultGap`), slid along the side: level with the target's center, with
    /// its back, with its front, then in steps of the item's width from the back, as long as its center projects onto
    /// the side. Before an opening or wall point, back to the wall beyond each end, then a width further along. Beside a
    /// seat, with `partitioned`, the poses whose center lies level with the front `besideFrontShare` of the side, which
    /// `beside` prefers, come first, each group in that order; beside anything else the order stands.
    func beside(_ target: RelationTarget, side: Relationship.Side, range: LengthRange?, partitioned: Bool = true)
        -> [Pose]
    {
        let signs: [Double] =
            switch side {
            case .left: [-1]
            case .right: [1]
            case .either: [1, -1]
            }
        let gaps =
            range.map { [($0.min + $0.max) / 2, $0.min, $0.max] } ?? [PoseProposer.wallGap, c.besideDefaultGap]
        let yaw = allowed(yawDegrees(of: target.forward))
        var poses: [Pose] = []
        var behind: [Pose] = []
        for sign in signs {
            for gap in gaps {
                let lateral = target.right * (sign * (target.halfWidth + gap + size.width / 2))
                if let box = target.box {
                    for offset in Self.slides(span: box.depth, item: size.depth, step: size.width) {
                        let pose = Pose(position: box.center + lateral + box.forward * offset, yawDegrees: yaw)
                        if !partitioned || target.kind?.isSeating != true
                            || RelationGeometry.Context.isBesideFront(pose.position, of: box, constants: c)
                        {
                            poses.append(pose)
                        } else {
                            behind.append(pose)
                        }
                    }
                } else {
                    for extra in [0, size.width] {
                        let position =
                            target.point + lateral + target.right * (sign * extra)
                            + target.forward * (PoseProposer.wallGap + size.depth / 2)
                        poses.append(Pose(position: position, yawDegrees: yaw))
                    }
                }
            }
        }
        return poses + behind
    }

    /// Offsets from the middle of a side `span` long for an item `item` deep sliding along it: 0, then the item's
    /// back and front level with the side's ends, then from the back end in steps of `step`, every one keeping the
    /// item's center on the side.
    static func slides(span: Double, item: Double, step: Double) -> [Double] {
        let limit = max(0, (span - item) / 2)
        var offsets = [0, -limit, limit]
        if step > 1e-9 {
            var offset = -limit + step
            while offset < limit - 1e-9 {
                offsets.append(offset)
                offset += step
            }
        }
        var unique: [Double] = []
        for offset in offsets where !unique.contains(where: { abs($0 - offset) <= 1e-9 }) { unique.append(offset) }
        return unique
    }

    /// Beside the target's back end, turned as it is, `wallGap` or `nightstandGapIdeal`'s upper bound off its side,
    /// the side no placed member of the relation takes first: back level with the target's back, then in steps of the
    /// item's width toward its front, then the middle and the far end of the back end (a bed's head share), as long as
    /// the center stays within it. The poses whose back lies within `nightstandGapIdeal`'s upper bound of the target's
    /// back line, which `flanking` prefers, come first, each group in that order (with `partitioned`, the default).
    func flanking(_ target: RelationTarget, members: [String], partitioned: Bool = true) -> [Pose] {
        let yaw = allowed(yawDegrees(of: target.forward))
        let taken = Set(
            members.compactMap { id -> Double? in
                guard id != item.id, let member = placed.first(where: { $0.id == id }) else { return nil }
                return RelationGeometry.Context.flankingSide(of: member, target, constants: c)
            })
        let signs = [1.0, -1.0].sorted { !taken.contains($0) && taken.contains($1) }
        let gaps = [PoseProposer.wallGap, max(PoseProposer.wallGap, c.nightstandGapIdeal.upperBound)]
        var poses: [Pose] = []
        var forward: [Pose] = []
        for sign in signs {
            for gap in gaps {
                let lateral = target.right * (sign * (target.halfWidth + gap + size.width / 2))
                guard let box = target.box else {
                    poses.append(
                        Pose(
                            position: target.point + lateral + target.forward * (PoseProposer.wallGap + size.depth / 2),
                            yawDegrees: yaw))
                    continue
                }
                // The far end of the back end, less a grid cell: a center on the head share's edge leaves
                // `nightstandPairing`'s ideal a millimeter past it, so no pose stands on it (the controller's
                // ruling of 2026-09-30).
                let end = box.depth * (target.kind == .bed ? c.nightstandHeadShare : 1) - c.gridCellSize
                var fromBack = [size.depth / 2]
                var step = size.depth / 2 + size.width
                while step <= end + 1e-9 {
                    fromBack.append(step)
                    step += size.width
                }
                fromBack += [end / 2, end]
                var seen: [Double] = []
                for along in fromBack where along <= end + 1e-9 && !seen.contains(where: { abs($0 - along) <= 1e-9 }) {
                    seen.append(along)
                    let pose = Pose(position: box.backEdge.midpoint + lateral + box.forward * along, yawDegrees: yaw)
                    if !partitioned || abs(along - size.depth / 2) <= c.nightstandGapIdeal.upperBound + 1e-9 {
                        poses.append(pose)
                    } else {
                        forward.append(pose)
                    }
                }
            }
        }
        return poses + forward
    }

    /// How many seats `length` holds side by side at `pitch` (a chair's width plus the gap): `length / pitch`, rounded
    /// down after the same tolerance `SizeChooser.seatingLength` uses, inside the quotient, so a side sized for `k`
    /// chairs at `k × pitch` plans `k` (in doubles, 1.4 / (0.55 + 0.15) is 1.9999999999999998).
    static func seats(along length: Double, pitch: Double) -> Int {
        Int((length / pitch + 1e-9).rounded(.down))
    }

    /// Around a table: evenly along its long sides, then its ends, fronts at its edge, facing it. The relation's items
    /// fill the long sides first, as many to a side as fit side by side, then one to each end; as many fit as a long
    /// side holds at `diningChairPitch`, the book's optimal place setting, when the two long sides seat every member at
    /// it, and else at the chair's width plus `diningChairGap` (decision 274), a choice that depends only on the
    /// table's size, the chair's width and the members' count. `SizeChooser.tableSizes` also offers a table sized for
    /// the book's pitch when its range allows, after the narrower one; this item's own seat
    /// comes first, then the others no placed member has taken, then seats that slide along each planned side (see
    /// below). Seats along each side the plan left empty come back apart, as a last resort: `propose` offers them
    /// only when no other seat is clear, since the even-spacing preference alone would rank a lone chair at an end
    /// above an uneven long side and pull chairs off the long sides one by one.
    func around(_ target: RelationTarget, members: [String]) -> (seats: [Pose], lastResort: [Pose]) {
        guard let box = target.box else {
            // A point on a wall or an opening: face it from the ray into the room.
            return (facing(target, fromAnySide: false, range: nil), [])
        }
        let sides = RelationGeometry.Context.sides(of: box)
        let longIndices = box.width >= box.depth ? [0, 2] : [1, 3]
        let endIndices = box.width >= box.depth ? [1, 3] : [0, 2]
        let longLength = max(box.width, box.depth)
        let shortLength = min(box.width, box.depth)
        // Neighboring chairs on a side keep `diningChairGap` between them. The seat pitch is the book's optimal place
        // setting when the long sides seat every member at it, else the chair's width plus that gap.
        let gap = c.diningChairGap
        let count = members.count
        let tight = size.width + gap
        let roomy = max(tight, c.diningChairPitch)
        let seatsAtRoomy = 2 * max(1, Self.seats(along: longLength, pitch: roomy))
        let others = placed.filter { members.contains($0.id) && $0.id != item.id }
        func chairPose(_ side: (index: Int, edge: Segment, normal: Vec2), at along: Double) -> Pose {
            let point = side.edge.a + side.edge.direction * along + side.normal * (size.depth / 2)
            return Pose(position: point, yawDegrees: allowed(yawDegrees(of: -side.normal)))
        }
        /// The even plan at `seat`'s pitch: its seats, the seats that slide along its sides, and the seats along the
        /// sides it leaves empty.
        func plan(_ seat: Double) -> (seats: [Pose], slid: [Pose], unplanned: [Pose]) {
            let perLong = max(1, Self.seats(along: longLength, pitch: seat))
            let perEnd = max(0, Self.seats(along: shortLength, pitch: seat))
            let onLong = min(count, 2 * perLong)
            var bySide: [Int: Int] = [longIndices[0]: (onLong + 1) / 2, longIndices[1]: onLong / 2]
            let rest = count - onLong
            bySide[endIndices[0]] = min(perEnd, (rest + 1) / 2)
            bySide[endIndices[1]] = min(perEnd, rest / 2)
            var seats: [Pose] = []
            var slid: [Pose] = []
            var unplanned: [Pose] = []
            for index in longIndices + endIndices {
                let side = sides[index]
                let n = bySide[index] ?? 0
                let length = side.edge.length
                guard n > 0 else {
                    // A side the even plan gave no seat (a table's ends when every chair fits on its long sides) still
                    // seats a chair the planned sides cannot: its middle, then its ends, then in steps of a seat's
                    // pitch.
                    var alongs = [length / 2]
                    if length >= size.width {
                        alongs += [size.width / 2, length - size.width / 2]
                        var along = size.width / 2 + seat
                        while along < length - size.width / 2 - 1e-9 {
                            alongs.append(along)
                            along += seat
                        }
                    }
                    unplanned += alongs.map { chairPose(side, at: $0) }
                    continue
                }
                let even = (0..<n).map { length * (Double($0) + 0.5) / Double(n) }
                seats += even.map { chairPose(side, at: $0) }
                // When an even seat is blocked (a column under the table's edge, a wall), seats that slide along the
                // same side: the even spacing again for the seats still free on it, then each end, then a seat's width
                // either way from each even position, at the seat pitch; every one keeps its center on the side.
                let taken = others.filter { RelationGeometry.Context.aroundSide(of: $0.position, box)?.index == index }
                    .count
                let free = max(1, n - taken)
                var alongs = (0..<free).map { length * (Double($0) + 0.5) / Double(free) }
                if length >= size.width { alongs += [size.width / 2, length - size.width / 2] }
                alongs += even.flatMap { [$0 - seat, $0 + seat] }
                slid += alongs.filter { $0 >= -1e-9 && $0 <= length + 1e-9 }.map { chairPose(side, at: $0) }
            }
            return (seats, slid, unplanned)
        }
        let (seats, slid, planned) = plan(seatsAtRoomy >= count ? roomy : tight)
        var unplanned = planned
        if seatsAtRoomy >= count && roomy > tight + 1e-9 {
            // The narrower pitch's seats come back as a last resort, so a chair whose seats at the book's pitch are
            // all blocked (a column, a wall, a door's approach) still finds one, as it did before decision 274. Not
            // sooner: the middle of a long side, an even seat for a lone chair, would take the room of two at the
            // book's pitch.
            let fallback = plan(tight)
            unplanned += fallback.seats + fallback.slid + fallback.unplanned
        }
        // A pose is free when no other member stands on it, and none on the same side stands closer than the gap.
        func isFree(_ pose: Pose) -> Bool {
            let side = RelationGeometry.Context.aroundSide(of: pose.position, box)
            return others.allSatisfy { other in
                guard other.position.distance(to: pose.position) > 0.05 else { return false }
                guard let side, let otherSide = RelationGeometry.Context.aroundSide(of: other.position, box),
                    otherSide.index == side.index
                else { return true }
                let apart = abs((other.position - pose.position).dot(sides[side.index].edge.direction))
                return apart >= (size.width + other.size.width) / 2 + gap - 1e-9
            }
        }
        let free = seats.filter(isFree)
        let sliding = slid.filter(isFree)
        let lastResort = unplanned.filter(isFree)
        guard let index = members.firstIndex(of: item.id), index < seats.count else {
            return (free + sliding, lastResort)
        }
        let own = seats[index]
        return ((free.contains(own) ? [own] : []) + free.filter { $0 != own } + sliding, lastResort)
    }

    /// A rug under the items it serves, by every `onRug` relation naming it: centered on the rectangle
    /// `SizeChooser.rugFrame` gives them, turned as the first of them is (a quarter more when the rug's size is the
    /// other way round), then the other way.
    func onRug() -> [Pose] {
        let members = SizeChooser.rugMembers(of: item.id, in: relationships, placed: placed)
        guard let frame = SizeChooser.rugFrame(for: item, serving: members, constants: c) else { return [] }
        let turned =
            abs(size.width - frame.across) > abs(size.depth - frame.across)
            && abs(size.depth - frame.along) > abs(size.width - frame.along)
        let yaw = allowed(frame.yawDegrees + (turned ? 90 : 0))
        return [
            Pose(position: frame.center, yawDegrees: yaw), Pose(position: frame.center, yawDegrees: allowed(yaw + 90)),
        ]
    }

    /// Near a target: beyond each of its sides (for an opening or wall point, along the wall beyond each end, back to
    /// the wall), `wallGap` off it and at `maxDistance`.
    func near(_ target: RelationTarget, maxDistance: Double) -> [Pose] {
        let gaps = [PoseProposer.wallGap, max(PoseProposer.wallGap, maxDistance)]
        let yaw = allowed(yawDegrees(of: target.forward))
        var poses: [Pose] = []
        for gap in gaps {
            if let box = target.box {
                for (direction, reach) in [
                    (box.right, box.width / 2 + gap + size.width / 2),
                    (-box.right, box.width / 2 + gap + size.width / 2),
                    (box.forward, box.depth / 2 + gap + size.depth / 2),
                    (-box.forward, box.depth / 2 + gap + size.depth / 2),
                ] {
                    poses.append(Pose(position: box.center + direction * reach, yawDegrees: yaw))
                }
            } else {
                for sign in [1.0, -1.0] {
                    let position =
                        target.point + target.right * (sign * (target.halfWidth + gap + size.width / 2))
                        + target.forward * (PoseProposer.wallGap + size.depth / 2)
                    poses.append(Pose(position: position, yawDegrees: yaw))
                }
            }
        }
        return poses
    }

    /// For an item whose relations propose too little: against each free wall run (centered and at its ends), then a
    /// seeded sample of free floor on the allowed yaws facing its zone. A surface item other than a ceiling light is
    /// instead set on the middle of each placed piece with a top to hold it, those of its own zone first. A ceiling
    /// light goes over the middle of its zone's placed floor items, then the middle of the room, then the floor
    /// sample, squared to the room's main direction.
    func fallback(generator: inout SeededGenerator) -> [Pose] {
        if item.kind == .ceilingLight {
            let yaw = allowed(90 - directions.mainDirection)
            let members = placed.filter { $0.zoneID == item.zoneID && $0.occupiesFloor }.map(\.position)
            var centers: [Vec2] = []
            if !members.isEmpty { centers.append(members.reduce(.zero, +) * (1 / Double(members.count))) }
            centers.append(room.outline.centroid)
            return centers.map { Pose(position: $0, yawDegrees: yaw) }
                + freeFloor(generator: &generator).map { Pose(position: $0.position, yawDegrees: yaw) }
        }
        if item.mount == .surface {
            let supports = placed.filter { $0.mount == .floor && Self.holdsThings.contains($0.kind) }
            let ordered = supports.filter { $0.zoneID == item.zoneID } + supports.filter { $0.zoneID != item.zoneID }
            return ordered.map { Pose(position: $0.position, yawDegrees: allowed($0.yawDegrees)) }
        }
        return againstWall(nil) + freeFloor(generator: &generator)
    }

    /// Kinds with a top a lamp or a TV can stand on.
    static let holdsThings: Set<FurnitureKind> = [
        .sideTable, .nightstand, .dresser, .desk, .consoleTable, .sideboard, .tvStand, .coffeeTable, .diningTable,
    ]

    /// A seeded sample of floor points, facing the zone.
    func freeFloor(generator: inout SeededGenerator) -> [Pose] {
        let reach = max(size.width, size.depth) / 2
        let points = samplePoints(generator: &generator).filter { point in
            room.outline.contains(point) && room.outline.distanceToBoundary(from: point) >= reach - 1e-9
        }
        return posesFacingZone(at: points)
    }
}
