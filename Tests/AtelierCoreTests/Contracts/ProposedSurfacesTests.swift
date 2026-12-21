import Foundation
import Testing

@testable import AtelierCore

/// A layout's proposed finishes, version 2, and the one reader that resolves them (decision 762).
struct ProposedSurfacesTests {
    static let white = SurfaceFinish(kind: .paint, color: LabColor(l: 95, a: 0, b: 2), source: .lab)
    static let green = SurfaceFinish(kind: .paint, color: LabColor(l: 55, a: -20, b: 15), source: .hex)
    static let blue = SurfaceFinish(kind: .paint, color: LabColor(l: 50, a: 0, b: -30), source: .lab)
    static let red = SurfaceFinish(kind: .paint, color: LabColor(l: 45, a: 40, b: 20), source: .lab)
    static let oak = SurfaceFinish(kind: .wood, source: .lab)
    static let tile = SurfaceFinish(kind: .tile, source: .lab)

    static let layoutCases: [(room: String, variant: String)] = {
        let catalog = FixtureCatalog(root: fixturesRoot)
        return catalog.rooms().flatMap { room in catalog.layouts(forRoom: room).map { (room, $0) } }
    }()

    @Test func aLayoutWithoutProposalsEncodesAsBefore() throws {
        let catalog = FixtureCatalog(root: fixturesRoot)
        for (roomName, variant) in Self.layoutCases {
            let data = try Data(contentsOf: catalog.layoutURL(room: roomName, variant: variant))
            let layout = try ContractCoding.decoder.decode(Layout.self, from: data)
            #expect(layout.schemaVersion == 1, "\(roomName)/\(variant)")
            #expect(layout.proposedSurfaces == nil)
            let encoded = try ContractCoding.encoder.encode(layout)
            #expect(!String(decoding: encoded, as: UTF8.self).contains("proposedSurfaces"))
            #expect(try ContractCoding.decoder.decode(Layout.self, from: encoded) == layout)
            let room = try catalog.room(roomName)
            #expect(try layout.validated(in: room) == layout, "\(roomName)/\(variant)")
        }
    }

    @Test func aLayoutWithProposalsIsVersionTwo() throws {
        #expect(Layout.currentSchemaVersion == Layout.ignoredFindingsSchemaVersion)
        let base = Samples.layout
        #expect(base.schemaVersion == 1)
        let proposed = Layout(
            id: base.id, roomID: base.roomID, name: base.name, items: base.items, zones: base.zones,
            provenance: base.provenance, proposedSurfaces: RoomSurfaces(floor: Self.oak))
        #expect(proposed.schemaVersion == 2)
        var set = base
        set.proposedSurfaces = RoomSurfaces(floor: Self.oak)
        #expect(try set.validated(in: Samples.room).schemaVersion == 2)
        var newer = set
        newer.schemaVersion = Layout.currentSchemaVersion + 1
        #expect(throws: ValidationError.self) { try newer.validated(in: Samples.room) }
    }

    @Test func validatedLowersAVersionTwoLayoutWithoutProposals() throws {
        var layout = Samples.layout
        layout.schemaVersion = 2
        #expect(try layout.validated(in: Samples.room).schemaVersion == 1)
    }

    @Test func aProposalNamingAnUnknownWallIsReported() {
        var layout = Samples.layout
        layout.proposedSurfaces = RoomSurfaces(wallFinishes: [WallFinish(wallID: "wall-9", finish: Self.green)])
        #expect(
            throws: ValidationError(issues: [
                ValidationIssue(path: "/proposedSurfaces/wallFinishes/0/wallID", problem: "names unknown wall 'wall-9'")
            ])
        ) {
            try layout.validated(in: Samples.room)
        }
    }

    @Test func withoutProposedSurfacesClearsAndLowers() {
        let stripped = Samples.layoutWithProposals.withoutProposedSurfaces()
        #expect(stripped.proposedSurfaces == nil)
        #expect(stripped.schemaVersion == 1)
        #expect(stripped == Samples.layout)
    }

    /// Each combination of where a wall's finish may come from, with the one the spec's order picks: the layout's
    /// entry, then the layout's walls, then the room's entry, then the room's walls.
    @Test(arguments: 0..<(1 << 4))
    func effectiveOverEveryCombination(mask: Int) {
        let has = (
            roomWalls: mask & 1 != 0, roomEntry: mask & 2 != 0, layoutWalls: mask & 4 != 0, layoutEntry: mask & 8 != 0
        )
        var roomSurfaces = RoomSurfaces()
        if has.roomWalls { roomSurfaces.walls = Self.white }
        if has.roomEntry { roomSurfaces.wallFinishes = [WallFinish(wallID: "wall-2", finish: Self.green)] }
        var proposed = RoomSurfaces()
        if has.layoutWalls { proposed.walls = Self.blue }
        if has.layoutEntry { proposed.wallFinishes = [WallFinish(wallID: "wall-2", finish: Self.red)] }
        // The floor: none, the room's, the layout's, or both, read from the same mask.
        if mask & 1 != 0 { roomSurfaces.floor = Self.oak }
        if mask & 4 != 0 { proposed.floor = Self.tile }
        var room = Samples.room
        room.surfaces = roomSurfaces.isEmpty ? nil : roomSurfaces
        var layout = Samples.layout
        layout.proposedSurfaces = proposed.isEmpty ? nil : proposed

        let effective = RoomSurfaces.effective(room: room, layout: layout)
        let expectedWall2 =
            has.layoutEntry
            ? Self.red
            : has.layoutWalls
                ? Self.blue
                : has.roomEntry
                    ? Self.green
                    : has.roomWalls ? Self.white : nil
        let expectedOthers = has.layoutWalls ? Self.blue : has.roomWalls ? Self.white : nil
        let expectedFloor = mask & 4 != 0 ? Self.tile : mask & 1 != 0 ? Self.oak : nil
        #expect(effective.walls == nil)
        #expect(effective.floor == expectedFloor)
        #expect(effective.finish(ofWall: "wall-2") == expectedWall2)
        for wall in ["wall-1", "wall-3", "wall-4"] {
            #expect(effective.finish(ofWall: wall) == expectedOthers)
        }
        let ids = effective.wallFinishes.map(\.wallID)
        #expect(ids == room.walls.map(\.id).filter { ids.contains($0) })
        // With no layout, only the room's finishes count.
        let roomOnly = RoomSurfaces.effective(room: room, layout: nil)
        #expect(roomOnly.finish(ofWall: "wall-2") == (has.roomEntry ? Self.green : has.roomWalls ? Self.white : nil))
        #expect(roomOnly.floor == (mask & 1 != 0 ? Self.oak : nil))
    }

    @Test func aProposalSameAsTheRoomIsKept() throws {
        var room = Samples.room
        room.surfaces = RoomSurfaces(walls: Self.white)
        var layout = Samples.layout
        layout.proposedSurfaces = RoomSurfaces(walls: Self.white)
        let validated = try layout.validated(in: room.validated())
        #expect(validated.proposedSurfaces == RoomSurfaces(walls: Self.white))
        #expect(validated.schemaVersion == 2)
    }

    @Test func layoutWithProposalsMatchesItsSchema() throws {
        let data = try ContractCoding.encoder.encode(Samples.layoutWithProposals)
        let issues = JSONSchemaValidator.validate(
            data, against: Layout.jsonSchema, definitions: ContractSchemas.definitions)
        #expect(issues.isEmpty, "\(issues)")
        #expect(try ContractCoding.decoder.decode(Layout.self, from: data) == Samples.layoutWithProposals)
        #expect(try Samples.layoutWithProposals.validated(in: Samples.room) == Samples.layoutWithProposals)
    }

    @Test func aProposedImageIsVersionThree() throws {
        var layout = Samples.layout
        layout.proposedSurfaces = RoomSurfaces(
            walls: SurfaceFinish(kind: .paint, source: .image, image: Samples.wallImage))
        let validated = try layout.validated(in: Samples.room)
        #expect(validated.schemaVersion == 3)
        #expect(validated.withoutProposedSurfaces().schemaVersion == 1)
        let data = try ContractCoding.encoder.encode(validated)
        #expect(try ContractCoding.decoder.decode(Layout.self, from: data) == validated)
        #expect(
            JSONSchemaValidator.validate(data, against: Layout.jsonSchema, definitions: ContractSchemas.definitions)
                .isEmpty)
        var colorOnly = validated
        colorOnly.proposedSurfaces = RoomSurfaces(walls: Self.white)
        #expect(try colorOnly.validated(in: Samples.room).schemaVersion == 2)
    }
}
