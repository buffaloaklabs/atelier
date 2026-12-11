import AtelierCore
import Foundation
import Testing

@testable import AtelierVisionKit

/// Aligning a received room (decisions 520, 521 and 528).
struct AlignmentSessionTests {
    /// Where the made-up headset's world puts the room.
    static let truth = AlignmentTransform(yawDegrees: 30, translation: Vec2(x: 1.5, z: -0.8))

    static func room(_ name: String = "living-rect") throws -> Room {
        try visionFixtures.room(name).validated()
    }

    /// The room's walls as the headset would see them through `truth`: each cut at the spans of openings that reach
    /// the floor when `gapsAtDoors`, and only the walls named when `only` is given.
    static func seen(_ room: Room, gapsAtDoors: Bool = true, only: Set<String>? = nil) -> [DetectedWall] {
        var walls: [DetectedWall] = []
        for wall in room.walls where only?.contains(wall.id) ?? true {
            var spans: [ClosedRange<Double>] = [0...wall.length]
            if gapsAtDoors {
                for opening in room.openings where opening.wallID == wall.id && opening.reachesFloor() {
                    let cut = opening.offset...(opening.offset + opening.width)
                    spans = spans.flatMap { span -> [ClosedRange<Double>] in
                        guard span.overlaps(cut) else { return [span] }
                        var kept: [ClosedRange<Double>] = []
                        if cut.lowerBound > span.lowerBound { kept.append(span.lowerBound...cut.lowerBound) }
                        if cut.upperBound < span.upperBound { kept.append(cut.upperBound...span.upperBound) }
                        return kept
                    }
                }
            }
            for span in spans where span.upperBound - span.lowerBound > 0.05 {
                let segment = Segment(
                    a: wall.segment.point(at: span.lowerBound), b: wall.segment.point(at: span.upperBound))
                walls.append(DetectedWall(segment: truth.apply(segment)))
            }
        }
        return walls
    }

    static func near(_ a: AlignmentTransform?, _ b: AlignmentTransform, in room: Room, within meters: Double = 0.01)
        -> Bool
    {
        guard let a else { return false }
        return room.outline.allSatisfy { a.apply($0).distance(to: b.apply($0)) <= meters }
    }

    @Test func aConfidentFitIsAcceptedThenAnchored() throws {
        let room = try Self.room()
        var session = AlignmentSession()
        session.received(room, rememberedAnchor: false)
        #expect(session.phase == .fitting(nil))
        #expect(!session.showsPieces)
        session.detected(Self.seen(room))
        guard case .fitting(let fit?) = session.phase else {
            Issue.record("\(session.phase)")
            return
        }
        #expect(fit.confidence == .confident)
        #expect(session.showsPieces && session.showsOutline)
        session.accept()
        guard case .confirming(let transform, nil) = session.phase else {
            Issue.record("\(session.phase)")
            return
        }
        #expect(Self.near(transform, Self.truth, in: room))
        session.accept()
        #expect(session.phase == .anchored(transform))
        #expect(session.showsPieces && !session.showsOutline)
    }

    @Test func anUnsureFitNeverShowsPieces() throws {
        let room = try Self.room()
        var session = AlignmentSession()
        session.received(room, rememberedAnchor: false)
        session.detected(Self.seen(room, only: [room.walls[0].id]))
        guard case .fitting(let fit?) = session.phase else {
            Issue.record("\(session.phase)")
            return
        }
        #expect(fit.confidence != .confident)
        #expect(!session.showsPieces)
        #expect(session.showsOutline)
        session.accept()
        #expect(session.phase == .fitting(fit))
    }

    @Test func anAmbiguousRoomOffersTheTurns() throws {
        let room = try Self.room()
        var session = AlignmentSession()
        session.received(room, rememberedAnchor: false)
        session.detected(Self.seen(room, gapsAtDoors: false))
        guard case .choosingTurn(let alternatives, 0) = session.phase else {
            Issue.record("\(session.phase)")
            return
        }
        #expect(alternatives.count >= 2)
        #expect(!session.showsPieces)
        session.chooseNextTurn()
        #expect(session.phase == .choosingTurn(alternatives: alternatives, index: 1 % alternatives.count))
        for _ in 1..<alternatives.count { session.chooseNextTurn() }
        #expect(session.phase == .choosingTurn(alternatives: alternatives, index: 0))
        let truthIndex = try #require(alternatives.firstIndex { Self.near($0, Self.truth, in: room, within: 0.05) })
        for _ in 0..<truthIndex { session.chooseNextTurn() }
        session.accept()
        #expect(session.phase == .confirming(alternatives[truthIndex], cornerCheck: nil))
    }

    /// Two walls, one with the door, fit as well turned half round (the door falls on a wall not seen); once every wall
    /// is seen the fit is sure, and the choice ends (decision 533).
    @Test func aChoiceOfTurnsGoesOnFitting() throws {
        let room = try Self.room()
        var session = AlignmentSession()
        session.received(room, rememberedAnchor: false)
        session.detected(Self.seen(room, only: ["wall-4", "wall-1"]))
        guard case .choosingTurn(let first, _) = session.phase else {
            Issue.record("\(session.phase)")
            return
        }
        #expect(first.count >= 2)
        session.chooseNextTurn()
        session.detected(Self.seen(room, only: ["wall-4", "wall-1"]))
        if case .choosingTurn(let again, let index) = session.phase, again.count == first.count {
            #expect(index == 1 % first.count)
        }
        session.detected(Self.seen(room))
        guard case .fitting(let fit?) = session.phase else {
            Issue.record("\(session.phase)")
            return
        }
        #expect(fit.confidence == .confident)
        #expect(Self.near(try #require(fit.best), Self.truth, in: room, within: 0.03))
    }

    /// A fit asked for before newer walls, another room or Align Again is dropped (decision 533).
    @Test func aStaleFitIsDropped() throws {
        let room = try Self.room()
        var session = AlignmentSession()
        session.received(room, rememberedAnchor: false)
        let oldJob = session.record(Self.seen(room, only: ["wall-1"]))
        let old = try #require(oldJob)
        let newJob = session.record(Self.seen(room))
        let new = try #require(newJob)
        session.apply(old.run(), version: old.version)
        #expect(session.phase == .fitting(nil))
        session.apply(new.run(), version: new.version)
        #expect(session.showsPieces)
    }

    /// Align Again goes back to the fit from anchored, confirming, waiting for an anchor and lost (decision 533).
    @Test func alignAgainStartsTheFitOver() throws {
        let room = try Self.room()
        var session = AlignmentSession()
        session.received(room, rememberedAnchor: true)
        #expect(session.phase == .waitingForAnchor)
        let noWalls = session.realign()
        #expect(noWalls == nil)
        #expect(session.phase == .fitting(nil))
        session.detected(Self.seen(room))
        session.accept()
        guard case .confirming = session.phase else {
            Issue.record("\(session.phase)")
            return
        }
        session.useTwoCorners()
        guard case .corners = session.phase else {
            Issue.record("Use Two Corners is offered while confirming: \(session.phase)")
            return
        }
        session.realign().map { session.apply($0.run(), version: $0.version) }
        session.accept()
        session.accept()
        session.anchorTracked(false)
        guard case .trackingLost = session.phase else {
            Issue.record("\(session.phase)")
            return
        }
        let again = session.realign()
        let job = try #require(again)
        #expect(session.phase == .fitting(nil))
        session.apply(job.run(), version: job.version)
        #expect(session.showsPieces)
        session.accept()
        session.accept()
        let fromAnchored = session.realign()
        #expect(fromAnchored != nil)
    }

    /// Another room keeps the walls seen, which are the world's, and fits them at once; the same room changed fits
    /// again at once (decision 533).
    @Test func anotherOrAChangedRoomFitsAtOnce() throws {
        let room = try Self.room()
        var session = AlignmentSession()
        session.received(room, rememberedAnchor: false)
        session.record(Self.seen(room, only: ["wall-1"]))
        let walls = session.detectedWalls
        let another = session.received(try Self.room("bedroom-rect"), rememberedAnchor: false)
        #expect(another != nil)
        #expect(session.detectedWalls == walls)
        session.received(room, rememberedAnchor: false)
        let same = session.received(room, rememberedAnchor: false)
        #expect(same == nil)
        var moved = room
        moved.ceilingHeight += 0.1
        let changed = session.received(moved, rememberedAnchor: false)
        #expect(changed != nil)
    }

    @Test func twoCornersAlignAndWarnOfAMismatch() throws {
        let room = try Self.room()
        var session = AlignmentSession()
        session.received(room, rememberedAnchor: false)
        let (first, second) = try #require(RoomAlignment.defaultCornerPair(in: room))
        session.useTwoCorners()
        #expect(session.phase == .corners(pinched: [], pair: [first, second]))
        let a = Self.truth.apply(first.vertex)
        let b = Self.truth.apply(second.vertex)
        let away = (b - a) * (0.12 / (b - a).length)
        session.pinched(a)
        #expect(session.phase == .corners(pinched: [a], pair: [first, second]))
        session.pinched(b + away)
        guard case .confirming(_, let check?) = session.phase else {
            Issue.record("\(session.phase)")
            return
        }
        #expect(check.needsCheck)
        #expect(
            AlignmentText.cornerCheck(check)
                == "The corners are 12 cm farther apart than the plan says. Check that you pinched the right corners.")
    }

    @Test func cornersPinchedOutOfOrderAreQueried() throws {
        let room = try Self.room()
        var session = AlignmentSession()
        session.received(room, rememberedAnchor: false)
        session.detected(Self.seen(room))
        let (first, second) = try #require(RoomAlignment.defaultCornerPair(in: room))
        session.useTwoCorners()
        session.pinched(Self.truth.apply(second.vertex))
        session.pinched(Self.truth.apply(first.vertex))
        guard case .confirming(_, let check?) = session.phase else {
            Issue.record("\(session.phase)")
            return
        }
        #expect(check.orderInDoubt)
        #expect(
            AlignmentText.cornerCheck(check)
                == "The corners may be the wrong way round. Pinch corner 1 first, then corner 2.")
    }

    @Test func nudgesMoveByOneCentimeterAndHalfADegree() throws {
        let room = try Self.room()
        var session = AlignmentSession()
        session.received(room, rememberedAnchor: false)
        session.detected(Self.seen(room))
        session.accept()
        guard case .confirming(let start, _) = session.phase else {
            Issue.record("\(session.phase)")
            return
        }
        session.nudge(.forward, facing: Vec2(x: 0, z: 1))
        guard case .confirming(let forward, _) = session.phase else { return }
        #expect(abs(forward.translation.x - start.translation.x) < 1e-12)
        #expect(abs(forward.translation.z - start.translation.z - 0.01) < 1e-12)
        #expect(forward.yawDegrees == start.yawDegrees)
        session.nudge(.turnLeft, facing: Vec2(x: 0, z: 1))
        guard case .confirming(let turned, _) = session.phase else { return }
        #expect(abs(turned.yawDegrees - forward.yawDegrees - 0.5) < 1e-9)
        let centroid = AlignmentPlan(room: room).centroid
        #expect(turned.apply(centroid).distance(to: forward.apply(centroid)) < 1e-9)
        session.nudge(.left, facing: Vec2(x: 0, z: 1))
        guard case .confirming(let left, _) = session.phase else { return }
        #expect(abs(left.translation.x - turned.translation.x - 0.01) < 1e-12)
    }

    @Test func aSendOfTheSameRoomKeepsTheStep() throws {
        let room = try Self.room()
        var session = AlignmentSession()
        session.received(room, rememberedAnchor: false)
        session.useTwoCorners()
        session.pinched(Vec2(x: 1, z: 1))
        let step = session.phase
        session.received(room, rememberedAnchor: false)
        #expect(session.phase == step)
    }

    @Test func aSendOfAnotherRoomAlignsAgain() throws {
        let room = try Self.room()
        var session = AlignmentSession()
        session.received(room, rememberedAnchor: false)
        session.detected(Self.seen(room))
        session.accept()
        session.accept()
        guard case .anchored = session.phase else {
            Issue.record("\(session.phase)")
            return
        }
        session.received(try Self.room("bedroom-rect"), rememberedAnchor: false)
        #expect(session.phase == .fitting(nil))
        #expect(session.roomID == "bedroom-rect")
    }

    @Test func aRememberedAnchorWaitsUntilTracked() throws {
        var session = AlignmentSession()
        session.received(try Self.room(), rememberedAnchor: true)
        #expect(session.phase == .waitingForAnchor)
        #expect(!session.showsPieces)
        session.anchorTracked(true)
        #expect(session.phase == .anchored(.identity))
        #expect(session.showsPieces)
    }

    @Test func trackingLostHidesThePieces() throws {
        var session = AlignmentSession()
        session.received(try Self.room(), rememberedAnchor: true)
        session.anchorTracked(true)
        session.anchorTracked(false)
        #expect(session.phase == .trackingLost(.identity))
        #expect(!session.showsPieces)
        session.anchorTracked(true)
        #expect(session.phase == .anchored(.identity))
    }

    @Test func theWordsAreExact() throws {
        func fit(_ confidence: FitConfidence, matched: Int) -> AlignmentFit {
            AlignmentFit(
                best: .identity, matches: [], matchedWallCount: matched, planWallCount: 4, score: 1,
                confidence: confidence, hypothesesScored: 1)
        }
        #expect(AlignmentText.fitWords(fit(.confident, matched: 3)) == "Matched 3 of 4 walls.")
        #expect(
            AlignmentText.fitWords(fit(.tooFewWalls(matched: 1), matched: 1))
                == "Matched 1 of 4 walls. Look around at the walls, or use two corners.")
        #expect(
            AlignmentText.fitWords(fit(.onlyParallelWalls, matched: 2))
                == "Matched only walls that face each other, so the room could slide along them. Look at another wall, or use two corners."
        )
        #expect(
            AlignmentText.fitWords(fit(.ambiguous(alternatives: []), matched: 4))
                == "The room fits more than one way. Choose the turn that matches, or use two corners.")
        #expect(AlignmentText.fitWords(nil) == "No walls found yet. Look around the room.")
        #expect(AlignmentText.fitWords(fit(.noWallsSeen, matched: 0)) == "No walls found yet. Look around the room.")
        let corner = PlanCorner(vertex: .zero, wallIDs: ["wall-1", "wall-2"], isReflex: false)
        #expect(
            AlignmentText.cornerPrompt(corner, number: 1, lengths: ["wall-1": 12 * 0.3048, "wall-2": 10.5 * 0.3048])
                == "Corner 1: look at the corner between wall-1 (12′ 0″) and wall-2 (10′ 6″) and pinch. Aim anywhere up its height."
        )
        let closer = CornerAlignment(transform: .identity, distanceDifference: -0.12, needsCheck: true)
        #expect(
            AlignmentText.cornerCheck(closer)
                == "The corners are 12 cm closer together than the plan says. Check that you pinched the right corners."
        )
        let both = CornerAlignment(transform: .identity, distanceDifference: 0.2, needsCheck: true, orderInDoubt: true)
        #expect(
            AlignmentText.cornerCheck(both)
                == "The corners are 20 cm farther apart than the plan says. Check that you pinched the right corners. "
                + "The corners may be the wrong way round. Pinch corner 1 first, then corner 2.")
        #expect(
            AlignmentText.cornerCheck(
                CornerAlignment(transform: .identity, distanceDifference: 0.05, needsCheck: false)) == nil)
        #expect(
            AlignmentText.trackingLost
                == "The Vision Pro has lost track of the room. The pieces come back when it finds it again.")
        #expect(AlignmentText.anotherRoom("bedroom-rect") == "This is another room, bedroom-rect. Align it to see it.")
        #expect(
            AlignmentText.invalidLine("fails 1 hard rule (Door swing clear)")
                == "This layout fails 1 hard rule (Door swing clear).")
    }
}
