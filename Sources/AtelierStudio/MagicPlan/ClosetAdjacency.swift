import AtelierCore
import Foundation

/// Which of MagicPlan's rooms are closets (decision 1321).
public enum MagicPlanClosetTypes {
    /// MagicPlan's room types that are closets, matched exactly. Only `Closet` is known.
    public static let types: Set<String> = ["Closet"]

    /// The type is in `types`, or the label contains "closet" in any case.
    public static func isCloset(type: String, label: String?) -> Bool {
        types.contains(type) || label?.range(of: "closet", options: .caseInsensitive) != nil
    }
}

/// A found room as a closet of the room it adjoins (decision 1321): a proposal, which importing attaches to nothing.
public struct ClosetProposal: Codable, Sendable, Equatable {
    /// The adjoining room's index in the import's rooms.
    public var foundIndex: Int
    /// In the parent's frame, tied to the parent's openings; its ID, "closet", is replaced when it is attached.
    public var closet: Closet
    /// Whether MagicPlan says the adjoining room is a closet (`MagicPlanClosetTypes`).
    public var recognized: Bool
    /// The closet's ceiling is its floor's or the default, to measure.
    public var ceilingUnconfirmed: Bool
    /// The measured thickness of the wall between them, in meters.
    public var gap: Double

    public init(foundIndex: Int, closet: Closet, recognized: Bool, ceilingUnconfirmed: Bool, gap: Double) {
        self.foundIndex = foundIndex
        self.closet = closet
        self.recognized = recognized
        self.ceilingUnconfirmed = ceilingUnconfirmed
        self.gap = gap
    }
}

/// Finds which room of a floor lies behind another's door, and places it there as a closet (decision 1321). Both rooms
/// are in their floor's frame, so placing is a subtraction: nothing is fitted or snapped.
public enum ClosetAdjacency {
    /// Meters: how far behind an opening's wall the other room may start when no plan gives its wall widths
    /// (interpretation).
    public static let fallbackReach = 0.30

    /// `other` as a closet of `parent`, both validated with a `worldFromRoom` translation in one floor's frame: its
    /// outline moved into the parent's frame, tied to every door, closet door or floor-level passage of the parent
    /// whose center, moved straight out through its wall, reaches an edge of `other` parallel within
    /// `MagicPlanImporter.parallelTolerance` and within `reach`. `nil` with a reason when no opening connects them,
    /// either lacks a translation, the parent with the closet added would not validate, or the closet is lower than a
    /// door into it (`Room.closetCeilingIssue(_:)`, decision 1430).
    ///
    /// The closet's ID is "closet" until it is attached, its name `other`'s and its origin `.detected`. `gap` is the
    /// widest distance from a tied opening's wall to the closet, 0 without a closet.
    public static func closet(of other: Room, behind parent: Room, reach: Double)
        -> (closet: Closet?, gap: Double, reason: String?)
    {
        closet(of: other, behind: parent, reach: reach, checksCeiling: true)
    }

    /// The same, asking whether the closet is lower than its doors only when `checksCeiling`.
    static func closet(of other: Room, behind parent: Room, reach: Double, checksCeiling: Bool)
        -> (closet: Closet?, gap: Double, reason: String?)
    {
        switch find(other, behind: parent, reach: reach, checksCeiling: checksCeiling) {
        case .closet(let closet, let gap): (closet, gap, nil)
        case .noOpening: (nil, 0, "No door or passage of \(parent.name) opens into \(other.name).")
        case .refused(let reason, _): (nil, 0, reason)
        }
    }

    enum Finding {
        case closet(Closet, gap: Double)
        case noOpening
        /// Why it cannot be a closet, and whether the search also found that no door leads to it.
        case refused(String, foundNoDoor: Bool)
    }

    static func find(_ other: Room, behind parent: Room, reach: Double, checksCeiling: Bool = true) -> Finding {
        guard let otherOrigin = translation(of: other), let parentOrigin = translation(of: parent) else {
            return .refused(
                "\(other.name) and \(parent.name) do not both record where they stand on their floor, so their "
                    + "positions cannot be compared.", foundNoDoor: false)
        }
        let outline = other.outline.map { MagicPlanImporter.round($0 + otherOrigin - parentOrigin) }
        guard isUsable(outline), isUsable(parent.outline) else {
            return .refused("The outline of \(other.name) or \(parent.name) cannot be used.", foundNoDoor: false)
        }
        let edges = Polygon(vertices: outline).edges
        var openingIDs: [String] = []
        var gap = 0.0
        for opening in parent.openings where opening.isDoor || opening.kind == .passage && opening.isWalkable() {
            guard let distance = distance(from: opening, of: parent, to: edges, reach: reach) else { continue }
            openingIDs.append(opening.id)
            gap = max(gap, distance)
        }
        let closet = Closet(
            id: "closet", name: other.name, outline: outline, ceilingHeight: other.ceilingHeight,
            openingIDs: openingIDs, origin: .detected, sourceUID: other.sourceUID)
        var issues: [ValidationIssue]
        do {
            let added = try parent.applying(.addCloset(closet, door: nil)).normalized()
            issues = added.issues.filter { $0.path.hasPrefix("/closets") }
            if checksCeiling, let id = added.room.closets?.last?.id, let issue = added.room.closetCeilingIssue(id) {
                issues.append(issue)
            }
        } catch {
            return .refused(
                "\(other.name) cannot be a closet of \(parent.name): \(error.description)",
                foundNoDoor: openingIDs.isEmpty)
        }
        // An overlap explains a door that finds no edge, so it is looked for first.
        let outlineIssue = issues.first { $0.path.hasSuffix("/outline") }
        guard outlineIssue != nil || !openingIDs.isEmpty else { return .noOpening }
        // Why it does not fit, and its ceiling when that is wrong too (decision 1473).
        let ceilingIssue = issues.first { $0.path.hasSuffix("/ceilingHeight") }
        let placeIssue = issues.first { !$0.path.hasSuffix("/ceilingHeight") }
        let reasons = [
            outlineIssue.map { "its outline \($0.problem)" } ?? placeIssue.map { "it \($0.problem)" },
            ceilingIssue.map { "its ceiling height \($0.problem)" },
        ].compactMap(\.self)
        if !reasons.isEmpty {
            return .refused(
                "\(other.name) cannot be a closet of \(parent.name): \(reasons.joined(separator: "; and ")).",
                foundNoDoor: openingIDs.isEmpty)
        }
        return .closet(closet, gap: (gap * 10_000).rounded() / 10_000)
    }

    /// Fills `adjoining` for the rooms in `range`, one floor's, and notes on each closet found what the owner should
    /// know: that no room's door opens into it, why a room cannot take it, and which of its openings no room it is
    /// proposed under holds. A room whose problems are elsewhere, such as a window above its ceiling, still takes part.
    static func connect(_ rooms: inout [MagicPlanImport.Found], in range: Range<Int>, reach: Double) {
        let boxes = range.map { floorBox(of: rooms[$0].extracted.room) }
        for child in range {
            let found = rooms[child]
            let other = found.extracted.room
            guard let childBox = boxes[child - range.lowerBound] else { continue }
            var ties: [Tie] = []
            var refusals: [(reason: String, foundNoDoor: Bool)] = []
            for parent in range where parent != child {
                guard let parentBox = boxes[parent - range.lowerBound], parentBox.meets(childBox, within: reach) else {
                    continue
                }
                let room = rooms[parent].extracted.room
                switch find(other, behind: room, reach: reach) {
                case .closet(var closet, let gap):
                    // The owner's word for it; a room MagicPlan names by its type alone has none.
                    closet.name = found.sourceLabel
                    rooms[parent].adjoining.append(
                        ClosetProposal(
                            foundIndex: child, closet: closet, recognized: found.isCloset,
                            ceilingUnconfirmed: found.ceilingUnconfirmed, gap: gap))
                    ties += closet.openingIDs.compactMap { room.opening($0) }.compactMap { Tie($0, in: room) }
                case .noOpening:
                    break
                case .refused(let reason, let foundNoDoor):
                    refusals.append((reason, foundNoDoor))
                }
            }
            guard found.isCloset else { continue }
            var entries: [ExtractionLog.Entry] = []
            if !ties.isEmpty {
                entries += refusals.map { .info("closet", $0.reason) }
                let left = other.openings.filter { opening in
                    guard opening.kind != .window, let own = Tie(opening, in: other) else { return true }
                    return !ties.contains { $0.isSameDoorway(as: own, reach: reach) }
                }
                if !left.isEmpty {
                    entries.append(
                        .info(
                            "closet",
                            "A closet keeps only the doors of the room it belongs to, so attaching this one leaves out "
                                + "\(left.map(\.id).joined(separator: ", "))."))
                }
            } else {
                // Each reason, then what to do about it, once.
                entries += refusals.map { .warning("closet", $0.reason) }
                let foundNoDoor = refusals.allSatisfy(\.foundNoDoor)
                entries.append(
                    .warning("closet", foundNoDoor ? ClosetText.unconnectedNote : ClosetText.unattachedAdvice))
            }
            rooms[child].extracted.log.entries += entries
        }
    }

    // MARK: - Geometry

    /// How far behind `opening`'s wall the nearest edge of `edges` it faces is, straight out from the opening's center;
    /// `nil` when none is parallel to the wall and within `reach`. An edge up to `containmentTolerance` in front of the
    /// wall counts as on it, as `Room.validated()` allows a closet's to be. Only the center must meet the edge, so every
    /// opening `Room.facingEdge` accepts, whose ends may reach past the edge's corners by the same tolerance, is found.
    private static func distance(from opening: Opening, of room: Room, to edges: [Segment], reach: Double) -> Double? {
        guard let span = opening.segment(in: room), let inward = opening.inwardNormal(in: room) else { return nil }
        let outward = inward * -1
        let parallel = sin(MagicPlanImporter.parallelTolerance * .pi / 180)
        let distances = edges.compactMap { edge -> Double? in
            guard edge.length > 1e-9, abs(edge.direction.cross(span.direction)) <= parallel else { return nil }
            let run = edge.b - edge.a
            let denominator = outward.cross(run)
            guard abs(denominator) > 1e-12 else { return nil }
            let offset = edge.a - span.midpoint
            let distance = offset.cross(run) / denominator
            let along = offset.cross(outward) / denominator
            guard along >= 0, along <= 1, distance >= -RuleConstants.standard.containmentTolerance,
                distance <= reach + 1e-9
            else { return nil }
            return max(distance, 0)
        }
        return distances.min()
    }

    /// Where the room's origin is in its floor's frame, when `worldFromRoom` is a translation along the floor.
    static func translation(of room: Room) -> Vec2? {
        guard let transform = room.provenance.worldFromRoom, transform.count == 16 else { return nil }
        let identity: [Double] = [1, 0, 0, 0, 0, 1, 0, 0, 0, 0, 1, 0]
        guard zip(transform, identity).allSatisfy({ abs($0 - $1) <= 1e-9 }) else { return nil }
        let origin = Vec2(x: transform[12], z: transform[14])
        return origin.isFinite ? origin : nil
    }

    /// What takes a point of `room` to the same point of `other`, on the same floor; `nil` when either room does not say
    /// where it stands.
    static func shift(from room: Room, to other: Room) -> Vec2? {
        guard let from = translation(of: room), let to = translation(of: other) else { return nil }
        return from - to
    }

    private static func isUsable(_ outline: [Vec2]) -> Bool {
        outline.allSatisfy(\.isFinite) && Polygon(vertices: outline).isSimple
    }

    /// A room's extent in its floor's frame.
    private struct FloorBox {
        var low: Vec2
        var high: Vec2

        func meets(_ other: FloorBox, within reach: Double) -> Bool {
            let slack = reach + 1e-6
            return low.x <= other.high.x + slack && other.low.x <= high.x + slack
                && low.z <= other.high.z + slack && other.low.z <= high.z + slack
        }
    }

    private static func floorBox(of room: Room) -> FloorBox? {
        guard let origin = translation(of: room), !room.outline.isEmpty, room.outline.allSatisfy(\.isFinite) else {
            return nil
        }
        let points = room.outline.map { $0 + origin }
        return FloorBox(
            low: Vec2(x: points.map(\.x).min() ?? 0, z: points.map(\.z).min() ?? 0),
            high: Vec2(x: points.map(\.x).max() ?? 0, z: points.map(\.z).max() ?? 0))
    }

    /// An opening's span in its floor's frame, to tell whether two rooms' openings are one doorway.
    private struct Tie {
        var span: Segment

        init?(_ opening: Opening, in room: Room) {
            guard let span = opening.segment(in: room), let origin = ClosetAdjacency.translation(of: room) else {
                return nil
            }
            self.span = Segment(a: span.a + origin, b: span.b + origin)
        }

        /// Whether `other`'s center is within half the narrower width of this one's along the wall and within `reach`
        /// through it: two rooms' listings of one door may differ by a few centimeters.
        func isSameDoorway(as other: Tie, reach: Double) -> Bool {
            let offset = other.span.midpoint - span.midpoint
            return abs(offset.dot(span.direction)) <= min(span.length, other.span.length) / 2
                && abs(offset.cross(span.direction)) <= reach + 1e-9
        }
    }
}
