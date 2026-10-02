import Foundation
import Testing

@testable import AtelierCore

/// The relation vocabulary's file format and `DesignIntent.validated(in:keptItems:)`.
struct DesignIntentValidationTests {
    @Test func relationshipsRoundTrip() throws {
        let definitions = ContractSchemas.definitions
        let tags = Set(Relationship.Tag.allCases.map(\.rawValue))
        #expect(tags.isSuperset(of: ["inRoom", "inCorner", "facesFocalPoint", "seatedAt"]))
        #expect(tags.count == 14)
        var seen = Set<String>()
        for relationship in Samples.relationships {
            let data = try ContractCoding.encoder.encode(relationship)
            #expect(try ContractCoding.decoder.decode(Relationship.self, from: data) == relationship)
            #expect(
                JSONSchemaValidator.validate(data, against: Relationship.jsonSchema, definitions: definitions) == [],
                "\(relationship)")
            seen.insert(relationship.tag.rawValue)
        }
        #expect(seen == tags)

        // `inCorner` names exactly two walls.
        let three = Data(#"{"type": "inCorner", "item": "chair-1", "wallIDs": ["wall-1", "wall-2", "wall-3"]}"#.utf8)
        #expect(
            !JSONSchemaValidator.validate(three, against: Relationship.jsonSchema, definitions: definitions).isEmpty)
        // An intent written with only the ten earlier relations still reads.
        let old = Data(#"{"type": "againstWall", "item": "sofa-1"}"#.utf8)
        #expect(
            try ContractCoding.decoder.decode(Relationship.self, from: old) == .againstWall(item: "sofa-1", wallID: nil)
        )
        #expect(DesignIntent.currentSchemaVersion == 1)
    }

    /// One intent with every problem validation looks for, in `living-l-shaped`, whose vertex (3.5, 2) is a reflex
    /// corner.
    @Test func designIntentValidationReportsEveryProblem() throws {
        let room = try fixtureCatalog.room("living-l-shaped")
        let kept = PlacedItem(
            id: "kept-sofa", kind: .sofa, name: "Kept sofa", size: ItemSize(width: 2, depth: 0.9, height: 0.8),
            position: Vec2(x: 2, z: 4), yawDegrees: 0, locked: true, placedBy: .user, zoneID: "conversation")
        let keptLamp = PlacedItem(
            id: "kept-lamp", kind: .floorLamp, name: "Kept lamp", size: ItemSize(width: 0.4, depth: 0.4, height: 1.6),
            position: Vec2(x: 0.5, z: 4.5), yawDegrees: 0, locked: true, placedBy: .user, zoneID: "attic")
        func item(
            _ id: String, _ kind: FurnitureKind, zone: String, width: LengthRange? = nil, depth: LengthRange? = nil,
            height: LengthRange? = nil
        ) -> ItemIntent {
            let size = kind.typicalSize
            return ItemIntent(
                id: id, kind: kind, zoneID: zone,
                widthRange: width ?? LengthRange(min: size.width.lowerBound, max: size.width.upperBound),
                depthRange: depth ?? LengthRange(min: size.depth.lowerBound, max: size.depth.upperBound),
                heightRange: height ?? LengthRange(min: size.height.lowerBound, max: size.height.upperBound),
                required: true, isAnchor: false, mount: .floor)
        }
        let intent = DesignIntent(
            zones: [
                ZoneIntent(id: "conversation", purpose: .conversation, focalPoint: .feature(id: "fireplace-1")),
                ZoneIntent(id: "reading", purpose: .reading),
                ZoneIntent(id: "media", purpose: .media, focalPoint: .item(id: "ghost")),
                ZoneIntent(id: "dining", purpose: .dining, focalPoint: .item(id: "chair-2")),
                ZoneIntent(id: "reading", purpose: .reading),
            ],
            items: [
                item("sofa-1", .sofa, zone: "conversation"),
                item("sofa-1", .loveseat, zone: "conversation"),
                item("kept-sofa", .sofa, zone: "conversation"),
                item("chair-1", .armchair, zone: "nowhere"),
                item(
                    "table-1", .coffeeTable, zone: "conversation", width: LengthRange(min: 0, max: 1),
                    depth: LengthRange(min: 0.8, max: 0.5), height: LengthRange(min: 0.4, max: .nan)),
                item("desk-1", .desk, zone: "reading"),
                item("lamp-1", .floorLamp, zone: "reading"),
                item("chair-2", .armchair, zone: "dining"),
            ],
            relationships: [
                .faces(item: "sofa-1", target: .item(id: "ghost"), distanceRange: nil),  // 0
                .againstWall(item: "ghost-2", wallID: nil),  // 1
                .inCorner(item: "sofa-1", wallIDs: ["wall-4", "wall-5"]),  // 2: the reflex corner at (3.5, 2)
                .inCorner(item: "sofa-1", wallIDs: ["wall-1", "wall-3"]),  // 3: not adjacent
                .seatedAt(item: "lamp-1", desk: "sofa-1"),  // 4
                .facesFocalPoint(item: "desk-1", distanceRange: nil),  // 5
                .inFrontOf(item: "table-1", target: .opening(id: "door-9"), gapRange: LengthRange(min: -1, max: 0.5)),
                .againstWall(item: "lamp-1", wallID: "wall-1"),  // 7
                .inRoom(item: "lamp-1"),  // 8
                .againstWall(item: "lamp-1", wallID: "wall-2"),  // 9
                .beside(item: "chair-1", target: .item(id: "sofa-1"), side: .left, gapRange: nil),  // 10
                .beside(item: "chair-1", target: .item(id: "sofa-1"), side: .right, gapRange: nil),  // 11
                .faces(item: "table-1", target: .feature(id: "fireplace-1"), distanceRange: nil),  // 12
                .faces(item: "table-1", target: .opening(id: "door-1"), distanceRange: nil),  // 13
                .inCorner(item: "lamp-1", wallIDs: nil),  // 14
                .near(item: "lamp-1", target: .wallPoint(wallID: "wall-9", offset: 1), maxDistance: 0),  // 15
                .onRug(items: ["sofa-1", "ghost-3"], rug: "ghost-4", legs: .all),  // 16
                .againstWall(item: "sofa-1", wallID: "wall-9"),  // 17
                .faces(item: "chair-1", target: .item(id: "chair-1"), distanceRange: nil),  // 18
                .flanking(items: ["chair-2", "chair-2"], target: .item(id: "sofa-1")),  // 19
                .onRug(items: ["sofa-1"], rug: "table-1", legs: .front),  // 20
                .onRug(items: ["chair-2"], rug: "chair-2", legs: .all),  // 21
                .seatedAt(item: "desk-1", desk: "desk-1"),  // 22
            ],
            rationale: "Everything wrong at once.")

        let error = try #require(throws: ValidationError.self) {
            try intent.validated(in: room, keptItems: [kept, keptLamp])
        }
        let paths = error.issues.map(\.path)
        let expected = [
            "/zones/4/id",
            "/items/1/id", "/items/2/id", "/items/3/zoneID",
            "/items/4/widthRange/min", "/items/4/depthRange", "/items/4/heightRange/max",
            "/zones/2/focalPoint", "/zones/3/focalPoint",
            "/relationships/0/target", "/relationships/1/item", "/relationships/2/wallIDs", "/relationships/3/wallIDs",
            "/relationships/4/item", "/relationships/4/desk", "/relationships/5/item",
            "/relationships/6/gapRange/min", "/relationships/6/target",
            "/relationships/8", "/relationships/9", "/relationships/11", "/relationships/13", "/relationships/14",
            "/relationships/15/maxDistance", "/relationships/15/target",
            "/relationships/16/items/1", "/relationships/16/rug", "/relationships/17/wallID",
            "/keptItems/1/zoneID", "/relationships/18/target", "/relationships/19/items/1", "/relationships/20/rug",
            "/relationships/21/rug", "/relationships/21/rug", "/relationships/22/item", "/relationships/22/desk",
        ]
        #expect(paths.sorted() == expected.sorted(), "\(error)")
        let problems = Dictionary(error.issues.map { ($0.path, $0.problem) }, uniquingKeysWith: { $0 + " | " + $1 })
        #expect(problems["/items/2/id"]?.contains("kept item") == true)
        #expect(problems["/zones/3/focalPoint"]?.contains("a seat of this zone") == true)
        #expect(problems["/relationships/2/wallIDs"]?.contains("under 180°") == true)
        #expect(problems["/relationships/4/item"]?.contains("not a desk chair") == true)
        #expect(problems["/relationships/4/desk"]?.contains("not a desk") == true)
        #expect(problems["/relationships/5/item"]?.contains("no focal point") == true)
        #expect(problems["/relationships/8"]?.contains("contradicts relationship 7") == true)
        #expect(problems["/relationships/9"]?.contains("contradicts relationship 7") == true)
        #expect(problems["/relationships/11"]?.contains("contradicts relationship 10") == true)
        #expect(problems["/relationships/13"]?.contains("contradicts relationship 12") == true)
        #expect(problems["/relationships/14"]?.contains("contradicts relationship 8") == true)
        #expect(problems["/keptItems/1/zoneID"]?.contains("unknown zone 'attic'") == true)
        #expect(problems["/relationships/18/target"]?.contains("own item") == true)
        #expect(problems["/relationships/19/items/1"]?.contains("duplicates 'chair-2'") == true)
        #expect(problems["/relationships/20/rug"]?.contains("is a coffeeTable, not a rug") == true)
        #expect(problems["/relationships/21/rug"]?.contains("is an armchair, not a rug") == true)
        #expect(problems["/relationships/21/rug"]?.contains("one of the items on it") == true)
        #expect(problems["/relationships/22/desk"]?.contains("own item") == true)
    }

    @Test func aValidIntentComesBackUnchanged() throws {
        let room = try fixtureCatalog.room("living-l-shaped")
        let intent = DesignIntent(
            zones: [ZoneIntent(id: "reading", purpose: .reading)],
            items: [
                ItemIntent(
                    id: "chair-1", kind: .armchair, zoneID: "reading", widthRange: LengthRange(min: 0.8, max: 0.9),
                    depthRange: LengthRange(min: 0.8, max: 0.9), heightRange: LengthRange(min: 0.8, max: 0.9),
                    required: true, isAnchor: true, mount: .floor)
            ],
            relationships: [
                .inCorner(item: "chair-1", wallIDs: ["wall-6", "wall-1"]),
                .againstWall(item: "chair-1", wallID: nil),
                .faces(item: "chair-1", target: .feature(id: "fireplace-1"), distanceRange: nil),
            ],
            rationale: "A reading chair in the corner by the door.")
        #expect(try intent.validated(in: room, keptItems: []) == intent)
    }
}
