import Foundation
import Testing

@testable import AtelierCore

/// A wall's inside face around its openings, and its image coordinates (decision 840).
struct WallFacesTests {
    static let rooms: [String] = FixtureCatalog(root: fixturesRoot).rooms()

    /// `living-rect` with `openings` on `wall-1` (4.88 m long, 2.44 m high) in place of its own.
    private func wallOne(_ openings: [Opening]) throws -> (Room, Wall) {
        var room = try FixtureCatalog(root: fixturesRoot).room("living-rect")
        room.openings = openings
        let wall = try #require(room.wall("wall-1"))
        return (room, wall)
    }

    private func opening(
        _ id: String, _ kind: Opening.Kind = .window, offset: Double, width: Double, sill: Double, height: Double
    ) -> Opening {
        Opening(id: id, kind: kind, wallID: "wall-1", offset: offset, width: width, sillHeight: sill, height: height)
    }

    private func covers(_ faces: [WallFace], _ along: Double, _ height: Double) -> Bool {
        faces.contains { $0.along.contains(along) && $0.height.contains(height) }
    }

    @Test func aWallWithoutOpeningsIsOneFace() throws {
        let (room, wall) = try wallOne([])
        let faces = WallFaces.rectangles(of: wall, in: room, height: 2.4, margin: 0.08)
        #expect(faces == [WallFace(along: 0...wall.length, height: 0...2.4)])
    }

    @Test func aDoorLeavesAGapFromTheFloor() throws {
        let (room, wall) = try wallOne([opening("door-1", .door, offset: 1.0, width: 0.9, sill: 0, height: 2.0)])
        let faces = WallFaces.rectangles(of: wall, in: room, height: 2.4, margin: 0.08)
        #expect(!covers(faces, 1.45, 1.0))
        #expect(covers(faces, 0.5, 1.0))
        #expect(covers(faces, 1.45, 2.2))
        #expect(covers(faces, 2.5, 1.0))
        let edges = Set(faces.flatMap { [$0.along.lowerBound, $0.along.upperBound] })
        #expect(edges.contains { isClose($0, 0.92) })
        #expect(edges.contains { isClose($0, 1.98) })
        #expect(faces.contains { isClose($0.height.lowerBound, 2.08) })
        #expect(!covers(faces, 1.45, 2.05))
    }

    @Test func aWindowKeepsTheWallUnderItsSill() throws {
        let (room, wall) = try wallOne([opening("window-1", offset: 1.5, width: 1.2, sill: 0.9, height: 1.2)])
        let faces = WallFaces.rectangles(of: wall, in: room, height: 2.4, margin: 0.08)
        #expect(covers(faces, 2.1, 0.5))
        #expect(!covers(faces, 2.1, 0.85))
        #expect(covers(faces, 2.1, 2.3))
    }

    static let marginCases: [(String, Double)] = rooms.flatMap { room in [0, 0.08, 0.5].map { (room, $0) } }

    @Test(arguments: marginCases)
    func facesNeverOverlapAndCoverTheRest(room name: String, margin: Double) throws {
        let room = try FixtureCatalog(root: fixturesRoot).room(name).validated()
        for wall in room.walls {
            let height = wall.height
            let faces = WallFaces.rectangles(of: wall, in: room, height: height, margin: margin)
            for face in faces {
                #expect(face.along.lowerBound < face.along.upperBound)
                #expect(face.height.lowerBound < face.height.upperBound)
            }
            for (index, a) in faces.enumerated() {
                for b in faces.dropFirst(index + 1) {
                    let alongOverlap =
                        min(a.along.upperBound, b.along.upperBound) - max(a.along.lowerBound, b.along.lowerBound)
                    let heightOverlap =
                        min(a.height.upperBound, b.height.upperBound) - max(a.height.lowerBound, b.height.lowerBound)
                    #expect(alongOverlap <= 1e-9 || heightOverlap <= 1e-9, "\(name) \(wall.id)")
                }
            }
            let area = faces.reduce(0) {
                $0 + ($1.along.upperBound - $1.along.lowerBound) * ($1.height.upperBound - $1.height.lowerBound)
            }
            let gaps = room.openings.filter { $0.wallID == wall.id }.map { opening in
                let low = max(0, opening.offset - margin)
                let high = min(wall.length, opening.offset + opening.width + margin)
                let bottom = max(0, opening.sillHeight > 1e-6 ? opening.sillHeight - margin : 0)
                let top = min(height, opening.sillHeight + opening.height + margin)
                return (low...max(low, high), bottom...max(bottom, top))
            }
            #expect(isClose(area, wall.length * height - unionArea(gaps), within: 1e-9), "\(name) \(wall.id)")
        }
    }

    /// The area of the union of rectangles, on a grid of their own edges.
    private func unionArea(_ rectangles: [(ClosedRange<Double>, ClosedRange<Double>)]) -> Double {
        let xs = Set(rectangles.flatMap { [$0.0.lowerBound, $0.0.upperBound] }).sorted()
        let ys = Set(rectangles.flatMap { [$0.1.lowerBound, $0.1.upperBound] }).sorted()
        var area = 0.0
        for (x0, x1) in zip(xs, xs.dropFirst()) {
            for (y0, y1) in zip(ys, ys.dropFirst()) {
                let x = (x0 + x1) / 2
                let y = (y0 + y1) / 2
                if rectangles.contains(where: { $0.0.contains(x) && $0.1.contains(y) }) {
                    area += (x1 - x0) * (y1 - y0)
                }
            }
        }
        return area
    }

    @Test func marginsThatMeetOrPassTheWallLeaveNoSliver() throws {
        let tiny = 1e-6
        func thinnest(_ faces: [WallFace]) -> Double {
            faces.map {
                min($0.along.upperBound - $0.along.lowerBound, $0.height.upperBound - $0.height.lowerBound)
            }.min() ?? .infinity
        }
        // Two windows 0.1 m apart: their grown gaps meet, so no strip stands between them.
        let (twoRoom, twoWall) = try wallOne([
            opening("window-1", offset: 1.0, width: 1.0, sill: 0.9, height: 1.2),
            opening("window-2", offset: 2.1, width: 1.0, sill: 0.9, height: 1.2),
        ])
        let two = WallFaces.rectangles(of: twoWall, in: twoRoom, height: 2.44, margin: 0.08)
        #expect(!covers(two, 2.05, 1.5))
        #expect(thinnest(two) > tiny)
        // An opening 0.05 m from the wall's end: no strip at the end.
        let (endRoom, endWall) = try wallOne([
            opening("door-1", .door, offset: 4.88 - 0.95, width: 0.9, sill: 0, height: 2.0)
        ])
        let end = WallFaces.rectangles(of: endWall, in: endRoom, height: 2.44, margin: 0.08)
        #expect(!covers(end, 4.86, 1.0))
        #expect(end.allSatisfy { $0.along.upperBound <= 4.88 + 1e-12 })
        #expect(thinnest(end) > tiny)
        // A head 0.05 m under the ceiling: no strip over it.
        let (headRoom, headWall) = try wallOne([
            opening("door-1", .door, offset: 1.0, width: 0.9, sill: 0, height: 2.39)
        ])
        let head = WallFaces.rectangles(of: headWall, in: headRoom, height: 2.44, margin: 0.08)
        #expect(!covers(head, 1.45, 2.42))
        #expect(head.allSatisfy { $0.height.upperBound <= 2.44 + 1e-12 })
        // A wall that is all opening.
        let (allRoom, allWall) = try wallOne([
            opening("passage-1", .passage, offset: 0, width: 4.88, sill: 0, height: 2.44)
        ])
        #expect(WallFaces.rectangles(of: allWall, in: allRoom, height: 2.44, margin: 0.08) == [])
        // A wall shorter than twice the margin, with an opening in it.
        let (shortRoom, shortWall) = try wallOne([opening("window-1", offset: 0, width: 4.88, sill: 0.9, height: 1)])
        let short = WallFaces.rectangles(
            of: shortWall, in: shortRoom, height: 2.44, margin: 0.08, extent: 2.0...2.1)
        #expect(short.allSatisfy { $0.along == 2.0...2.1 })
        #expect(short.count == 2)
    }

    @Test func anExtentPastTheEndsWidensTheEndFaces() throws {
        let (room, wall) = try wallOne([opening("window-1", offset: 1.5, width: 1.2, sill: 0.9, height: 1.2)])
        let faces = WallFaces.rectangles(
            of: wall, in: room, height: 2.44, margin: 0.08, extent: -0.06...(wall.length + 0.06))
        #expect(faces.first?.along.lowerBound == -0.06)
        #expect(faces.map(\.along.upperBound).max() == wall.length + 0.06)
    }

    @Test func stReadsUnmirroredFromInside() {
        let atEnd = WallFaces.st(along: 4, height: 0, length: 4, wallHeight: 2.4, quarterTurns: 0)
        #expect(isClose(atEnd.s, 0) && isClose(atEnd.t, 0))
        let atStart = WallFaces.st(along: 0, height: 2.4, length: 4, wallHeight: 2.4, quarterTurns: 0)
        #expect(isClose(atStart.s, 1) && isClose(atStart.t, 1))
        let turned = WallFaces.coordinate(u: 0.25, v: 0.5, quarterTurns: 1)
        #expect(isClose(turned.s, 0.5) && isClose(turned.t, 0.25))
        let beyond = WallFaces.st(along: -0.06, height: 3, length: 4, wallHeight: 2.4, quarterTurns: 0)
        #expect(isClose(beyond.s, 1) && isClose(beyond.t, 1))
        let past = WallFaces.st(along: 4.06, height: -1, length: 4, wallHeight: 2.4, quarterTurns: 0)
        #expect(isClose(past.s, 0) && isClose(past.t, 0))
    }
}
