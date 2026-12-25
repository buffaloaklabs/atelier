import Foundation
import Testing

@testable import AtelierCore

/// A room's floor and wall finishes, version 3 (decision 761).
struct RoomSurfacesTests {
    static let paint = SurfaceFinish(
        kind: .paint, color: LabColor(l: 94, a: 0, b: 3), name: "Made-up White", source: .lab)
    static let green = SurfaceFinish(kind: .paint, color: LabColor(l: 55, a: -20, b: 15), source: .hex)
    static let oak = SurfaceFinish(kind: .wood, source: .imported(from: .magicPlan, value: "Hardwood"))

    @Test(arguments: FixtureCatalog(root: fixturesRoot).rooms())
    func aRoomWithoutSurfacesEncodesAsBefore(name: String) throws {
        let catalog = FixtureCatalog(root: fixturesRoot)
        let data = try Data(contentsOf: catalog.roomURL(name))
        let room = try ContractCoding.decoder.decode(Room.self, from: data)
        #expect(room.surfaces == nil)
        // The fixtures are hand-formatted and write dates without milliseconds, so the encoding is compared as JSON
        // with the capture date set aside: the same keys and values, and no `surfaces` key.
        func object(_ data: Data) throws -> NSDictionary {
            var object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            var provenance = try #require(object["provenance"] as? [String: Any])
            provenance["capturedAt"] = nil
            object["provenance"] = provenance
            return object as NSDictionary
        }
        let encoded = try object(ContractCoding.encoder.encode(room))
        #expect(encoded == (try object(data)))
        #expect(encoded["surfaces"] == nil)
        let validated = try room.validated()
        #expect(validated.schemaVersion == room.schemaVersion)
        let pair = room.openings.contains { $0.swing?.leaves != nil }
        let expected =
            switch name {
            case "bedroom-closets": 10
            case "bedroom-closet-shelves": Room.closetFeaturesSchemaVersion
            case "dining-cabinets": Room.cabinetrySchemaVersion
            default: pair ? 5 : room.ceilingPeakHeight == nil ? 1 : 2
            }
        #expect(validated.schemaVersion == expected)
    }

    @Test func aRoomWithSurfacesIsVersionThree() throws {
        var room = Samples.room
        room.surfaces = RoomSurfaces(floor: Self.oak)
        #expect(try room.validated().schemaVersion == 3)
        room.ceilingPeakHeight = 3.2
        #expect(try room.validated().schemaVersion == 3)
        #expect(Room.schemaVersion(forPeak: 3.2, surfaces: nil, openings: []) == 2)
        #expect(Room.schemaVersion(forPeak: nil, surfaces: nil, openings: []) == 1)
        #expect(
            Room(
                id: "r", name: "R", roomType: .other, outline: [], ceilingHeight: 2.4, walls: [], openings: [],
                fixedFeatures: [], provenance: Samples.provenance, surfaces: RoomSurfaces(walls: Self.paint)
            ).schemaVersion == 3)
        let data = try ContractCoding.encoder.encode(try room.validated())
        #expect(try ContractCoding.decoder.decode(Room.self, from: data).surfaces == room.surfaces)
    }

    @Test func aVersionTwoBuildRefusesSurfaces() {
        var room = Samples.room
        room.surfaces = RoomSurfaces(floor: Self.oak)
        room.schemaVersion = Room.currentSchemaVersion + 1
        #expect(
            room.normalized().issues.contains {
                $0.path == "/schemaVersion" && $0.problem.contains("newer than version \(Room.currentSchemaVersion)")
            })
    }

    @Test func surfacesValidation() {
        func paths(_ surfaces: RoomSurfaces) -> [String] {
            var room = Samples.room
            room.surfaces = surfaces
            return room.normalized().issues.map(\.path)
        }
        #expect(
            paths(RoomSurfaces(wallFinishes: [WallFinish(wallID: "wall-9", finish: Self.green)])) == [
                "/surfaces/wallFinishes/0/wallID"
            ])
        #expect(
            paths(
                RoomSurfaces(wallFinishes: [
                    WallFinish(wallID: "wall-2", finish: Self.green), WallFinish(wallID: "wall-2", finish: Self.paint),
                ])) == ["/surfaces/wallFinishes/1/wallID"])
        #expect(
            paths(
                RoomSurfaces(wallFinishes: [
                    WallFinish(wallID: "wall-3", finish: Self.green), WallFinish(wallID: "wall-1", finish: Self.paint),
                ])) == ["/surfaces/wallFinishes"])
        #expect(paths(RoomSurfaces()) == ["/surfaces"])
        var bright = Self.paint
        bright.lrv = 140
        #expect(paths(RoomSurfaces(floor: bright)) == ["/surfaces/floor/lrv"])
        #expect(
            paths(
                RoomSurfaces(
                    floor: Self.oak, walls: Self.paint,
                    wallFinishes: [
                        WallFinish(wallID: "wall-1", finish: Self.green),
                        WallFinish(wallID: "wall-3", finish: Self.green),
                    ])
            ).isEmpty)
    }

    @Test func aReversedOutlineKeepsEachFinishOnItsWall() throws {
        // Clockwise as seen from above: validation turns it, and the walls come back in another order.
        let room = makeRoom(outline: [Vec2(x: 0, z: 0), Vec2(x: 4, z: 0), Vec2(x: 4, z: 5), Vec2(x: 0, z: 5)])
        var painted = room
        painted.surfaces = RoomSurfaces(
            walls: Self.paint,
            wallFinishes: [
                WallFinish(wallID: "wall-2", finish: Self.green), WallFinish(wallID: "wall-4", finish: Self.oak),
            ])
        let validated = try painted.validated()
        #expect(validated.outlinePolygon.signedArea != room.outlinePolygon.signedArea)
        #expect(validated.surfaces?.finish(ofWall: "wall-2") == Self.green)
        #expect(validated.surfaces?.finish(ofWall: "wall-4") == Self.oak)
        #expect(validated.surfaces?.finish(ofWall: "wall-1") == Self.paint)
        let order = validated.walls.map(\.id)
        let entries = try #require(validated.surfaces).wallFinishes.map(\.wallID)
        #expect(entries.sorted { order.firstIndex(of: $0)! < order.firstIndex(of: $1)! } == entries)
        // Validating again changes nothing.
        #expect(try validated.validated() == validated)
    }

    /// Whether a wall's finish comes from an entry of its own, by `effective`'s precedence (decision 1185).
    @Test func wallHasOwnFinishFollowsThePrecedence() {
        var room = Samples.room
        var layout = Samples.layout
        #expect(!RoomSurfaces.wallHasOwnFinish("wall-2", room: room, layout: layout))
        // The room's `walls`, then the room's entry.
        room.surfaces = RoomSurfaces(walls: Self.paint)
        #expect(!RoomSurfaces.wallHasOwnFinish("wall-2", room: room, layout: layout))
        room.surfaces?.wallFinishes = [WallFinish(wallID: "wall-2", finish: Self.green)]
        #expect(RoomSurfaces.wallHasOwnFinish("wall-2", room: room, layout: layout))
        #expect(RoomSurfaces.wallHasOwnFinish("wall-2", room: room, layout: nil))
        #expect(!RoomSurfaces.wallHasOwnFinish("wall-1", room: room, layout: layout))
        // A layout proposing only a floor leaves the room's walls in place.
        layout.proposedSurfaces = RoomSurfaces(floor: Self.oak)
        #expect(RoomSurfaces.wallHasOwnFinish("wall-2", room: room, layout: layout))
        // The layout's `walls` comes before the room's entry.
        layout.proposedSurfaces = RoomSurfaces(walls: Self.green)
        #expect(!RoomSurfaces.wallHasOwnFinish("wall-2", room: room, layout: layout))
        // The layout's entry comes first of all.
        layout.proposedSurfaces?.wallFinishes = [WallFinish(wallID: "wall-1", finish: Self.paint)]
        #expect(RoomSurfaces.wallHasOwnFinish("wall-1", room: room, layout: layout))
        #expect(!RoomSurfaces.wallHasOwnFinish("wall-2", room: room, layout: layout))
    }

    @Test func aMergedWallsFinishIsReported() {
        var room = makeRoom(outline: [
            Vec2(x: 0, z: 0), Vec2(x: 0, z: 2.5), Vec2(x: 0, z: 5), Vec2(x: 4, z: 5), Vec2(x: 4, z: 0),
        ])
        room.surfaces = RoomSurfaces(wallFinishes: [WallFinish(wallID: "wall-2", finish: Self.green)])
        let issues = room.normalized().issues
        #expect(issues.map(\.path) == ["/surfaces/wallFinishes/0/wallID"])
    }

    @Test func ceilingPeakAnswerKeepsVersionThree() throws {
        var room = Samples.room
        room.surfaces = RoomSurfaces(floor: Self.oak)
        let answered = try room.validated().answering(.ceilingPeak(nil))
        #expect(answered.schemaVersion == 3)
        #expect(try room.validated().answering(.ceilingPeak(3.3)).schemaVersion == 3)
    }

    @Test func roomWithSurfacesMatchesItsSchema() throws {
        let data = try ContractCoding.encoder.encode(Samples.roomWithSurfaces)
        let issues = JSONSchemaValidator.validate(
            data, against: Room.jsonSchema, definitions: ContractSchemas.definitions)
        #expect(issues.isEmpty, "\(issues)")
        #expect(try Samples.roomWithSurfaces.validated() == Samples.roomWithSurfaces)
    }

    @Test func aWallsImageIsVersionFour() throws {
        var room = Samples.room
        room.surfaces = RoomSurfaces(walls: SurfaceFinish(kind: .paint, source: .image, image: Samples.wallImage))
        #expect(try room.validated().schemaVersion == 4)
        room.surfaces?.walls?.image = nil
        room.surfaces?.walls?.source = .lab
        #expect(try room.validated().schemaVersion == 3)
    }

    @Test func aWallsOwnImageIsVersionFour() throws {
        var room = Samples.room
        room.surfaces = RoomSurfaces(wallFinishes: [
            WallFinish(wallID: "wall-2", finish: SurfaceFinish(kind: .paint, source: .image, image: Samples.wallImage))
        ])
        let validated = try room.validated()
        #expect(validated.schemaVersion == 4)
        #expect(validated.surfaces?.hasImage == true)
        let data = try ContractCoding.encoder.encode(validated)
        #expect(try ContractCoding.decoder.decode(Room.self, from: data) == validated)
    }

    @Test func aFloorImageIsAccepted() throws {
        var room = Samples.room
        room.surfaces = RoomSurfaces(floor: SurfaceFinish(kind: .wood, source: .image, image: Samples.wallImage))
        let validated = try room.validated()
        #expect(validated.schemaVersion == 9)
        let data = try ContractCoding.encoder.encode(validated)
        #expect(try ContractCoding.decoder.decode(Room.self, from: data) == validated)
        var layout = Samples.layout
        layout.proposedSurfaces = room.surfaces
        #expect(try layout.validated(in: Samples.room).schemaVersion == 7)
    }

    @Test func aWallTileWithADirectionIsRefused() {
        var tiled = Samples.tiledImage
        tiled.tile?.directionDegrees = 30
        var room = Samples.room
        room.surfaces = RoomSurfaces(walls: SurfaceFinish(kind: .tile, source: .image, image: tiled))
        #expect(
            room.normalized().issues == [
                ValidationIssue(
                    path: "/surfaces/walls/image/tile/directionDegrees",
                    problem: "is set; only a floor's tile has a direction")
            ])
        room.surfaces = RoomSurfaces(wallFinishes: [
            WallFinish(wallID: "wall-2", finish: SurfaceFinish(kind: .tile, source: .image, image: tiled))
        ])
        #expect(
            room.normalized().issues.map(\.path) == ["/surfaces/wallFinishes/0/finish/image/tile/directionDegrees"])
        room.surfaces = RoomSurfaces(floor: SurfaceFinish(kind: .tile, source: .image, image: tiled))
        #expect(room.normalized().issues.isEmpty)
    }

    @Test func aTiledFloorImageMustNotBeTurned() {
        var turned = Samples.tiledImage
        turned.quarterTurns = 1
        var room = Samples.room
        room.surfaces = RoomSurfaces(floor: SurfaceFinish(kind: .wood, source: .image, image: turned))
        #expect(room.normalized().issues.map(\.path) == ["/surfaces/floor/image/quarterTurns"])
        room.surfaces = RoomSurfaces(walls: SurfaceFinish(kind: .wood, source: .image, image: turned))
        #expect(room.normalized().issues.isEmpty)
        room.surfaces = RoomSurfaces(
            floor: SurfaceFinish(kind: .wood, source: .image, image: Samples.wallImage))
        #expect(room.normalized().issues.isEmpty)
    }

    @Test func roomWithTiledImageMatchesItsSchema() throws {
        var floorTile = Samples.tiledImage
        floorTile.tile?.directionDegrees = 90
        var room = Samples.room
        room.surfaces = RoomSurfaces(
            floor: SurfaceFinish(kind: .wood, source: .image, image: floorTile),
            walls: SurfaceFinish(kind: .tile, source: .image, image: Samples.tiledImage))
        let validated = try room.validated()
        let data = try ContractCoding.encoder.encode(validated)
        let issues = JSONSchemaValidator.validate(
            data, against: Room.jsonSchema, definitions: ContractSchemas.definitions)
        #expect(issues.isEmpty, "\(issues)")
        #expect(try ContractCoding.decoder.decode(Room.self, from: data) == validated)
        var straight = validated
        straight.surfaces?.walls?.image?.tile?.match = .straight
        straight.surfaces?.walls?.image?.tile?.height = 0.3
        straight.surfaces?.walls?.image?.tile?.plank = nil
        straight.surfaces?.walls?.image?.tile?.page = nil
        let straightData = try ContractCoding.encoder.encode(straight)
        #expect(
            JSONSchemaValidator.validate(
                straightData, against: Room.jsonSchema, definitions: ContractSchemas.definitions
            ).isEmpty)
        var halfDrop = validated
        halfDrop.surfaces?.walls?.image?.tile?.match = .halfDrop
        halfDrop.surfaces?.walls?.image?.tile?.width = 1.2
        halfDrop.surfaces?.walls?.image?.tile?.height = 0.3
        #expect(
            JSONSchemaValidator.validate(
                try ContractCoding.encoder.encode(halfDrop), against: Room.jsonSchema,
                definitions: ContractSchemas.definitions
            ).isEmpty)
    }

    @Test func roomWithWallImageMatchesItsSchema() throws {
        let data = try ContractCoding.encoder.encode(Samples.roomWithWallImage)
        let issues = JSONSchemaValidator.validate(
            data, against: Room.jsonSchema, definitions: ContractSchemas.definitions)
        #expect(issues.isEmpty, "\(issues)")
        #expect(try Samples.roomWithWallImage.validated() == Samples.roomWithWallImage)
        var turned = Samples.roomWithWallImage
        turned.surfaces?.walls?.image?.quarterTurns = 4
        let turnedData = try ContractCoding.encoder.encode(turned)
        #expect(
            !JSONSchemaValidator.validate(
                turnedData, against: Room.jsonSchema, definitions: ContractSchemas.definitions
            ).isEmpty)
    }
}
