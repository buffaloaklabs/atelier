import AtelierCore
import Foundation

/// A grade's color (decision 1302): blue far, amber near, green placed. Red is kept for a hard rule failure at the
/// measured pose, which phase 1 does not check.
public struct PlacementColor: Sendable, Equatable {
    public var red: Double
    public var green: Double
    public var blue: Double

    public init(red: Double, green: Double, blue: Double) {
        self.red = red
        self.green = green
        self.blue = blue
    }

    public static let far = PlacementColor(red: 0.25, green: 0.55, blue: 1.0)
    public static let near = PlacementColor(red: 1.0, green: 0.72, blue: 0.2)
    public static let placed = PlacementColor(red: 0.25, green: 0.85, blue: 0.45)

    /// `far` blended toward `near` by `warmth` (`PlacementGrade.warmth(of:class:gradesTilt:)`) while far; else the
    /// grade's own, and `far` with no grade.
    public static func of(_ grade: PlacementGrade?, warmth: Double) -> PlacementColor {
        switch grade {
        case nil: return far
        case .near: return near
        case .placed: return placed
        case .far:
            let part = min(max(warmth, 0), 1)
            // Exact at both ends.
            func blend(_ cold: Double, _ warm: Double) -> Double { cold * (1 - part) + warm * part }
            return PlacementColor(
                red: blend(far.red, near.red), green: blend(far.green, near.green), blue: blend(far.blue, near.blue))
        }
    }
}

/// One item's ghost, everything in the room's frame, a point's `y` its height above the floor.
public struct PlacementGhost: Sendable, Equatable {
    public enum Strength: Sendable, Equatable { case active, waiting, placed, skipped }

    public var itemID: String
    public var placementClass: PlacementClass
    public var size: ItemSize
    /// Core's, at the ghost's center, yaw and elevation.
    public var pose: ItemPose
    public var strength: Strength
    public var color: PlacementColor
    public var hasFront: Bool
    /// The points to pinch, in order, on the active ghost; empty otherwise.
    public var marks: [SIMD3<Double>]
    /// A ceiling piece's ring at the foot of its plumb line; nil for every other class.
    public var floorTarget: Vec2?
    /// The active piece's model, while it has no reading or grades far.
    public var model: URL?
    /// The seat of a sofa, chair or bed with no model that things stand on; nil for any other piece (decision 1923).
    public var seat: SeatFinder.Seat?

    /// One line of a ghost, in its own frame: its center at zero, its bottom at height 0 and its front toward +z.
    public struct Edge: Sendable, Equatable {
        public var from: SIMD3<Double>
        public var to: SIMD3<Double>
    }

    /// The lines the ghost is drawn with: a box's twelve, or for a `seat` the eighteen of a seat with a back, the shape
    /// the viewer draws it in (`PlacedPiece.fallbackBoxes`), each once.
    public var edges: [Edge] {
        let boxes = PieceBox.boxes(bottom: 0, height: pose.boxHeight, depth: size.depth, seat: seat)
        let (front, rear) = (size.depth / 2, -size.depth / 2)
        // The outline seen from the side, as (z, y): up the front, back along the top and down the rear.
        var side: [(z: Double, y: Double)] = [(front, 0), (front, boxes[0].height)]
        if boxes.count == 2 {
            let face = boxes[1].centerZ + boxes[1].depth / 2
            side += [(face, boxes[0].height), (face, boxes[1].height)]
        }
        side += [(rear, pose.boxHeight), (rear, 0)]
        func point(_ index: Int, _ x: Double) -> SIMD3<Double> {
            SIMD3(x, side[index % side.count].y, side[index % side.count].z)
        }
        let half = size.width / 2
        return side.indices.flatMap { index in
            [
                Edge(from: point(index, -half), to: point(index + 1, -half)),
                Edge(from: point(index, half), to: point(index + 1, half)),
                Edge(from: point(index, -half), to: point(index, half)),
            ]
        }
    }

    /// How far from the box its card floats: 0.25 m (about 10″). Source: interpretation.
    static let cardDistance = 0.25

    /// Where the active piece's card is centered: over the box, and under a ceiling piece's, which has the ceiling over
    /// it.
    public var cardPoint: SIMD3<Double> {
        let height = placementClass == .ceiling ? -Self.cardDistance : pose.boxHeight + Self.cardDistance
        return pose.translation + SIMD3(0, height, 0)
    }
}

/// The way toward the target, drawn on the floor, on a surface piece's support or in the plane of a wall piece's front.
public struct PlacementArrow: Sendable, Equatable {
    public var from: SIMD3<Double>
    public var to: SIMD3<Double>
}

/// The turn, or a wall piece's tilt, still to make, drawn at a corner of the measured piece.
public struct PlacementArc: Sendable, Equatable {
    public var corner: SIMD3<Double>
    /// Positive counterclockwise, from above on the floor and facing the piece on a wall.
    public var degrees: Double
    public var onWall: Bool
}

/// What the panel, the card and the drawing say of the active piece (decision 1302), in the room's frame.
public struct PlacementGuidance: Sendable, Equatable {
    public var itemID: String
    public var name: String
    /// The drawing hides a floor piece's covered part behind the real furniture, and no other's (decision 1304).
    public var placementClass: PlacementClass
    public var grade: PlacementGrade?
    public var color: PlacementColor
    /// The measured footprint or face, its front-left or top-left corner first; the center alone for one pinch, and
    /// empty with no reading.
    public var measuredOutline: [SIMD3<Double>]
    /// The part of the target it covers.
    public var covered: [SIMD3<Double>]
    /// That part over the target's area; nil with no reading and for the methods that take one pinch.
    public var fill: Double?
    public var arrow: PlacementArrow?
    public var arc: PlacementArc?
    /// What to do, or the prompt while measuring; never empty when there is a reading.
    public var lines: [String]
    /// Checks, caveats and a wall piece's designed height.
    public var notes: [String]
    public var sourceLine: String
    /// "Placed", or "Place Here Anyway" with no reading or one outside tolerance.
    public var confirmTitle: String
    /// Whether the owner may say the piece is round.
    public var offersRound: Bool

    /// How high above the floor, or a surface piece's support, outlines and arrows are drawn: 0.01 m (about ⅜″), clear
    /// of its own surface. Source: the spec, "The ghost".
    static let floorLift = 0.01

    /// The active piece's guidance; nil when no piece is active. `facing` is where the owner faces, in the room's
    /// frame, for left, right, away and toward you; with none the slide is given as a distance.
    public static func make(_ session: PlacementSession, facing: Vec2?, now: Date) -> PlacementGuidance? {
        guard let itemID = session.activeItemID, let target = session.target(itemID) else { return nil }
        let grade = session.grades[itemID]
        let measured = Measured(session, target: target)
        var guidance = PlacementGuidance(
            itemID: itemID, name: target.name, placementClass: target.placementClass, grade: grade,
            color: session.color(of: itemID), measuredOutline: [], covered: [], fill: nil, arrow: nil, arc: nil,
            lines: [], notes: [], sourceLine: PlacementText.source(session.readings[itemID], now: now),
            confirmTitle: grade == .placed ? "Placed" : "Place Here Anyway",
            offersRound: CornerRegistration.mayBeRound(target))
        if let measured {
            measured.draw(on: &guidance)
            guidance.lines = [measured.words(facing: facing, grade: grade)]
            guidance.notes = measured.notes(grade: grade)
        }
        if session.isMeasuring {
            guidance.lines = prompts(session)
            // The last reading's checks would read as if they were about the new pinches.
            guidance.notes = []
        }
        switch target.placementClass {
        case .ceiling: guidance.notes.append(PlacementText.ceilingCaveat)
        case .wall: guidance.notes.append(PlacementText.hangingHeight(target: target))
        case .floor, .surface: break
        }
        if session.sentBack.contains(itemID) { guidance.notes.append(PlacementText.sentBack) }
        if session.alignedAgain.contains(itemID) { guidance.notes.append(PlacementText.alignedAgain) }
        return guidance
    }

    /// The next pinch, after why the last ones were refused. A piece with no wall is not asked for another.
    private static func prompts(_ session: PlacementSession) -> [String] {
        let prompt = PlacementText.prompt(method: session.method, count: session.pinches.count)
        guard let error = session.touchError else { return [prompt] }
        return error == .noWall ? [PlacementText.touchError(error)] : [PlacementText.touchError(error), prompt]
    }
}

/// The active piece's reading against its target: what to draw and what to say.
private struct Measured {
    let target: PlacementTarget
    let reading: TouchReading
    let error: PlacementError
    /// A wall piece's reading that was taken on another wall than the target's, before an edit moved it: it says
    /// nothing of where the piece is along the new wall.
    let isOnAnotherWall: Bool
    /// Whether two pinches resolve this piece's tilt to the placed tolerance.
    let resolvesTilt: Bool

    private var pose: PlacementPose { reading.geometry.pose }
    private var isWall: Bool { target.placementClass == .wall }
    private var viewerRight: Vec2 { WallPieceFace(target: target).viewerRight }

    init?(_ session: PlacementSession, target: PlacementTarget) {
        guard let reading = session.readings[target.itemID], let error = session.error(for: target.itemID) else {
            return nil
        }
        self.target = target
        self.reading = reading
        self.error = error
        resolvesTilt = WallRegistration.resolvesTilt(size: target.size)
        var isOnAnotherWall = false
        if target.placementClass == .wall, session.grades[target.itemID] != .placed {
            // The session leaves the slide out from the wall in only past `maximumOffWall`. A reading takes its
            // wall's yaw, so a turn means another wall too, such as the one around a corner.
            let right = WallPieceFace(target: target).viewerRight
            let out = (error.slide - right * error.slide.dot(right)).length
            isOnAnotherWall =
                out > PlacementConstants.maximumOffWall
                || abs(error.turnDegrees ?? 0) > PlacementConstants.placedTurnDegrees
        }
        self.isOnAnotherWall = isOnAnotherWall
    }

    // MARK: Drawing

    func draw(on guidance: inout PlacementGuidance) {
        if isWall { drawOnWall(&guidance) } else { drawLevel(&guidance) }
    }

    /// On the floor, or for a surface piece at the height of what it stands on, which would hide it from there.
    private func drawLevel(_ guidance: inout PlacementGuidance) {
        let bottom = target.placementClass == .surface ? target.pose.elevation ?? 0 : 0
        func point(_ plan: Vec2) -> SIMD3<Double> { SIMD3(plan.x, bottom + PlacementGuidance.floorLift, plan.z) }
        if reading.method.pinchCount == 1 {
            guidance.measuredOutline = [point(pose.center)]
        } else {
            let yaw = target.pose.yawDegrees ?? 0
            let ghost = target.pose.box(size: target.size, fallbackYaw: yaw)
            let box = pose.box(size: target.size, fallbackYaw: yaw)
            guidance.measuredOutline = box.corners.map(point)
            guidance.covered = PlacementFill.covered(target: ghost, measured: box).vertices.map(point)
            guidance.fill = PlacementFill.fraction(target: ghost, measured: box)
        }
        if PlacementText.isSaid(error.distance) {
            guidance.arrow = PlacementArrow(from: point(pose.center), to: point(pose.center + Self.capped(error.slide)))
        }
        if let turn = error.turnDegrees, PlacementText.isSaid(degrees: turn) {
            guidance.arc = PlacementArc(corner: guidance.measuredOutline[0], degrees: turn, onWall: false)
        }
    }

    /// The same in the plane of the piece's front. A reading from another wall is outlined on the wall it was taken on.
    private func drawOnWall(_ guidance: inout PlacementGuidance) {
        var hung = target
        if isOnAnotherWall { hung.pose = pose }
        let face = WallPieceFace(target: hung)
        func point(_ plane: Vec2) -> SIMD3<Double> { face.onFront(face.point(s: plane.x, h: plane.z)) }
        let box = face.box(of: pose, size: target.size)
        guidance.measuredOutline = box.corners.map(point)
        guard !isOnAnotherWall else {
            guidance.fill = 0
            return
        }
        let ghost = face.box(of: target.pose, size: target.size)
        guidance.covered = PlacementFill.covered(target: ghost, measured: box).vertices.map(point)
        guidance.fill = PlacementFill.fraction(target: ghost, measured: box)
        let toGo = ghost.center - box.center
        if PlacementText.isSaid(toGo.x) || PlacementText.isSaid(toGo.z) {
            guidance.arrow = PlacementArrow(from: point(box.center), to: point(box.center + Self.capped(toGo)))
        }
        if let tilt = error.tiltDegrees, resolvesTilt, !reading.geometry.orderInDoubt,
            PlacementText.isSaid(degrees: tilt)
        {
            guidance.arc = PlacementArc(corner: guidance.measuredOutline[0], degrees: tilt, onWall: true)
        }
    }

    private static func capped(_ move: Vec2) -> Vec2 {
        move.normalized * min(move.length, PlacementConstants.arrowMaximumLength)
    }

    // MARK: Words

    /// Never empty: a reading that no other sentence fits is asked for again.
    func words(facing: Vec2?, grade: PlacementGrade?) -> String {
        if grade == .placed {
            var shown = error
            // The pinches cannot say how level it is; the note does.
            if !resolvesTilt { shown.tiltDegrees = nil }
            return PlacementText.placed(error: shown, class: target.placementClass)
        }
        if isOnAnotherWall { return PlacementText.measureOnNewWall }
        var parts: [String?]
        if isWall {
            parts = [
                PlacementText.wallSlide(right: error.slide.dot(viewerRight)),
                error.rise.flatMap(PlacementText.rise), tiltWords,
            ]
        } else {
            parts = [slideWords(facing: facing), error.turnDegrees.flatMap(PlacementText.turn)]
        }
        let said = parts.compactMap { $0 }
        return said.isEmpty ? PlacementText.measureAgain : said.joined(separator: " ")
    }

    private func slideWords(facing: Vec2?) -> String? {
        guard let facing, facing.isFinite, facing.length > 1e-9 else {
            return PlacementText.slide(distance: error.distance)
        }
        let parts = error.components(facing: facing)
        return PlacementText.slide(right: parts.right, away: parts.away)
    }

    /// The tilt, when the pinches resolve it, or when it is past the tolerance by more than they can be off.
    private var tiltWords: String? {
        guard let tilt = error.tiltDegrees, !reading.geometry.orderInDoubt else { return nil }
        let precision = WallRegistration.tiltPrecisionDegrees(size: target.size)
        guard resolvesTilt || abs(tilt) > PlacementConstants.placedTiltDegrees + precision else { return nil }
        return PlacementText.tilt(tilt)
    }

    /// What the owner should check in the reading itself.
    func notes(grade: PlacementGrade?) -> [String] {
        guard !isOnAnotherWall else { return [] }
        var notes: [String] = []
        let geometry = reading.geometry
        if geometry.needsCheck, let difference = geometry.lengthDifference {
            notes.append(PlacementText.mismatch(difference))
        }
        if geometry.orderInDoubt { notes.append(PlacementText.orderInDoubt(target.placementClass)) }
        if isWall, !resolvesTilt, !geometry.orderInDoubt {
            if let tiltWords {
                // The tilt does not grade a piece this small, so a placed one still says it here.
                if grade == .placed { notes.append(tiltWords) }
            } else {
                notes.append(PlacementText.aboutLevel)
            }
        }
        return notes
    }
}

/// One row of the panel's list: a twin group, or a piece with no twin.
public struct PlacementRow: Sendable, Equatable, Identifiable {
    /// The group's ID.
    public var id: String
    /// `PlacementText.rowTitle`.
    public var title: String
    public var itemIDs: [String]
    public var placed: Int
    public var isActive: Bool
    /// The piece choosing the row makes active: its first to place, or its first once all are settled.
    public var nextItemID: String
    /// Why the row has pieces to place that the owner has dealt with before: sent back by an edit or by a new
    /// alignment, or skipped. The active row leaves out the first two, which its guidance says.
    public var note: String?

    public var isPlaced: Bool { placed == itemIDs.count }
}

extension PlacementSession {
    /// How high a corner to pinch is marked at most: 1 m (about 3′ 3″), in reach on a tall piece; a lower piece's marks
    /// sit at its top, clear of the floor it hides. Source: interpretation.
    static let markMaximumHeight = 1.0

    /// Every target's ghost, in the placing order. `modelFiles` holds each item's model file by its ID, `seatHeights` the
    /// height of each seat things stand on.
    public func ghosts(modelFiles: [String: URL], seatHeights: [String: Double] = [:]) -> [PlacementGhost] {
        targets.map { target in
            let itemID = target.itemID
            let isActive = itemID == activeItemID
            let strength: PlacementGhost.Strength =
                switch (isActive, state(of: itemID)) {
                case (true, _): .active
                case (_, .toPlace): .waiting
                case (_, .placed): .placed
                case (_, .skipped): .skipped
                }
            let showsModel = isActive && (grades[itemID] ?? .far) == .far
            return PlacementGhost(
                itemID: itemID, placementClass: target.placementClass, size: target.size,
                pose: ItemPose(target: target), strength: strength,
                color: strength == .placed ? .placed : color(of: itemID), hasFront: target.kind.hasFront,
                marks: isActive ? marks(on: target) : [],
                floorTarget: target.placementClass == .ceiling ? target.pose.center : nil,
                model: showsModel ? modelFiles[itemID] : nil,
                seat: modelFiles[itemID] == nil
                    ? seatHeights[itemID].map {
                        SeatFinder.Seat(
                            height: $0,
                            backDepth: Stacking.defaultBackDepth(of: target.kind, depth: target.size.depth))
                    } : nil)
        }
    }

    /// One row per twin group, in the order of each group's first piece.
    public func rows() -> [PlacementRow] {
        var groups: [[PlacementTarget]] = []
        for target in targets {
            if let index = groups.firstIndex(where: { $0[0].groupID == target.groupID }) {
                groups[index].append(target)
            } else {
                groups.append([target])
            }
        }
        return groups.map { group in
            let placed = group.count { state(of: $0.itemID) == .placed }
            let skipped = group.count { state(of: $0.itemID) == .skipped }
            let isActive = group.contains { $0.itemID == activeItemID }
            var note = skipped > 0 ? PlacementText.skipped(skipped, of: group.count) : nil
            if !isActive {
                if group.contains(where: { sentBack.contains($0.itemID) }) {
                    note = PlacementText.sentBack
                } else if group.contains(where: { alignedAgain.contains($0.itemID) }) {
                    note = PlacementText.alignedAgain
                }
            }
            return PlacementRow(
                id: group[0].groupID,
                title: PlacementText.rowTitle(name: group[0].name, placed: placed, of: group.count),
                itemIDs: group.map(\.itemID), placed: placed,
                isActive: isActive,
                nextItemID: (group.first { state(of: $0.itemID) == .toPlace } ?? group[0]).itemID, note: note)
        }
    }

    /// The color of an item's reading; far's with none.
    fileprivate func color(of itemID: String) -> PlacementColor {
        guard let target = target(itemID), let error = error(for: itemID) else { return .far }
        let warmth = PlacementGrade.warmth(
            of: error, class: target.placementClass, gradesTilt: WallRegistration.resolvesTilt(size: target.size))
        return PlacementColor.of(grades[itemID], warmth: warmth)
    }

    /// Where the active piece's pinches go once it is in its place, in the order asked.
    private func marks(on target: PlacementTarget) -> [SIMD3<Double>] {
        let center = target.pose.center
        let bottom = target.pose.elevation ?? 0
        let height = min(bottom + ItemPose(target: target).boxHeight, max(bottom, Self.markMaximumHeight))
        switch method {
        case .diagonal:
            return WallRegistration.corners(of: target.pose, target: target)
                .map(WallPieceFace(target: target).onFront)
        case .plumb: return [SIMD3(center.x, PlacementGuidance.floorLift, center.z)]
        case .base: return [SIMD3(center.x, bottom, center.z)]
        case .across:
            let half = target.pose.box(size: target.size, fallbackYaw: 0).right * (target.size.width / 2)
            return [center - half, center + half].map { SIMD3($0.x, height, $0.z) }
        case .twoCorners:
            guard let pair else { return [] }
            return CornerRegistration.corners(pair, of: target.pose, size: target.size, fallbackYaw: 0)
                .map { SIMD3($0.x, height, $0.z) }
        }
    }
}
