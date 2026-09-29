import Foundation

/// A door, window or opening as a capture saw it.
///
/// Extractors fill it in the capture's world frame (`center.y` is world height). `CaptureAssembly` converts it to room
/// coordinates, with `center.y` in meters above the floor, before `OpeningProjector.project(_:onto:wallSourceIDs:)`,
/// which expects the same frame as the walls it is given.
public struct OpeningObservation: Sendable {
    public var kind: Opening.Kind
    public var center: Point3
    public var width: Double
    public var height: Double
    /// The horizontal normal of the opening's plane, either way round, or `.zero` when unknown.
    public var normal: Vec2
    public var sourceID: String
    /// The source ID of the wall the capture says the opening belongs to, when it says.
    public var parentWallSourceID: String?

    public init(
        kind: Opening.Kind,
        center: Point3,
        width: Double,
        height: Double,
        normal: Vec2,
        sourceID: String,
        parentWallSourceID: String? = nil
    ) {
        self.kind = kind
        self.center = center
        self.width = width
        self.height = height
        self.normal = normal
        self.sourceID = sourceID
        self.parentWallSourceID = parentWallSourceID
    }
}

/// Snaps observed openings onto a room's walls.
public enum OpeningProjector {
    /// The farthest an opening's center may lie from its wall's plane before it is discarded.
    public static let maximumDistance = 0.30
    /// The largest angle between an opening's plane and a wall's for the opening to snap onto that wall.
    public static let maximumAngleDegrees = 20.0
    /// A door, passage or closet door whose bottom is within this of the floor starts at the floor.
    public static let floorSnap = 0.05
    /// A door plane with a vertical edge within this of a wall's line can be the leaf of an open door hinged there.
    public static let openLeafHingeDistance = 0.15
    /// The angles, in degrees between the wall's direction and the leaf's from its hinge, at which a door plane hinged
    /// on a wall is read as an open leaf. Closer to the wall's line it is a closed door.
    public static let openLeafAngles = 15.0...165.0
    /// A leaf within this many degrees of square to its wall projects onto neither side of its hinge clearly, so which
    /// side the doorway lies on is a guess: toward the farther end of the wall.
    public static let openLeafSquareDegrees = 5.0
    /// Openings of one kind on one wall whose spans along it overlap or lie closer than this are fragments of one
    /// opening, and merge into one spanning both.
    public static let fragmentMergeGap = 0.10
    /// Appended to the warning for a door plane that is discarded.
    static let doorAdvice = "close the door and capture again, or add it by hand"

    /// The openings on `walls` (room coordinates, in outline order), with IDs numbered per kind in wall order.
    ///
    /// An opening goes onto the wall its parent names, through `wallSourceIDs[i]` (the source IDs wall `i` was built
    /// from), when there is one; otherwise onto the nearest wall whose plane is parallel to it within 20° and whose
    /// span it overlaps. One more than 0.30 m from that wall (its parent or the nearest) is discarded. One that
    /// overhangs its wall's end is clipped. Every snap, clip and discard is logged.
    ///
    /// A partly seen window arrives as fragments. Openings of the same kind on the same wall whose spans along it
    /// overlap, or lie closer than `fragmentMergeGap`, merge into one spanning their union along the wall and
    /// vertically, with a warning naming both and the merged size. Then, of two openings of different kinds that
    /// overlap, a door (or closet door) is kept over a window, and otherwise the larger by area is kept; the other is
    /// discarded with a warning. Openings are resolved in wall and offset order, so the result does not depend on the
    /// order the capture listed its planes in.
    ///
    /// A door plane can be the leaf of an open door. One with a vertical edge within `openLeafHingeDistance` of a
    /// wall's line, standing within `openLeafAngles` of that wall, is read as a leaf when it faces no wall within
    /// 0.30 m, or when the wall it faces is the one it hinges on: the door goes on that wall at that edge, as wide as
    /// the leaf, running from the edge along the side of the wall the leaf's projection falls on (or the other side,
    /// when only that one fits on the wall). The door gets no `swing`: a door-classified surface at an angle to a wall
    /// is weak evidence (a pocket or sliding door, or something that is not a door, can look the same), so the
    /// warning gives the hinge and direction only as a suggestion for a hinged door standing open, asks for the
    /// door's style, hinge and direction to be set by hand, and says to check the offset and width with the tape. A door plane snapped onto a wall as a closed door that could
    /// also be read as a leaf hinged on another wall, as a door open about square near a corner can, keeps its place
    /// with a warning that names the other reading.
    public static func project(
        _ observations: [OpeningObservation],
        onto walls: [Wall],
        wallSourceIDs: [[String]] = []
    ) -> (openings: [Opening], log: [ExtractionLog.Entry]) {
        var log: [ExtractionLog.Entry] = []
        var placed: [(wallIndex: Int, opening: Opening, sourceID: String)] = []
        let cosineLimit = cos(maximumAngleDegrees * .pi / 180)

        for observation in observations {
            let subject = observation.sourceID
            let point = Vec2(x: observation.center.x, z: observation.center.z)
            guard point.isFinite, observation.width > 0, observation.height > 0 else {
                log.append(.warning(subject, "\(observation.kind.rawValue) has no usable size or position; discarded"))
                continue
            }

            let isDoor = observation.kind == .door || observation.kind == .closetDoor
            let discardAdvice = isDoor ? "; \(doorAdvice)" : ""
            var wallIndex: Int?
            var byParent = false
            var distance = Double.infinity
            if let parent = observation.parentWallSourceID,
                let index = wallSourceIDs.firstIndex(where: { $0.contains(parent) }), index < walls.count
            {
                // The parent decides which wall; the distance rule still applies, measured from that wall's final
                // line (after merging and squaring).
                byParent = true
                distance = lineDistance(point, walls[index])
                guard distance <= maximumDistance else {
                    log.append(
                        .warning(
                            subject,
                            "\(observation.kind.rawValue) lies \(meters(distance)) from its parent wall "
                                + "\(walls[index].id), more than \(meters(maximumDistance)); discarded", value: distance
                        ))
                    continue
                }
                wallIndex = index
            } else {
                for (index, wall) in walls.enumerated() {
                    let direction = wall.segment.direction
                    if observation.normal != .zero,
                        abs(observation.normal.normalized.dot(wall.inwardNormal)) < cosineLimit
                    {
                        continue
                    }
                    let along = (point - wall.start).dot(direction)
                    guard along >= -observation.width / 2, along <= wall.length + observation.width / 2 else {
                        continue
                    }
                    let lateral = lineDistance(point, wall)
                    if lateral < distance {
                        distance = lateral
                        wallIndex = index
                    }
                }
                // A door plane that faces no wall near enough may be an open leaf; so may one that faces the wall it
                // hinges on, opened less than the snapping angle.
                // When it reads as a leaf on the wall it faces, a reading on another wall whose line its hinge edge
                // lies nearer to wins: a leaf hinged near a corner can face the neighboring wall within the snapping
                // angle.
                let facing = wallIndex.flatMap { distance <= maximumDistance ? $0 : nil }
                let onFacing = openLeaf(observation, on: walls, facing: facing)
                if isDoor,
                    let leaf = facing != nil && onFacing != nil
                        ? openLeaf(observation, on: walls, facing: nil) : onFacing
                {
                    log.append(leaf.warning(observation, wallID: walls[leaf.wallIndex].id))
                    place(
                        observation, onWall: leaf.wallIndex, offset: leaf.offset, width: observation.width,
                        origin: .inferred, walls: walls, placed: &placed, log: &log)
                    continue
                }
                if wallIndex != nil, distance > maximumDistance {
                    log.append(
                        .warning(
                            subject,
                            "\(observation.kind.rawValue) lies \(meters(distance)) from the nearest wall, more than "
                                + "\(meters(maximumDistance)); discarded\(discardAdvice)", value: distance))
                    continue
                }
            }
            guard let wallIndex else {
                log.append(
                    .warning(subject, "\(observation.kind.rawValue) does not face any wall; discarded\(discardAdvice)"))
                continue
            }

            let wall = walls[wallIndex]
            let along = (point - wall.start).dot(wall.segment.direction)
            log.append(
                .info(
                    subject,
                    "snapped \(observation.kind.rawValue) onto \(wall.id) "
                        + "(\(byParent ? "its parent wall" : "the nearest wall")) "
                        + "from \(meters(distance)) off its plane",
                    value: distance))
            place(
                observation, onWall: wallIndex, offset: along - observation.width / 2, width: observation.width,
                origin: .detected, walls: walls, placed: &placed, log: &log)
            // A door open about square near a corner lies parallel to the neighboring wall and snaps onto it as a
            // closed door. It is kept there, but the other reading is named.
            let alternatives = walls.indices.filter { $0 != wallIndex }.compactMap {
                openLeaf(observation, on: walls, facing: $0)
            }
            if isDoor, let other = alternatives.min(by: { $0.hingeDistance < $1.hingeDistance }) {
                log.append(
                    .warning(
                        subject,
                        "\(observation.kind.rawValue) snapped onto \(wall.id) as a closed door may instead be the open "
                            + "leaf of a door hinged on \(walls[other.wallIndex].id), standing "
                            + String(format: "%.0f°", other.degrees) + " to it: there it would be placed "
                            + "\(meters(other.offset)) from the wall's start, \(meters(observation.width)) wide; check "
                            + "which with the tape", value: observation.width))
            }
        }

        mergeFragments(&placed, walls: walls, log: &log)
        placed.sort { ($0.wallIndex, $0.opening.offset) < ($1.wallIndex, $1.opening.offset) }
        var counters: [Opening.Kind: Int] = [:]
        let openings = placed.map { entry -> Opening in
            var opening = entry.opening
            counters[opening.kind, default: 0] += 1
            opening.id = "\(idPrefix(opening.kind))-\(counters[opening.kind]!)"
            return opening
        }
        return (openings, log)
    }

    /// Clips `observation`, placed at `offset` and `width` along wall `wallIndex`, to its wall, and adds it to `placed`
    /// with `origin` unless nothing usable is left or it duplicates an opening already there. The opening gets no
    /// `swing`: capture never supplies one.
    private static func place(
        _ observation: OpeningObservation,
        onWall wallIndex: Int,
        offset startOffset: Double,
        width startWidth: Double,
        origin: ElementOrigin,
        walls: [Wall],
        placed: inout [(wallIndex: Int, opening: Opening, sourceID: String)],
        log: inout [ExtractionLog.Entry]
    ) {
        let subject = observation.sourceID
        let wall = walls[wallIndex]
        let wallID = wall.id
        var offset = startOffset
        var width = startWidth
        if offset < 0 {
            log.append(
                .warning(
                    subject,
                    "overhung the start of \(wallID) by \(meters(-offset)); clipped", value: -offset))
            width += offset
            offset = 0
        }
        if offset + width > wall.length {
            let overhang = offset + width - wall.length
            log.append(
                .warning(
                    subject, "overhung the end of \(wallID) by \(meters(overhang)); clipped",
                    value: overhang))
            width = wall.length - offset
        }
        guard width >= 0.05 else {
            log.append(.warning(subject, "less than 5 cm of the opening lies on \(wallID); discarded"))
            return
        }

        var sill = observation.center.y - observation.height / 2
        var top = observation.center.y + observation.height / 2
        if observation.kind != .window && abs(sill) <= floorSnap {
            if abs(sill) > 1e-3 {
                log.append(
                    .info(
                        subject, "moved the bottom \(meters(abs(sill))) to the floor", value: -sill))
            }
            sill = 0
        }
        sill = max(sill, 0)
        if top > wall.height {
            log.append(
                .warning(
                    subject, "reached \(meters(top - wall.height)) above the top of \(wallID); clipped",
                    value: top - wall.height))
            top = wall.height
        }
        guard top - sill > 0.05 else {
            log.append(.warning(subject, "opening has no height left on \(wallID); discarded"))
            return
        }

        let opening = Opening(
            id: subject, kind: observation.kind, wallID: wallID, offset: offset, width: width, sillHeight: sill,
            height: top - sill, origin: origin)
        placed.append((wallIndex, opening, subject))
    }

    /// Merges fragments of one opening on one wall, then resolves overlapping openings of different kinds, each until
    /// nothing changes. Openings are sorted first, so the result and the log do not depend on arrival order.
    private static func mergeFragments(
        _ placed: inout [(wallIndex: Int, opening: Opening, sourceID: String)],
        walls: [Wall],
        log: inout [ExtractionLog.Entry]
    ) {
        placed.sort {
            ($0.wallIndex, $0.opening.offset, end($0.opening), $0.opening.kind.rawValue, $0.sourceID)
                < ($1.wallIndex, $1.opening.offset, end($1.opening), $1.opening.kind.rawValue, $1.sourceID)
        }
        // Same kind: fragments merge into their union.
        var changed = true
        while changed {
            changed = false
            search: for first in placed.indices {
                for second in placed.indices where second > first && placed[second].wallIndex == placed[first].wallIndex
                {
                    let (a, b) = (placed[first], placed[second])
                    let shared = overlap(a.opening, b.opening)
                    guard a.opening.kind == b.opening.kind, shared > -fragmentMergeGap else { continue }
                    var merged = a.opening
                    merged.offset = min(a.opening.offset, b.opening.offset)
                    merged.width = max(end(a.opening), end(b.opening)) - merged.offset
                    merged.sillHeight = min(a.opening.sillHeight, b.opening.sillHeight)
                    merged.height = max(top(a.opening), top(b.opening)) - merged.sillHeight
                    merged.swing = a.opening.swing ?? b.opening.swing
                    // Merged with a door read from an open leaf, the result is still only inferred.
                    merged.origin = [a.opening.origin, b.opening.origin].contains(.inferred) ? .inferred : .detected
                    let relation = shared >= 0 ? "overlapping by \(meters(shared))" : "\(meters(-shared)) apart"
                    log.append(
                        .warning(
                            a.sourceID,
                            "merged \(a.opening.kind.rawValue) fragments \(a.sourceID) and \(b.sourceID) on "
                                + "\(walls[a.wallIndex].id) (\(relation) along the wall) into one "
                                + "\(a.opening.kind.rawValue) \(meters(merged.width)) wide and \(meters(merged.height)) tall",
                            value: merged.width))
                    placed[first].opening = merged
                    placed.remove(at: second)
                    changed = true
                    break search
                }
            }
        }
        // Different kinds: a door beats a window; otherwise the larger by area stays.
        changed = true
        while changed {
            changed = false
            search: for first in placed.indices {
                for second in placed.indices where second > first && placed[second].wallIndex == placed[first].wallIndex
                {
                    let (a, b) = (placed[first], placed[second])
                    let shared = overlap(a.opening, b.opening)
                    guard a.opening.kind != b.opening.kind, shared > 0 else { continue }
                    let dropFirst: Bool
                    let reason: String
                    if a.opening.isDoor && b.opening.kind == .window {
                        (dropFirst, reason) = (false, "a door is kept over a window")
                    } else if b.opening.isDoor && a.opening.kind == .window {
                        (dropFirst, reason) = (true, "a door is kept over a window")
                    } else {
                        let area = { (opening: Opening) in opening.width * opening.height }
                        (dropFirst, reason) = (area(b.opening) > area(a.opening), "the larger is kept")
                    }
                    let (kept, dropped) = dropFirst ? (b, a) : (a, b)
                    log.append(
                        .warning(
                            dropped.sourceID,
                            "\(dropped.opening.kind.rawValue) \(dropped.sourceID) overlaps "
                                + "\(kept.opening.kind.rawValue) \(kept.sourceID) by \(meters(shared)) on "
                                + "\(walls[a.wallIndex].id); discarded, because \(reason)", value: shared))
                    placed.remove(at: dropFirst ? first : second)
                    changed = true
                    break search
                }
            }
        }
    }

    private static func end(_ opening: Opening) -> Double { opening.offset + opening.width }
    private static func top(_ opening: Opening) -> Double { opening.sillHeight + opening.height }

    /// How a door plane reads as the open leaf of a door on one wall.
    struct OpenLeaf {
        var wallIndex: Int
        /// Meters from the wall's start to the door's near edge.
        var offset: Double
        /// How the door would move if it is a hinged door standing open: a suggestion for the warning, never written
        /// to the room.
        var swing: DoorSwing
        /// The angle, in degrees, between the wall's direction and the leaf's from its hinge.
        var degrees: Double
        /// How far the hinge edge lies from the wall's line.
        var hingeDistance: Double
        /// True when the leaf is too nearly square to the wall to tell which side of the hinge the doorway lies on.
        var sideIsGuess: Bool
        /// True when the doorway would have run past the wall's end on the side the leaf leans toward, and runs the
        /// other way from the hinge instead.
        var flippedToFit = false
        /// True when the doorway runs past the wall's end whichever way it runs from the hinge, so it is clipped.
        var overrunsWall = false

        func warning(_ observation: OpeningObservation, wallID: String) -> ExtractionLog.Entry {
            let towardEnd = swing.hinge == .nearStart
            var guess =
                sideIsGuess
                ? "; the leaf stands square to the wall, so that the doorway runs from the hinge toward the wall's "
                    + "farther end is a guess" : ""
            if flippedToFit {
                guess +=
                    "; on the side the leaf leans toward the doorway would run past the wall's "
                    + "\(towardEnd ? "start" : "end"), so it runs the other way from the hinge"
            }
            if overrunsWall {
                guess += "; the doorway runs past the wall's end either way from the hinge, so it is clipped"
            }
            let hingeEnd = swing.hinge == .nearStart ? "start" : "end"
            let direction = swing.direction == .inward ? "into" : "out of"
            return .warning(
                observation.sourceID,
                "\(observation.kind.rawValue) inferred from what may be an open leaf: a door-classified surface stands "
                    + String(format: "%.0f° to %@", degrees, wallID)
                    + " with one edge \(meters(hingeDistance)) from its line. Placed a door \(meters(offset)) from the "
                    + "wall's start, \(meters(observation.width)) wide\(guess). If it is a hinged door standing open, "
                    + "it is hinged at the end of the doorway nearer the wall's \(hingeEnd) and swings \(direction) "
                    + "the room; set the door's style (hinged, sliding, pocket or bifold), hinge and direction by hand. "
                    + "The surface may not be the door at all, so check the offset and width with the tape",
                value: observation.width)
        }
    }

    /// The open-leaf reading of a door plane: on `facing` only, when it faces a wall within `maximumDistance`;
    /// otherwise on whichever wall its hinge edge lies nearest the line of.
    static func openLeaf(_ observation: OpeningObservation, on walls: [Wall], facing: Int?) -> OpenLeaf? {
        guard observation.normal != .zero, observation.width > 0 else { return nil }
        let normal = observation.normal.normalized
        let axis = Vec2(x: normal.z, z: -normal.x)
        let center = Vec2(x: observation.center.x, z: observation.center.z)
        let edges = [center - axis * (observation.width / 2), center + axis * (observation.width / 2)]
        var best: OpenLeaf?
        for (index, wall) in walls.enumerated() where facing == nil || facing == index {
            let direction = wall.segment.direction
            guard
                let hinge = edges.min(by: { lineDistance($0, wall) < lineDistance($1, wall) }),
                let free = edges.first(where: { $0 != hinge })
            else { continue }
            let hingeDistance = lineDistance(hinge, wall)
            let hingeAlong = (hinge - wall.start).dot(direction)
            guard hingeDistance <= openLeafHingeDistance,
                hingeAlong >= -openLeafHingeDistance, hingeAlong <= wall.length + openLeafHingeDistance
            else { continue }
            let leaf = (free - hinge).normalized
            let degrees = acos(max(-1, min(1, leaf.dot(direction)))) * 180 / .pi
            guard openLeafAngles.contains(degrees) else { continue }
            if let best, best.hingeDistance <= hingeDistance { continue }
            let sideIsGuess = abs(degrees - 90) <= openLeafSquareDegrees
            var towardEnd = sideIsGuess ? hingeAlong <= wall.length / 2 : degrees < 90
            // How far the doorway would run past the wall's end on each side of the hinge.
            let overrun = { (toEnd: Bool) -> Double in
                toEnd ? hingeAlong + observation.width - wall.length : observation.width - hingeAlong
            }
            let flippedToFit =
                overrun(towardEnd) > openLeafHingeDistance && overrun(!towardEnd) <= openLeafHingeDistance
            if flippedToFit {
                towardEnd.toggle()
            }
            best = OpenLeaf(
                wallIndex: index, offset: towardEnd ? hingeAlong : hingeAlong - observation.width,
                swing: DoorSwing(
                    style: .hinged, hinge: towardEnd ? .nearStart : .nearEnd,
                    direction: leaf.dot(wall.inwardNormal) >= 0 ? .inward : .outward),
                degrees: degrees, hingeDistance: hingeDistance, sideIsGuess: sideIsGuess, flippedToFit: flippedToFit,
                overrunsWall: overrun(towardEnd) > openLeafHingeDistance)
        }
        return best
    }

    private static func meters(_ value: Double) -> String {
        String(format: "%.3f m", value)
    }

    private static func lineDistance(_ point: Vec2, _ wall: Wall) -> Double {
        abs(wall.segment.direction.cross(point - wall.start))
    }

    private static func overlap(_ a: Opening, _ b: Opening) -> Double {
        min(a.offset + a.width, b.offset + b.width) - max(a.offset, b.offset)
    }

    private static func idPrefix(_ kind: Opening.Kind) -> String {
        switch kind {
        case .door: "door"
        case .window: "window"
        case .passage: "passage"
        case .closetDoor: "closet"
        }
    }
}
