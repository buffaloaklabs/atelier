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
}
