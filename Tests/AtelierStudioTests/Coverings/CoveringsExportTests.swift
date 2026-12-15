import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// `CoveringsExport`: a layout's proposed coverings by MagicPlan uid (decision 898). Made-up rooms and uids.
struct CoveringsExportTests {
    private func room() throws -> Room {
        var room = try fixtureCatalog.room("living-rect").validated()
        for index in room.openings.indices { room.openings[index].sourceUID = "example-uid-\(room.openings[index].id)" }
        room.schemaVersion = room.lowestSchemaVersion
        return room
    }

    private func layout(_ coverings: [OpeningCovering]?, in room: Room) throws -> Layout {
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        layout.proposedCoverings = coverings
        return try layout.validated(in: room)
    }

    private func covering(_ type: CoveringType, mount: CoveringMount? = nil, length: DraperyLength? = nil)
        -> WindowCovering
    {
        WindowCovering(type: type, mount: mount, material: "Example Linen", length: length, source: .lab)
    }

    private func make(_ coverings: [OpeningCovering]?, in room: Room) throws -> CoveringsExport? {
        CoveringsExport.make(room: room, layout: try layout(coverings, in: room), variant: "good")
    }

    @Test func aLayoutWithNoProposalsExportsNothing() throws {
        let room = try room()
        #expect(try make(nil, in: room) == nil)
    }

    @Test func eachProposalIsKeyedByItsUIDWithItsExtent() throws {
        let room = try room()
        let window = try #require(room.openings.first { $0.kind == .window })
        let wall = try #require(room.wall(window.wallID))
        let proposed = [
            OpeningCovering(openingID: window.id, covering: covering(.honeycomb, mount: .inside))
        ]
        let export = try #require(try make(proposed, in: room))
        #expect(export.schemaVersion == 1 && export.units == "meters" && export.variant == "good")
        #expect(export.room == .init(id: room.id, name: room.name))
        let entry = try #require(export.openings.first)
        #expect(entry.uid == "example-uid-\(window.id)" && entry.openingID == window.id)
        #expect(entry.wall == wall.id && abs(entry.wallLength - wall.length) < 1e-9)
        let extent = try #require(entry.covering.extent)
        #expect(extent.from == window.offset && extent.to == window.offset + window.width)
        #expect(extent.bottom == window.sillHeight && extent.top == window.sillHeight + window.height)
        #expect(entry.covering.conflicts.isEmpty)
        #expect(export.unplaced.isEmpty)
    }

    @Test func anOutsideMountTakesTheAllowancesAndADraperyItsStacks() throws {
        let room = try room()
        let window = try #require(room.openings.first { $0.kind == .window })
        let outside = try #require(CoveringExtent.of(covering(.roller, mount: .outside), on: window, in: room))
        #expect(abs(outside.from - (window.offset - 0.0762)) < 1e-9)
        #expect(abs(outside.to - (window.offset + window.width + 0.0762)) < 1e-9)
        #expect(outside.top <= window.sillHeight + window.height + 0.1016 + 1e-9)
        let floor = try #require(CoveringExtent.of(covering(.drapery, length: .floor), on: window, in: room))
        let stack = max(0.15, window.width * 0.25)
        #expect(abs(floor.from - (window.offset - stack)) < 1e-9 && floor.bottom == 0)
        let sill = try #require(CoveringExtent.of(covering(.drapery, length: .sill), on: window, in: room))
        #expect(sill.bottom == window.sillHeight)
        #expect(CoveringExtent.of(covering(.none), on: window, in: room) == nil)
    }

    @Test func aDraperyThatWouldCrossANeighborOrAWallEndIsAConflict() throws {
        var room = try room()
        var window = try #require(room.openings.first { $0.kind == .window })
        // Put a made-up neighbor right beside the window, on the same wall, and the window near the wall's start.
        let wall = try #require(room.wall(window.wallID))
        window.offset = 0.05
        window.width = 0.8
        let neighbor = Opening(
            id: "window-neighbor", kind: .window, wallID: wall.id, offset: 1.0, width: 0.8,
            sillHeight: window.sillHeight,
            height: window.height, sourceUID: "example-uid-neighbor")
        room.openings.removeAll { $0.wallID == wall.id }
        room.openings += [window, neighbor]
        let extent = try #require(CoveringExtent.of(covering(.drapery, length: .floor), on: window, in: room))
        let conflicts = CoveringsExport.conflicts(of: extent, for: window, in: room, wallLength: wall.length)
        #expect(conflicts.contains { $0.kind == .wallStart && $0.overlap > 0.09 })
        let crossed = try #require(conflicts.first { $0.kind == .neighboringOpening })
        #expect(crossed.openingID == "window-neighbor" && crossed.uid == "example-uid-neighbor")
        #expect(crossed.overlap > 0)
        // A frame that only touches the extent is no conflict.
        let touching = CoveringExtent(from: 0.85, to: 1.0, bottom: window.sillHeight, top: window.sillHeight + 0.5)
        #expect(CoveringsExport.conflicts(of: touching, for: window, in: room, wallLength: wall.length).isEmpty)
    }

    @Test func aProposalForAnOpeningWithNoUIDIsListedAsUnplaced() throws {
        var room = try room()
        let window = try #require(room.openings.first { $0.kind == .window })
        let index = try #require(room.openings.firstIndex { $0.id == window.id })
        room.openings[index].sourceUID = nil
        room.schemaVersion = room.lowestSchemaVersion
        let proposed = [OpeningCovering(openingID: window.id, covering: covering(.roman))]
        let export = try #require(try make(proposed, in: room))
        #expect(export.openings.isEmpty)
        #expect(export.unplaced.map(\.openingID) == [window.id])
    }

    @Test func aLayeredDraperyGetsItsOwnLayerAndNoneHasNoExtent() throws {
        let room = try room()
        let windows = room.openings.filter { $0.kind == .window }
        try #require(windows.count >= 2)
        let proposed = [
            OpeningCovering(
                openingID: windows[0].id, covering: covering(.honeycomb), over: covering(.drapery, length: .floor)),
            OpeningCovering(openingID: windows[1].id, covering: covering(.none)),
        ]
        let export = try #require(try make(proposed, in: room))
        #expect(export.openings[0].over?.type == .drapery && export.openings[0].over?.extent != nil)
        #expect(export.openings[1].covering.type == .none && export.openings[1].covering.extent == nil)
    }

    @Test func theFileIsWrittenUnderExportsCoveringsAndReadsBack() throws {
        let room = try room()
        let window = try #require(room.openings.first { $0.kind == .window })
        let proposed = [OpeningCovering(openingID: window.id, covering: covering(.woodBlind, mount: .outside))]
        let export = try #require(try make(proposed, in: room))
        let directory = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = CoveringsExport.fileURL(dataDirectory: directory, roomSlug: "living-rect", variant: "good")
        #expect(url.path.hasSuffix("/exports/coverings/living-rect-good.json"))
        try export.write(to: url)
        let back = try ContractCoding.decoder.decode(CoveringsExport.self, from: Data(contentsOf: url))
        #expect(back == export)
        // The same bytes every time, and no board number or real name anywhere.
        #expect(try export.encoded() == Data(contentsOf: url))
        let text = String(decoding: try export.encoded(), as: UTF8.self)
        #expect(text.contains("\"schemaVersion\" : 1") && text.contains("drawing-room-window-coverings"))
    }
}
