import AtelierCore
import Foundation
import Testing

@testable import DrawingRoomLink

/// The headset is sent a room without its closets and every item, those in the closets included (decision 1320).
struct HeadsetClosetsTests {
    @Test func theHeadsetIsSentNoClosetsButEveryItem() async throws {
        let room = try linkFixtures.room("bedroom-closets").validated()
        #expect(room.schemaVersion == 10)
        let layout = try linkFixtures.layout(room: "bedroom-closets", variant: "dresser-in-walk-in")
            .validated(in: room)
        let made = try await SceneMessage.make(
            room: room, layout: layout, layoutName: "bedroom-closets – dresser-in-walk-in", invalidSummary: nil,
            pieceModels: [:], digests: ModelDigests())
        #expect(made.notes.isEmpty)

        // What the headset reads from the wire.
        let data = try ContractCoding.encoder.encode(made.scene)
        let scene = try ContractCoding.decoder.decode(SceneMessage.self, from: data).checked()
        #expect(scene.room.closets == nil)
        #expect(scene.room.schemaVersion < 10)
        #expect(scene.room.openings == room.openings)
        #expect(scene.room.openings.filter { $0.kind == .closetDoor }.count == 2)
        #expect(throws: Never.self) { try scene.layout.validated(in: scene.room.validated()) }
        #expect(scene.layout.items.map(\.id) == layout.items.map(\.id))
        let dresser = try #require(scene.layout.items.first { $0.id == "dresser-2" })
        #expect(dresser.position == Vec2(x: 1.375, z: -1.35))
        #expect(dresser == layout.items.first { $0.id == "dresser-2" })
    }

    /// The headset draws neither a closet nor a cabinet, so a scene has neither and no note (decisions 1320 and 1370).
    @Test func aRoomWithClosetsAndCabinetsIsSentWithoutEither() async throws {
        var room = try linkFixtures.room("bedroom-closets").validated()
        let plain = HeadsetClosets.stripped(room)
        room.fixedFeatures += try linkFixtures.room("dining-cabinets").fixedFeatures.filter {
            ["baseCabinet-1", "wallCabinet-1"].contains($0.id)
        }
        room = try room.validated()
        #expect(room.closets?.count == 2 && room.schemaVersion == Room.cabinetrySchemaVersion)
        let layout = try linkFixtures.layout(room: "bedroom-closets", variant: "dresser-in-walk-in")
            .validated(in: room)
        let made = try await SceneMessage.make(
            room: room, layout: layout, layoutName: "bedroom-closets – dresser-in-walk-in", invalidSummary: nil,
            pieceModels: [:], digests: ModelDigests())
        #expect(made.notes.isEmpty)
        let data = try ContractCoding.encoder.encode(made.scene)
        let scene = try ContractCoding.decoder.decode(SceneMessage.self, from: data).checked()
        #expect(scene.room.closets == nil && scene.room.schemaVersion == plain.schemaVersion)
        #expect(scene.room.fixedFeatures.map(\.id) == ["baseCabinet-1"])
        #expect(scene.room.fixedFeatures.allSatisfy { $0.kind == .builtIn && !$0.needsCabinetryVersion })
        #expect(scene.layout.items.map(\.id) == layout.items.map(\.id))
        #expect(throws: Never.self) { try scene.layout.validated(in: scene.room.validated()) }
    }

    /// A headset's build may be older than version 12, and what is built into a closet goes with the closet (decision 1812).
    @Test func whatIsBuiltIntoAClosetIsNotSent() throws {
        var room = try linkFixtures.room("bedroom-closets").validated()
        let plain = room
        let closet = try #require(room.closets?.first)
        let middle = closet.outline.reduce(Vec2.zero, +) * (1 / Double(closet.outline.count))
        room = try room.answering(
            .setFixedFeatures(
                [
                    FixedFeature(
                        id: "shelving-1", kind: .shelving,
                        footprint: OrientedBox(center: middle, width: 0.3, depth: 0.3, yawDegrees: 0), height: 1,
                        blocksFloor: true)
                ], closetID: closet.id))
        #expect(room.schemaVersion == Room.closetFeaturesSchemaVersion)
        let layout = try linkFixtures.layout(room: "bedroom-closets", variant: "good").validated(in: room)
        #expect(
            try HeadsetSurfaces.stripped(room: room, layout: layout).room
                == HeadsetSurfaces.stripped(room: plain, layout: layout).room)
    }

    @Test func strippingClosetsAloneIsNotAChange() throws {
        let room = try linkFixtures.room("bedroom-closets").validated()
        let layout = try linkFixtures.layout(room: "bedroom-closets", variant: "good").validated(in: room)
        let stripped = try HeadsetSurfaces.stripped(room: room, layout: layout)
        #expect(!stripped.changed)
        #expect(stripped.room == HeadsetClosets.stripped(room))
        #expect(stripped.room.closets == nil)
        #expect(stripped.layout == layout)
    }

    @Test func aRoomWithClosetsAndAFloorImageLosesBoth() throws {
        var room = try linkFixtures.room("bedroom-closets")
        room.surfaces = RoomSurfaces(
            floor: SurfaceFinish(
                kind: .wood, color: HeadsetSurfacesTests.oak, source: .photo, image: HeadsetSurfacesTests.image("a")))
        room = try room.validated()
        let layout = try linkFixtures.layout(room: "bedroom-closets", variant: "good").validated(in: room)
        let stripped = try HeadsetSurfaces.stripped(room: room, layout: layout)
        #expect(stripped.changed)
        #expect(stripped.room.closets == nil)
        #expect(stripped.room.surfaces?.floor?.image == nil)
        #expect(stripped.room.schemaVersion < 9)
    }

    @Test func aRoomWithoutClosetsIsSentAsBefore() throws {
        let room = try linkFixtures.room("living-rect").validated()
        let layout = try linkFixtures.layout(room: "living-rect", variant: "good").validated(in: room)
        #expect(HeadsetClosets.stripped(room) == room)
        let stripped = try HeadsetSurfaces.stripped(room: room, layout: layout)
        #expect(stripped.room == room)
        #expect(!stripped.changed)
    }

    /// The headset shows nothing of it, and an older build refuses a room that has it (decision 2152).
    @Test func whatIsWrittenAboutTheRoomIsNotSent() throws {
        let plain = try linkFixtures.room("living-rect").validated()
        let layout = try linkFixtures.layout(room: "living-rect", variant: "good").validated(in: plain)
        let room = try plain.answering(.about("A made-up reading room."))
        let sent = try HeadsetSurfaces.stripped(room: room, layout: layout)
        #expect(sent.room == plain && !sent.changed)
    }

    /// An older headset does not know the later types (decisions 2135 and 2138).
    @Test(arguments: CoveringType.allCases.filter(\.isLater))
    func aLaterTypeIsSentAsARoller(type: CoveringType) throws {
        var room = try linkFixtures.room("living-rect").validated()
        room.coverings = [
            OpeningCovering(openingID: "window-1", covering: WindowCovering(type: type, source: .lab))
        ]
        room = try room.validated()
        #expect(room.schemaVersion == Room.zebraSchemaVersion)
        var layout = try linkFixtures.layout(room: "living-rect", variant: "good")
        let made = CoveringConstruction(panelWidth: 0.5)
        layout.proposedCoverings = [
            OpeningCovering(
                openingID: "window-1", covering: WindowCovering(type: type, construction: made, source: .lab),
                over: WindowCovering(type: .drapery, construction: made, source: .lab))
        ]
        layout = try layout.validated(in: room)
        #expect(layout.schemaVersion == Layout.zebraSchemaVersion)
        let sent = try HeadsetSurfaces.stripped(room: room, layout: layout)
        #expect(sent.room.coverings?.first?.covering.type == .roller && sent.room.schemaVersion == 6)
        let proposed = try #require(sent.layout.proposedCoverings?.first)
        #expect(proposed.covering.type == .roller && proposed.covering.construction == nil)
        #expect(proposed.over?.construction == nil && sent.layout.schemaVersion < Layout.coveringMakeSchemaVersion)
    }

    /// The headset draws no coverings, and an older one refuses a room or layout that says what they are made of
    /// (decision 2130).
    @Test func whatACoveringIsMadeOfIsNotSent() throws {
        var room = try linkFixtures.room("living-rect").validated()
        var layout = try linkFixtures.layout(room: "living-rect", variant: "good").validated(in: room)
        let made = CoveringConstruction(slatDepth: 0.05)
        let image = SurfaceImage(digest: String(repeating: "a", count: 64), fileExtension: .jpg)
        let blind = WindowCovering(
            type: .woodBlind, texture: CoveringTexture(image: image, width: 0.1, height: 0.05), construction: made,
            source: .lab)
        let entry = OpeningCovering(
            openingID: "window-1", covering: blind,
            over: WindowCovering(type: .drapery, texture: blind.texture, source: .lab))
        room.coverings = [entry]
        layout.proposedCoverings = [entry]
        room = try room.validated()
        layout = try layout.validated(in: room)
        #expect(room.schemaVersion == Room.coveringMakeSchemaVersion)
        #expect(layout.schemaVersion == Layout.coveringMakeSchemaVersion)
        let sent = try HeadsetSurfaces.stripped(room: room, layout: layout)
        #expect(!sent.changed && sent.room.schemaVersion == 7 && sent.layout.schemaVersion == 6)
        for coverings in [sent.room.coverings, sent.layout.proposedCoverings] {
            let plain = try #require(coverings?.first)
            #expect(plain.covering.type == .woodBlind && plain.over?.type == .drapery)
            #expect(plain.covering.texture == nil && plain.covering.construction == nil && plain.over?.texture == nil)
        }
    }
}
