import Foundation
import Testing

@testable import AtelierCore

/// `origin` on walls, openings and fixed features: carried through coding and validation, read by nothing that
/// measures.
struct ElementOriginTests {
    private let square = [Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: 4, z: 4), Vec2(x: 4, z: 0)]

    /// `room` with every wall, opening and fixed feature given `origin`.
    private func setting(_ origin: ElementOrigin?, on room: Room) -> Room {
        var room = room
        room.walls = room.walls.map { wall in
            var wall = wall
            wall.origin = origin
            return wall
        }
        room.openings = room.openings.map { opening in
            var opening = opening
            opening.origin = origin
            return opening
        }
        room.fixedFeatures = room.fixedFeatures.map { feature in
            var feature = feature
            feature.origin = origin
            return feature
        }
        return room
    }

    @Test func initializersDefaultToUnknown() {
        #expect(Wall(id: "wall-1", start: .zero, end: Vec2(x: 1, z: 0), height: 2.4).origin == nil)
        #expect(
            Opening(id: "door-1", kind: .door, wallID: "wall-1", offset: 0, width: 0.9, sillHeight: 0, height: 2)
                .origin == nil)
        #expect(
            FixedFeature(
                id: "column-1", kind: .column,
                footprint: OrientedBox(center: Vec2(x: 1, z: 1), width: 0.3, depth: 0.3, yawDegrees: 0), height: 2.4,
                blocksFloor: true
            ).origin == nil)
    }

    @Test func originRoundTripsAndIsLeftOutWhenUnknown() throws {
        let fixture = try fixtureCatalog.room("living-l-shaped")
        let unknown = String(decoding: try ContractCoding.encoder.encode(fixture), as: UTF8.self)
        #expect(!unknown.contains("\"origin\""))
        for origin in ElementOrigin.allCases {
            let room = setting(origin, on: fixture)
            let data = try ContractCoding.encoder.encode(room)
            #expect(try ContractCoding.decoder.decode(Room.self, from: data) == room)
            #expect(
                JSONSchemaValidator.validate(data, against: Room.jsonSchema, definitions: ContractSchemas.definitions)
                    == [])
        }
    }

    @Test func schemaRejectsAnUnknownOrigin() throws {
        let data = try ContractCoding.encoder.encode(setting(.detected, on: try fixtureCatalog.room("living-rect")))
        let text = String(decoding: data, as: UTF8.self).replacingOccurrences(
            of: "\"origin\" : \"detected\"", with: "\"origin\" : \"guessed\"")
        let found = JSONSchemaValidator.validate(
            Data(text.utf8), against: Room.jsonSchema, definitions: ContractSchemas.definitions)
        #expect(!found.isEmpty && found.allSatisfy { $0.path.hasSuffix("/origin") }, "\(found)")
    }

    @Test func validationKeepsOriginsWhenItReversesTheOutline() throws {
        var room = makeRoom(
            outline: Array(square.reversed()),
            openings: [
                Opening(
                    id: "door-1", kind: .door, wallID: "wall-2", offset: 0.5, width: 0.9, sillHeight: 0, height: 2.03,
                    origin: .inferred)
            ],
            fixedFeatures: [
                FixedFeature(
                    id: "column-1", kind: .column,
                    footprint: OrientedBox(center: Vec2(x: 2, z: 2), width: 0.3, depth: 0.3, yawDegrees: 0),
                    height: 2.44, blocksFloor: true, origin: .annotated)
            ])
        room.walls[1].origin = .inferred
        room.walls[2].origin = .detected
        let valid = try room.validated()
        #expect(valid.wall("wall-2")?.origin == .inferred)
        #expect(valid.wall("wall-3")?.origin == .detected)
        #expect(valid.wall("wall-1")?.origin == nil)
        #expect(valid.openings[0].origin == .inferred)
        #expect(valid.fixedFeatures[0].origin == .annotated)
    }

    /// Walls merged along one outline edge keep the first piece's origin, unless any piece was inferred: merging must
    /// not hide a wall that still needs a person to confirm it.
    @Test(arguments: [
        (ElementOrigin.detected, ElementOrigin.inferred, ElementOrigin.inferred)
            as (ElementOrigin?, ElementOrigin?, ElementOrigin?),
        (.inferred, .detected, .inferred),
        (.detected, .annotated, .detected),
        (.annotated, nil, .annotated),
        (nil, .detected, nil),
    ])
    func mergedWallsKeepTheFirstOriginUnlessOneIsInferred(
        first: ElementOrigin?, second: ElementOrigin?, merged: ElementOrigin?
    ) throws {
        let outline = [Vec2(x: 0, z: 0), Vec2(x: 0, z: 4), Vec2(x: 1.5, z: 4), Vec2(x: 4, z: 4), Vec2(x: 4, z: 0)]
        var room = makeRoom(outline: outline)
        room.walls[1].origin = first
        room.walls[2].origin = second
        let valid = try room.validated()
        #expect(valid.walls.map(\.id) == ["wall-1", "wall-2", "wall-4", "wall-5"])
        #expect(valid.wall("wall-2")?.origin == merged)
    }

    /// No rule reads `origin`: every fixture room's `good` layout and two broken ones evaluate to the same bytes, and
    /// draw the same plan, whatever every element's origin is.
    @Test func originChangesNoReportOrPlan() throws {
        let cases =
            fixtureCatalog.rooms().map { ($0, "good") } + [
                ("living-rect", "plant-in-door-approach"), ("living-rect", "walkway-20-inches"),
            ]
        #expect(cases.count >= 3)
        for (roomName, variant) in cases {
            let room = try fixtureCatalog.room(roomName)
            let layout = try fixtureCatalog.layout(room: roomName, variant: variant)
            let baseline = RuleCatalog.standard.evaluate(room: setting(nil, on: room), layout: layout)
            let baselineReport = try ContractCoding.encoder.encode(baseline)
            let baselinePlan = SVGPlanWriter.svg(
                PlanSceneBuilder.build(
                    room: setting(nil, on: room), layout: layout, report: baseline, options: PlanOptions()))
            for origin in ElementOrigin.allCases {
                let annotated = try setting(origin, on: room).validated()
                let report = RuleCatalog.standard.evaluate(room: annotated, layout: layout)
                #expect(try ContractCoding.encoder.encode(report) == baselineReport, "\(roomName)/\(variant) \(origin)")
                let plan = SVGPlanWriter.svg(
                    PlanSceneBuilder.build(room: annotated, layout: layout, report: report, options: PlanOptions()))
                #expect(plan == baselinePlan, "\(roomName)/\(variant) \(origin)")
            }
        }
    }
}
