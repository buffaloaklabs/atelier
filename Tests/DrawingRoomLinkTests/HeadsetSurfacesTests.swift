import AtelierCore
import Foundation
import Testing

@testable import DrawingRoomLink

/// The copy of a room and layout the anchored viewer is sent: no floor image and no tiled image (decision 1186).
struct HeadsetSurfacesTests {
    static let beige = LabColor(l: 80, a: 2, b: 12)
    static let oak = LabColor(l: 62, a: 8, b: 28)

    /// A made-up straight repeat half a meter square, cut from a made-up original named by `character`.
    static func tile(_ character: Character = "f") -> SurfaceTile {
        SurfaceTile(
            width: 0.5, height: 0.5, match: .straight, repeatWidth: 0.5, repeatHeight: 0.5, widthSource: .page,
            heightSource: .page,
            original: SurfaceTile.Original(
                digest: madeUpDigest(character), fileExtension: .png, pixelWidth: 100, pixelHeight: 100),
            crop: SurfaceTile.PixelRect(x: 0, y: 0, width: 100, height: 100))
    }

    static func image(_ character: Character, tiled: Bool = false) -> SurfaceImage {
        SurfaceImage(digest: madeUpDigest(character), fileExtension: .png, tile: tiled ? tile() : nil)
    }

    /// `living-rect` with a floor image and a source ID, so at version 9 and without the image at 8; and its `good`
    /// layout proposing a tiled `wall-2`, a stretched `wall-3` and a floor image, so at version 7 and without them at 3.
    static func tiledRoomAndLayout() throws -> (Room, Layout) {
        var room = try linkFixtures.room("living-rect")
        room.sourceUID = "made-up-room-uid"
        room.surfaces = RoomSurfaces(floor: SurfaceFinish(kind: .wood, color: oak, source: .photo, image: image("a")))
        room = try room.validated()
        var layout = try linkFixtures.layout(room: "living-rect", variant: "good")
        layout.proposedSurfaces = RoomSurfaces(
            floor: SurfaceFinish(kind: .tile, source: .image, image: image("b", tiled: true)),
            wallFinishes: [
                WallFinish(
                    wallID: "wall-2",
                    finish: SurfaceFinish(kind: .paint, color: beige, source: .lab, image: image("c", tiled: true))),
                WallFinish(wallID: "wall-3", finish: SurfaceFinish(kind: .other, source: .image, image: image("d"))),
            ])
        layout = try layout.validated(in: room)
        return (room, layout)
    }

    @Test func aFloorImageAndATiledWallAreStrippedAndTheVersionsFall() throws {
        let (room, layout) = try Self.tiledRoomAndLayout()
        #expect(room.schemaVersion == 9)
        #expect(layout.schemaVersion == 7)
        let stripped = try HeadsetSurfaces.stripped(room: room, layout: layout)
        #expect(stripped.changed)
        #expect(stripped.room.schemaVersion == 8)
        #expect(stripped.layout.schemaVersion == 3)
        #expect(stripped.room.surfaces?.floor?.image == nil)
        #expect(stripped.room.surfaces?.floor?.color == Self.oak)
        #expect(stripped.room.surfaces?.floor?.source == .photo)
        let proposed = try #require(stripped.layout.proposedSurfaces)
        #expect(proposed.floor?.image == nil)
        let wall2 = try #require(proposed.finish(ofWall: "wall-2"))
        #expect(wall2.image == nil)
        #expect(wall2.color == Self.beige)
        #expect(wall2.source == .lab)
        // A stretched wall image is kept.
        #expect(proposed.finish(ofWall: "wall-3")?.image == Self.image("d"))
    }

    @Test func aTiledSharedWallsFinishIsStripped() throws {
        var (room, layout) = try Self.tiledRoomAndLayout()
        room.surfaces = RoomSurfaces(
            walls: SurfaceFinish(kind: .paint, source: .image, image: Self.image("e", tiled: true)))
        room = try room.validated()
        layout.proposedSurfaces = nil
        layout = try layout.validated(in: room)
        let stripped = try HeadsetSurfaces.stripped(room: room, layout: layout)
        #expect(stripped.changed)
        #expect(stripped.room.surfaces?.walls?.image == nil)
        #expect(stripped.room.schemaVersion == 8)
        #expect(stripped.layout.schemaVersion == 1)
    }

    @Test func aStretchedWallImageIsKept() throws {
        var (room, layout) = try Self.tiledRoomAndLayout()
        room.surfaces = RoomSurfaces(walls: SurfaceFinish(kind: .paint, source: .image, image: Self.image("a")))
        room = try room.validated()
        layout.proposedSurfaces = RoomSurfaces(wallFinishes: [
            WallFinish(wallID: "wall-3", finish: SurfaceFinish(kind: .other, source: .image, image: Self.image("d")))
        ])
        layout = try layout.validated(in: room)
        let stripped = try HeadsetSurfaces.stripped(room: room, layout: layout)
        #expect(!stripped.changed)
        #expect(stripped.room == room)
        #expect(stripped.layout == layout)
    }

    @Test func anImageOnlyFinishBecomesItsKindsColor() throws {
        let (room, layout) = try Self.tiledRoomAndLayout()
        let stripped = try HeadsetSurfaces.stripped(room: room, layout: layout)
        let floor = try #require(stripped.layout.proposedSurfaces?.floor)
        #expect(floor.source == .lab)
        #expect(floor.color == nil)
        #expect(floor.kind == .tile)
        #expect(!floor.isPainted)
    }

    /// `living-rect/good` ignoring a made-up door-swing finding (decision 1403).
    static func ignoringLayout() throws -> (Room, Layout) {
        let room = try linkFixtures.room("living-rect")
        var layout = try linkFixtures.layout(room: "living-rect", variant: "good")
        layout.ignoredFindings = [
            IgnoredFinding(
                identity: FindingIdentity(
                    ruleID: "doorSwingClear", key: "swingReach", itemIDs: [], openingIDs: ["door-1"], featureIDs: []),
                acceptedItemIDs: ["armchair-1"], value: 0.135, unit: .meters,
                ignoredAt: Date(timeIntervalSince1970: 1_790_000_000), note: "Made-up note.")
        ]
        return (room, try layout.validated(in: room))
    }

    @Test func theHeadsetsCopyCarriesNoIgnores() throws {
        let (room, layout) = try Self.ignoringLayout()
        #expect(layout.schemaVersion == Layout.ignoredFindingsSchemaVersion)
        let stripped = try HeadsetSurfaces.stripped(room: room, layout: layout)
        #expect(stripped.changed)
        #expect(stripped.layout.ignoredFindings == nil)
        #expect(stripped.layout.schemaVersion < Layout.ignoredFindingsSchemaVersion)
        #expect(stripped.layout == layout.withoutIgnoredFindings())
        #expect(stripped.room == room)
    }

    @Test func aSceneWithoutItsIgnoresAddsNoTiledNote() async throws {
        let (room, layout) = try Self.ignoringLayout()
        let made = try await SceneMessage.make(
            room: room, layout: layout, layoutName: "living-rect – good", invalidSummary: nil, pieceModels: [:],
            digests: ModelDigests())
        #expect(!made.notes.contains(SceneMessage.tiledFinishesNote))
        #expect(made.scene.layout.ignoredFindings == nil)
        let text = String(decoding: try ContractCoding.encoder.encode(made.scene), as: UTF8.self)
        #expect(!text.contains("ignoredFindings"))
        #expect(!text.contains("Made-up note."))
    }

    // MARK: A designer's finish (decision 1264)

    static let sage = LabColor(l: 60, a: -8, b: 10)

    /// `living-rect/good` proposing the designer's paint on every wall and `wall-3`, and nothing with an image.
    static func designedLayout() throws -> (Room, Layout) {
        let room = try linkFixtures.room("living-rect")
        var layout = try linkFixtures.layout(room: "living-rect", variant: "good")
        layout.proposedSurfaces = RoomSurfaces(
            floor: SurfaceFinish(kind: .wood, color: oak, source: .designer),
            walls: SurfaceFinish(kind: .paint, color: sage, lrv: 28, name: "Made-up Sage", source: .designer),
            wallFinishes: [
                WallFinish(wallID: "wall-3", finish: SurfaceFinish(kind: .paint, color: beige, source: .designer))
            ])
        return (room, try layout.validated(in: room))
    }

    @Test func theHeadsetCopyCarriesADesignerFinishAsHex() throws {
        let (room, layout) = try Self.designedLayout()
        #expect(layout.schemaVersion == Layout.designerFinishSchemaVersion)
        let stripped = try HeadsetSurfaces.stripped(room: room, layout: layout)
        #expect(stripped.changed)
        #expect(stripped.layout.schemaVersion <= 7)
        #expect(stripped.room == room)
        // Everything but the source is as it was.
        var expected = try #require(layout.proposedSurfaces)
        expected.floor?.source = .hex
        expected.walls?.source = .hex
        expected.wallFinishes[0].finish.source = .hex
        #expect(stripped.layout.proposedSurfaces == expected)
    }

    @Test func theHeadsetCopyHasNoSeatHeightAndKeepsWhatStandsThere() throws {
        let room = try linkFixtures.room("living-rect").validated()
        var layout = try linkFixtures.layout(room: "living-rect", variant: "good").validated(in: room)
        let plain = layout
        let sofa = try #require(layout.items.firstIndex { $0.id == "sofa-1" })
        let plant = try #require(layout.items.firstIndex { $0.id == "plant-1" })
        layout.items[sofa].seatHeight = 0.45
        layout.items[plant].mount = .surface
        layout.items[plant].elevation = 0.45
        layout.items[plant].placedBy = .user
        layout.items[plant].position = layout.items[sofa].position
        layout = try layout.validated(in: room)
        #expect(layout.schemaVersion == Layout.seatHeightSchemaVersion)
        let stripped = try HeadsetSurfaces.stripped(room: room, layout: layout)
        #expect(stripped.changed && stripped.layout.schemaVersion == plain.schemaVersion)
        #expect(stripped.layout.items.allSatisfy { $0.seatHeight == nil })
        #expect(stripped.layout.item("plant-1") == layout.item("plant-1"))
        #expect(try !HeadsetSurfaces.stripped(room: room, layout: plain).changed)
    }

    /// The scene says how high a seat is beside the layout, which has none (decision 1884).
    @Test func theSceneCarriesSeatHeightsBesideTheLayout() async throws {
        let room = try linkFixtures.room("living-rect").validated()
        var layout = try linkFixtures.layout(room: "living-rect", variant: "good").validated(in: room)
        func scene() async throws -> SceneMessage {
            try await SceneMessage.make(
                room: room, layout: layout, layoutName: "living-rect – good", invalidSummary: nil, pieceModels: [:],
                digests: ModelDigests()
            ).scene
        }
        let plain = try await scene()
        #expect(plain.seatHeights == nil)
        #expect(!String(decoding: try ContractCoding.encoder.encode(plain), as: UTF8.self).contains("seatHeight"))
        let sofa = try #require(layout.items.firstIndex { $0.id == "sofa-1" })
        layout.items[sofa].seatHeight = 0.45
        layout = try layout.validated(in: room)
        let made = try await scene()
        #expect(made.seatHeights == [SeatHeight(itemID: "sofa-1", height: 0.45)])
        #expect(made.layout.schemaVersion == plain.layout.schemaVersion)
        let data = try ContractCoding.encoder.encode(made)
        #expect(
            try ContractCoding.decoder.decode(SceneMessage.self, from: data).checked().seatHeights == made.seatHeights)
        let refused: [[SeatHeight]] = [
            [SeatHeight(itemID: "no-such-item", height: 0.45)],
            [SeatHeight(itemID: "coffee-table-1", height: 0.2)],
            [SeatHeight(itemID: "sofa-1", height: 0.45), SeatHeight(itemID: "sofa-1", height: 0.4)],
            [SeatHeight(itemID: "sofa-1", height: 0)],
            [SeatHeight(itemID: "sofa-1", height: 9)],
        ]
        for seats in refused {
            var bad = made
            bad.seatHeights = seats
            #expect(throws: LinkError.self) { try bad.checked() }
        }
    }

    @Test func aDesignerFinishAloneAddsNoTiledNote() async throws {
        let (room, layout) = try Self.designedLayout()
        let made = try await SceneMessage.make(
            room: room, layout: layout, layoutName: "living-rect – good", invalidSummary: nil, pieceModels: [:],
            digests: ModelDigests())
        #expect(made.notes.isEmpty)
        let data = try ContractCoding.encoder.encode(made.scene)
        // The source, not an item's `placedBy`.
        #expect(!String(decoding: data, as: UTF8.self).contains("\"type\" : \"designer\""))
        let checked = try ContractCoding.decoder.decode(SceneMessage.self, from: data).checked()
        #expect(checked.layout.proposedSurfaces?.finish(ofWall: "wall-1")?.color == Self.sage)
    }

    @Test func aDesignerFinishBesideATiledImageAndAnIgnoreKeepsTheNote() async throws {
        let (room, designed) = try Self.designedLayout()
        var layout = designed
        layout.proposedSurfaces?.walls?.image = Self.image("c", tiled: true)
        layout.ignoredFindings = try Self.ignoringLayout().1.ignoredFindings
        layout = try layout.validated(in: room)
        let stripped = try HeadsetSurfaces.stripped(room: room, layout: layout)
        #expect(stripped.layout.schemaVersion == 2)
        #expect(stripped.layout.proposedSurfaces?.walls?.source == .hex)
        #expect(stripped.layout.proposedSurfaces?.walls?.image == nil)
        #expect(stripped.layout.proposedSurfaces?.walls?.color == Self.sage)
        let made = try await SceneMessage.make(
            room: room, layout: layout, layoutName: "living-rect – good", invalidSummary: nil, pieceModels: [:],
            digests: ModelDigests())
        #expect(made.notes == [SceneMessage.tiledFinishesNote])
    }

    /// The copy never makes a room's refused source look typed.
    @Test func aRoomsDesignerFinishIsNotTurnedIntoHex() throws {
        var (room, layout) = try Self.designedLayout()
        room.surfaces = RoomSurfaces(walls: SurfaceFinish(kind: .paint, color: Self.sage, source: .designer))
        layout.proposedSurfaces?.walls = nil
        #expect(throws: ValidationError.self) { try HeadsetSurfaces.stripped(room: room, layout: layout) }
    }

    @Test func aStrippedSceneDecodesAndValidatesAtTheOlderVersions() async throws {
        let (room, layout) = try Self.tiledRoomAndLayout()
        let made = try await SceneMessage.make(
            room: room, layout: layout, layoutName: "living-rect – good", invalidSummary: nil, pieceModels: [:],
            digests: ModelDigests())
        let data = try ContractCoding.encoder.encode(made.scene)
        let decoded = try ContractCoding.decoder.decode(SceneMessage.self, from: data)
        let checked = try decoded.checked()
        #expect(checked.room.schemaVersion <= 8)
        #expect(checked.layout.schemaVersion <= 6)
        // What an older headset reads: versions it knows, no tile (its `repeatWidth`) and no floor image.
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let roomObject = try #require(object["room"] as? [String: Any])
        let layoutObject = try #require(object["layout"] as? [String: Any])
        #expect((roomObject["schemaVersion"] as? Int).map { $0 <= 8 } == true)
        #expect((layoutObject["schemaVersion"] as? Int).map { $0 <= 6 } == true)
        let text = String(decoding: data, as: UTF8.self)
        #expect(!text.contains("repeatWidth"))
        #expect(!text.contains(madeUpDigest("a")))
        #expect(!text.contains(madeUpDigest("b")))
    }

    /// Closets, cabinetry, tiles, a floor image, the designer's mark and an ignore at once: each is left out, and what is
    /// left is at the lowest version that holds it (decisions 1186, 1264, 1320, 1370 and 1403).
    @Test func everythingAnOlderHeadsetRefusesIsLeftOutTogether() throws {
        var room = try linkFixtures.room("bedroom-closets").validated()
        let plainVersion = HeadsetClosets.stripped(room).schemaVersion
        room.fixedFeatures += try linkFixtures.room("dining-cabinets").fixedFeatures.filter {
            ["baseCabinet-1", "wallCabinet-1"].contains($0.id)
        }
        room.surfaces = RoomSurfaces(
            floor: SurfaceFinish(kind: .wood, color: Self.oak, source: .photo, image: Self.image("a")))
        room = try room.validated()
        var layout = try linkFixtures.layout(room: "bedroom-closets", variant: "good")
        layout.proposedSurfaces = RoomSurfaces(
            walls: SurfaceFinish(kind: .paint, color: Self.sage, source: .designer, image: Self.image("c", tiled: true))
        )
        layout.ignoredFindings = try Self.ignoringLayout().1.ignoredFindings
        layout = try layout.validated(in: room)
        #expect(room.schemaVersion == Room.cabinetrySchemaVersion)
        #expect(layout.schemaVersion == Layout.designerFinishSchemaVersion)

        let stripped = try HeadsetSurfaces.stripped(room: room, layout: layout)
        #expect(stripped.changed)
        #expect(stripped.room.closets == nil && !stripped.room.fixedFeatures.contains(where: \.needsCabinetryVersion))
        #expect(stripped.room.surfaces?.hasFloorImageOrTile == false)
        #expect(stripped.layout.ignoredFindings == nil)
        #expect(
            stripped.layout.proposedSurfaces
                == RoomSurfaces(walls: SurfaceFinish(kind: .paint, color: Self.sage, source: .hex)))
        #expect(stripped.room.schemaVersion == stripped.room.lowestSchemaVersion)
        #expect(stripped.room.schemaVersion == max(plainVersion, 3) && stripped.layout.schemaVersion == 2)
    }

    // MARK: Cabinetry (decision 1370)

    /// `dining-cabinets` and its `good` layout.
    static func cabinetRoomAndLayout() throws -> (Room, Layout) {
        let room = try linkFixtures.room("dining-cabinets").validated()
        return (room, try linkFixtures.layout(room: "dining-cabinets", variant: "good").validated(in: room))
    }

    /// The kinds and keys of a fixed feature that a headset build from before cabinetry does not know, found among
    /// the encoded room's features.
    static func laterNames(in room: Room) throws -> [String] {
        let data = try ContractCoding.encoder.encode(room)
        let object = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
        let features = try #require(object["fixedFeatures"] as? [[String: Any]])
        let kinds = features.compactMap { $0["kind"] as? String }
            .filter { FixedFeature.Kind(rawValue: $0)?.isLaterKind != false }
        let earlier: Set = ["id", "kind", "footprint", "height", "blocksFloor", "origin"]
        return kinds + features.flatMap(\.keys).filter { !earlier.contains($0) }
    }

    @Test func cabinetsReachTheHeadsetAsBuiltIns() throws {
        var (room, layout) = try Self.cabinetRoomAndLayout()
        #expect(!(try Self.laterNames(in: room)).isEmpty)
        room.fixedFeatures[0].counterFinish = SurfaceFinish(kind: .other, color: Self.beige, source: .lab)
        room.fixedFeatures[0].sourceUID = "made-up-cabinet-uid"
        room = try room.validated()
        layout = try layout.validated(in: room)
        let stripped = try HeadsetSurfaces.stripped(room: room, layout: layout)
        // The headset draws no feature, so nothing it shows has changed.
        #expect(!stripped.changed)
        #expect(stripped.layout == layout)
        let standing = room.fixedFeatures.filter { !$0.isOverhead }
        #expect(
            stripped.room.fixedFeatures
                == standing.map {
                    FixedFeature(
                        id: $0.id, kind: .builtIn, footprint: $0.footprint, height: $0.height, blocksFloor: true,
                        origin: $0.origin)
                })
        #expect(try Self.laterNames(in: stripped.room).isEmpty)
    }

    /// A feature of an earlier kind keeps it and loses only the later fields.
    @Test func anEarlierKindKeepsItsKind() throws {
        var (room, layout) = try Self.cabinetRoomAndLayout()
        let box = OrientedBox(center: Vec2(x: 5.1, z: 1), width: 0.8, depth: 0.2, yawDegrees: 270)
        room.fixedFeatures = [
            FixedFeature(
                id: "radiator-1", kind: .radiator, footprint: box, height: 0.6, blocksFloor: true, elevation: 0.1,
                sourceUID: "made-up-radiator-uid"),
            FixedFeature(
                id: "outlet-1", kind: .outlet, footprint: box, height: 0.1, blocksFloor: false, elevation: 0.3),
        ]
        room = try room.validated()
        for index in layout.zones.indices { layout.zones[index].focalPoint = nil }
        let stripped = try HeadsetSurfaces.stripped(room: room, layout: layout.validated(in: room))
        #expect(
            stripped.room.fixedFeatures == [
                FixedFeature(id: "radiator-1", kind: .radiator, footprint: box, height: 0.6, blocksFloor: true)
            ])
    }

    @Test func anOverheadCabinetIsLeftOut() throws {
        var (room, layout) = try Self.cabinetRoomAndLayout()
        let stripped = try HeadsetSurfaces.stripped(room: room, layout: layout)
        #expect(
            stripped.room.fixedFeatures.map(\.id) == [
                "baseCabinet-1", "baseCabinet-2", "baseCabinet-3", "baseCabinet-4", "tallCabinet-1", "island-1",
            ])
        // One whose elevation nobody has said hangs all the same.
        for index in room.fixedFeatures.indices { room.fixedFeatures[index].elevation = nil }
        room = try room.validated()
        layout = try layout.validated(in: room)
        #expect(try HeadsetSurfaces.stripped(room: room, layout: layout).room == stripped.room)
    }

    /// Every zone's focal point counts.
    @Test func anOverheadCabinetAFocalPointNamesIsKept() throws {
        var (room, layout) = try Self.cabinetRoomAndLayout()
        layout.zones[0].focalPoint = .feature(id: "wallCabinet-1")
        layout.zones += [
            Zone(id: "zone-b", purpose: .storage),
            Zone(id: "zone-c", purpose: .storage, focalPoint: .feature(id: "wallCabinet-3")),
        ]
        for id in ["wallCabinet-1", "wallCabinet-3"] {
            let index = try #require(room.fixedFeatures.firstIndex { $0.id == id })
            room.fixedFeatures[index].bodyFinish = SurfaceFinish(kind: .paint, name: "Made-up Navy", source: .lab)
            room.fixedFeatures[index].sourceUID = "made-up-\(id)"
        }
        room = try room.validated()
        layout = try layout.validated(in: room)
        let stripped = try HeadsetSurfaces.stripped(room: room, layout: layout)
        #expect(stripped.layout == layout)
        #expect(stripped.room.fixedFeature("wallCabinet-2") == nil)
        #expect(stripped.room.schemaVersion < Room.cabinetrySchemaVersion)
        #expect(try Self.laterNames(in: stripped.room).isEmpty)
        for id in ["wallCabinet-1", "wallCabinet-3"] {
            let kept = try #require(stripped.room.fixedFeature(id))
            #expect(kept.kind == .builtIn)
            #expect(kept.elevation == nil)
            #expect(kept.bodyFinish == nil && kept.sourceUID == nil)
            #expect(!kept.blocksFloor)
        }
        #expect(throws: Never.self) { try stripped.layout.validated(in: stripped.room.validated()) }
    }

    @Test func theStrippedRoomIsBelowTheCabinetryVersionAndValidates() async throws {
        let (room, layout) = try Self.cabinetRoomAndLayout()
        #expect(room.schemaVersion == Room.cabinetrySchemaVersion)
        let made = try await SceneMessage.make(
            room: room, layout: layout, layoutName: "dining-cabinets – good", invalidSummary: nil, pieceModels: [:],
            digests: ModelDigests())
        #expect(made.notes.isEmpty)
        let data = try ContractCoding.encoder.encode(made.scene)
        let scene = try ContractCoding.decoder.decode(SceneMessage.self, from: data).checked()
        #expect(scene.room.schemaVersion < Room.cabinetrySchemaVersion)
        #expect(scene.room.schemaVersion == made.scene.room.lowestSchemaVersion)
        #expect(scene.room == made.scene.room)
        #expect(scene.layout == layout)
        #expect(try Self.laterNames(in: made.scene.room).isEmpty)
    }

    /// A closet, a tiled wall, a floor image and cabinetry in one room: each step runs, and the version is the lowest
    /// that holds what is left.
    @Test func aRoomWithAClosetTilesAndCabinetryLosesAllThree() throws {
        var room = try linkFixtures.room("bedroom-closets").validated()
        var layout = try linkFixtures.layout(room: "bedroom-closets", variant: "good").validated(in: room)
        let plainVersion = HeadsetClosets.stripped(room).schemaVersion
        room.fixedFeatures += try linkFixtures.room("dining-cabinets").fixedFeatures.filter {
            ["baseCabinet-1", "wallCabinet-1"].contains($0.id)
        }
        room = try room.validated()
        layout = try layout.validated(in: room)
        #expect(room.closets != nil)
        #expect(room.schemaVersion == Room.cabinetrySchemaVersion)

        // The closet and the cabinetry alone are no change.
        let quiet = try HeadsetSurfaces.stripped(room: room, layout: layout)
        #expect(!quiet.changed)
        #expect(quiet.room.closets == nil)
        #expect(quiet.room.fixedFeatures.last?.id == "baseCabinet-1")
        #expect(quiet.room.schemaVersion == plainVersion)
        #expect(quiet.room == (try quiet.room.validated()))

        room.surfaces = RoomSurfaces(
            floor: SurfaceFinish(kind: .wood, color: Self.oak, source: .photo, image: Self.image("a")),
            walls: SurfaceFinish(kind: .paint, color: Self.beige, source: .lab, image: Self.image("c", tiled: true)))
        room = try room.validated()
        let stripped = try HeadsetSurfaces.stripped(room: room, layout: layout)
        #expect(stripped.changed)
        #expect(stripped.room.closets == nil)
        #expect(stripped.room.surfaces?.hasImage == false)
        #expect(stripped.room.schemaVersion == stripped.room.lowestSchemaVersion)
        #expect(stripped.room.schemaVersion < 9)
        #expect(try Self.laterNames(in: stripped.room).isEmpty)
    }

    @Test func aRoomWithoutCabinetryIsStrippedAsBefore() throws {
        for name in ["living-rect", "living-dining-open"] {
            let room = try linkFixtures.room(name).validated()
            let layout = try linkFixtures.layout(room: name, variant: "good").validated(in: room)
            let stripped = try HeadsetSurfaces.stripped(room: room, layout: layout)
            #expect(!stripped.changed)
            #expect(stripped.room == room)
            #expect(stripped.layout == layout)
        }
        #expect(try !linkFixtures.room("living-dining-open").fixedFeatures.isEmpty)
    }

    /// A floor type MagicPlan gave has no image to remove, so the room's surfaces are sent as they are.
    @Test func anImportedFloorIsSentAsItIs() throws {
        var room = try linkFixtures.room("living-rect")
        room.surfaces = RoomSurfaces(
            floor: SurfaceFinish(kind: .wood, source: .imported(from: .magicPlan, value: "Hardwood")))
        room = try room.validated()
        let layout = try linkFixtures.layout(room: "living-rect", variant: "good")
        let stripped = try HeadsetSurfaces.stripped(room: room, layout: layout)
        #expect(!stripped.changed && stripped.room == room && stripped.room.schemaVersion == 3)
    }
}
