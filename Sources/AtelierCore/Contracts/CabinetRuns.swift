import Foundation

/// Cabinets that stand together: one run of a kitchen's counter, with the wall cabinets over it (decision 1363).
/// Computed from a room's fixed features and never stored.
public struct CabinetRun: Sendable, Equatable, Identifiable {
    /// `run:` and the first member's ID.
    public var id: String
    /// The features' IDs, in order along the walls, then along those on no wall.
    public var memberIDs: [String]
    /// How long the run is, in meters, an overlap counted once: how much of each wall its members standing on the floor
    /// cover, and for those on no wall, how far they reach along the first one's width. A run with none on the floor
    /// is measured by its hung members.
    public var length: Double
    /// The walls the members' backs lie on, in room order.
    public var wallIDs: [String]

    public init(id: String, memberIDs: [String], length: Double, wallIDs: [String]) {
        self.id = id
        self.memberIDs = memberIDs
        self.length = length
        self.wallIDs = wallIDs
    }
}

/// Finds a room's cabinet runs. The result does not depend on the order of the features.
public enum CabinetRuns {
    /// Footprints this close stand together, in meters (interpretation).
    public static let joinTolerance = 0.02
    /// A back this close to a wall lies on it, in meters (interpretation).
    public static let wallTolerance = 0.10
    /// A back turned at most this far from a wall is parallel to it, in degrees (interpretation).
    public static let wallAngleTolerance = 5.0
    /// The floor-standing kinds that chain. Appliances join here.
    public static let chainingKinds: Set<FixedFeature.Kind> = [.baseCabinet, .tallCabinet, .shelving]

    /// Far below any real measurement, so a length exactly at a tolerance is within it.
    private static let roundingSlack = 1e-9

    /// The runs of the room's cabinetry, sorted by ID. A closet (`Room.closets`) plays no part.
    public static func find(in room: Room) -> [CabinetRun] {
        find(among: room.fixedFeatures, walls: room.walls)
    }

    /// The runs among features not yet in a room, such as an import's proposals, sorted by ID. Each feature's `id` must
    /// be unique.
    public static func find(among features: [FixedFeature], walls: [Wall]) -> [CabinetRun] {
        let members =
            features
            .filter { $0.kind.isCabinetry || chainingKinds.contains($0.kind) }
            .sorted { $0.id < $1.id }
            .map { Member($0, walls: walls) }
        let islands = members.filter { $0.role == .island }.map { [$0] }
        var floorRuns = chained(members.filter { $0.role == .floor })
            .map(ordered)
            .sorted { $0[0].id < $1[0].id }

        // Each is placed against the floor members alone, so none carries a run on to another.
        let floorShapes = floorRuns.map { $0.map(\.shape) }
        var overNothing: [Member] = []
        for member in members where member.role == .hung {
            var best: (run: Int, area: Double)?
            for (run, shapes) in floorShapes.enumerated() {
                let area = shapes.reduce(0) { $0 + overlapArea(member.shape, $1) }
                if area > (best?.area ?? 0) + roundingSlack { best = (run, area) }
            }
            if let best { floorRuns[best.run].append(member) } else { overNothing.append(member) }
        }
        return (islands + floorRuns + chained(overNothing))
            .map { run(of: $0, walls: walls) }
            .sorted { $0.id < $1.id }
    }

    /// The run a feature is in, or `nil` when it is in none.
    public static func run(of featureID: String, in room: Room) -> CabinetRun? {
        find(in: room).first { $0.memberIDs.contains(featureID) }
    }

    /// The wall `box`'s back lies on, as the runs read it; `nil` for a box on no wall (decision 1730).
    public static func wall(behind box: OrientedBox, in walls: [Wall]) -> Wall? {
        place(of: box, walls: walls).map { walls[$0.wall] }
    }

    private enum Role {
        case floor
        case hung
        case island

        /// By kind, not by `FixedFeature.hangs` alone: a wall cabinet is never part of the row on the floor, even one
        /// said to block it, and a cabinet of another kind always is, even one raised off it.
        init(_ feature: FixedFeature) {
            switch feature.kind {
            case .island: self = .island
            case .wallCabinet: self = .hung
            case .shelving where feature.hangs: self = .hung
            default: self = .floor
            }
        }
    }

    private struct Member {
        /// Where a member's back lies: the wall's index, and the stretch of the wall it covers, from the wall's start.
        struct Place {
            var wall: Int
            var stretch: ClosedRange<Double>
        }

        var id: String
        var role: Role
        /// The direction of its width.
        var right: Vec2
        var shape: ConvexShape
        var place: Place?

        init(_ feature: FixedFeature, walls: [Wall]) {
            id = feature.id
            role = Role(feature)
            right = feature.footprint.right
            shape = feature.footprint.shape
            place = CabinetRuns.place(of: feature.footprint, walls: walls)
        }

        /// The stretch of a line along `axis` through the room's origin that it covers.
        func stretch(along axis: Vec2) -> ClosedRange<Double> {
            let along = shape.vertices.map { $0.dot(axis) }
            return (along.min() ?? 0)...(along.max() ?? 0)
        }

        /// By wall, then by where each starts along it, to the millimeter; then what stands on the floor, then by ID.
        /// A member on no wall comes last, by where it starts along `axis`.
        func sortKey(axis: Vec2) -> (Int, Double, Int, String) {
            let start = place?.stretch.lowerBound ?? stretch(along: axis).lowerBound
            return (place?.wall ?? .max, (start * 1000).rounded(), role == .hung ? 1 : 0, id)
        }
    }

    /// The members in run order.
    private static func ordered(_ members: [Member]) -> [Member] {
        let axis = freeAxis(of: members)
        return members.sorted { $0.sortKey(axis: axis) < $1.sortKey(axis: axis) }
    }

    /// The members a run is measured by: those standing on the floor, else all of them.
    private static func measured(_ members: [Member]) -> [Member] {
        let standing = members.filter { $0.role != .hung }
        return standing.isEmpty ? members : standing
    }

    /// The width axis the members on no wall are ordered and measured along: that of the first by ID of those the run
    /// is measured by, else of the rest.
    private static func freeAxis(of members: [Member]) -> Vec2 {
        let free = { (members: [Member]) in members.filter { $0.place == nil }.min { $0.id < $1.id } }
        return (free(measured(members)) ?? free(members))?.right ?? Vec2(x: 1, z: 0)
    }

    /// The nearest wall the box's back is parallel to and close to, the earlier of two as near.
    private static func place(of box: OrientedBox, walls: [Wall]) -> Member.Place? {
        let back = box.backEdge.midpoint
        let mostSine = sin(wallAngleTolerance * .pi / 180) + roundingSlack
        var best: (wall: Int, distance: Double)?
        for (index, wall) in walls.enumerated() {
            let direction = wall.segment.direction
            guard direction != .zero, abs(box.right.cross(direction)) <= mostSine else { continue }
            let distance = wall.segment.distance(to: back)
            guard distance <= wallTolerance + roundingSlack else { continue }
            if let best, distance >= best.distance - roundingSlack { continue }
            best = (index, distance)
        }
        guard let best else { return nil }
        let wall = walls[best.wall]
        let along = box.corners.map { ($0 - wall.start).dot(wall.segment.direction) }
        guard let start = along.min(), let end = along.max() else { return nil }
        return Member.Place(wall: best.wall, stretch: start...end)
    }

    /// The members in groups, each member within `joinTolerance` of another of its group (union-find).
    private static func chained(_ members: [Member]) -> [[Member]] {
        var parents = Array(members.indices)
        func root(_ index: Int) -> Int {
            var index = index
            while parents[index] != index { index = parents[index] }
            return index
        }
        for a in members.indices {
            for b in members.indices.dropFirst(a + 1)
            where members[a].shape.distance(to: members[b].shape) <= joinTolerance + roundingSlack {
                let (first, second) = (root(a), root(b))
                parents[max(first, second)] = min(first, second)
            }
        }
        return Dictionary(grouping: members.indices, by: root).values.map { $0.map { members[$0] } }
    }

    private static func overlapArea(_ a: ConvexShape, _ b: ConvexShape) -> Double {
        guard a.overlaps(b) else { return 0 }
        return Polygon(vertices: a.vertices).clipped(to: b).area
    }

    private static func run(of members: [Member], walls: [Wall]) -> CabinetRun {
        let ordered = ordered(members)
        let measured = measured(ordered)
        let stretches = Dictionary(grouping: measured.compactMap(\.place), by: \.wall)
        let onWalls = stretches.keys.sorted().reduce(0) { $0 + unionLength(stretches[$1, default: []].map(\.stretch)) }
        let axis = freeAxis(of: members)
        let free = unionLength(measured.filter { $0.place == nil }.map { $0.stretch(along: axis) })
        return CabinetRun(
            id: "run:" + ordered[0].id, memberIDs: ordered.map(\.id), length: onWalls + free,
            wallIDs: Set(ordered.compactMap(\.place?.wall)).sorted().map { walls[$0].id })
    }

    private static func unionLength(_ stretches: [ClosedRange<Double>]) -> Double {
        var length = 0.0
        var reached = -Double.infinity
        for stretch in stretches.sorted(by: { ($0.lowerBound, $0.upperBound) < ($1.lowerBound, $1.upperBound) })
        where stretch.upperBound > reached {
            length += stretch.upperBound - max(stretch.lowerBound, reached)
            reached = stretch.upperBound
        }
        return length
    }
}
