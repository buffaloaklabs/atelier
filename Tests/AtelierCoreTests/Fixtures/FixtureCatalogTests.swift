import Foundation
import Testing

@testable import AtelierCore

struct FixtureCatalogTests {
    private let catalog = FixtureCatalog(root: fixturesRoot)

    @Test func listsAllTwelveRooms() {
        #expect(
            catalog.rooms() == [
                "bedroom-bay", "bedroom-closet-shelves", "bedroom-closets", "bedroom-rect", "dining-cabinets",
                "dining-french", "dining-rect", "living-dining-open", "living-l-shaped", "living-narrow", "living-rect",
                "office-small",
            ])
    }

    @Test func everyRoomLoadsAndValidates() throws {
        for name in catalog.rooms() {
            let room = try catalog.room(name)
            #expect(room.id == name)
            #expect(room.outlinePolygon.isCounterclockwiseFromAbove)
            #expect(try room.validated() == room)
            let raw = try ContractCoding.decoder.decode(Room.self, from: Data(contentsOf: catalog.roomURL(name)))
            #expect(raw == room, "\(name) is not stored in its validated form")
        }
    }

    @Test func everyLayoutLoadsWithTypicalFurnitureSizes() throws {
        var count = 0
        for room in catalog.rooms() {
            for variant in catalog.layouts(forRoom: room) {
                let layout = try catalog.layout(room: room, variant: variant)
                #expect(layout.roomID == room)
                #expect(layout.rationale?.isEmpty == false, "\(room)/\(variant) should say what it shows")
                for item in layout.items {
                    let typical = item.kind.typicalSize
                    #expect(
                        typical.width.contains(item.size.width) && typical.depth.contains(item.size.depth)
                            && typical.height.contains(item.size.height),
                        "\(room)/\(variant) \(item.id) \(item.size)")
                }
                count += 1
            }
        }
        #expect(count >= 30)
    }

    @Test func everyHingedDoorIsAnnotated() throws {
        for name in catalog.rooms() {
            for opening in try catalog.room(name).openings where opening.kind == .door || opening.kind == .closetDoor {
                #expect(opening.swing != nil, "\(name) \(opening.id)")
            }
        }
    }

    @Test func lShapedRoomHasSixWallsAndArea25() throws {
        let room = try catalog.room("living-l-shaped")
        #expect(room.walls.count == 6)
        #expect(isClose(room.outlinePolygon.area, 25.0))
    }

    @Test func bayRoomHasNonAxisAlignedWalls() throws {
        let room = try catalog.room("bedroom-bay")
        let diagonal = room.walls.filter { wall in
            let direction = (wall.end - wall.start).normalized
            return abs(direction.x) > 0.1 && abs(direction.z) > 0.1
        }
        #expect(diagonal.count == 2)
    }

    @Test func unknownRoomIsANamedError() {
        #expect {
            try catalog.room("ballroom")
        } throws: { error in
            String(describing: error).contains("ballroom")
        }
    }

    @Test func roomWithNoLayoutsListsNone() {
        #expect(catalog.layouts(forRoom: "ballroom").isEmpty)
    }

    @Test func layoutsAreListedAndLoadedPerRoom() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: directory) }
        let roomsDirectory = directory.appendingPathComponent("rooms")
        let layoutsDirectory = directory.appendingPathComponent("layouts/sample")
        try FileManager.default.createDirectory(at: roomsDirectory, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: layoutsDirectory, withIntermediateDirectories: true)
        var room = Samples.room
        room.id = "sample"
        var layout = Samples.layout
        layout.roomID = "sample"
        try ContractCoding.encoder.encode(room).write(to: roomsDirectory.appendingPathComponent("sample.room.json"))
        try ContractCoding.encoder.encode(layout).write(to: layoutsDirectory.appendingPathComponent("good.layout.json"))

        let temporary = FixtureCatalog(root: directory)
        #expect(temporary.layouts(forRoom: "sample") == ["good"])
        #expect(try temporary.layout(room: "sample", variant: "good") == layout)
    }

    @Test func defaultRootIsFoundByWalkingUp() throws {
        let located = try #require(FixtureCatalog.locateRoot(environment: [:], startingAt: fixturesRoot))
        #expect(located.standardizedFileURL == fixturesRoot.standardizedFileURL)
        let overridden = FixtureCatalog.locateRoot(environment: ["ATELIER_FIXTURES_DIR": "/tmp/elsewhere"])
        #expect(overridden?.path == "/tmp/elsewhere")
    }

    @Test func theSearchStopsAtTheFilesystemRoot() throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(
            "no-fixtures-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        // A directory URL, as the current directory's is, whose parent at the root reads as `/..`.
        #expect(FixtureCatalog.locateRoot(environment: [:], startingAt: directory) == nil)
        #expect(
            FixtureCatalog.locateRoot(environment: [:], startingAt: URL(fileURLWithPath: "/", isDirectory: true)) == nil
        )
    }

    /// The made-up pieces, sized against `living-rect/good` (decision 305; the plan's ruling 7).
    @Test func theFixturePiecesAreMadeUp() throws {
        let list = try catalog.pieces()
        #expect(
            list.pieces.map(\.id) == [
                "harbor-sofa", "grand-sofa", "long-haul-sofa", "reading-lounge-chair", "paper-shade-lamp",
            ])
        #expect(
            list.pieces.map(\.size) == [
                ItemSize(width: 2.134, depth: 0.94, height: 0.838), ItemSize(width: 2.743, depth: 0.94, height: 0.838),
                ItemSize(width: 3.81, depth: 0.94, height: 0.813), ItemSize(width: 0.813, depth: 0.864, height: 0.787),
                ItemSize(width: 0.305, depth: 0.305, height: 0.61),
            ])
        #expect(list.pieces.map(\.status) == [.considering, .considering, .considering, .owned, .chosen])
        for piece in list.pieces {
            #expect(piece.maker == "Made-up Maker")
            #expect(piece.productURL?.hasPrefix("https://example.com/") == true)
            #expect(piece.modelFile == nil)
        }
    }
}
