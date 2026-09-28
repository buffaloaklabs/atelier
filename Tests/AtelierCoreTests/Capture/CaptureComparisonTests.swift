import Foundation
import Testing

@testable import AtelierCore

struct CaptureComparisonTests {
    /// Ground truth read straight off `room`: walls labeled `W1`, `W2`, … starting at wall `start` and running
    /// counterclockwise from above, or clockwise when `reversed`.
    private func truth(from room: Room, startingAt start: Int = 0, reversed: Bool = false) -> GroundTruth {
        let count = room.walls.count
        let order = (0..<count).map { reversed ? (start - $0 + count) % count : (start + $0) % count }
        var labels: [String: String] = [:]
        let walls = order.enumerated().map { position, index -> GroundTruth.WallTruth in
            labels[room.walls[index].id] = "W\(position + 1)"
            return GroundTruth.WallTruth(label: "W\(position + 1)", length: room.walls[index].length)
        }
        let openings = room.openings.map { opening -> GroundTruth.OpeningTruth in
            let wall = room.wall(opening.wallID)!
            let offset = reversed ? wall.length - opening.offset - opening.width : opening.offset
            return GroundTruth.OpeningTruth(
                label: opening.id, kind: opening.kind, wallLabel: labels[wall.id]!, offsetFromWallStart: offset,
                width: opening.width, sillHeight: opening.sillHeight, height: opening.height)
        }
        return GroundTruth(
            roomName: room.name, ceilingHeight: room.ceilingHeight, walls: walls, openings: openings, notes: nil)
    }

    /// `room` scaled about its origin by `factor`, openings included.
    private func scaled(_ room: Room, by factor: Double) throws -> Room {
        var copy = room
        copy.outline = room.outline.map { $0 * factor }
        copy.walls = room.walls.map {
            Wall(id: $0.id, start: $0.start * factor, end: $0.end * factor, height: $0.height)
        }
        copy.openings = room.openings.map {
            var opening = $0
            opening.offset *= factor
            opening.width *= factor
            return opening
        }
        copy.fixedFeatures = []
        return try copy.validated()
    }

    @Test(arguments: [(0, false), (2, false), (4, true), (1, true)])
    func matchesWallsRegardlessOfStartingWallAndDirection(start: Int, reversed: Bool) throws {
        let room = try fixtureRoom("living-l-shaped")
        let result = CaptureComparison.compare(
            truth: truth(from: room, startingAt: start, reversed: reversed),
            candidates: [(label: "exact", room: room, log: ExtractionLog())])
        let candidate = try #require(result.candidates.first)
        #expect(candidate.walls.count == 6)
        #expect(candidate.walls.allSatisfy { isClose($0.error ?? 1, 0) })
        #expect(candidate.unmatchedTruthWalls.isEmpty && candidate.unmatchedCandidateWalls.isEmpty)
        #expect(candidate.openings.count == room.openings.count)
        #expect(candidate.openings.allSatisfy { isClose($0.offsetError ?? 1, 0) && isClose($0.widthError ?? 1, 0) })
        #expect(candidate.isReversed == reversed)
        // Truth wall W1 is the room's wall `start`.
        #expect(candidate.walls.first { $0.truthLabel == "W1" }?.candidateWallID == room.walls[start].id)
        #expect(isClose(candidate.ceilingError ?? 1, 0))
    }

    @Test func warnsInTheRecommendationWhenACandidateMatchedOnlyReversed() throws {
        let room = try fixtureRoom("living-l-shaped")
        let forward = CaptureComparison.compare(
            truth: truth(from: room), candidates: [(label: "exact", room: room, log: ExtractionLog())])
        #expect(!forward.recommendation.contains("Warning"), "\(forward.recommendation)")
        let reversedTruth = truth(from: room, reversed: true)
        let single = CaptureComparison.compare(
            truth: reversedTruth, candidates: [(label: "exact", room: room, log: ExtractionLog())])
        #expect(single.recommendation.hasPrefix("No recommendation: only one candidate"))
        #expect(single.recommendation.contains("Warning: exact matched the truth only walked the other way round"))
        let pair = CaptureComparison.compare(
            truth: reversedTruth,
            candidates: [
                (label: "vision", room: room, log: ExtractionLog()),
                (label: "roomplan", room: try scaled(room, by: 1.01), log: ExtractionLog()),
            ])
        #expect(pair.recommendation.hasPrefix("Recommend vision"), "\(pair.recommendation)")
        #expect(pair.recommendation.contains("Warning: vision and roomplan matched"), "\(pair.recommendation)")
    }

    @Test func reportsAMisplacedDoorRatherThanTurningANearSquareRoom() throws {
        // A 4.05 × 4.00 room. Truth has the door on wall-1; the capture put it on wall-2. Turning the match by one wall
        // would pair the doors but cost 4 × 5 cm of wall length, so the walls must win and the door be misplaced.
        let door = { (wallID: String) in
            Opening(id: "door-1", kind: .door, wallID: wallID, offset: 0.5, width: 0.9, sillHeight: 0, height: 2.03)
        }
        let outline = rectangle(width: 4.05, depth: 4).vertices
        let truthRoom = try makeRoom(outline: outline, openings: [door("wall-1")]).validated()
        let captured = try makeRoom(outline: outline, openings: [door("wall-2")]).validated()

        let result = CaptureComparison.compare(
            truth: truth(from: truthRoom), candidates: [(label: "capture", room: captured, log: ExtractionLog())])
        let candidate = try #require(result.candidates.first)
        #expect(candidate.walls.allSatisfy { isClose($0.error ?? 1, 0) })
        #expect(candidate.walls.first { $0.truthLabel == "W1" }?.candidateWallID == "wall-1")
        #expect(candidate.unmatchedTruthOpenings == ["door-1"])
        #expect(candidate.unmatchedCandidateOpenings == ["door-1"])
    }

    @Test func reportsUnmatchedWallWhenCandidateHasFewerWalls() throws {
        let room = try fixtureRoom("living-l-shaped")
        // The notch filled in: a 6 × 5 rectangle, four walls instead of six.
        var filled = room
        filled.outline = rectangle(width: 6, depth: 5).vertices
        filled.walls = Polygon(vertices: filled.outline).edges.enumerated().map {
            Wall(id: "wall-\($0.offset + 1)", start: $0.element.a, end: $0.element.b, height: 2.44)
        }
        filled.openings = []
        filled.mainEntryID = nil
        filled.fixedFeatures = []
        filled = try filled.validated()

        let result = CaptureComparison.compare(
            truth: truth(from: room),
            candidates: [
                (label: "exact", room: room, log: ExtractionLog()),
                (label: "filled", room: filled, log: ExtractionLog()),
            ])
        let candidate = try #require(result.candidates.last)
        #expect(candidate.unmatchedTruthWalls.count == 2)
        #expect(candidate.unmatchedCandidateWalls.isEmpty)
        #expect(candidate.walls.filter { $0.candidateWallID != nil }.count == 4)
        #expect(result.recommendation.contains("filled"))
        #expect(result.recommendation.contains("unmatched"))
        #expect(result.markdown.contains("unmatched"))
    }

    @Test func recommendsTheMoreAccurateCandidate() throws {
        let room = try fixtureRoom("living-rect")
        let result = CaptureComparison.compare(
            truth: truth(from: room, startingAt: 3),
            candidates: [
                (label: "vision", room: try scaled(room, by: 1.01), log: ExtractionLog()),
                (label: "roomplan", room: room, log: ExtractionLog()),
            ])
        #expect(result.recommendation.hasPrefix("Recommend roomplan"), "\(result.recommendation)")
        let vision = try #require(result.candidates.first { $0.label == "vision" })
        #expect(isClose(vision.wallErrors.mean, 0.01 * 4.575, within: 1e-6))
        #expect(isClose(vision.wallErrors.maximum, 0.0488, within: 1e-6))
        // Openings still match: door on the right wall, windows on theirs, and the rectangle is not turned 180°.
        #expect(vision.openings.allSatisfy { $0.candidateOpeningID != nil })
    }

    @Test func declinesToRecommendWhenDifferenceIsWithinFiveMillimeters() throws {
        let room = try fixtureRoom("living-rect")
        let result = CaptureComparison.compare(
            truth: truth(from: room, startingAt: 3),
            candidates: [
                (label: "vision", room: try scaled(room, by: 1.0005), log: ExtractionLog()),
                (label: "roomplan", room: room, log: ExtractionLog()),
            ])
        #expect(!result.recommendation.hasPrefix("Recommend"), "\(result.recommendation)")
        #expect(result.recommendation.contains("5 mm"))
    }

    @Test func countsWarningsAndCompletenessFromTheLog() throws {
        let room = try fixtureRoom("office-small")
        let log = ExtractionLog(
            entries: [.warning("ceiling", "no ceiling plane"), .info("wall-1", "built"), .warning("outline", "x")],
            isComplete: false)
        let result = CaptureComparison.compare(
            truth: truth(from: room), candidates: [(label: "vision", room: room, log: log)])
        #expect(result.candidates[0].warningCount == 2)
        #expect(!result.candidates[0].isComplete)
    }

    @Test func markdownGivesErrorsInMillimetersAndSixteenths() throws {
        let room = try fixtureRoom("living-rect")
        let result = CaptureComparison.compare(
            truth: truth(from: room, startingAt: 3),
            candidates: [(label: "vision", room: try scaled(room, by: 1.01), log: ExtractionLog())])
        // Wall W2 (4.88 m) comes out 48.8 mm long: 30.74 sixteenths of an inch, so 1 15/16 in.
        #expect(result.markdown.contains("+48.8 mm"))
        #expect(result.markdown.contains("+1 15/16 in"))
        #expect(result.markdown.contains("| vision |"))
    }

    @Test func formatsSixteenths() {
        #expect(CaptureComparison.sixteenths(0) == "0 in")
        #expect(CaptureComparison.sixteenths(0.0254) == "+1 in")
        #expect(CaptureComparison.sixteenths(-0.0254 * 5 / 16) == "−5/16 in")
        #expect(CaptureComparison.sixteenths(0.0254 * (2 + 3.0 / 16)) == "+2 3/16 in")
    }
}
