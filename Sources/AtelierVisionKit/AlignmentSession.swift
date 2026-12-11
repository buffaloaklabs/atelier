import AtelierCore
import Foundation

/// One step of a nudge: half a degree of turn about the outline's centroid, or a centimeter's slide relative to where
/// the owner faces (ruling 15).
public enum NudgeStep: Sendable, Equatable {
    case turnLeft
    case turnRight
    case forward
    case back
    case left
    case right
}

/// Lining a received room up with the real one (decisions 520, 521 and 528): the automatic fit over the walls the
/// headset detects, a choice of turns when the room fits more than one way, or two corners pinched, then nudges and
/// Accept. Pieces show only once the fit is confident or the owner has placed the outline; while unsure, only the
/// outline shows.
///
/// After a relaunch the room comes back on its remembered world anchor: the app reads the anchor's transform from
/// ARKit and puts the room's origin at it, so the session is `anchored(.identity)`, relative to the anchor, once the
/// anchor is tracked.
public struct AlignmentSession: Sendable, Equatable {
    public enum Phase: Sendable, Equatable {
        case noRoom
        /// A remembered anchor, not yet tracked.
        case waitingForAnchor
        /// The automatic fit over the walls seen so far; nil before any is seen.
        case fitting(AlignmentFit?)
        /// The room fits more than one way: the turns, and the one shown.
        case choosingTurn(alternatives: [AlignmentTransform], index: Int)
        /// Two corners: the world points pinched so far, and the plan's pair, corner 1 then corner 2.
        case corners(pinched: [Vec2], pair: [PlanCorner])
        /// The outline placed and shown with the pieces, translucent; nudges apply here.
        case confirming(AlignmentTransform, cornerCheck: CornerAlignment?)
        case anchored(AlignmentTransform)
        case trackingLost(AlignmentTransform)
    }

    public private(set) var phase: Phase = .noRoom
    public private(set) var roomID: String?
    public private(set) var room: Room?
    /// The walls the headset has detected for this room, in world meters on the floor.
    public private(set) var detectedWalls: [DetectedWall] = []
    /// Why the last two corners were refused; nil once another is pinched.
    public private(set) var cornerError: CornerAlignmentError?

    public init() {}

    /// A room arrived. The same room keeps the step the owner is on; another starts aligning again, or waits for its
    /// remembered anchor.
    public mutating func received(_ room: Room, rememberedAnchor: Bool) {
        if room.id == roomID, phase != .noRoom {
            self.room = room
            return
        }
        roomID = room.id
        self.room = room
        detectedWalls = []
        cornerError = nil
        phase = rememberedAnchor ? .waitingForAnchor : .fitting(nil)
    }

    /// The walls the headset sees now. While fitting, the fit runs again over them; a room that fits more than one way
    /// offers its turns.
    public mutating func detected(_ walls: [DetectedWall]) {
        detectedWalls = walls
        guard case .fitting = phase, let room else { return }
        let fit = RoomAlignment.fit(plan: AlignmentPlan(room: room), detected: walls)
        if case .ambiguous(let alternatives) = fit.confidence, !alternatives.isEmpty {
            phase = .choosingTurn(alternatives: alternatives, index: 0)
        } else {
            phase = .fitting(fit)
        }
    }

    /// Use Two Corners: `pair`, else the two ends of the room's longest wall.
    public mutating func useTwoCorners(pair: (PlanCorner, PlanCorner)? = nil) {
        guard let room, isAligning else { return }
        guard let chosen = pair ?? RoomAlignment.defaultCornerPair(in: room) else { return }
        cornerError = nil
        phase = .corners(pinched: [], pair: [chosen.0, chosen.1])
    }

    /// A corner pinched at `worldPoint` on the floor. The second places the outline, checked against the detected
    /// walls so a pair pinched the wrong way round is queried; corners too close together start the pair again.
    public mutating func pinched(_ worldPoint: Vec2) {
        guard case .corners(var pinched, let pair) = phase, let room else { return }
        cornerError = nil
        pinched.append(worldPoint)
        guard pinched.count == 2 else {
            phase = .corners(pinched: pinched, pair: pair)
            return
        }
        let walls = detectedWalls.isEmpty ? nil : (plan: AlignmentPlan(room: room), detected: detectedWalls)
        do {
            let alignment = try RoomAlignment.fromCorners(plan: pair.map(\.vertex), world: pinched, walls: walls)
            phase = .confirming(alignment.transform, cornerCheck: alignment)
        } catch {
            cornerError = error
            phase = .corners(pinched: [], pair: pair)
        }
    }

    /// Turn: the next of the room's fits.
    public mutating func chooseNextTurn() {
        guard case .choosingTurn(let alternatives, let index) = phase else { return }
        phase = .choosingTurn(alternatives: alternatives, index: (index + 1) % alternatives.count)
    }

    /// Accept: a confident fit or the turn chosen is shown with the pieces to confirm; confirming anchors it.
    public mutating func accept() {
        switch phase {
        case .fitting(let fit?):
            guard fit.confidence == .confident, let best = fit.best else { return }
            phase = .confirming(best, cornerCheck: nil)
        case .choosingTurn(let alternatives, let index):
            phase = .confirming(alternatives[index], cornerCheck: nil)
        case .confirming(let transform, _):
            phase = .anchored(transform)
        default:
            return
        }
    }

    /// One nudge while confirming; `facing` is the owner's forward on the floor, a unit vector.
    public mutating func nudge(_ step: NudgeStep, facing: Vec2) {
        guard case .confirming(let transform, let check) = phase, let room else { return }
        let slide = RoomAlignment.nudgeSlide
        let pivot = transform.apply(AlignmentPlan(room: room).centroid)
        let moved: AlignmentTransform
        switch step {
        case .turnLeft: moved = transform.turned(byDegrees: RoomAlignment.nudgeTurnDegrees, about: pivot)
        case .turnRight: moved = transform.turned(byDegrees: -RoomAlignment.nudgeTurnDegrees, about: pivot)
        case .forward: moved = transform.slid(by: facing * slide)
        case .back: moved = transform.slid(by: facing * -slide)
        // Facing +z, the left hand is toward +x: a quarter turn counterclockwise from above.
        case .left: moved = transform.slid(by: facing.rotated(byDegrees: 90) * slide)
        case .right: moved = transform.slid(by: facing.rotated(byDegrees: -90) * slide)
        }
        phase = .confirming(moved, cornerCheck: check)
    }

    /// Adjust: back to confirming, where nudges apply; Accept anchors again. A room anchored on a remembered anchor
    /// holds `.identity`, relative to the anchor, so the app passes the anchor's own place in the world as `current`.
    public mutating func adjust(from current: AlignmentTransform? = nil) {
        guard case .anchored(let transform) = phase else { return }
        phase = .confirming(current ?? transform, cornerCheck: nil)
    }

    /// Whether the room's anchor is tracked: a remembered anchor found anchors the room; one lost hides the pieces
    /// until it is found again.
    public mutating func anchorTracked(_ tracked: Bool) {
        switch (phase, tracked) {
        case (.waitingForAnchor, true): phase = .anchored(.identity)
        case (.anchored(let transform), false): phase = .trackingLost(transform)
        case (.trackingLost(let transform), true): phase = .anchored(transform)
        default: return
        }
    }

    /// Pieces show once anchored, while confirming, and while a fit is confident; never while tracking is lost.
    public var showsPieces: Bool {
        switch phase {
        case .anchored, .confirming: true
        case .fitting(let fit?): fit.confidence == .confident && fit.best != nil
        default: false
        }
    }

    /// The outline shows in every step of aligning.
    public var showsOutline: Bool { isAligning }

    /// Where the outline (and the pieces) are drawn: the room's transform in the step shown.
    public var outlineTransform: AlignmentTransform? {
        switch phase {
        case .fitting(let fit): fit?.best
        case .choosingTurn(let alternatives, let index): alternatives[index]
        case .confirming(let transform, _), .anchored(let transform), .trackingLost(let transform): transform
        case .noRoom, .waitingForAnchor, .corners: nil
        }
    }

    private var isAligning: Bool {
        switch phase {
        case .fitting, .choosingTurn, .corners, .confirming: true
        default: false
        }
    }
}
