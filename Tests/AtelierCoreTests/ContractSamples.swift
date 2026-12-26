import AtelierCore
import Foundation

/// Hand-built contracts that exercise every optional field and every enum case.
enum Samples {
    static let date = Date(timeIntervalSince1970: 1_790_000_000)

    static let provenance = CaptureProvenance(source: .handAuthored, capturedAt: date, notes: "Made up for tests.")

    /// A 4 × 5 room with a hinged door, an unannotated closet door, a window and a passage.
    static let room = makeRoom(
        outline: [Vec2(x: 0, z: 0), Vec2(x: 0, z: 5), Vec2(x: 4, z: 5), Vec2(x: 4, z: 0)],
        openings: [
            Opening(
                id: "door-1", kind: .door, wallID: "wall-4", offset: 0.3, width: 0.9, sillHeight: 0, height: 2.03,
                swing: DoorSwing(style: .hinged, hinge: .nearStart, direction: .inward)),
            Opening(
                id: "closet-1", kind: .closetDoor, wallID: "wall-3", offset: 0.5, width: 1.2, sillHeight: 0,
                height: 2.03, swing: nil),
            Opening(
                id: "window-1", kind: .window, wallID: "wall-1", offset: 1.5, width: 1.2, sillHeight: 0.76,
                height: 1.37, swing: nil),
            Opening(
                id: "passage-1", kind: .passage, wallID: "wall-2", offset: 1.0, width: 1.0, sillHeight: 0,
                height: 2.1, swing: nil),
        ],
        fixedFeatures: [
            FixedFeature(
                id: "fireplace-1", kind: .fireplace,
                footprint: OrientedBox(center: Vec2(x: 2, z: 4.75), width: 1.5, depth: 0.5, yawDegrees: 180),
                height: 1.2, blocksFloor: true)
        ]
    )

    /// `room` with a floor, walls and one wall of its own, every kind of source among them (decision 761).
    static let roomWithSurfaces: Room = {
        var copy = room
        copy.surfaces = RoomSurfaces(
            floor: SurfaceFinish(
                kind: .wood, lrv: 30, name: "White oak", source: .imported(from: .magicPlan, value: "Hardwood")),
            walls: SurfaceFinish(
                kind: .paint, color: LabColor(l: 94.2, a: -0.4, b: 3.1), lrv: 88, name: "Made-up White", source: .lab),
            wallFinishes: [
                WallFinish(
                    wallID: "wall-2",
                    finish: SurfaceFinish(kind: .tile, color: LabColor(l: 70, a: -12, b: 8), source: .photo)),
                WallFinish(
                    wallID: "wall-4",
                    finish: SurfaceFinish(kind: .paint, color: LabColor(l: 50, a: -20, b: 10), source: .hex)),
            ])
        copy.schemaVersion = 3
        return copy
    }()

    /// A made-up image's name: a digest no real file has (decision 820).
    static let wallImage = SurfaceImage(
        digest: String(repeating: "ab", count: 32), fileExtension: .png, quarterTurns: 1)

    /// A made-up running-bond tile, its rows offset by a third (decision 1183): a 0.6 × 0.3 m repeat, built three rows
    /// tall, from a made-up 1200 × 900 swatch whose digest no real file has.
    static let tile = SurfaceTile(
        width: 0.6, height: 0.9, match: .offset(denominator: 3), repeatWidth: 0.6, repeatHeight: 0.3,
        widthSource: .page, heightSource: .counted,
        original: SurfaceTile.Original(
            digest: String(repeating: "ef", count: 32), fileExtension: .jpg, pixelWidth: 1200, pixelHeight: 900),
        crop: SurfaceTile.PixelRect(x: 100, y: 50, width: 600, height: 300),
        page: "https://example.com/made-up-tile",
        plank: SurfaceTile.Plank(faceWidth: 0.1, count: 3, seams: [200, 300.5], grainVertical: false))

    /// A made-up image tiled by `tile` (decision 1183).
    static let tiledImage = SurfaceImage(
        digest: String(repeating: "12", count: 32), fileExtension: .png, quarterTurns: 0, tile: tile)

    /// `room` with an image on its walls and on one wall of its own, over a kept color, version 4 (decision 820).
    static let roomWithWallImage: Room = {
        var copy = room
        copy.surfaces = RoomSurfaces(
            walls: SurfaceFinish(kind: .paint, source: .image, image: wallImage),
            wallFinishes: [
                WallFinish(
                    wallID: "wall-2",
                    finish: SurfaceFinish(
                        kind: .other, color: LabColor(l: 70, a: -12, b: 8), source: .hex,
                        image: SurfaceImage(digest: String(repeating: "cd", count: 32), fileExtension: .jpg)))
            ])
        copy.schemaVersion = 4
        return copy
    }()

    static let style = StyleDirection(
        name: "Warm modern",
        palette: Palette(
            dominant: NamedColor(name: "Oat", hex: "#E8DFD0"),
            secondary: NamedColor(name: "Walnut", hex: "#5C4033"),
            accent: NamedColor(name: "Rust", hex: "#B7410E")),
        materials: ["walnut", "linen", "brass"],
        lightingLayers: LightingLayers(
            ambient: "Ceiling fixture on a dimmer.", task: "Reading lamp by the armchair.",
            accent: "Picture light over the art."))

    static let layout = Layout(
        id: "layout-1", roomID: room.id, name: "Sample",
        items: [
            PlacedItem(
                id: "sofa-1", kind: .sofa, name: "Sofa", size: ItemSize(width: 2.1, depth: 0.95, height: 0.85),
                position: Vec2(x: 2, z: 1.2), yawDegrees: 0, elevation: 0, mount: .floor, locked: true,
                placedBy: .user, zoneID: "conversation", rationale: "Faces the fireplace."),
            PlacedItem(
                id: "tv-1", kind: .tv, name: "TV", size: ItemSize(width: 1.45, depth: 0.06, height: 0.85),
                position: Vec2(x: 3.95, z: 2.5), yawDegrees: 270, elevation: 1.0, mount: .wall, locked: false,
                placedBy: .designer, zoneID: nil, rationale: nil),
            PlacedItem(
                id: "lamp-1", kind: .tableLamp, name: "Lamp", size: ItemSize(width: 0.3, depth: 0.3, height: 0.5),
                position: Vec2(x: 0.5, z: 0.5), yawDegrees: 0, elevation: 0.6, mount: .surface, locked: false,
                placedBy: .solver, zoneID: "reading", rationale: nil),
        ],
        zones: [
            Zone(id: "conversation", purpose: .conversation, focalPoint: .feature(id: "fireplace-1")),
            Zone(id: "media", purpose: .media, focalPoint: .item(id: "tv-1")),
            Zone(id: "reading", purpose: .reading, focalPoint: .opening(id: "window-1")),
            Zone(id: "entry", purpose: .entry, focalPoint: .wallPoint(wallID: "wall-2", offset: 2.0)),
            Zone(id: "storage", purpose: .storage, focalPoint: nil),
        ],
        style: style,
        rationale: "A sample that uses every optional field.",
        provenance: LayoutProvenance(path: .direct, model: "sample-model", createdAt: date))

    /// `layout` proposing a floor and one wall of its own (decision 762).
    static let layoutWithProposals: Layout = {
        var copy = layout
        copy.proposedSurfaces = RoomSurfaces(
            floor: SurfaceFinish(
                kind: .carpet, color: LabColor(l: 70, a: 3, b: 12), name: "Made-up Wool", source: .photo),
            wallFinishes: [
                WallFinish(
                    wallID: "wall-3",
                    finish: SurfaceFinish(kind: .paint, color: LabColor(l: 52, a: -18, b: 14), lrv: 21, source: .lab))
            ])
        copy.schemaVersion = 2
        return copy
    }()

    /// `layout` ignoring a made-up door-swing finding and a soft finding with an occurrence (decision 1403).
    static let layoutWithIgnores: Layout = {
        var copy = layout
        copy.ignoredFindings = [
            IgnoredFinding(
                identity: FindingIdentity(
                    ruleID: "doorSwingClear", key: "swingReach", itemIDs: [], openingIDs: ["door-1"], featureIDs: []),
                acceptedItemIDs: ["lamp-1", "sofa-1"], value: 0.135, unit: .meters, ignoredAt: date,
                note: "The door stays open."),
            IgnoredFinding(
                identity: FindingIdentity(
                    ruleID: "focalPointDefined", key: "", itemIDs: [], openingIDs: [], featureIDs: [], occurrence: 1),
                score: 0.5, ignoredAt: date),
        ]
        copy.schemaVersion = Layout.ignoredFindingsSchemaVersion
        return copy
    }()

    static let range = LengthRange(min: 0.4, max: 0.5)

    static let relationships: [Relationship] = [
        .faces(item: "sofa-1", target: .feature(id: "fireplace-1"), distanceRange: LengthRange(min: 1.8, max: 2.7)),
        .faces(item: "armchair-1", target: .item(id: "sofa-1"), distanceRange: nil),
        .againstWall(item: "sofa-1", wallID: "wall-4"),
        .againstWall(item: "bookshelf-1", wallID: nil),
        .centeredOn(item: "rug-1", target: .item(id: "coffee-table-1")),
        .inFrontOf(item: "coffee-table-1", target: .item(id: "sofa-1"), gapRange: range),
        .inFrontOf(item: "ottoman-1", target: .item(id: "armchair-1"), gapRange: nil),
        .beside(item: "side-table-1", target: .item(id: "sofa-1"), side: .left, gapRange: range),
        .beside(item: "side-table-2", target: .item(id: "sofa-1"), side: .right, gapRange: nil),
        .beside(item: "plant-1", target: .opening(id: "window-1"), side: .either, gapRange: nil),
        .flanking(items: ["lamp-1", "lamp-2"], target: .wallPoint(wallID: "wall-2", offset: 2)),
        .onRug(items: ["sofa-1", "armchair-1"], rug: "rug-1", legs: .front),
        .onRug(items: ["coffee-table-1"], rug: "rug-1", legs: .all),
        .onRug(items: ["bench-1"], rug: "rug-1", legs: .off),
        .near(item: "floor-lamp-1", target: .item(id: "armchair-1"), maxDistance: 0.5),
        .awayFrom(item: "sofa-1", target: .opening(id: "door-1"), minDistance: 1.0),
        .around(items: ["chair-1", "chair-2"], target: .item(id: "table-1")),
        .inRoom(item: "sofa-1"),
        .inCorner(item: "armchair-1", wallIDs: ["wall-1", "wall-2"]),
        .inCorner(item: "armchair-1", wallIDs: nil),
        .facesFocalPoint(item: "sofa-1", distanceRange: LengthRange(min: 1.8, max: 2.7)),
        .facesFocalPoint(item: "armchair-1", distanceRange: nil),
        .seatedAt(item: "desk-chair-1", desk: "desk-1"),
    ]

    static let intent = DesignIntent(
        zones: [
            ZoneIntent(id: "conversation", purpose: .conversation, focalPoint: .feature(id: "fireplace-1")),
            ZoneIntent(id: "sleeping", purpose: .sleeping, focalPoint: nil),
            ZoneIntent(id: "work", purpose: .work, focalPoint: nil),
            ZoneIntent(id: "dining", purpose: .dining, focalPoint: nil),
        ],
        items: [
            ItemIntent(
                id: "sofa-1", kind: .sofa, zoneID: "conversation", widthRange: LengthRange(min: 1.8, max: 2.2),
                depthRange: LengthRange(min: 0.85, max: 1.0), heightRange: LengthRange(min: 0.75, max: 0.9),
                required: true, isAnchor: true, mount: .floor),
            ItemIntent(
                id: "art-1", kind: .wallArt, zoneID: "conversation", widthRange: LengthRange(min: 0.6, max: 1.2),
                depthRange: LengthRange(min: 0.02, max: 0.05), heightRange: LengthRange(min: 0.5, max: 0.9),
                required: false, isAnchor: false, mount: .wall),
        ],
        relationships: relationships,
        style: style,
        rationale: "Conversation around the fireplace.")

    static let editOperations: [EditOperation] = [
        .move(itemID: "sofa-1", position: Vec2(x: 2, z: 1.5)),
        .rotate(itemID: "armchair-1", yawDegrees: 45),
        .swap(itemID: "coffee-table-1", constraint: "something smaller"),
        .add(item: intent.items[0]),
        .remove(itemID: "plant-1"),
        .restyle(instruction: "Make it feel warmer."),
        .changeZoneIntent(zoneID: "reading", purpose: .work),
        .lock(itemID: "sofa-1"),
        .unlock(itemID: "sofa-1"),
        .tryAlternative(scope: .item(id: "sofa-1")),
        .tryAlternative(scope: .zone(id: "conversation")),
        .tryAlternative(scope: .room),
        .resize(itemID: "sofa-1", size: ItemSize(width: 2.1, depth: 0.95, height: 0.8)),
        .place(item: layout.items[0]),
        .setProfile(profileID: "japandi"),
        .setProfile(profileID: nil),
        .setPiece(
            itemID: "sofa-1",
            piece: PieceAssignment(
                pieceID: "harbor-sofa", kind: .sofa, size: ItemSize(width: 2.134, depth: 0.94, height: 0.838))),
        .setPiece(itemID: "sofa-1", piece: nil),
        .setSurfaces(RoomSurfaces(floor: SurfaceFinish(kind: .tile, source: .lab))),
        .setSurfaces(nil),
        .setCoverings([
            OpeningCovering(openingID: "window-1", covering: WindowCovering(type: .honeycomb, source: .lab))
        ]),
        .setCoverings(nil),
        .ignoreFinding(ignoredSwing),
        .restoreFinding(ignoredSwing.identity),
        .setZonePurpose(zoneID: "reading", purpose: .work),
        .stand(itemID: "basket-1", on: "dresser-1"),
        .stand(itemID: "basket-1", on: "dresser-1", position: Vec2(x: 1.5, z: 0.3)),
        .stand(itemID: "basket-1", on: nil),
        .setSeatHeight(itemID: "sofa-1", height: 0.45),
        .setSeatHeight(itemID: "sofa-1", height: nil),
    ]

    /// A chair's reach into a door's swing, ignored with a note.
    static let ignoredSwing = IgnoredFinding(
        identity: FindingIdentity(
            ruleID: "doorSwingClear", key: "swingReach", itemIDs: [], openingIDs: ["door-1"], featureIDs: []),
        acceptedItemIDs: ["armchair-1"], value: 0.14, unit: .meters, ignoredAt: date,
        note: "The door only opens halfway.")

    static let house = HouseManifest(name: "Maple Street", rooms: ["living", "primary-bedroom", "office-2"])

    static let manifest = ProjectManifest(
        id: "project-1", name: "Sample", createdAt: date, modifiedAt: date, activeVariant: "cozy",
        variants: [
            VariantInfo(name: "Cozy", file: "designs/cozy.json", createdAt: date, note: "First pass."),
            VariantInfo(name: "Open", file: "designs/open.json", createdAt: date, note: nil),
        ])
}

/// A room whose walls are derived from the outline edges in order, named `wall-1`, `wall-2`, …, 2.44 m high.
func makeRoom(
    id: String = "room-1",
    outline: [Vec2],
    openings: [Opening] = [],
    fixedFeatures: [FixedFeature] = []
) -> Room {
    let walls = outline.indices.map { index in
        Wall(
            id: "wall-\(index + 1)", start: outline[index], end: outline[(index + 1) % outline.count], height: 2.44)
    }
    return Room(
        id: id, name: "Test room", roomType: .livingRoom, outline: outline, ceilingHeight: 2.44, walls: walls,
        openings: openings, fixedFeatures: fixedFeatures, provenance: Samples.provenance)
}

func makeItem(
    id: String,
    kind: FurnitureKind = .armchair,
    width: Double = 0.8,
    depth: Double = 0.8,
    position: Vec2 = Vec2(x: 2, z: 2),
    yawDegrees: Double = 0,
    zoneID: String? = nil
) -> PlacedItem {
    PlacedItem(
        id: id, kind: kind, name: id, size: ItemSize(width: width, depth: depth, height: 0.8), position: position,
        yawDegrees: yawDegrees, elevation: 0, mount: .floor, locked: false, placedBy: .designer, zoneID: zoneID,
        rationale: nil)
}

func makeLayout(items: [PlacedItem] = [], zones: [Zone] = [], roomID: String = "room-1") -> Layout {
    Layout(
        id: "layout-1", roomID: roomID, name: "Test layout", items: items, zones: zones, style: nil, rationale: nil,
        provenance: LayoutProvenance(path: .handAuthored, model: nil, createdAt: Samples.date))
}

/// The repo's `Fixtures/` directory, found from this source file's location.
let fixturesRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures")

/// The closets spec's hall and its closet (decision 1310), shared by the closet tests.
enum ClosetSamples {
    /// The spec's hall: 6 m × 3 m, ceiling 2.44, counterclockwise, wall-2 its east wall (x = 6), door-6 and door-7 on
    /// wall-2 (kind `.door`, no swing), door-1 on the west wall as the way in.
    static func hall() -> Room {
        let outline = [Vec2(x: 0, z: 3), Vec2(x: 6, z: 3), Vec2(x: 6, z: 0), Vec2(x: 0, z: 0)]
        let walls = outline.indices.map { index in
            Wall(
                id: "wall-\(index + 1)", start: outline[index], end: outline[(index + 1) % outline.count],
                height: 2.44)
        }
        return Room(
            id: "hall", name: "Made-up Hall", roomType: .other, outline: outline, ceilingHeight: 2.44, walls: walls,
            openings: [
                Opening(
                    id: "door-1", kind: .door, wallID: "wall-4", offset: 1.0, width: 0.9, sillHeight: 0,
                    height: 2.03),
                Opening(
                    id: "door-6", kind: .door, wallID: "wall-2", offset: 0.2, width: 1.2, sillHeight: 0,
                    height: 2.03),
                Opening(
                    id: "door-7", kind: .door, wallID: "wall-2", offset: 1.6, width: 1.2, sillHeight: 0,
                    height: 2.03),
            ],
            fixedFeatures: [], provenance: Samples.provenance)
    }

    /// (6.12, 0), (8.12, 0), (8.12, 3), (6.12, 3): behind wall-2, 0.12 m from it, through door-6 and door-7.
    static func hallCloset(id: String = "closet-1", openingIDs: [String] = ["door-6", "door-7"]) -> Closet {
        Closet(
            id: id,
            outline: [Vec2(x: 6.12, z: 0), Vec2(x: 8.12, z: 0), Vec2(x: 8.12, z: 3), Vec2(x: 6.12, z: 3)],
            ceilingHeight: 2.44, openingIDs: openingIDs)
    }

    /// The hall with that closet attached (both doors sliding closet doors), validated with decision 1311's checks.
    static func hallWithCloset() -> Room {
        var room = hall()
        for index in room.openings.indices where ["door-6", "door-7"].contains(room.openings[index].id) {
            room.openings[index].kind = .closetDoor
            room.openings[index].swing = DoorSwing(style: .sliding)
        }
        room.closets = [hallCloset()]
        do {
            return try room.validated()
        } catch {
            fatalError("The closet sample hall does not validate: \(error)")
        }
    }

    /// A dresser 0.9 × 0.45 × 0.8 at `center`, yaw 270 (facing −x), id "dresser-9".
    static func dresser(at center: Vec2) -> PlacedItem {
        PlacedItem(
            id: "dresser-9", kind: .dresser, name: "dresser-9", size: ItemSize(width: 0.9, depth: 0.45, height: 0.8),
            position: center, yawDegrees: 270, elevation: 0, mount: .floor, locked: false, placedBy: .designer,
            zoneID: nil, rationale: nil)
    }
}
