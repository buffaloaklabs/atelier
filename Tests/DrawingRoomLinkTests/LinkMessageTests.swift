import AtelierCore
import Foundation
import Testing

@testable import DrawingRoomLink

/// The link's messages and their JSON (decision 523).
struct LinkMessageTests {
    static func roundTrip(_ message: LinkMessage) throws -> LinkMessage {
        let frame = try LinkFrame.encode(message)
        let header = try FrameHeader.decode(frame)
        return try LinkFrame.decodeMessage(header: header, json: frame.dropFirst(FrameHeader.size))
    }

    @Test func everyMessageRoundTrips() throws {
        let id = UUID(uuidString: "00000000-0000-0000-0000-00000000002A")!
        let messages: [LinkMessage] = [
            .scene(try sampleScene()), .stop, .needModels(digests: [madeUpDigest(), madeUpDigest("b")], images: []),
            .needModels(digests: [], images: [madeUpDigest("c")]), .needModels(digests: [], images: []),
            .shown(sendID: id, finishes: false), .shown(sendID: id, finishes: true),
            .refused(sendID: id, reason: "The cache is full."),
            .refused(sendID: nil, reason: "Another Mac is connected."),
            .paired(peerID: id, peerName: "Made-up Mac"),
            .pairingKey(
                PairingRecord(peerID: id, peerName: "Made-up Vision Pro", keyID: id, key: Data(repeating: 7, count: 32))
            ),
        ]
        for message in messages {
            #expect(try Self.roundTrip(message) == message)
        }
    }

    @Test func aSceneCarriesItsTypeTag() throws {
        let json = try ContractCoding.encoder.encode(LinkMessage.scene(try sampleScene()))
        let object = try #require(try JSONSerialization.jsonObject(with: json) as? [String: Any])
        #expect(object["type"] as? String == "scene")
        #expect(object["scene"] is [String: Any])
    }

    @Test func aSceneIsCheckedOnDecode() throws {
        var scene = try sampleScene()
        scene.models.append(ItemModel(itemID: "no-such-item", digest: madeUpDigest(), byteCount: 10))
        #expect(throws: LinkError.self) { try Self.roundTrip(.scene(scene)) }

        scene = try sampleScene()
        scene.models.append(scene.models[0])
        #expect(throws: LinkError.self) { try Self.roundTrip(.scene(scene)) }

        scene = try sampleScene()
        scene.models[0].byteCount = 0
        #expect(throws: LinkError.self) { try Self.roundTrip(.scene(scene)) }

        scene = try sampleScene()
        scene.layout.items[0].yawDegrees = 400
        #expect(throws: LinkError.self) { try Self.roundTrip(.scene(scene)) }
    }

    // MARK: Images (decision 842)

    static let white = SurfaceFinish(kind: .paint, color: LabColor(l: 95, a: 0, b: 2), source: .lab)

    static func image(_ character: Character, turns: Int = 0) -> SurfaceImage {
        SurfaceImage(digest: madeUpDigest(character), fileExtension: .png, quarterTurns: turns)
    }

    /// `sampleScene()` with `wall-2` proposed in image B, and `rug-1` given image C.
    static func sceneWithImages() throws -> SceneMessage {
        var scene = try sampleScene()
        scene.layout.proposedSurfaces = RoomSurfaces(
            wallFinishes: [
                WallFinish(wallID: "wall-2", finish: SurfaceFinish(kind: .paint, source: .image, image: image("b")))
            ])
        scene.layout.schemaVersion = Layout.schemaVersion(
            forProposedSurfaces: scene.layout.proposedSurfaces, items: scene.layout.items)
        scene.rugImages = [RugImage(itemID: "rug-1", image: image("c"))]
        scene.images = [
            SceneImage(digest: madeUpDigest("b"), fileExtension: .png, byteCount: 1_000),
            SceneImage(digest: madeUpDigest("c"), fileExtension: .png, byteCount: 2_000),
        ]
        return scene
    }

    @Test func aSceneWithoutImagesEncodesAsBefore() throws {
        let scene = String(
            decoding: try ContractCoding.encoder.encode(LinkMessage.scene(try sampleScene())), as: UTF8.self)
        #expect(!scene.contains("\"images\""))
        #expect(!scene.contains("rugImages"))
        let need = String(
            decoding: try ContractCoding.encoder.encode(LinkMessage.needModels(digests: [madeUpDigest()], images: [])),
            as: UTF8.self)
        #expect(!need.contains("images"))
        let shown = String(
            decoding: try ContractCoding.encoder.encode(LinkMessage.shown(sendID: UUID(), finishes: false)),
            as: UTF8.self)
        #expect(!shown.contains("finishes"))
        #expect(
            SceneMessage(
                sendID: UUID(), room: try sampleScene().room, layout: try sampleScene().layout, layoutName: "x",
                invalidSummary: nil, models: [], images: [], rugImages: []
            ).images == nil)
    }

    @Test func anOlderPeersMessagesDecode() throws {
        let need = try ContractCoding.decoder.decode(
            LinkMessage.self, from: Data(#"{"type":"needModels","digests":[]}"#.utf8))
        #expect(need == .needModels(digests: [], images: []))
        let id = "00000000-0000-0000-0000-00000000002A"
        let shown = try ContractCoding.decoder.decode(
            LinkMessage.self, from: Data(#"{"type":"shown","sendID":"\#(id)"}"#.utf8))
        #expect(shown == .shown(sendID: UUID(uuidString: id)!, finishes: false))
        // A newer peer's scene with a key this build does not know still decodes.
        var object = try #require(
            try JSONSerialization.jsonObject(with: ContractCoding.encoder.encode(try sampleScene())) as? [String: Any])
        object["somethingNewer"] = [1, 2, 3]
        let data = try JSONSerialization.data(withJSONObject: object)
        #expect(try ContractCoding.decoder.decode(SceneMessage.self, from: data) == (try sampleScene()))
    }

    @Test func aSceneWithImagesRoundTrips() throws {
        let scene = try Self.sceneWithImages()
        #expect(try Self.roundTrip(.scene(scene)) == .scene(scene))
        #expect(scene.namedImages.map(\.digest) == [madeUpDigest("b"), madeUpDigest("c")])
    }

    @Test func anImagesDigestMustBeValid() throws {
        var scene = try Self.sceneWithImages()
        scene.images?[0].digest = "abc"
        #expect(throws: LinkError.self) { try scene.checked() }
    }

    @Test func anImagesSizeIsCapped() throws {
        var scene = try Self.sceneWithImages()
        scene.images?[0].byteCount = 0
        #expect(throws: LinkError.self) { try scene.checked() }
        scene.images?[0].byteCount = 128 * 1024 * 1024 + 1
        #expect(throws: LinkError.self) { try scene.checked() }
        scene.images?[0].byteCount = 128 * 1024 * 1024
        #expect(try scene.checked() == scene)
    }

    @Test func anImageListedTwiceIsRefused() throws {
        var scene = try Self.sceneWithImages()
        let first = try #require(scene.images?.first)
        scene.images?.append(first)
        #expect(throws: LinkError.self) { try scene.checked() }
    }

    @Test func anImageNothingNamesIsRefused() throws {
        var scene = try Self.sceneWithImages()
        scene.images?.append(SceneImage(digest: madeUpDigest("d"), fileExtension: .png, byteCount: 10))
        #expect(throws: LinkError.self) { try scene.checked() }
        // The room's own finish naming it is not enough: only proposals are drawn.
        scene.room.surfaces = RoomSurfaces(
            walls: SurfaceFinish(kind: .paint, source: .image, image: Self.image("d")))
        scene.room.schemaVersion = Room.schemaVersion(
            forPeak: scene.room.ceilingPeakHeight, surfaces: scene.room.surfaces, openings: scene.room.openings)
        #expect(throws: LinkError.self) { try scene.checked() }
    }

    @Test func aRugImageMustNameARugWithoutAModel() throws {
        var scene = try Self.sceneWithImages()
        scene.rugImages?.append(RugImage(itemID: "no-such-item", image: Self.image("c")))
        #expect(throws: LinkError.self) { try scene.checked() }
        scene = try Self.sceneWithImages()
        scene.rugImages?.append(RugImage(itemID: "sofa-1", image: Self.image("c")))
        #expect(throws: LinkError.self) { try scene.checked() }
        scene = try Self.sceneWithImages()
        scene.rugImages?.append(RugImage(itemID: "rug-1", image: Self.image("c")))
        #expect(throws: LinkError.self) { try scene.checked() }
        scene = try Self.sceneWithImages()
        scene.models.append(ItemModel(itemID: "rug-1", digest: madeUpDigest("e"), byteCount: 10))
        #expect(throws: LinkError.self) { try scene.checked() }
    }

    @Test func makeListsOnlyProposedImages() async throws {
        let folder = try temporaryFolder()
        func file(_ name: String, bytes: Int) throws -> URL {
            let url = folder.appending(path: name)
            try Data(repeating: 9, count: bytes).write(to: url)
            return url
        }
        let a = Self.image("a")
        let b = Self.image("b")
        let c = Self.image("c")
        let d = Self.image("d")
        var room = try linkFixtures.room("living-rect")
        room.surfaces = RoomSurfaces(walls: SurfaceFinish(kind: .paint, source: .image, image: a))
        room.schemaVersion = Room.schemaVersion(forPeak: nil, surfaces: room.surfaces, openings: room.openings)
        var layout = try linkFixtures.layout(room: "living-rect", variant: "good")
        layout.proposedSurfaces = RoomSurfaces(
            wallFinishes: [WallFinish(wallID: "wall-2", finish: SurfaceFinish(kind: .paint, source: .image, image: b))])
        for index in layout.items.indices where layout.items[index].id == "rug-1" {
            layout.items[index].pieceID = "rug-piece"
        }
        var second = try #require(layout.item("rug-1"))
        second.id = "rug-2"
        second.pieceID = "modelled-rug"
        layout.items.append(second)
        layout.schemaVersion = Layout.schemaVersion(forProposedSurfaces: layout.proposedSurfaces, items: layout.items)
        let model = try file("model.usdz", bytes: 500)
        var files = [
            a.fileName: try file(a.fileName, bytes: 100), b.fileName: try file(b.fileName, bytes: 200),
            c.fileName: try file(c.fileName, bytes: 300), d.fileName: try file(d.fileName, bytes: 400),
        ]
        let made = try await SceneMessage.make(
            room: room, layout: layout, layoutName: "living-rect – good", invalidSummary: nil,
            pieceModels: ["modelled-rug": model], imageFiles: files,
            pieceImages: ["rug-piece": c, "modelled-rug": d], digests: ModelDigests())
        #expect(made.scene.images?.map(\.digest) == [b.digest, c.digest])
        #expect(made.scene.images?.map(\.byteCount) == [200, 300])
        #expect(made.scene.rugImages == [RugImage(itemID: "rug-1", image: c)])
        #expect(Set(made.imageFiles.keys) == [b.digest, c.digest])
        #expect(try made.scene.checked() == made.scene)
        files[b.fileName] = nil
        let without = try await SceneMessage.make(
            room: room, layout: layout, layoutName: "living-rect – good", invalidSummary: nil,
            pieceModels: ["modelled-rug": model], imageFiles: files,
            pieceImages: ["rug-piece": c, "modelled-rug": d], digests: ModelDigests())
        #expect(without.scene.images?.map(\.digest) == [c.digest])
    }

    // MARK: Wall art (decision 2119)

    static func art(_ id: String = "art-1") -> PlacedItem {
        PlacedItem(
            id: id, kind: .wallArt, name: "Art", size: ItemSize(width: 0.6, depth: 0.03, height: 0.9),
            position: Vec2(x: 0.015, z: 2.4), yawDegrees: 90, elevation: 1.2, mount: .wall, placedBy: .user,
            pieceID: "art-piece")
    }

    @Test func wallArtsPictureIsListedApartFromTheOthers() async throws {
        let folder = try temporaryFolder()
        let picture = Self.image("b", turns: 1)
        let file = folder.appending(path: picture.fileName)
        try Data(repeating: 9, count: 100).write(to: file)
        var layout = try linkFixtures.layout(room: "living-rect", variant: "good")
        layout.items.append(Self.art())
        func make(_ files: [String: URL]) async throws -> SceneMessage {
            try await SceneMessage.make(
                room: try linkFixtures.room("living-rect"), layout: layout, layoutName: "x", invalidSummary: nil,
                pieceModels: [:], imageFiles: files, pieceImages: ["art-piece": picture], digests: ModelDigests()
            ).scene
        }
        let scene = try await make([picture.fileName: file])
        #expect(scene.artImages == [ArtImage(itemID: "art-1", image: picture, byteCount: 100)])
        // An older headset would refuse a scene listing an image it does not know the use of.
        #expect(scene.images == nil)
        #expect(scene.listedImages == [SceneImage(digest: picture.digest, fileExtension: .png, byteCount: 100)])
        #expect(try scene.checked() == scene)
        #expect(try Self.roundTrip(.scene(scene)) == .scene(scene))
        #expect(HeadsetLinkServer.place(of: picture.digest, in: scene) == "the image for art-1")
        // Without its file it is a box, and the scene still goes.
        #expect(try await make([:]).artImages == nil)
    }

    @Test func anArtImageMustNameWallArtWithoutAModel() throws {
        var scene = try sampleScene()
        scene.layout.items.append(Self.art())
        let art = ArtImage(itemID: "art-1", image: Self.image("b"), byteCount: 10)
        scene.artImages = [art]
        #expect(try scene.checked().artImages == [art])
        var bad = scene
        bad.artImages = [art, art]
        #expect(throws: LinkError.self) { try bad.checked() }
        bad.artImages = [ArtImage(itemID: "sofa-1", image: art.image, byteCount: 10)]
        #expect(throws: LinkError.self) { try bad.checked() }
        bad.artImages = [ArtImage(itemID: "art-1", image: art.image, byteCount: 0)]
        #expect(throws: LinkError.self) { try bad.checked() }
        bad.artImages = [ArtImage(itemID: "art-1", image: SurfaceImage(digest: "x", fileExtension: .png), byteCount: 1)]
        #expect(throws: LinkError.self) { try bad.checked() }
        scene.models.append(ItemModel(itemID: "art-1", digest: madeUpDigest("e"), byteCount: 10))
        #expect(throws: LinkError.self) { try scene.checked() }
    }

    // MARK: Tiled finishes (decision 1186)

    @Test func makeStripsTiledFinishesAndSaysSo() async throws {
        let folder = try temporaryFolder()
        let stretched = Self.image("b")
        let tiled = SurfaceImage(digest: madeUpDigest("c"), fileExtension: .png, tile: HeadsetSurfacesTests.tile())
        var files: [String: URL] = [:]
        for image in [stretched, tiled] {
            let url = folder.appending(path: image.fileName)
            try Data(repeating: 9, count: 100).write(to: url)
            files[image.fileName] = url
        }
        let room = try linkFixtures.room("living-rect")
        var layout = try linkFixtures.layout(room: "living-rect", variant: "good")
        layout.proposedSurfaces = RoomSurfaces(wallFinishes: [
            WallFinish(wallID: "wall-2", finish: SurfaceFinish(kind: .paint, source: .image, image: stretched)),
            WallFinish(wallID: "wall-3", finish: SurfaceFinish(kind: .paint, source: .image, image: tiled)),
        ])
        layout = try layout.validated(in: room)
        let made = try await SceneMessage.make(
            room: room, layout: layout, layoutName: "living-rect – good", invalidSummary: nil, pieceModels: [:],
            imageFiles: files, digests: ModelDigests())
        #expect(made.notes.contains(SceneMessage.tiledFinishesNote))
        #expect(made.scene.images?.map(\.digest) == [stretched.digest])
        #expect(Set(made.imageFiles.keys) == [stretched.digest])
        #expect(made.scene.layout.proposedSurfaces?.finish(ofWall: "wall-3")?.image == nil)
        #expect(try made.scene.checked() == made.scene)
        // Without a tile, no note.
        layout.proposedSurfaces?.wallFinishes.removeLast()
        let plain = try await SceneMessage.make(
            room: room, layout: try layout.validated(in: room), layoutName: "living-rect – good", invalidSummary: nil,
            pieceModels: [:], imageFiles: files, digests: ModelDigests())
        #expect(!plain.notes.contains(SceneMessage.tiledFinishesNote))
    }

    @Test func aTiledRugImageIsRefused() throws {
        var scene = try Self.sceneWithImages()
        scene.rugImages?[0].image.tile = HeadsetSurfacesTests.tile()
        #expect(throws: LinkError.malformed("rug-1's image is tiled")) { try scene.checked() }
    }
}
