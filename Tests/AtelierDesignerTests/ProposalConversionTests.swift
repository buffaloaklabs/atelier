import AtelierCore
import Foundation
import FoundationModels
import Testing

@testable import AtelierDesigner

struct ProposalConversionTests {
    private let room: Room
    private let brief = DesignBrief(
        text: "A living room for two.", roomType: .livingRoom, requiredZones: [.conversation], requiredKinds: [.sofa],
        keptItems: [])
    private let provenance = LayoutProvenance(
        path: .direct, model: "scripted", createdAt: Date(timeIntervalSince1970: 1_790_000_000))

    init() throws {
        room = try FixtureCatalog(root: fixturesRoot).room("living-rect")
    }

    private func item(
        _ id: String,
        kind: String = "sofa",
        width: Double = 2.0,
        depth: Double = 0.9,
        height: Double = 0.8,
        x: Double = 2.1,
        z: Double = 4.3,
        yaw: Double = 180,
        elevation: Double = 0,
        mount: String = "floor",
        zoneID: String = "zone-conversation"
    ) -> ProposedItem {
        ProposedItem(
            id: id, kind: kind, name: "Item \(id)", width: width, depth: depth, height: height, x: x, z: z,
            yawDegrees: yaw, elevation: elevation, mount: mount, zoneID: zoneID, rationale: "Because.")
    }

    private func proposal(items: [ProposedItem], zones: [ProposedZone]? = nil) -> LayoutProposal {
        LayoutProposal(
            zones: zones ?? [
                ProposedZone(
                    id: "zone-conversation", purpose: "conversation", focalKind: "wallPoint", focalID: "wall-1",
                    focalOffset: 2.4)
            ],
            items: items,
            styleName: "Warm minimal",
            palette: [
                ProposedColor(role: "dominant", name: "Oat", hex: "#E8DCC8"),
                ProposedColor(role: "secondary", name: "Walnut", hex: "#5C4033"),
                ProposedColor(role: "accent", name: "Rust", hex: "#B7410E"),
            ],
            materials: ["oak", "linen"],
            lightingNotes: ["Ceiling pendant", "Reading lamp by the sofa", "Picture light over the art"],
            rationale: "A sofa facing the window wall.")
    }

    private func convert(_ proposal: LayoutProposal, brief: DesignBrief? = nil) -> ConvertedLayout {
        proposal.converted(for: room, brief: brief ?? self.brief, provenance: provenance)
    }

    /// A shelving unit (decision 836) is a kind the wire allows, survives the trip through the model's JSON, and
    /// converts to `FurnitureKind.shelvingUnit`; the intent's kinds offer it too.
    @Test func aShelvingUnitRoundTripsThroughTheWire() throws {
        let sent = proposal(items: [
            item("shelf-1", kind: "shelvingUnit", width: 0.8, depth: 0.35, height: 0.8, x: 0.3, z: 2.0, yaw: 90)
        ])
        let received = try LayoutProposal(GeneratedContent(json: sent.generatedContent.jsonString))
        #expect(received.items.map(\.kind) == ["shelvingUnit"])
        let result = convert(received)
        #expect(result.droppedItemIDs == [])
        #expect(try #require(result.layout.item("shelf-1")).kind == .shelvingUnit)
        #expect(ProposedItemIntent.kinds.contains("shelvingUnit"))
    }

    /// An item centered far outside the room is dropped with an issue, before any rule builds a grid over it (decision
    /// 1682); one just outside stays, for the rules and repair to judge.
    @Test(arguments: [(1e20, 1.0), (3500.0, 4200.0), (1.0, -7.0), (-1e300, 1e300)])
    func anItemFarOutsideTheRoomIsDropped(x: Double, z: Double) throws {
        let result = convert(proposal(items: [item("sofa-1", x: x, z: z), item("sofa-2")]))
        #expect(result.droppedItemIDs == ["sofa-1"])
        #expect(result.issues.contains { $0.path == "/items/0" && $0.problem.contains("outside the room") })
        #expect(result.layout.item("sofa-1") == nil && result.layout.item("sofa-2") != nil)
    }

    @Test func anItemJustOutsideTheRoomStays() throws {
        let result = convert(proposal(items: [item("sofa-1", x: -2, z: 1)]))
        #expect(result.droppedItemIDs == [])
        #expect(result.layout.item("sofa-1") != nil)
    }

    /// A crib (decision 837) survives the trip through the model's JSON and converts to `FurnitureKind.crib`.
    @Test func aCribRoundTripsThroughTheWire() throws {
        let sent = proposal(items: [
            item("crib-1", kind: "crib", width: 0.75, depth: 1.35, height: 0.9, x: 0.7, z: 2.0, yaw: 90)
        ])
        let received = try LayoutProposal(GeneratedContent(json: sent.generatedContent.jsonString))
        #expect(received.items.map(\.kind) == ["crib"])
        let result = convert(received)
        #expect(result.droppedItemIDs == [])
        #expect(try #require(result.layout.item("crib-1")).kind == .crib)
        #expect(ProposedItemIntent.kinds.contains("crib"))
    }

    /// A wall lamp (decision 930) survives the trip through the model's JSON and converts to `FurnitureKind.wallLamp`,
    /// hung on a wall.
    @Test func aWallLampRoundTripsThroughTheWire() throws {
        let sent = proposal(items: [
            item(
                "wall-lamp-1", kind: "wallLamp", width: 0.2, depth: 0.15, height: 0.3, x: 0.1, z: 0.95, yaw: 90,
                elevation: 1.45, mount: "wall")
        ])
        let received = try LayoutProposal(GeneratedContent(json: sent.generatedContent.jsonString))
        #expect(received.items.map(\.kind) == ["wallLamp"])
        let result = convert(received)
        #expect(result.droppedItemIDs == [])
        let lamp = try #require(result.layout.item("wall-lamp-1"))
        #expect(lamp.kind == .wallLamp && lamp.mount == .wall)
        #expect(ProposedItemIntent.kinds.contains("wallLamp"))
    }

    @Test func proposalWithValidItemsConvertsToLayout() throws {
        let result = convert(
            proposal(items: [
                item("sofa-1"),
                item("table-1", kind: "coffeeTable", width: 1.1, depth: 0.6, height: 0.43, z: 3.4),
            ]))
        #expect(result.issues == [])
        #expect(result.droppedItemIDs == [])
        let layout = result.layout
        #expect(layout.roomID == room.id)
        #expect(layout.provenance == provenance)
        #expect(layout.items.map(\.id) == ["sofa-1", "table-1"])
        let sofa = try #require(layout.item("sofa-1"))
        #expect(sofa.kind == .sofa)
        #expect(sofa.size == ItemSize(width: 2.0, depth: 0.9, height: 0.8))
        #expect(sofa.position == Vec2(x: 2.1, z: 4.3))
        #expect(sofa.yawDegrees == 180)
        #expect(sofa.mount == .floor)
        #expect(sofa.placedBy == .designer)
        #expect(!sofa.locked)
        #expect(sofa.zoneID == "zone-conversation")
        #expect(sofa.rationale == "Because.")
        #expect(
            layout.zones == [
                Zone(
                    id: "zone-conversation", purpose: .conversation,
                    focalPoint: .wallPoint(wallID: "wall-1", offset: 2.4))
            ])
        let style = try #require(layout.style)
        #expect(style.name == "Warm minimal")
        #expect(style.palette.accent == NamedColor(name: "Rust", hex: "#B7410E"))
        #expect(style.materials == ["oak", "linen"])
        #expect(style.lightingLayers.task == "Reading lamp by the sofa")
        #expect(layout.rationale == "A sofa facing the window wall.")
        _ = try layout.validated(in: room)
    }

    @Test func itemWithUnknownKindIsDroppedAndTheRestKept() throws {
        let result = convert(proposal(items: [item("hover-1", kind: "hovercraft"), item("sofa-1")]))
        #expect(result.layout.items.map(\.id) == ["sofa-1"])
        #expect(result.droppedItemIDs == ["hover-1"])
        #expect(result.issues.map(\.path) == ["/items/0/kind"])
        #expect(result.issues.first?.problem.contains("hovercraft") == true)
        _ = try result.layout.validated(in: room)
    }

    @Test func itemWithImpossibleSizeIsDropped() throws {
        let result = convert(
            proposal(items: [
                item("negative", width: -1), item("huge", depth: 9), item("tiny", height: 0.001), item("sofa-1"),
            ]))
        #expect(result.layout.items.map(\.id) == ["sofa-1"])
        #expect(result.droppedItemIDs == ["negative", "huge", "tiny"])
        #expect(result.issues.map(\.path) == ["/items/0/width", "/items/1/depth", "/items/2/height"])
    }

    @Test func thinKindsKeepTheirTypicalThinness() throws {
        let result = convert(
            proposal(items: [
                item("rug-1", kind: "rug", width: 2.4, depth: 1.7, height: 0.01, z: 3.5),
                item(
                    "art-1", kind: "wallArt", width: 0.9, depth: 0.03, height: 0.6, x: 0.02, z: 2.4, yaw: 90,
                    elevation: 1.3, mount: "wall"),
            ]))
        #expect(result.issues == [])
        #expect(result.layout.items.map(\.id) == ["rug-1", "art-1"])
    }

    @Test func itemWithNonFiniteNumbersIsDropped() throws {
        let result = convert(
            proposal(items: [
                item("nan-x", x: .nan), item("inf-yaw", yaw: .infinity), item("nan-elevation", elevation: .nan),
                item("sofa-1"),
            ]))
        #expect(result.layout.items.map(\.id) == ["sofa-1"])
        #expect(result.droppedItemIDs == ["nan-x", "inf-yaw", "nan-elevation"])
        #expect(result.issues.map(\.path) == ["/items/0/x", "/items/1/yawDegrees", "/items/2/elevation"])
    }

    @Test func itemWithElevationOutsideTheRoomOrUnknownMountIsDropped() throws {
        let result = convert(
            proposal(items: [
                item("sunken", elevation: -0.2), item("floating", mount: "ceiling"),
                item("attic", elevation: room.ceilingHeight + 0.01), item("sofa-1"),
                item(
                    "shelf", kind: "other", width: 0.6, depth: 0.2, height: 0.05, x: 0.1, z: 2, yaw: 90,
                    elevation: room.ceilingHeight - 0.05, mount: "wall"),
            ]))
        #expect(result.layout.items.map(\.id) == ["sofa-1", "shelf"])
        #expect(result.issues.map(\.path) == ["/items/0/elevation", "/items/1/mount", "/items/2/elevation"])
    }

    @Test func yawIsNormalized() throws {
        let result = convert(proposal(items: [item("a", yaw: -90), item("b", yaw: 720), item("c", yaw: 360)]))
        #expect(result.issues == [])
        #expect(result.layout.items.map(\.yawDegrees) == [270, 0, 0])
    }

    @Test func duplicateItemIDsGetANumericSuffix() throws {
        let result = convert(proposal(items: [item("chair"), item("chair"), item("chair"), item("chair-2")]))
        // The first item with an ID keeps it, and a suffix never takes an ID another proposed item uses.
        #expect(result.layout.items.map(\.id) == ["chair", "chair-3", "chair-4", "chair-2"])
        #expect(result.droppedItemIDs == [])
        #expect(result.issues.map(\.path) == ["/items/1/id", "/items/2/id"])
        _ = try result.layout.validated(in: room)
    }

    @Test func emptyItemIDIsReplaced() throws {
        let result = convert(proposal(items: [item(""), item("sofa-1")]))
        #expect(result.layout.items.map(\.id) == ["sofa-2", "sofa-1"])
        #expect(result.issues.map(\.path) == ["/items/0/id"])
    }

    @Test func danglingZoneIDIsClearedWithAnIssue() throws {
        let result = convert(
            proposal(items: [
                item("sofa-1", zoneID: "zone-ghost"),
                item("lamp-1", kind: "floorLamp", width: 0.4, depth: 0.4, height: 1.6, z: 4.5, zoneID: "none"),
            ]))
        #expect(result.layout.items.map(\.zoneID) == [nil, nil])
        #expect(result.issues.map(\.path) == ["/items/0/zoneID"])
        #expect(result.issues.first?.problem.contains("zone-ghost") == true)
        _ = try result.layout.validated(in: room)
    }

    @Test func zonesWithUnknownPurposeOrDuplicateIDAreDropped() throws {
        let result = convert(
            proposal(
                items: [item("sofa-1")],
                zones: [
                    ProposedZone(
                        id: "zone-conversation", purpose: "conversation", focalKind: "none", focalID: "", focalOffset: 0
                    ),
                    ProposedZone(id: "zone-party", purpose: "ballroom", focalKind: "none", focalID: "", focalOffset: 0),
                    ProposedZone(
                        id: "zone-conversation", purpose: "media", focalKind: "none", focalID: "", focalOffset: 0),
                ]))
        #expect(result.layout.zones == [Zone(id: "zone-conversation", purpose: .conversation, focalPoint: nil)])
        #expect(result.issues.map(\.path) == ["/zones/1/purpose", "/zones/2/id"])
    }

    @Test func focalPointsThatNameNothingAreCleared() throws {
        let result = convert(
            proposal(
                items: [
                    item("sofa-1", zoneID: "zone-a"),
                    item("tv-1", kind: "tv", width: 1.2, depth: 0.06, height: 0.7, z: 0.2, yaw: 0, zoneID: "zone-a"),
                ],
                zones: [
                    ProposedZone(id: "zone-a", purpose: "media", focalKind: "item", focalID: "tv-1", focalOffset: 0),
                    ProposedZone(
                        id: "zone-b", purpose: "conversation", focalKind: "item", focalID: "tv-9", focalOffset: 0),
                    ProposedZone(
                        id: "zone-c", purpose: "reading", focalKind: "opening", focalID: "window-1", focalOffset: 0),
                    ProposedZone(
                        id: "zone-d", purpose: "reading", focalKind: "feature", focalID: "fireplace-1", focalOffset: 0),
                    ProposedZone(
                        id: "zone-e", purpose: "reading", focalKind: "wallPoint", focalID: "wall-2", focalOffset: 99),
                    ProposedZone(
                        id: "zone-f", purpose: "reading", focalKind: "vortex", focalID: "wall-2", focalOffset: 1),
                ]))
        #expect(
            result.layout.zones.map(\.focalPoint) == [.item(id: "tv-1"), nil, .opening(id: "window-1"), nil, nil, nil])
        #expect(
            result.issues.map(\.path) == [
                "/zones/1/focalID", "/zones/3/focalID", "/zones/4/focalOffset", "/zones/5/focalKind",
            ])
        _ = try result.layout.validated(in: room)
    }

    @Test func keptItemsAreInsertedLockedAndUnmoved() throws {
        let kept = PlacedItem(
            id: "armchair-kept", kind: .armchair, name: "Grandmother's armchair",
            size: ItemSize(width: 0.8, depth: 0.85, height: 0.95), position: Vec2(x: 0.6, z: 1.2), yawDegrees: 90,
            locked: true, placedBy: .user)
        var brief = self.brief
        brief.keptItems = [kept]
        let result = convert(
            proposal(items: [
                item("sofa-1"),
                item("armchair-kept", kind: "armchair", width: 0.8, depth: 0.85, height: 0.95, x: 3.0, z: 1.0),
            ]),
            brief: brief)
        #expect(result.layout.items.map(\.id) == ["armchair-kept", "sofa-1"])
        #expect(result.layout.item("armchair-kept") == kept)
        #expect(result.droppedItemIDs == ["armchair-kept"])
        #expect(result.issues.map(\.path) == ["/items/1/id"])
        _ = try result.layout.validated(in: room)
    }

    @Test func keptItemsAreForcedLockedAndUserPlacedAndDeduplicated() throws {
        let unlocked = PlacedItem(
            id: "lamp-kept", kind: .floorLamp, name: "Lamp", size: ItemSize(width: 0.4, depth: 0.4, height: 1.6),
            position: Vec2(x: 0.3, z: 0.3), yawDegrees: 0, locked: false, placedBy: .designer)
        var duplicate = unlocked
        duplicate.position = Vec2(x: 3.9, z: 4.5)
        var brief = self.brief
        brief.keptItems = [unlocked, duplicate]
        let result = convert(proposal(items: [item("sofa-1")]), brief: brief)
        #expect(result.layout.items.map(\.id) == ["lamp-kept", "sofa-1"])
        let lamp = try #require(result.layout.item("lamp-kept"))
        #expect(lamp.locked)
        #expect(lamp.placedBy == .user)
        #expect(lamp.position == Vec2(x: 0.3, z: 0.3))
        #expect(result.issues.map(\.path) == ["/keptItems/1/id"])
        _ = try result.layout.validated(in: room)
    }

    @Test func keptItemZoneThatTheProposalLacksIsCleared() throws {
        var brief = self.brief
        brief.keptItems = [
            PlacedItem(
                id: "desk-kept", kind: .desk, name: "Desk", size: ItemSize(width: 1.2, depth: 0.6, height: 0.75),
                position: Vec2(x: 0.4, z: 2.4), yawDegrees: 90, locked: true, placedBy: .user, zoneID: "zone-work")
        ]
        let result = convert(proposal(items: [item("sofa-1")]), brief: brief)
        #expect(result.layout.item("desk-kept")?.zoneID == nil)
        #expect(result.layout.item("desk-kept")?.position == Vec2(x: 0.4, z: 2.4))
        #expect(result.issues.map(\.path) == ["/keptItems/0/zoneID"])
        _ = try result.layout.validated(in: room)
    }

    /// A brief's kept item names zone "conversation"; a model that follows an example ID may call it "zone-conversation".
    @Test(arguments: [("conversation", "zone-conversation"), ("zone-conversation", "conversation")])
    func keptItemZoneSpelledWithOrWithoutTheZonePrefixIsResolved(kept: String, proposed: String) throws {
        var brief = self.brief
        brief.keptItems = [
            PlacedItem(
                id: "gray-sofa", kind: .sofa, name: "Gray sofa", size: ItemSize(width: 2.2, depth: 0.95, height: 0.85),
                position: Vec2(x: 1.8, z: 4.405), yawDegrees: 180, locked: true, placedBy: .user, zoneID: kept)
        ]
        let zone = ProposedZone(
            id: proposed, purpose: "conversation", focalKind: "wallPoint", focalID: "wall-1", focalOffset: 2.4)
        let result = convert(
            proposal(items: [item("armchair-1", kind: "armchair", zoneID: proposed)], zones: [zone]), brief: brief)
        #expect(result.layout.item("gray-sofa")?.zoneID == proposed)
        #expect(result.issues.map(\.path) == ["/keptItems/0/zoneID"])
        let problem = try #require(result.issues.first?.problem)
        #expect(problem.contains("'\(kept)'") && problem.contains("'\(proposed)'"), "\(problem)")
        _ = try result.layout.validated(in: room)
    }

    @Test func keptItemZoneThatDiffersByMoreThanThePrefixIsStillCleared() throws {
        var brief = self.brief
        brief.keptItems = [
            PlacedItem(
                id: "gray-sofa", kind: .sofa, name: "Gray sofa", size: ItemSize(width: 2.2, depth: 0.95, height: 0.85),
                position: Vec2(x: 1.8, z: 4.405), yawDegrees: 180, locked: true, placedBy: .user,
                zoneID: "conversation")
        ]
        let zone = ProposedZone(
            id: "seating-area", purpose: "conversation", focalKind: "none", focalID: "", focalOffset: 0)
        let result = convert(proposal(items: [item("armchair-1", kind: "armchair")], zones: [zone]), brief: brief)
        #expect(result.layout.item("gray-sofa")?.zoneID == nil)
    }

    @Test func zoneIDGuideSuggestsTheIDsThePromptAsksFor() throws {
        let schema = DirectLayoutPrompt.schemaText
        #expect(!schema.contains("zone-conversation"), "\(schema)")
        #expect(schema.contains(#"such as \"conversation\""#), "\(schema)")
    }

    @Test func incompletePaletteLeavesTheStyleOut() throws {
        var partial = proposal(items: [item("sofa-1")])
        partial.palette.removeLast()
        let result = convert(partial)
        #expect(result.layout.style == nil)
        #expect(result.issues.map(\.path) == ["/palette"])
    }

    @Test func styleWithABadColorIsLeftOutWithAnIssue() throws {
        var bad = proposal(items: [item("sofa-1")])
        bad.palette[1].hex = "brown"
        let result = convert(bad)
        #expect(result.layout.style == nil)
        #expect(result.issues.map(\.path) == ["/palette/1/hex"])
        #expect(result.layout.items.count == 1)
    }
}

/// The repo's `Fixtures/` directory, found from this source file's location.
let fixturesRoot = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .deletingLastPathComponent()
    .appendingPathComponent("Fixtures")
