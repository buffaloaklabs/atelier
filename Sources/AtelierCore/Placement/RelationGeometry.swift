import Foundation

/// What `RelationGeometry.check` found for one relation in one layout.
public struct RelationCheck: Sendable, Equatable {
    public enum Status: Sendable {
        /// The relation's sense is met.
        case holds
        /// The relation's sense is not met; `reason` says why.
        case broken
        /// An item the relation needs is not in the layout yet, so it cannot be judged.
        case pending
    }

    public var status: Status
    /// How many of the relation's preferences the layout meets, of `preferencesTotal`. Both are 0 when pending.
    public var preferencesMet: Int
    public var preferencesTotal: Int
    /// Why the sense is broken, for a person, in feet and inches; `nil` unless `status` is `broken`.
    public var reason: String?

    public init(status: Status, preferencesMet: Int, preferencesTotal: Int, reason: String?) {
        self.status = status
        self.preferencesMet = preferencesMet
        self.preferencesTotal = preferencesTotal
        self.reason = reason
    }

    static let pending = RelationCheck(status: .pending, preferencesMet: 0, preferencesTotal: 0, reason: nil)
}

/// What each relation of a design intent means on the plan (`ARCHITECTURE.md`, "Relations").
///
/// A relation has a **sense**, which the solver proposes only poses to meet and never returns a layout that breaks, and
/// **preferences**, the numbers it carries, which rank layouts whose soft scores tie. Where a relation stands for a
/// rule's reading (`facesFocalPoint` for `seatingFacesFocal`, `seatedAt` for `deskChairAtDesk`), its sense is the rule's
/// acceptable range and its preference the rule's ideal range (the controller's ruling of 2026-09-29), so an item is
/// never left unplaced where the rule would accept a pose. A number a rule owns stays that rule's to score.
///
/// Readings shared by every relation:
/// - **Facing** is `RoomDirections.facing(from:toward:)`: the allowed yaw nearest the bearing from the item's center to
///   the target's point. **Against a wall** is `RoomDirections.isAgainst`.
/// - A target's **point**: an item's footprint center; an opening's segment midpoint; a fixed feature's footprint
///   center; a wall point's position. `facesFocalPoint` reads the focal point as `seatingFacesFocal` does instead, which
///   takes a feature's front-edge midpoint.
/// - A target's **front**: an item's front edge, facing its forward; a fixed feature's front edge (turned into the room
///   as `fireplaceClear` turns it); an opening's segment, and for a wall point its wall's segment, facing the wall's
///   inward normal. Its **side** edges and **width** follow: an opening is as wide as it is, a wall point has no width.
/// - A **gap** is the shortest distance between the item's footprint and the target's footprint (an item or a
///   feature), its segment (an opening) or its point (a wall point).
/// - Left and right are those of someone standing in front of the target looking at its front: `right` is the target's
///   local +x, as `OrientedBox.right` is.
/// - A relation over several items (`flanking`, `around`, `onRug`) judges those of its items in the layout and is
///   pending only while its target or rug, or every one of its items, is missing.
public enum RelationGeometry {
    /// Whether `relationship` holds in `layout`, how many of its preferences it meets, and, when broken, why.
    ///
    /// With `angledFurniture` (a design profile that `allowsAngledFurniture`), the facing that `faces` and
    /// `facesFocalPoint` require may also be the yaw of the item's `ProfileYaws` set nearest the bearing to the target
    /// (a 15° step, or for a lounge seat the yaw facing its zone's focal point); every other relation reads the room's
    /// yaws as without it. Without it, the check is the one it was before profiles existed.
    public static func check(
        _ relationship: Relationship,
        in layout: Layout,
        room: PreparedRoom,
        directions: RoomDirections,
        constants: RuleConstants,
        angledFurniture: Bool = false
    ) -> RelationCheck {
        let context = Context(
            layout: layout, room: room.room, prepared: room, directions: directions, c: constants,
            angledFurniture: angledFurniture)
        return context.check(relationship)
    }
}

/// A relation's target resolved on the plan.
struct RelationTarget {
    var point: Vec2
    var front: Segment
    var forward: Vec2
    var right: Vec2
    /// The target's footprint when it has one: an item's, or a fixed feature's turned into the room.
    var box: OrientedBox?
    /// For an opening, its segment; gaps are measured to it.
    var segment: Segment?
    var halfWidth: Double
    /// The target item's kind, when the target is an item.
    var kind: FurnitureKind?

    /// The shortest distance from `shape` to the target.
    func gap(from shape: ConvexShape) -> Double {
        if let box { return shape.distance(to: box.shape) }
        return distance(from: shape, to: segment ?? Segment(a: point, b: point))
    }

    /// Resolves `focal` in `layout` and `room`: `nil` when it names an item not in the layout, or nothing.
    static func resolve(_ focal: FocalPoint, layout: Layout, room: Room) -> RelationTarget? {
        switch focal {
        case .item(let id):
            guard let item = layout.item(id) else { return nil }
            var target = RelationTarget(box: item.footprint)
            target.kind = item.kind
            return target
        case .feature(let id):
            guard let feature = room.fixedFeature(id) else { return nil }
            return RelationTarget(box: FireplaceClearRule.facing(feature.footprint, in: room))
        case .opening(let id):
            guard let opening = room.opening(id), let segment = opening.segment(in: room),
                let inward = opening.inwardNormal(in: room)
            else { return nil }
            return RelationTarget(
                point: segment.midpoint, front: segment, forward: inward, right: rightOf(inward), box: nil,
                segment: segment, halfWidth: opening.width / 2)
        case .wallPoint(let wallID, let offset):
            guard let wall = room.wall(wallID) else { return nil }
            return RelationTarget(
                point: wall.segment.point(at: offset), front: wall.segment, forward: wall.inwardNormal,
                right: rightOf(wall.inwardNormal), box: nil, segment: nil, halfWidth: 0)
        }
    }

    init(
        point: Vec2, front: Segment, forward: Vec2, right: Vec2, box: OrientedBox?, segment: Segment?, halfWidth: Double
    ) {
        self.point = point
        self.front = front
        self.forward = forward
        self.right = right
        self.box = box
        self.segment = segment
        self.halfWidth = halfWidth
    }

    init(box: OrientedBox) {
        self.init(
            point: box.center, front: box.frontEdge, forward: box.forward, right: box.right, box: box, segment: nil,
            halfWidth: box.width / 2)
    }
}

/// The local +x of something whose front faces `forward`.
func rightOf(_ forward: Vec2) -> Vec2 {
    Vec2(x: forward.z, z: -forward.x)
}

/// The unsigned angle between two directions, in degrees.
func angleBetween(_ a: Vec2, _ b: Vec2) -> Double {
    acos(min(max(a.normalized.dot(b.normalized), -1), 1)) * 180 / .pi
}

/// Where a zone's focal point is, read as `RuleContext.focalPosition(of:)` reads it: an item's center, an opening's
/// middle, the middle of a feature's front edge, a point on a wall. `nil` when it names nothing in the layout or room.
func focalPosition(of focal: FocalPoint, layout: Layout, room: Room) -> Vec2? {
    switch focal {
    case .item(let id): layout.item(id)?.position
    case .opening(let id): room.opening(id)?.segment(in: room)?.midpoint
    case .feature(let id): room.fixedFeature(id)?.footprint.frontEdge.midpoint
    case .wallPoint(let wallID, let offset): room.wall(wallID)?.segment.point(at: offset)
    }
}

extension RelationGeometry {
    /// Everything one check reads.
    struct Context {
        let layout: Layout
        let room: Room
        let prepared: PreparedRoom
        let directions: RoomDirections
        let c: RuleConstants
        /// Whether `faces` and `facesFocalPoint` also accept the yaw of the item's `ProfileYaws` set toward the target.
        var angledFurniture = false

        /// The outcome of judging a sense and its preferences.
        struct Verdict {
            var holds = true
            var reasons: [String] = []
            var met = 0
            var total = 0

            mutating func require(_ condition: Bool, _ reason: @autoclosure () -> String) {
                if !condition {
                    holds = false
                    reasons.append(reason())
                }
            }

            mutating func prefer(_ condition: Bool) {
                total += 1
                if condition { met += 1 }
            }

            var check: RelationCheck {
                RelationCheck(
                    status: holds ? .holds : .broken, preferencesMet: met, preferencesTotal: total,
                    reason: holds ? nil : reasons.joined(separator: " "))
            }
        }

        func check(_ relationship: Relationship) -> RelationCheck {
            switch relationship {
            case .againstWall(let id, let wallID):
                guard let item = layout.item(id) else { return .pending }
                return againstWall(item, wallID: wallID).check
            case .inRoom(let id):
                guard let item = layout.item(id) else { return .pending }
                return inRoom(item).check
            case .inCorner(let id, let wallIDs):
                guard let item = layout.item(id) else { return .pending }
                return inCorner(item, wallIDs: wallIDs).check
            case .near(let id, let focal, let maxDistance):
                guard let item = layout.item(id), let target = target(focal) else { return .pending }
                var verdict = Verdict()
                verdict.prefer(target.gap(from: item.footprint.shape) <= maxDistance + 1e-9)
                return verdict.check
            case .awayFrom(let id, let focal, let minDistance):
                guard let item = layout.item(id), let target = target(focal) else { return .pending }
                var verdict = Verdict()
                verdict.prefer(target.gap(from: item.footprint.shape) >= minDistance - 1e-9)
                return verdict.check
            case .inFrontOf(let id, let focal, let gapRange):
                guard let item = layout.item(id), let target = target(focal) else { return .pending }
                return inFront(item, of: target, named: describe(focal), gapRange: gapRange ?? defaultGap(id, focal))
                    .check
            case .beside(let id, let focal, let side, let gapRange):
                guard let item = layout.item(id), let target = target(focal) else { return .pending }
                return beside(item, target, named: describe(focal), side: side, gapRange: gapRange).check
            case .centeredOn(let id, let focal):
                guard let item = layout.item(id), let target = target(focal) else { return .pending }
                return centered(item, on: target, named: describe(focal)).check
            case .faces(let id, let focal, let distanceRange):
                guard let item = layout.item(id), let target = target(focal) else { return .pending }
                return faces(item, target.point, named: describe(focal), distanceRange: distanceRange).check
            case .facesFocalPoint(let id, let distanceRange):
                guard let item = layout.item(id) else { return .pending }
                return facesFocalPoint(item, distanceRange: distanceRange)
            case .seatedAt(let id, let deskID):
                guard let chair = layout.item(id), let desk = layout.item(deskID) else { return .pending }
                return seated(chair, at: desk).check
            case .flanking(let ids, let focal):
                let members = ids.compactMap(layout.item)
                guard !members.isEmpty, let target = target(focal) else { return .pending }
                return flanking(members, target, named: describe(focal)).check
            case .around(let ids, let focal):
                let members = ids.compactMap(layout.item)
                guard !members.isEmpty, let target = target(focal) else { return .pending }
                return around(members, target, named: describe(focal)).check
            case .onRug(let ids, let rugID, let legs):
                let members = ids.compactMap(layout.item)
                guard !members.isEmpty, let rug = layout.item(rugID) else { return .pending }
                return onRug(members, rug: rug, legs: legs).check
            }
        }

        func target(_ focal: FocalPoint) -> RelationTarget? {
            RelationTarget.resolve(focal, layout: layout, room: room)
        }

        func describe(_ focal: FocalPoint) -> String {
            switch focal {
            case .item(let id), .opening(let id), .feature(let id): id
            case .wallPoint(let wallID, let offset): "the point \(feetAndInches(offset)) along \(wallID)"
            }
        }

        /// The gap `inFrontOf` prefers when the intent gives none: a coffee table before a sofa, loveseat or sectional
        /// prefers `coffeeTableGap`'s ideal, since that rule measures it; nothing else has a default.
        func defaultGap(_ id: String, _ focal: FocalPoint) -> LengthRange? {
            guard let item = layout.item(id), item.kind == .coffeeTable, case .item(let targetID) = focal,
                let target = layout.item(targetID), target.kind.isSofa
            else { return nil }
            return LengthRange(min: c.coffeeTableGapIdeal.lowerBound, max: c.coffeeTableGapIdeal.upperBound)
        }

        // MARK: Senses

        func againstWall(_ item: PlacedItem, wallID: String?) -> Verdict {
            var verdict = Verdict()
            if let wallID {
                let against = room.wall(wallID).map { RoomDirections.isAgainst(item, $0, constants: c) } ?? false
                verdict.require(against, "\(item.id) is not against \(wallID).")
            } else {
                verdict.require(
                    room.walls.contains { RoomDirections.isAgainst(item, $0, constants: c) },
                    "\(item.id) is not against a wall.")
            }
            return verdict
        }

        func inRoom(_ item: PlacedItem) -> Verdict {
            var verdict = Verdict()
            let shape = item.footprint.shape
            let need = c.minimumPassageWidth
            verdict.require(prepared.outline.contains(item.position), "\(item.id) is outside the room.")
            var nearest: (name: String, gap: Double)?
            for wall in room.walls {
                let gap = distance(from: shape, to: wall.segment)
                if gap < (nearest?.gap ?? .infinity) { nearest = (wall.id, gap) }
            }
            for feature in prepared.blockingFeatures {
                let gap = shape.distance(to: feature.footprint.shape)
                if gap < (nearest?.gap ?? .infinity) { nearest = (feature.id, gap) }
            }
            if let nearest {
                verdict.require(
                    nearest.gap >= need - 1e-9,
                    "\(item.id) is \(feetAndInches(nearest.gap)) from \(nearest.name); out in the room needs "
                        + "\(feetAndInches(need)).")
            }
            return verdict
        }

        func inCorner(_ item: PlacedItem, wallIDs: [String]?) -> Verdict {
            var verdict = Verdict()
            let corners =
                wallIDs.map { RoomCorner.named($0, in: room).map { [$0] } ?? [] } ?? RoomCorner.convex(in: room)
            let shape = item.footprint.shape
            let reach = c.anchoredBackGapIdeal.upperBound
            let inOne = corners.contains { corner in
                (RoomDirections.isAgainst(item, corner.incoming, constants: c)
                    && distance(from: shape, to: corner.outgoing.segment) <= reach + 1e-9)
                    || (RoomDirections.isAgainst(item, corner.outgoing, constants: c)
                        && distance(from: shape, to: corner.incoming.segment) <= reach + 1e-9)
            }
            let which = wallIDs.map { "the corner of \($0.joined(separator: " and "))" } ?? "a corner"
            verdict.require(
                inOne,
                "\(item.id) is not in \(which): its back against one wall and a side within "
                    + "\(feetAndInches(reach)) of the other.")
            return verdict
        }

        func inFront(_ item: PlacedItem, of target: RelationTarget, named name: String, gapRange: LengthRange?)
            -> Verdict
        {
            var verdict = Verdict()
            let offset = item.position - target.front.a
            let along = offset.dot(target.front.direction)
            verdict.require(offset.dot(target.forward) > 1e-9, "\(item.id) is not ahead of \(name)'s front.")
            verdict.require(
                along >= -1e-9 && along <= target.front.length + 1e-9, "\(item.id) is not in line with \(name)'s front."
            )
            if let gapRange { verdict.prefer(gapRange.contains(target.gap(from: item.footprint.shape), slack: 1e-9)) }
            return verdict
        }

        func beside(
            _ item: PlacedItem, _ target: RelationTarget, named name: String, side: Relationship.Side,
            gapRange: LengthRange?
        ) -> Verdict {
            var verdict = Verdict()
            let sides: [Double] =
                switch side {
                case .left: [-1]
                case .right: [1]
                case .either: [1, -1]
                }
            let holds = sides.contains { Self.isBeside(item.position, target, sign: $0) }
            let words = side == .either ? "either side" : "the \(side.rawValue) side"
            verdict.require(holds, "\(item.id) is not beside \(words) of \(name).")
            // With no range, the item prefers to be within arm's reach (`besideDefaultGap`).
            let preferred = gapRange ?? LengthRange(min: 0, max: c.besideDefaultGap)
            verdict.prefer(preferred.contains(target.gap(from: item.footprint.shape), slack: 1e-9))
            // Beside a seat, the item prefers to stand level with the front `besideFrontShare` of its side, where a
            // lamp lights a seated person and a table serves them, not at its back corner. Beside anything else (a
            // bed's head, a desk, an opening, a wall point) the preference is not counted.
            if let box = target.box, target.kind?.isSeating == true {
                verdict.prefer(Self.isBesideFront(item.position, of: box, constants: c))
            }
            return verdict
        }

        /// Whether `point` lies along `box`'s depth within the front `besideFrontShare` of its side.
        static func isBesideFront(_ point: Vec2, of box: OrientedBox, constants c: RuleConstants) -> Bool {
            (point - box.center).dot(box.forward) >= box.depth / 2 - c.besideFrontShare * box.depth - 1e-9
        }

        /// Whether `point` lies beyond `target`'s side edge on the side `sign` picks (+1 right, −1 left) and projects
        /// onto that edge: along the depth of a footprint, or ahead of the wall line for an opening or wall point.
        static func isBeside(_ point: Vec2, _ target: RelationTarget, sign: Double) -> Bool {
            let offset = point - (target.box?.center ?? target.point)
            let lateral = offset.dot(target.right) * sign
            let along = offset.dot(target.forward)
            guard lateral > target.halfWidth + 1e-9 else { return false }
            if let box = target.box { return abs(along) <= box.depth / 2 + 1e-9 }
            return along >= -1e-9
        }

        func centered(_ item: PlacedItem, on target: RelationTarget, named name: String) -> Verdict {
            var verdict = Verdict()
            let offset = abs((item.position - target.point).dot(target.right))
            let limit = target.halfWidth > 0 ? target.halfWidth : c.gridCellSize
            verdict.require(
                offset <= limit + 1e-9,
                "\(item.id) is \(feetAndInches(offset)) off \(name)'s center line, more than \(feetAndInches(limit)).")
            verdict.prefer(offset <= c.gridCellSize + 1e-9)
            return verdict
        }

        func faces(_ item: PlacedItem, _ point: Vec2, named name: String, distanceRange: LengthRange?) -> Verdict {
            var verdict = Verdict()
            let yaw = directions.facing(from: item.position, toward: point)
            var facing = RoomDirections.difference(item.yawDegrees, yaw, period: 360) <= 1e-6
            if !facing && angledFurniture && ProfileYaws.gainsExtraYaws(item) {
                // The yaw of the item's own set nearest the bearing to the target.
                let bearing = yawDegrees(of: point - item.position)
                let zone = item.zoneID.flatMap { layout.zone($0) }
                let yaws = ProfileYaws.yaws(for: item, zone: zone, in: prepared, layout: layout, angled: true)
                if let nearest = ProfileYaws.nearest(to: bearing, in: yaws) {
                    facing = RoomDirections.difference(item.yawDegrees, nearest, period: 360) <= 1e-6
                }
            }
            verdict.require(
                facing,
                "\(item.id) does not face \(name): it is turned "
                    + String(format: "%.0f°", RoomDirections.difference(item.yawDegrees, yaw, period: 360))
                    + " from the room's direction toward it.")
            if let distanceRange {
                let distance = item.footprint.frontEdge.midpoint.distance(to: point)
                verdict.prefer(distanceRange.contains(distance, slack: 1e-9))
            }
            return verdict
        }

        func facesFocalPoint(_ item: PlacedItem, distanceRange: LengthRange?) -> RelationCheck {
            guard let zoneID = item.zoneID, let zone = layout.zone(zoneID), let focal = zone.focalPoint else {
                var verdict = Verdict()
                verdict.require(false, "\(item.id) is in no zone with a focal point.")
                return verdict.check
            }
            if case .item(let id) = focal, layout.item(id) == nil { return .pending }
            guard let point = focalPosition(of: focal, layout: layout, room: room) else { return .pending }
            var verdict = faces(item, point, named: describe(focal), distanceRange: distanceRange)
            let reading = Self.focalReading(of: item, toward: point)
            let angleLimit = c.seatingFacingAngleAcceptable.upperBound
            let offsetLimit = SeatingFacesFocalRule.offsetAcceptable(for: item, c).upperBound
            verdict.require(
                reading.angle <= angleLimit + 1e-9,
                "\(item.id) is turned " + String(format: "%.0f°", reading.angle) + " from \(describe(focal)), more "
                    + "than " + String(format: "%.0f°", angleLimit) + ".")
            verdict.require(
                reading.offset <= offsetLimit + 1e-9,
                "\(describe(focal)) is \(feetAndInches(reading.offset)) off \(item.id)'s center line, more than "
                    + "\(feetAndInches(offsetLimit)).")
            verdict.prefer(
                reading.angle <= c.seatingFacingAngleIdeal.upperBound + 1e-9
                    && reading.offset <= SeatingFacesFocalRule.offsetIdeal(for: item, c).upperBound + 1e-9)
            return verdict.check
        }

        /// `seatingFacesFocal`'s two readings for `seat` and a focal point: the angle between its facing and the
        /// direction from its front edge's middle to the point, and the point's sideways offset from its center line.
        static func focalReading(of seat: PlacedItem, toward point: Vec2) -> (angle: Double, offset: Double) {
            let box = seat.footprint
            let toFocal = point - box.frontEdge.midpoint
            return (angleBetween(toFocal, box.forward), abs(toFocal.dot(box.right)))
        }

        func seated(_ chair: PlacedItem, at desk: PlacedItem) -> Verdict {
            var verdict = Verdict()
            let distance = DeskChairAtDeskRule.seatLine(of: desk, for: chair).distance(to: chair.position)
            let angle = angleBetween(chair.footprint.forward, -desk.footprint.forward)
            let distanceLimit = c.deskChairDistanceAcceptable.upperBound
            let angleLimit = c.deskChairAngleAcceptable.upperBound
            verdict.require(
                distance <= distanceLimit + 1e-9,
                "\(chair.id) is \(feetAndInches(distance)) from \(desk.id)'s seat, more than "
                    + "\(feetAndInches(distanceLimit)).")
            verdict.require(
                angle <= angleLimit + 1e-9,
                "\(chair.id) is turned " + String(format: "%.0f°", angle) + " from facing \(desk.id), more than "
                    + String(format: "%.0f°", angleLimit) + ".")
            verdict.prefer(
                distance <= c.deskChairDistanceIdeal.upperBound + 1e-9
                    && angle <= c.deskChairAngleIdeal.upperBound + 1e-9)
            return verdict
        }

        func flanking(_ members: [PlacedItem], _ target: RelationTarget, named name: String) -> Verdict {
            var verdict = Verdict()
            var sides = Set<Double>()
            for member in members {
                let side = Self.flankingSide(of: member, target, constants: c)
                verdict.require(
                    side != nil,
                    "\(member.id) is not beside the back end of \(name) with its back parallel to \(name)'s back.")
                if let side { sides.insert(side) }
                verdict.prefer(target.gap(from: member.footprint.shape) <= c.nightstandGapIdeal.upperBound + 1e-9)
                // Its back level with the target's back line, as a nightstand stands beside a bed's head.
                verdict.prefer(Self.backIsLevel(member, with: target, constants: c))
            }
            if members.count >= 2 {
                verdict.require(sides.count == 2, "The items flanking \(name) are not on both of its sides.")
            }
            return verdict
        }

        /// Whether `member`'s back lies within `nightstandGapIdeal`'s upper bound of `target`'s back line, ahead of it
        /// or behind it: a footprint's back edge, or the wall line of an opening or a wall point.
        static func backIsLevel(_ member: PlacedItem, with target: RelationTarget, constants c: RuleConstants) -> Bool {
            let line = target.box?.backEdge.midpoint ?? target.point
            let offset = (member.footprint.backEdge.midpoint - line).dot(target.forward)
            return abs(offset) <= c.nightstandGapIdeal.upperBound + 1e-9
        }

        /// The side of `target` (+1 right, −1 left) whose back end `member` flanks, or `nil`: its center beyond that
        /// side and, for a footprint, within the back end (`nightstandHeadShare` of a bed's length from its head, the
        /// whole depth of anything else), and its facing within `RoomDirections.mergeTolerance` of the target's.
        static func flankingSide(of member: PlacedItem, _ target: RelationTarget, constants c: RuleConstants) -> Double?
        {
            guard angleBetween(member.footprint.forward, target.forward) <= RoomDirections.mergeTolerance + 1e-9 else {
                return nil
            }
            let offset = member.position - (target.box?.center ?? target.point)
            let lateral = offset.dot(target.right)
            guard abs(lateral) > target.halfWidth + 1e-9 else { return nil }
            if let box = target.box {
                let fromBack = (member.position - box.backEdge.midpoint).dot(box.forward)
                let share = target.kind == .bed ? c.nightstandHeadShare : 1
                guard fromBack >= -1e-9, fromBack <= box.depth * share + 1e-9 else { return nil }
            } else {
                guard offset.dot(target.forward) >= -1e-9 else { return nil }
            }
            return lateral > 0 ? 1 : -1
        }

        func around(_ members: [PlacedItem], _ target: RelationTarget, named name: String) -> Verdict {
            var verdict = Verdict()
            let reach = c.deskChairDistanceAcceptable.upperBound
            var bySide: [Int: [(member: PlacedItem, along: Double)]] = [:]
            for member in members {
                let front = member.footprint.frontEdge
                guard let box = target.box else {
                    let facing = directions.facing(from: member.position, toward: target.point)
                    verdict.require(
                        RoomDirections.difference(member.yawDegrees, facing, period: 360) <= 1e-6,
                        "\(member.id) does not face \(name).")
                    let gap = front.distance(to: target.point)
                    verdict.require(gap <= reach + 1e-9, "\(member.id) is \(feetAndInches(gap)) from \(name).")
                    continue
                }
                guard let side = Self.aroundSide(of: member.position, box) else {
                    verdict.require(false, "\(member.id) is not beside a side of \(name).")
                    continue
                }
                let inward = -side.normal
                verdict.require(
                    angleBetween(member.footprint.forward, inward) <= RoomDirections.mergeTolerance + 1e-9,
                    "\(member.id) does not face \(name).")
                let gap = distance(from: box.shape, to: front)
                verdict.require(
                    gap <= reach + 1e-9,
                    "\(member.id)'s front is \(feetAndInches(gap)) from \(name), more than \(feetAndInches(reach)).")
                bySide[side.index, default: []].append(
                    (member, (member.position - side.edge.a).dot(side.edge.direction)))
            }
            // Even spacing: along each side with items, each item within a grid cell of its share of the side.
            if target.box != nil, !bySide.isEmpty {
                let even = bySide.allSatisfy { index, placed in
                    guard let box = target.box else { return true }
                    let length = Self.sides(of: box)[index].edge.length
                    let sorted = placed.map(\.along).sorted()
                    return sorted.enumerated().allSatisfy { position, along in
                        abs(along - length * (Double(position) + 0.5) / Double(sorted.count)) <= c.gridCellSize + 1e-9
                    }
                }
                verdict.prefer(even)
            }
            return verdict
        }

        /// A footprint's four sides: front, right, back, left, each with its outward normal.
        static func sides(of box: OrientedBox) -> [(index: Int, edge: Segment, normal: Vec2)] {
            [
                (0, box.frontEdge, box.forward), (1, box.rightEdge, box.right), (2, box.backEdge, -box.forward),
                (3, box.leftEdge, -box.right),
            ]
        }

        /// The side of `box` that `point` lies beyond and projects onto, or `nil`.
        static func aroundSide(of point: Vec2, _ box: OrientedBox) -> (index: Int, edge: Segment, normal: Vec2)? {
            sides(of: box).first { side in
                let offset = point - side.edge.a
                let along = offset.dot(side.edge.direction)
                return offset.dot(side.normal) > 1e-9 && along >= -1e-9 && along <= side.edge.length + 1e-9
            }
        }

        func onRug(_ members: [PlacedItem], rug: PlacedItem, legs: Relationship.RugLegs) -> Verdict {
            var verdict = Verdict()
            let shape = rug.footprint.shape
            let grown = rug.footprint.expanded(front: 1e-6, back: 1e-6, left: 1e-6, right: 1e-6).shape
            let under = c.rugUnderSeatIdeal.lowerBound
            var sized = true
            for member in members {
                let box = member.footprint
                switch legs {
                case .all:
                    verdict.require(box.corners.allSatisfy(grown.contains), "\(member.id) is not all on \(rug.id).")
                case .front:
                    let reach =
                        [box.frontEdge.a, box.frontEdge.b].map { extent(of: shape, from: $0, along: -box.forward) }
                        .min() ?? 0
                    verdict.require(
                        reach >= under - 1e-9,
                        "\(member.id)'s front is \(feetAndInches(max(reach, 0))) onto \(rug.id), less than "
                            + "\(feetAndInches(under)).")
                case .off:
                    verdict.require(!shape.overlaps(box.shape), "\(member.id) stands on \(rug.id).")
                    continue
                }
                sized = sized && Self.rugIsSized(shape, for: member, constants: c)
            }
            if legs != .off { verdict.prefer(sized) }
            return verdict
        }

        /// Whether a rug meets `rugSizing`'s ideal for one item on it: past a dining table's every side, past a bed's
        /// sides, and past a sofa's ends; other items have no sizing of their own.
        static func rugIsSized(_ shape: ConvexShape, for item: PlacedItem, constants c: RuleConstants) -> Bool {
            let box = item.footprint
            switch item.kind {
            case .diningTable:
                let sides: [(Segment, Vec2)] = [
                    (box.frontEdge, box.forward), (box.backEdge, -box.forward), (box.leftEdge, -box.right),
                    (box.rightEdge, box.right),
                ]
                return sides.allSatisfy { edge, direction in
                    [edge.a, edge.b].allSatisfy {
                        extent(of: shape, from: $0, along: direction) >= c.rugPastDiningTableIdeal.lowerBound - 1e-9
                    }
                }
            case .bed:
                let points = [
                    (box.leftEdge.midpoint, -box.right), (box.leftEdge.b, -box.right),
                    (box.rightEdge.midpoint, box.right), (box.rightEdge.a, box.right),
                ]
                return points.allSatisfy {
                    extent(of: shape, from: $0.0, along: $0.1) >= c.rugPastBedIdeal.lowerBound - 1e-9
                }
            case .sofa, .loveseat, .sectional:
                return [(box.frontEdge.a, -box.right), (box.frontEdge.b, box.right)].allSatisfy {
                    extent(of: shape, from: $0.0, along: $0.1) >= c.rugPastSofaIdeal.lowerBound - 1e-9
                }
            default:
                return true
            }
        }
    }
}

extension LengthRange {
    /// Whether `value` lies in the range, allowing `slack` at each end.
    func contains(_ value: Double, slack: Double) -> Bool {
        value >= min - slack && value <= max + slack
    }
}
