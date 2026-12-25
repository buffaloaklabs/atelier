import Foundation
import Testing

@testable import AtelierCore

/// Cabinet kinds, an elevation, finishes and a source ID on a fixed feature (decisions 1360 and 1361).
struct CabinetryContractTests {
    static let later: Set<FixedFeature.Kind> = [.baseCabinet, .wallCabinet, .tallCabinet, .island, .shelving]
    static let white = SurfaceFinish(
        kind: .paint, color: LabColor(l: 94, a: 0, b: 3), name: "Made-up White", source: .lab)
    static let stone = SurfaceFinish(kind: .other, color: LabColor(l: 40, a: 0, b: 1), source: .hex)

    /// A made-up feature against `Samples.room`'s wall-1, facing into the room.
    static func feature(_ kind: FixedFeature.Kind = .builtIn) -> FixedFeature {
        FixedFeature(
            id: "\(kind.rawValue)-1", kind: kind,
            footprint: OrientedBox(center: Vec2(x: 1, z: 0.3), width: 0.9, depth: 0.6, yawDegrees: 0), height: 0.76,
            blocksFloor: kind.defaultBlocksFloor)
    }

    static func room(with feature: FixedFeature) -> Room {
        var room = Samples.room
        room.fixedFeatures.append(feature)
        return room
    }

    /// The JSON without white space, a date's zero milliseconds or a whole number's ".0": a fixture file is
    /// hand-authored, and differs from the encoder's bytes in those alone.
    private static func compact(_ data: Data) -> String {
        String(decoding: data, as: UTF8.self).filter { !$0.isWhitespace }
            .replacingOccurrences(of: ".000Z", with: "Z")
            .replacingOccurrences(of: #"\.0(?!\d)"#, with: "", options: .regularExpression)
    }

    @Test(arguments: fixtureRoomsWithoutCabinetry)
    func aRoomWithTodaysFeaturesEncodesAsBefore(name: String) throws {
        let data = try Data(contentsOf: fixtureCatalog.roomURL(name))
        let room = try ContractCoding.decoder.decode(Room.self, from: data)
        try #require(room.fixedFeatures.allSatisfy { !Self.later.contains($0.kind) })
        #expect(room.fixedFeatures.allSatisfy { !$0.needsCabinetryVersion })
        #expect(Self.compact(try ContractCoding.encoder.encode(room)) == Self.compact(data))
        #expect(room.lowestSchemaVersion == room.schemaVersion)
        #expect(try room.validated().schemaVersion == room.schemaVersion)
    }

    /// The fixture (decision 1367): what the exporter's and the studio's tests read of it.
    @Test func theFixtureRoomHasCabinetsWithFinishes() throws {
        let data = try Data(contentsOf: fixtureCatalog.roomURL("dining-cabinets"))
        let room = try ContractCoding.decoder.decode(Room.self, from: data)
        #expect(Self.compact(try ContractCoding.encoder.encode(room)) == Self.compact(data))
        #expect(try room.validated().schemaVersion == Room.cabinetrySchemaVersion)
        #expect(room.fixedFeatures.allSatisfy { $0.kind.isCabinetry && $0.origin == .annotated })
        #expect(room.fixedFeatures.allSatisfy { $0.isOverhead == ($0.kind == .wallCabinet) })
        for feature in room.fixedFeatures {
            let kind: SurfaceKind? =
                switch feature.kind {
                case .baseCabinet: .paint
                case .island: .wood
                default: nil
                }
            #expect(feature.bodyFinish?.kind == kind, "\(feature.id)")
            #expect(feature.counterFinish == nil && feature.sourceUID == nil)
        }
        // The aisle between the run's face and the island.
        let run = room.fixedFeatures.filter { $0.kind == .baseCabinet || $0.kind == .tallCabinet }
        let island = try #require(room.fixedFeatures.first { $0.kind == .island })
        #expect(abs((run.map { $0.footprint.shape.distance(to: island.footprint.shape) }.min() ?? 0) - 1.07) < 0.005)
    }

    @Test(arguments: FixedFeature.Kind.allCases)
    func aNewKindRaisesTheRoomToTheCabinetryVersion(kind: FixedFeature.Kind) {
        let feature = Self.feature(kind)
        let isLater = Self.later.contains(kind)
        #expect(kind.isCabinetry == isLater && kind.isLaterKind == isLater)
        #expect(feature.needsCabinetryVersion == isLater)
        var room = Self.room(with: feature)
        #expect(room.lowestSchemaVersion == (isLater ? Room.cabinetrySchemaVersion : 1))
        #expect(
            Room.schemaVersion(forPeak: nil, surfaces: nil, openings: [], fixedFeatures: [feature])
                == (isLater ? Room.cabinetrySchemaVersion : 1))
        room.fixedFeatures.removeLast()
        #expect(room.lowestSchemaVersion == 1)
    }

    @Test(arguments: ["elevation", "finish", "uid"])
    func anElevationAFinishOrAUIDRaisesItToo(field: String) throws {
        var changed = [Self.feature()]
        switch field {
        case "elevation": changed[0].elevation = 1.2
        case "uid": changed[0].sourceUID = "0a1b2c3d.00000007"
        default:
            changed = [Self.feature(), Self.feature()]
            changed[0].bodyFinish = Self.white
            changed[1].counterFinish = Self.stone
        }
        for feature in changed {
            #expect(feature.needsCabinetryVersion)
            let room = try Self.room(with: feature).validated()
            #expect(room.schemaVersion == Room.cabinetrySchemaVersion)
            #expect(room.fixedFeatures.last == feature)
            // Without it, the room falls back to the version it had.
            var without = room
            without.fixedFeatures[1] = Self.feature()
            #expect(try without.validated().schemaVersion == 1)
        }
        let built = Room(
            id: "made-up", name: "Made up", roomType: .other, outline: [], ceilingHeight: 2.4, walls: [], openings: [],
            fixedFeatures: changed, provenance: Samples.provenance)
        #expect(built.schemaVersion == Room.cabinetrySchemaVersion)
    }

    @Test func aRoomWithAClosetAndACabinetIsAtTheCabinetryVersion() throws {
        var room = ClosetSamples.hallWithCloset()
        try #require(room.lowestSchemaVersion < Room.cabinetrySchemaVersion)
        room.fixedFeatures.append(Self.feature(.baseCabinet))
        #expect(room.lowestSchemaVersion == Room.cabinetrySchemaVersion)
        let validated = try room.validated()
        #expect(validated.schemaVersion == Room.cabinetrySchemaVersion)
        #expect(validated.closets == ClosetSamples.hallWithCloset().closets)
    }

    @Test func theNewFieldsRoundTrip() throws {
        let cabinet = FixedFeature(
            id: "baseCabinet-1", kind: .baseCabinet, footprint: Self.feature().footprint, height: 0.9,
            blocksFloor: true, origin: .inferred, elevation: 0.1, bodyFinish: Self.white, counterFinish: Self.stone,
            sourceUID: "0a1b2c3d.00000007")
        #expect(cabinet.bottom == 0.1 && cabinet.top == 1.0 && !cabinet.isOverhead)
        let room = try Self.room(with: cabinet).validated()
        let data = try ContractCoding.encoder.encode(room)
        #expect(try ContractCoding.decoder.decode(Room.self, from: data) == room)
        #expect(room.fixedFeatures.last == cabinet)
        #expect(
            JSONSchemaValidator.validate(data, against: Room.jsonSchema, definitions: ContractSchemas.definitions)
                .isEmpty)

        let plain = Self.feature()
        #expect(plain.bottom == 0 && plain.top == plain.height && !plain.isOverhead)
        let object = try JSONSerialization.jsonObject(with: ContractCoding.encoder.encode(plain)) as? [String: Any]
        #expect(object?.keys.sorted() == ["blocksFloor", "footprint", "height", "id", "kind"])

        var hung = Self.feature(.wallCabinet)
        #expect(!hung.isOverhead)
        hung.elevation = 1.372
        #expect(hung.isOverhead)
    }

    @Test func aNewerRoomIsRefusedByItsVersion() {
        #expect(Room.cabinetrySchemaVersion == 11)
        #expect(Room.currentSchemaVersion == Room.closetFeaturesSchemaVersion)
        var room = Self.room(with: Self.feature(.island))
        room.schemaVersion = Room.currentSchemaVersion + 1
        #expect(room.normalized().issues.map(\.path) == ["/schemaVersion"])
        #expect(throws: ValidationError.self) { _ = try room.validated() }
    }

    @Test func onlyAWallCabinetStartsOffTheFloor() {
        #expect(FixedFeature.Kind.allCases.filter { !$0.defaultBlocksFloor } == [.wallCabinet])
    }

    @Test func theKindsThatTakeNoCounter() {
        #expect(
            Set(FixedFeature.Kind.allCases.filter { !$0.takesCounter })
                == [.wallCabinet, .column, .vent, .outlet, .radiator])
    }
}
