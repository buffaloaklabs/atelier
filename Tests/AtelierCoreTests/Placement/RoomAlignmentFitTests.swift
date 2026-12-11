import Foundation
import Testing

@testable import AtelierCore

/// The automatic fit of a room's plan to detected walls (decision 521), over made-up views of the fixture rooms.
struct RoomAlignmentFitTests {
    static let truth = AlignmentTransform(yawDegrees: 123.4, translation: Vec2(x: 3.1, z: -2.7))

    /// The noise assumed of a headset's walls, to be checked on the device: each piece moved up to 2 cm and turned up
    /// to 0.5° (decision 521).
    static let headsetNoise = DetectedWalls.Noise(meters: 0.02, degrees: 0.5)

    /// Fixture rooms whose plan fits its own view two ways even with its door gaps. None so far.
    static let symmetricRooms: Set<String> = []

    /// A made-up 4 × 5 m room with one door, 0.9 m wide, near one end of a short wall.
    static let rectangleWithADoor = makeRoom(
        outline: [Vec2(x: 0, z: 0), Vec2(x: 0, z: 5), Vec2(x: 4, z: 5), Vec2(x: 4, z: 0)],
        openings: [
            Opening(id: "door-1", kind: .door, wallID: "wall-4", offset: 0.5, width: 0.9, sillHeight: 0, height: 2.03)
        ])

    /// A made-up 4 × 5 m room with a door, 0.9 m wide, near one end of a short wall, and on the opposite wall a
    /// pass-through as wide, 0.87 m off the floor, where the door would land were the room turned 180° (decision 690).
    static let rectangleWithAPassThrough = makeRoom(
        outline: [Vec2(x: 0, z: 0), Vec2(x: 0, z: 5), Vec2(x: 4, z: 5), Vec2(x: 4, z: 0)],
        openings: [
            Opening(id: "door-1", kind: .door, wallID: "wall-4", offset: 0.5, width: 0.9, sillHeight: 0, height: 2.03),
            Opening(
                id: "passage-1", kind: .passage, wallID: "wall-2", offset: 0.5, width: 0.9, sillHeight: 0.87,
                height: 1.27),
        ])

    static func expectWithin(
        _ fit: AlignmentFit, of truth: AlignmentTransform = truth, in room: Room, meters: Double, degrees: Double,
        sourceLocation: SourceLocation = #_sourceLocation
    ) {
        guard let best = fit.best else {
            Issue.record("no fit", sourceLocation: sourceLocation)
            return
        }
        expectWithin(best, of: truth, in: room, meters: meters, degrees: degrees, sourceLocation: sourceLocation)
    }

    static func expectWithin(
        _ found: AlignmentTransform, of truth: AlignmentTransform = truth, in room: Room, meters: Double,
        degrees: Double, sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let worst = room.outline.map { found.apply($0).distance(to: truth.apply($0)) }.max() ?? 0
        let turn = found.distance(to: truth, at: .zero).degrees
        #expect(
            worst <= meters, "a corner lands \(worst) m off, turned \(found.distance(to: truth, at: .zero).degrees)°",
            sourceLocation: sourceLocation)
        #expect(turn <= degrees, "turned \(turn)° off", sourceLocation: sourceLocation)
    }

    static func isNear(
        _ found: AlignmentTransform, _ expected: AlignmentTransform, in room: Room, within meters: Double = 0.03
    ) -> Bool {
        room.outline.allSatisfy { found.apply($0).distance(to: expected.apply($0)) <= meters }
    }

    @Test(arguments: [
        "bedroom-bay", "bedroom-rect", "dining-rect", "living-dining-open", "living-l-shaped", "living-narrow",
        "living-rect", "office-small",
    ])
    func anExactViewFitsExactly(_ name: String) throws {
        let room = try fixtureCatalog.room(name)
        let fit = RoomAlignment.fit(
            plan: AlignmentPlan(room: room), detected: DetectedWalls.seen(room, through: Self.truth))
        if Self.symmetricRooms.contains(name) {
            guard case .ambiguous(let alternatives) = fit.confidence else {
                Issue.record("\(name): \(fit.confidence)")
                return
            }
            #expect(alternatives.contains { Self.isNear($0, Self.truth, in: room) })
            return
        }
        #expect(fit.confidence == .confident, "\(name): \(fit.confidence)")
        Self.expectWithin(fit, in: room, meters: 0.001, degrees: 0.01)
        let seenWalls = room.walls.filter { wall in
            let gaps = room.openings.filter { $0.wallID == wall.id && $0.reachesFloor() }.map(\.width).reduce(0, +)
            return wall.length - gaps >= RoomAlignment.matchedWallLength - 1e-9
        }
        #expect(fit.matchedWallCount == seenWalls.count, "\(name): \(fit.matches)")
        #expect(fit.planWallCount == room.walls.count)
        #expect(fit.matches.map(\.wallID) == room.walls.map(\.id))
    }

    @Test(arguments: 1...5 as ClosedRange<UInt64>)
    func noisyWallsFitWithinTolerance(_ seed: UInt64) throws {
        let room = try fixtureCatalog.room("living-rect")
        let seen = DetectedWalls.seen(
            room, through: Self.truth, noise: Self.headsetNoise, seed: seed)
        let fit = RoomAlignment.fit(plan: AlignmentPlan(room: room), detected: seen)
        #expect(fit.confidence == .confident, "\(fit.confidence)")
        Self.expectWithin(fit, in: room, meters: 0.03, degrees: 1)
    }

    /// Twice the turn per piece: a room's yaw rests on four to six pieces, whose mean turn reached 0.8° over forty seeds,
    /// so a corner of `living-rect` may land 6 cm off rather than 3 (decision 521).
    @Test(arguments: 1...5 as ClosedRange<UInt64>)
    func aDegreeOfTurnPerPieceStaysWithinSixCentimeters(_ seed: UInt64) throws {
        let room = try fixtureCatalog.room("living-rect")
        let seen = DetectedWalls.seen(room, through: Self.truth, noise: .init(meters: 0.02, degrees: 1), seed: seed)
        let fit = RoomAlignment.fit(plan: AlignmentPlan(room: room), detected: seen)
        #expect(fit.confidence == .confident, "\(fit.confidence)")
        Self.expectWithin(fit, in: room, meters: 0.06, degrees: 1)
    }

    @Test func halfHiddenWallsStillFit() throws {
        let room = try fixtureCatalog.room("living-rect")
        let seen = DetectedWalls.seen(room, through: Self.truth, hidden: 0.5)
        let fit = RoomAlignment.fit(plan: AlignmentPlan(room: room), detected: seen)
        #expect(fit.confidence == .confident, "\(fit.confidence)")
        Self.expectWithin(fit, in: room, meters: 0.03, degrees: 1)
    }

    @Test func bookshelfFrontsDoNotWin() throws {
        let room = try fixtureCatalog.room("living-rect")
        let longest = room.walls.sorted { $0.length > $1.length }.prefix(2).map(\.id)
        let seen = DetectedWalls.seen(
            room, through: Self.truth, falseFronts: longest.map { ($0, 0.30, 2.5) })
        let fit = RoomAlignment.fit(plan: AlignmentPlan(room: room), detected: seen)
        #expect(fit.confidence == .confident, "\(fit.confidence)")
        Self.expectWithin(fit, in: room, meters: 0.03, degrees: 1)
    }

    @Test func aDoorSeenAsAGapTellsTheTurnsApart() {
        let room = Self.rectangleWithADoor
        let fit = RoomAlignment.fit(
            plan: AlignmentPlan(room: room), detected: DetectedWalls.seen(room, through: Self.truth))
        #expect(fit.confidence == .confident, "\(fit.confidence)")
        Self.expectWithin(fit, in: room, meters: 0.001, degrees: 0.01)
    }

    /// Only openings that run down to the floor are gaps, whatever their kind: a door, passage or closet door set above
    /// one stair step, like a window, keeps the wall below its sill, and a window down to the floor leaves none
    /// (decision 690).
    @Test func gapsAreTheOpeningsThatReachTheFloor() throws {
        let walkable = RuleConstants.standard.walkableSillMaximum
        let openings = [
            Opening(id: "door-1", kind: .door, wallID: "wall-4", offset: 0.5, width: 0.9, sillHeight: 0, height: 2.03),
            Opening(
                id: "door-2", kind: .door, wallID: "wall-1", offset: 0.5, width: 0.8, sillHeight: walkable,
                height: 2.03),
            Opening(
                id: "passage-1", kind: .passage, wallID: "wall-2", offset: 0.5, width: 1.5, sillHeight: 0.87,
                height: 1.27),
            Opening(
                id: "closet-1", kind: .closetDoor, wallID: "wall-1", offset: 2.5, width: 0.8, sillHeight: 0.6,
                height: 1.4),
            Opening(
                id: "window-1", kind: .window, wallID: "wall-3", offset: 0.5, width: 1.2, sillHeight: 0.9, height: 1.2),
            Opening(id: "window-2", kind: .window, wallID: "wall-3", offset: 3, width: 1.2, sillHeight: 0, height: 2.1),
        ]
        let room = makeRoom(
            outline: [Vec2(x: 0, z: 0), Vec2(x: 0, z: 5), Vec2(x: 4, z: 5), Vec2(x: 4, z: 0)], openings: openings)
        let expected = try ["door-1", "door-2", "window-2"].map { id in
            try #require(openings.first { $0.id == id }?.segment(in: room))
        }
        #expect(AlignmentPlan(room: room).gaps == expected)
    }

    /// The headset sees the wall below a pass-through's sill, so that wall matches the plan rather than contradicting
    /// a gap, and the pass-through tells the turns apart as a window would: turned 180°, the door's gap lands on it
    /// (decision 690).
    @Test func aPassThroughSeenAsWallTellsTheTurnsApart() throws {
        let room = Self.rectangleWithAPassThrough
        let seen = DetectedWalls.seen(room, through: Self.truth)
        let plan = AlignmentPlan(room: room)
        let fit = RoomAlignment.fit(plan: plan, detected: seen)
        #expect(fit.confidence == .confident, "\(fit.confidence)")
        Self.expectWithin(fit, in: room, meters: 0.001, degrees: 0.01)
        let passThroughWall = try #require(room.walls.firstIndex { $0.id == "wall-2" })
        let truthScore = FitScorer(plan: plan, detected: seen.map(\.segment)).score(Self.truth)
        #expect(truthScore.contradicted == 0)
        #expect(abs(truthScore.matched[passThroughWall] - room.walls[passThroughWall].length) < 1e-9)
    }

    @Test func aRectangleWithoutGapsIsAmbiguous() {
        let room = Self.rectangleWithADoor
        let seen = DetectedWalls.seen(room, through: Self.truth, gapsAtDoors: false)
        let fit = RoomAlignment.fit(plan: AlignmentPlan(room: room), detected: seen)
        guard case .ambiguous(let alternatives) = fit.confidence else {
            Issue.record("\(fit.confidence)")
            return
        }
        let centroid = Self.truth.apply(AlignmentPlan(room: room).centroid)
        let turned = Self.truth.turned(byDegrees: 180, about: centroid)
        #expect(alternatives.count <= 4)
        #expect(alternatives.contains { Self.isNear($0, Self.truth, in: room) })
        #expect(alternatives.contains { Self.isNear($0, turned, in: room) })
    }

    /// The same under noise, at the headset's ±0.5° (3 cm) and at ±1° (6 cm): the best is refined, so its rivals must
    /// be too before the two are compared, or a noisy view of a symmetric room reads as confident.
    @Test(arguments: [0.5, 1.0], 1...5 as ClosedRange<UInt64>)
    func aNoisyRectangleWithoutGapsIsAmbiguous(_ degrees: Double, _ seed: UInt64) {
        let room = Self.rectangleWithADoor
        let seen = DetectedWalls.seen(
            room, through: Self.truth, noise: .init(meters: 0.02, degrees: degrees), gapsAtDoors: false,
            seed: seed)
        let fit = RoomAlignment.fit(plan: AlignmentPlan(room: room), detected: seen)
        guard case .ambiguous(let alternatives) = fit.confidence else {
            Issue.record("\(fit.confidence)")
            return
        }
        let meters = degrees > 0.5 ? 0.06 : 0.03
        let centroid = Self.truth.apply(AlignmentPlan(room: room).centroid)
        let turned = Self.truth.turned(byDegrees: 180, about: centroid)
        #expect(alternatives.contains { Self.isNear($0, Self.truth, in: room, within: meters) })
        #expect(alternatives.contains { Self.isNear($0, turned, in: room, within: meters) })
    }

    @Test func oneWallSeenIsNotConfident() throws {
        let room = try fixtureCatalog.room("living-rect")
        let longest = try #require(room.walls.max { $0.length < $1.length })
        let seen = [DetectedWall(segment: Self.truth.apply(longest.segment))]
        let fit = RoomAlignment.fit(plan: AlignmentPlan(room: room), detected: seen)
        #expect(fit.confidence == .tooFewWalls(matched: 1))
        #expect(fit.matchedWallCount == 1)
    }

    @Test func onlyParallelWallsAreNotConfident() throws {
        let room = try fixtureCatalog.room("living-rect")
        let opposite = try ["wall-1", "wall-3"].map { try #require(room.wall($0)) }
        let seen = opposite.map { DetectedWall(segment: Self.truth.apply($0.segment)) }
        let fit = RoomAlignment.fit(plan: AlignmentPlan(room: room), detected: seen)
        #expect(fit.confidence == .onlyParallelWalls)
        #expect(fit.matchedWallCount == 2)
    }

    /// With only parallel walls matched the slide along them is unknown, so refinement leaves the placement as it
    /// was rather than swinging it about the room's origin (the Phase 1 review's M1).
    @Test func refiningAlongParallelWallsLeavesThePlacement() throws {
        let room = try fixtureCatalog.room("living-rect")
        let opposite = try ["wall-1", "wall-3"].map { try #require(room.wall($0)) }
        let turned = AlignmentTransform(yawDegrees: 0.7, translation: .zero)
        let seen = opposite.map { Self.truth.apply(turned.apply($0.segment)) }
        let scorer = FitScorer(plan: AlignmentPlan(room: room), detected: seen)
        let start = AlignmentTransform(yawDegrees: Self.truth.yawDegrees, translation: Self.truth.translation)
        #expect(scorer.refined(start) == start)
    }

    /// Segments that are not finite, or lie beyond `maximumCoordinate`, are left out (the Phase 1 review's M3).
    @Test func junkSegmentsAreLeftOut() throws {
        let room = try fixtureCatalog.room("living-rect")
        let junk = [
            Segment(a: Vec2(x: .nan, z: 0), b: Vec2(x: 1, z: 0)),
            Segment(a: Vec2(x: 0, z: 0), b: Vec2(x: .infinity, z: 0)),
            Segment(a: Vec2(x: 2000, z: 0), b: Vec2(x: 2003, z: 0)),
        ].map(DetectedWall.init)
        let plan = AlignmentPlan(room: room)
        #expect(RoomAlignment.fit(plan: plan, detected: junk).confidence == .noWallsSeen)
        let fit = RoomAlignment.fit(plan: plan, detected: DetectedWalls.seen(room, through: Self.truth) + junk)
        #expect(fit.confidence == .confident)
        Self.expectWithin(fit, in: room, meters: 0.001, degrees: 0.01)
    }

    @Test func nothingSeenSaysSo() throws {
        let room = try fixtureCatalog.room("living-rect")
        let fit = RoomAlignment.fit(plan: AlignmentPlan(room: room), detected: [])
        #expect(fit.confidence == .noWallsSeen)
        #expect(fit.best == nil)
        #expect(fit.hypothesesScored == 0)
        #expect(fit.matches.allSatisfy { $0.matchedLength == 0 })
    }

    @Test func theLShapedRoomFits() throws {
        let room = try fixtureCatalog.room("living-l-shaped")
        let seen = DetectedWalls.seen(
            room, through: Self.truth, noise: Self.headsetNoise, hidden: 0.3)
        let fit = RoomAlignment.fit(plan: AlignmentPlan(room: room), detected: seen)
        #expect(fit.confidence == .confident, "\(fit.confidence)")
        Self.expectWithin(fit, in: room, meters: 0.03, degrees: 1)
    }

    /// The L-shaped room at ±1° a piece, where the room's yaw may be 0.8° off and a corner 6 cm (decision 521).
    @Test func theLShapedRoomFitsAtADegreeOfTurnPerPiece() throws {
        let room = try fixtureCatalog.room("living-l-shaped")
        let seen = DetectedWalls.seen(
            room, through: Self.truth, noise: .init(meters: 0.02, degrees: 1), hidden: 0.3)
        let fit = RoomAlignment.fit(plan: AlignmentPlan(room: room), detected: seen)
        #expect(fit.confidence == .confident, "\(fit.confidence)")
        Self.expectWithin(fit, in: room, meters: 0.06, degrees: 1)
    }

    @Test func hypothesesStayWithinBudget() throws {
        let room = try fixtureCatalog.room("living-dining-open")
        let seen = DetectedWalls.seen(room, through: Self.truth, clutter: 30)
        let fit = RoomAlignment.fit(plan: AlignmentPlan(room: room), detected: seen)
        #expect(fit.hypothesesScored <= RoomAlignment.hypothesisBudget)
        #expect(fit.hypothesesScored > 0)
        Self.expectWithin(fit, in: room, meters: 0.03, degrees: 1)
    }

    /// A view of hundreds of short segments keeps only the longest `maximumDetectedSegments` (the Phase 1 review's M4).
    @Test func aClutteredViewKeepsTheLongestSegments() throws {
        let room = try fixtureCatalog.room("living-rect")
        let seen = DetectedWalls.seen(room, through: Self.truth, clutter: 400)
        let fit = RoomAlignment.fit(plan: AlignmentPlan(room: room), detected: seen)
        #expect(fit.hypothesesScored <= RoomAlignment.hypothesisBudget)
        Self.expectWithin(fit, in: room, meters: 0.03, degrees: 1)
    }

    /// The screening judges hypotheses on their refined scores (the Phase 1 review's C1): two distinct hypotheses tie
    /// unrefined, the first given gains nothing from refinement and the second does, so the second, refined, leads,
    /// though an unrefined ranking would put the first ahead.
    @Test func theScreeningJudgesRefinedScores() {
        let stays = AlignmentTransform(yawDegrees: 0, translation: .zero)
        let gains = AlignmentTransform(yawDegrees: 90, translation: .zero)
        let refinedGains = AlignmentTransform(yawDegrees: 90.4, translation: Vec2(x: 0.02, z: 0))
        let score: (AlignmentTransform) -> Double = { $0 == refinedGains ? 9 : 4 }
        let refine: (AlignmentTransform) -> AlignmentTransform = { $0 == gains ? refinedGains : $0 }
        let judged = RoomAlignment.screened([stays, gains], score: score, refine: refine, centroid: .zero)
        #expect(judged.map(\.transform) == [refinedGains, stays])
        #expect(judged.map(\.score) == [9, 4])
        // Unrefined, the tie goes to the order given.
        let unrefined = RoomAlignment.screened([stays, gains], score: score, refine: { $0 }, centroid: .zero)
        #expect(unrefined.map(\.transform) == [stays, gains])
    }

    @Test func aWallIsFittedToItsPoints() throws {
        var random = SeededGenerator(seed: 7)
        let start = Vec2(x: 1, z: 2)
        let end = start + Vec2(x: 0, z: 2).rotated(byDegrees: 30)
        let segment = Segment(a: start, b: end)
        let points = (0..<50).map { index -> Vec2 in
            let along = segment.point(at: 2 * Double(index) / 49)
            return along + Vec2(x: random.uniform(-0.01...0.01), z: random.uniform(-0.01...0.01))
        }
        let wall = try #require(DetectedWall.fitted(toFloorPoints: points))
        let ends = [wall.segment.a, wall.segment.b]
        #expect(ends.contains { $0.distance(to: start) <= 0.02 })
        #expect(ends.contains { $0.distance(to: end) <= 0.02 })
        #expect(DetectedWall.fitted(toFloorPoints: [start]) == nil)
        #expect(DetectedWall.fitted(toFloorPoints: [start, start + Vec2(x: 0.2, z: 0)]) == nil)
        // A blob 2 m long and 0.5 m across is not a wall (the Phase 1 review's M2).
        let blob = (0..<200).map { _ in
            Vec2(x: random.uniform(0...2), z: random.uniform(0...0.5))
        }
        #expect(DetectedWall.fitted(toFloorPoints: blob) == nil)
    }
}
