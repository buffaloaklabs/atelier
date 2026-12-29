import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Matching an updated room's walls and openings to the old room's (decision 1042).
struct RoomCorrespondenceTests {
    private let importer = MagicPlanImporter(capturedAt: Date(timeIntervalSince1970: 1_790_000_000))

    /// The before and after rooms of the made-up pair, as the importer finds them.
    private func pair() throws -> (before: Room, after: Room) {
        let pair = try SyntheticMagicPlanUpdate.pair(of: try fixtureCatalog.room("living-rect").validated())
        let before = try importer.importPlan(planXML: Data(pair.before.planXML().utf8)).rooms[0].extracted.room
        let after = try importer.importPlan(planXML: Data(pair.after.planXML().utf8)).rooms[0].extracted.room
        return (try before.validated(), try after.validated())
    }

    private func wall(_ id: String, _ a: (Double, Double), _ b: (Double, Double)) -> Wall {
        Wall(id: id, start: Vec2(x: a.0, z: a.1), end: Vec2(x: b.0, z: b.1), height: 2.5)
    }

    /// The wall of `room` along the line x = `x` (or z = `z`).
    private func wallAlong(_ room: Room, x: Double? = nil, z: Double? = nil) -> [Wall] {
        room.walls.filter { wall in
            if let x { return abs(wall.start.x - x) < 1e-6 && abs(wall.end.x - x) < 1e-6 }
            if let z { return abs(wall.start.z - z) < 1e-6 && abs(wall.end.z - z) < 1e-6 }
            return false
        }
    }

    // MARK: Walls, pair by pair

    @Test func identicalWallsPairOneToOne() {
        let walls = [wall("wall-1", (0, 0), (0, 4)), wall("wall-2", (0, 4), (5, 4))]
        let pairs = RoomCorrespondence.wallPairs(old: walls, new: walls)
        #expect(Set(pairs.map { "\($0.old)>\($0.new)" }) == ["wall-1>wall-1", "wall-2>wall-2"])
    }

    @Test func aWallMovedAFewCentimetersPairs() {
        let pairs = RoomCorrespondence.wallPairs(
            old: [wall("wall-1", (0, 0), (0, 4))], new: [wall("n", (-0.04, 0), (-0.04, 4))])
        #expect(pairs.map(\.new) == ["n"])
        #expect(
            RoomCorrespondence.wallPairs(
                old: [wall("wall-1", (0, 0), (0, 4))], new: [wall("n", (-0.20, 0), (-0.20, 4))]
            ).isEmpty)
    }

    @Test func aWallTurnedSlightlyPairsAndOneTurnedFarDoesNot() {
        let old = [wall("wall-1", (0, 0), (0, 4))]
        // 1.5° about its middle: each end 5 cm off the old line.
        let small = 2 * tan(1.5 * Double.pi / 180)
        #expect(RoomCorrespondence.wallPairs(old: old, new: [wall("n", (-small, 0), (small, 4))]).count == 1)
        let far = 2 * tan(12 * Double.pi / 180)
        #expect(RoomCorrespondence.wallPairs(old: old, new: [wall("n", (-far, 0), (far, 4))]).isEmpty)
    }

    @Test func aReversedWallPairsAndKeepsAPointsPlace() throws {
        let pairs = RoomCorrespondence.wallPairs(
            old: [wall("wall-1", (0, 0), (0, 4))], new: [wall("n", (0, 4.1), (0, -0.1))])
        #expect(pairs.count == 1 && abs(pairs[0].overlap - 4) < 1e-9)
    }

    @Test func aShortOverlapDoesNotPair() {
        let pairs = RoomCorrespondence.wallPairs(
            old: [wall("wall-1", (0, 0), (0, 4))], new: [wall("n", (0, 3.5), (0, 8))])
        #expect(pairs.isEmpty)
    }

    // MARK: Rooms

    @Test func identicalRoomsKeepEveryName() throws {
        let (before, _) = try pair()
        let match = RoomCorrespondence.make(old: before, new: before)
        #expect(match.shift == .zero)
        #expect(match.aligned.walls.map(\.id) == before.walls.map(\.id))
        #expect(match.aligned.openings.map(\.id) == before.openings.map(\.id))
        #expect(match.removedOpenings.isEmpty && match.addedOpenings.isEmpty)
        #expect(before.walls.allSatisfy { match.isOneToOne($0.id) })
    }

    @Test func theUpdatedRoomComesIntoTheOldFrame() throws {
        let (before, after) = try pair()
        let match = RoomCorrespondence.make(old: before, new: after)
        #expect(abs(match.shift.x + 0.04) < 1e-9 && abs(match.shift.z) < 1e-9)
        #expect(match.aligned.outline.map(\.x).min().map { abs($0 + 0.04) < 1e-9 } == true)
        #expect(match.aligned.provenance.worldFromRoom == before.provenance.worldFromRoom)
    }

    @Test func aMovedWallKeepsItsID() throws {
        let (before, after) = try pair()
        let match = RoomCorrespondence.make(old: before, new: after)
        let west = try #require(wallAlong(before, x: 0).first)
        let movedWest = try #require(wallAlong(match.aligned, x: -0.04).first)
        #expect(movedWest.id == west.id)
        #expect(match.isOneToOne(west.id))
    }

    @Test func aSplitWallGivesTheLargerPieceItsIDAndTheOtherTheNextNumber() throws {
        let (before, after) = try pair()
        let match = RoomCorrespondence.make(old: before, new: after)
        let south = try #require(wallAlong(before, z: 4.88).first)
        let pieces = try #require(match.wallSources[south.id])
        #expect(pieces.count == 2)
        let west = try #require(wallAlong(match.aligned, z: 4.88).first)
        let east = try #require(wallAlong(match.aligned, z: 4.98).first)
        #expect(west.id == south.id)
        #expect(Set(pieces) == [west.id, east.id])
        #expect(east.id.hasPrefix("wall-") && !before.walls.contains { $0.id == east.id })
        #expect(!match.isOneToOne(south.id))
        // A point on the old wall's east part lands on the east piece, at the same place in the room.
        let point = south.segment.point(at: 0.5)
        let projected = try #require(match.project(wallID: south.id, offset: 0.5, in: before))
        #expect(projected.wallID == (point.x > 2.2 ? east.id : west.id))
        let landed = try #require(match.aligned.wall(projected.wallID)).segment.point(at: projected.offset)
        #expect(abs(landed.x - point.x) < 1e-6)
        // Every new wall's number is above every old one's.
        let numbers = before.walls.compactMap { RoomCorrespondence.number(in: $0.id, kind: "wall") }
        let fresh = match.aligned.walls.map(\.id).filter { id in !before.walls.contains { $0.id == id } }
        #expect(fresh.allSatisfy { (RoomCorrespondence.number(in: $0, kind: "wall") ?? 0) > numbers.max()! })
    }

    @Test func mergedWallsTakeTheLongerSourcesIDAndProjectTheOther() throws {
        let (before, after) = try pair()
        // The other way round: the after room's two south pieces become the before room's one wall.
        let match = RoomCorrespondence.make(old: after, new: before)
        let westPiece = try #require(wallAlong(after, z: 4.88).first)
        let eastPiece = try #require(wallAlong(after, z: 4.98).first)
        let merged = try #require(wallAlong(match.aligned, z: 4.88).first)
        #expect(merged.id == westPiece.id)
        #expect(Set(match.wallTargets[merged.id] ?? []) == [westPiece.id, eastPiece.id])
        let projected = try #require(match.project(wallID: eastPiece.id, offset: 0.3, in: after))
        #expect(projected.wallID == merged.id)
        let point = eastPiece.segment.point(at: 0.3)
        let landed = merged.segment.point(at: projected.offset)
        #expect(abs(landed.x - point.x) < 1e-6)
        #expect(!match.isOneToOne(westPiece.id) && !match.isOneToOne(eastPiece.id))
    }

    @Test func aWallWithNoPartnerProjectsNowhere() throws {
        let (before, after) = try pair()
        let match = RoomCorrespondence.make(old: after, new: before)
        let jog = try #require(after.walls.first { abs($0.start.x - $0.end.x) < 1e-6 && abs($0.length - 0.1) < 1e-6 })
        #expect(match.wallSources[jog.id] == nil)
        #expect(match.project(wallID: jog.id, offset: 0.05, in: after) == nil)
    }

    // MARK: Openings

    @Test func openingsMatchByUIDAndAddedOnesNumberAbove() throws {
        let (before, after) = try pair()
        let match = RoomCorrespondence.make(old: before, new: after)
        let door = try #require(before.openings.first { $0.kind == .door })
        #expect(match.matchedOpenings.contains(door.id))
        #expect(match.removedOpenings.allSatisfy { id in before.opening(id)?.kind == .window })
        #expect(match.matchedOpenings.count == 2 && match.removedOpenings.count == 1)
        #expect(match.addedOpenings == ["door-2"])
        #expect(match.matchedByPosition.isEmpty)
        #expect(Set(match.aligned.openings.map(\.id)) == Set(match.matchedOpenings + match.addedOpenings))
        for opening in match.aligned.openings { #expect(match.aligned.wall(opening.wallID) != nil) }
    }

    @Test func olderOpeningsWithoutUIDsMatchByPosition() throws {
        let (before, _) = try pair()
        var older = before
        for index in older.openings.indices { older.openings[index].sourceUID = nil }
        let match = RoomCorrespondence.make(old: older, new: before)
        #expect(match.matchedOpenings == before.openings.map(\.id))
        #expect(match.matchedByPosition == Set(before.openings.map(\.id)))
        #expect(match.addedOpenings.isEmpty)
    }

    // MARK: Decision 1059

    @Test func aWindowMovedFarAlongItsWallDoesNotReFrameTheRoom() throws {
        let (before, _) = try pair()
        // A room whose only opening with a uid is its west window, moved 40 cm along its wall; the walls unchanged.
        var old = before
        let window = try #require(old.openings.first { $0.kind == .window && abs($0.segment(in: old)!.a.x) < 1e-6 })
        old.openings = [window]
        var new = old
        new.openings[0].offset += 0.40
        new.openings[0].id = "window-raw"
        let match = RoomCorrespondence.make(old: old, new: new)
        #expect(match.alignment == .floor && match.shift == .zero)
        #expect(match.aligned.walls.map(\.id) == old.walls.map(\.id))
        #expect(old.walls.allSatisfy { match.isOneToOne($0.id) })
        #expect(match.matchedOpenings == [window.id])
    }

    /// The room moved 20 cm on its floor: the walls across the slide are out of reach by the floor's frame, and the
    /// openings bring every one back (decision 1956).
    @Test(arguments: [0.2, -0.2, 0.29])
    func aRoomMovedALittleOnItsFloorKeepsEveryWall(slide: Double) throws {
        let (before, _) = try pair()
        var after = before
        var matrix = try #require(after.provenance.worldFromRoom)
        matrix[12] += slide
        after.provenance.worldFromRoom = matrix
        let match = RoomCorrespondence.make(old: before, new: after)
        #expect(match.alignment == .openings && match.shift.length < 1e-9)
        #expect(match.aligned.walls.map(\.id) == before.walls.map(\.id))
        #expect(before.walls.allSatisfy { match.isOneToOne($0.id) })
    }

    /// The west wall really moved 20 cm out, its window with it: a wall gone and a wall new, whether the other walls'
    /// openings say that the room stayed or none does (decision 1956).
    @Test(arguments: [true, false])
    func aWallThatReallyMovedIsNotTheRoomMoved(othersNamed: Bool) throws {
        let (before, _) = try pair()
        let west = try #require(wallAlong(before, x: 0).first)
        var old = before
        if !othersNamed {
            for index in old.openings.indices where old.openings[index].wallID != west.id {
                old.openings[index].sourceUID = nil
            }
        }
        #expect(old.openings.contains { $0.wallID == west.id && $0.sourceUID != nil })
        func moved(_ point: Vec2) -> Vec2 { abs(point.x) < 1e-6 ? Vec2(x: point.x - 0.2, z: point.z) : point }
        var new = old
        new.outline = new.outline.map(moved)
        for index in new.walls.indices {
            let wall = new.walls[index]
            new.walls[index].start = moved(wall.start)
            new.walls[index].end = moved(wall.end)
            guard wall.id != west.id, abs(wall.start.x) < 1e-6 else { continue }
            for opening in new.openings.indices where new.openings[opening].wallID == wall.id {
                new.openings[opening].offset += 0.2
            }
        }
        let match = RoomCorrespondence.make(old: old, new: try new.validated())
        #expect(match.alignment == .floor && match.shift == .zero)
        #expect(match.wallSources[west.id] == nil)
        #expect(!match.aligned.walls.contains { $0.id == west.id })
        #expect(old.walls.filter { $0.id != west.id }.allSatisfy { match.isOneToOne($0.id) })
    }

    /// The two faces of a thin partition are as near each other as a wall and itself moved (decision 1575).
    @Test func eachFaceOfAThinPartitionPairsWithItselfAlone() throws {
        let room = try PartitionSample.room()
        let faces = try PartitionSample.faces(of: room)
        #expect(faces.west != faces.east)
        let match = RoomCorrespondence.make(old: room, new: room)
        #expect(room.walls.allSatisfy { match.isOneToOne($0.id) }, "\(match.wallSources)")
        // A plan that starts its outline at any other corner gives each face its own ID all the same.
        for start in 1..<room.outline.count {
            let turned = try PartitionSample.room(startingAt: start)
            let aligned = RoomCorrespondence.make(old: room, new: turned).aligned
            #expect(try PartitionSample.faces(of: aligned) == faces, "starting at corner \(start)")
        }
    }
}

/// A made-up room, 5 m by 4 m, with a partition 0.11 m thick and 1.2 m long standing out from its north wall.
enum PartitionSample {
    static func room(startingAt start: Int = 0) throws -> Room {
        let corners = [
            Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: 5, z: 4), Vec2(x: 5, z: 0), Vec2(x: 2.11, z: 0),
            Vec2(x: 2.11, z: 1.2), Vec2(x: 2, z: 1.2), Vec2(x: 2, z: 0),
        ]
        let outline = Array(corners[start...] + corners[..<start])
        let walls = outline.indices.map { index in
            Wall(
                id: "wall-\(index + 1)", start: outline[index], end: outline[(index + 1) % outline.count], height: 2.5)
        }
        return try Room(
            id: "made-up-den", name: "Made-up Den", roomType: .other, outline: outline, ceilingHeight: 2.5,
            walls: walls, openings: [], fixedFeatures: [],
            provenance: CaptureProvenance(source: .handAuthored, capturedAt: Date(timeIntervalSince1970: 1_790_000_000))
        ).validated()
    }

    /// The IDs of the partition's two long faces in `room`.
    static func faces(of room: Room) throws -> (west: String, east: String) {
        func face(_ x: Double) throws -> String {
            try #require(room.walls.first { abs($0.start.x - x) < 1e-6 && abs($0.end.x - x) < 1e-6 }).id
        }
        return (try face(2), try face(2.11))
    }
}
