import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

struct LayoutDiffTests {
    private func good() throws -> Layout {
        try fixtureCatalog.layout(room: "living-rect", variant: "good")
    }

    private func edit(_ layout: Layout, _ id: String, _ change: (inout PlacedItem) -> Void) -> Layout {
        var layout = layout
        let index = layout.items.firstIndex { $0.id == id }!
        change(&layout.items[index])
        return layout
    }

    @Test func equalLayoutsGiveNothing() throws {
        let layout = try good()
        #expect(LayoutDiff.operations(from: layout, to: layout).isEmpty)
    }

    /// A zone whose purpose differs is a `setZonePurpose`, after `setCoverings` (decision 1201).
    @Test func aZonePurposeChangeIsDiffed() throws {
        let before = try good()
        var after = before
        let index = try #require(after.zones.firstIndex { $0.id == "media" })
        after.zones[index].purpose = .reading
        #expect(LayoutDiff.operations(from: before, to: after) == [.setZonePurpose(zoneID: "media", purpose: .reading)])
        after.proposedCoverings = []
        after.provenance.profileID = "japandi"
        let operations = LayoutDiff.operations(from: before, to: after)
        #expect(operations.last == .setZonePurpose(zoneID: "media", purpose: .reading))
        #expect(operations.first == .setProfile(profileID: "japandi"))
    }

    /// Zones' purposes, then what is no longer ignored, then what is, whatever else differs (decisions 1201 and 1404).
    @Test func ignoresComeAfterTheZonesPurposes() throws {
        let (room, plain) = try IgnoredFixture.livingRect("chair-in-door-swing")
        let swing = try IgnoredFixture.ignore("doorSwingClear", in: room, plain)
        var other = swing
        other.identity.openingIDs = ["made-up-door"]
        var before = plain
        before.ignoredFindings = [other]
        var after = edit(plain, "plant-1") { $0.position = Vec2(x: 1.2, z: 1) }
        after.ignoredFindings = [swing]
        after.provenance.profileID = "japandi"
        for index in after.zones.indices { after.zones[index].purpose = .storage }
        #expect(
            LayoutDiff.operations(from: before, to: after) == [
                .move(itemID: "plant-1", position: Vec2(x: 1.2, z: 1)), .setProfile(profileID: "japandi"),
            ] + after.zones.map { .setZonePurpose(zoneID: $0.id, purpose: .storage) } + [
                .restoreFinding(other.identity), .ignoreFinding(swing),
            ])
    }

    @Test func zonesStyleAndProvenanceAreNotCompared() throws {
        let before = try good()
        var after = before
        after.zones.removeAll()
        after.provenance = LayoutProvenance(path: .edited, createdAt: Date(timeIntervalSince1970: 0))
        #expect(LayoutDiff.operations(from: before, to: after).isEmpty)
    }

    /// The profile is the one part of provenance compared: a style change is recorded as `setProfile`, after the
    /// item changes (decision 285).
    @Test func aChangedProfileIsASetProfileAfterTheItems() throws {
        let before = try good()
        var after = edit(before, "plant-1") { $0.position = Vec2(x: 1.2, z: 1) }
        after.provenance.profileID = "japandi"
        #expect(
            LayoutDiff.operations(from: before, to: after) == [
                .move(itemID: "plant-1", position: Vec2(x: 1.2, z: 1)), .setProfile(profileID: "japandi"),
            ])
        #expect(LayoutDiff.operations(from: after, to: before).last == .setProfile(profileID: nil))
    }

    /// In the order of `after`'s items: `sofa-1` comes before `armchair-1` in the fixture.
    @Test func aMoveAndALock() throws {
        let before = try good()
        let position = Vec2(x: 3.0, z: 2.6)
        var after = edit(before, "armchair-1") { $0.position = position }
        after = edit(after, "sofa-1") { $0.locked = true }
        #expect(
            LayoutDiff.operations(from: before, to: after) == [
                .lock(itemID: "sofa-1"), .move(itemID: "armchair-1", position: position),
            ])
        #expect(LayoutDiff.operations(from: after, to: before).contains(.unlock(itemID: "sofa-1")))
    }

    @Test func aRemoval() throws {
        let before = try good()
        var after = before
        after.items.removeAll { $0.id == "plant-1" }
        #expect(LayoutDiff.operations(from: before, to: after) == [.remove(itemID: "plant-1")])
    }

    @Test func aNewItemIsPlaced() throws {
        let before = try good()
        var item = before.item("plant-1")!
        item.id = "plant-2"
        item.position = Vec2(x: 3.9, z: 0.4)
        var after = before
        after.items.append(item)
        #expect(LayoutDiff.operations(from: before, to: after) == [.place(item: item)])
    }

    @Test func anyOtherChangeRemovesAndPlacesAgain() throws {
        let before = try good()
        let after = edit(before, "table-lamp-1") { $0.elevation = 0.7 }
        let lamp = after.item("table-lamp-1")!
        #expect(
            LayoutDiff.operations(from: before, to: after) == [.remove(itemID: "table-lamp-1"), .place(item: lamp)])
    }

    @Test func aResizeComesBeforeATurn() throws {
        let before = try good()
        let size = ItemSize(width: 2.0, depth: 0.9, height: 0.8)
        let after = edit(before, "sofa-1") {
            $0.size = size
            $0.yawDegrees = 90
        }
        #expect(
            LayoutDiff.operations(from: before, to: after) == [
                .resize(itemID: "sofa-1", size: size), .rotate(itemID: "sofa-1", yawDegrees: 90),
            ])
    }

    @Test func removalsComeFirstThenItemsInTheirNewOrder() throws {
        let before = try good()
        var after = edit(before, "table-lamp-1") { $0.name = "Brass lamp" }
        after = edit(after, "armchair-1") { $0.position = Vec2(x: 3.0, z: 2.6) }
        after.items.removeAll { $0.id == "plant-1" }
        #expect(
            LayoutDiff.operations(from: before, to: after) == [
                .remove(itemID: "table-lamp-1"), .remove(itemID: "plant-1"),
                .move(itemID: "armchair-1", position: Vec2(x: 3.0, z: 2.6)),
                .place(item: after.item("table-lamp-1")!),
            ])
    }

    private let harbor = PieceAssignment(
        pieceID: "harbor-sofa", kind: .sofa, size: ItemSize(width: 2.134, depth: 0.94, height: 0.838))

    private func withHarbor() throws -> Layout {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        return try #require(
            EditApplier.apply([.setPiece(itemID: "sofa-1", piece: harbor)], to: try good(), in: room).layout)
    }

    /// A piece put on an item is one `setPiece` carrying its size, never a `resize` or a `place` (decision 306).
    @Test func aPieceChangeIsOneSetPiece() throws {
        #expect(
            LayoutDiff.operations(from: try good(), to: try withHarbor()) == [
                .setPiece(itemID: "sofa-1", piece: harbor)
            ])
    }

    @Test func clearingAPieceIsSetPieceNil() throws {
        #expect(
            LayoutDiff.operations(from: try withHarbor(), to: try good()) == [
                .setPiece(itemID: "sofa-1", piece: nil),
                .resize(itemID: "sofa-1", size: ItemSize(width: 2.2, depth: 0.95, height: 0.85)),
            ])
    }

    /// A ceiling light's new piece changes its elevation too, which the `setPiece` explains.
    @Test func aPieceThatMovesTheItemUpOrDownIsStillOneSetPiece() throws {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let light = PieceAssignment(
            pieceID: "tall-pendant", kind: .ceilingLight, size: ItemSize(width: 0.5, depth: 0.5, height: 0.3))
        let after = try #require(
            EditApplier.apply([.setPiece(itemID: "ceiling-light-1", piece: light)], to: try good(), in: room).layout)
        #expect(
            LayoutDiff.operations(from: try good(), to: after) == [.setPiece(itemID: "ceiling-light-1", piece: light)])
    }

    /// A changed proposal is a `setSurfaces`, last, after a `setProfile` (decision 766).
    @Test func diffEmitsSetSurfacesWhenProposalsDiffer() throws {
        let before = try good()
        let proposal = RoomSurfaces(floor: SurfaceFinish(kind: .wood, name: "White oak", source: .lab))
        var after = before
        after.proposedSurfaces = proposal
        #expect(LayoutDiff.operations(from: before, to: after) == [.setSurfaces(proposal)])
        #expect(LayoutDiff.operations(from: after, to: before) == [.setSurfaces(nil)])
        #expect(LayoutDiff.operations(from: after, to: after).isEmpty)
        after.provenance.profileID = "japandi"
        #expect(
            LayoutDiff.operations(from: before, to: after) == [
                .setProfile(profileID: "japandi"), .setSurfaces(proposal),
            ])
    }

    /// A proposal that changes only its image is a `setSurfaces` too, so undo and redo carry it (decision 826).
    @Test func anImageOnlyChangeIsASetSurfaces() throws {
        let finish = SurfaceFinish(kind: .paint, color: LabColor(l: 80, a: 0, b: 0), source: .lab)
        var before = try good()
        before.proposedSurfaces = RoomSurfaces(walls: finish)
        var after = before
        after.proposedSurfaces?.walls?.image = SurfaceImage(
            digest: String(repeating: "c4", count: 32), fileExtension: .jpg)
        #expect(LayoutDiff.operations(from: before, to: after) == [.setSurfaces(after.proposedSurfaces)])
    }

    /// A changed covering proposal is a `setCoverings`, last, after a `setSurfaces` (decision 883).
    @Test func diffEmitsSetCoveringsLast() throws {
        let before = try good()
        let coverings = [
            OpeningCovering(openingID: "window-1", covering: WindowCovering(type: .honeycomb, source: .lab))
        ]
        let surfaces = RoomSurfaces(floor: SurfaceFinish(kind: .wood, source: .lab))
        var after = before
        after.proposedCoverings = coverings
        #expect(LayoutDiff.operations(from: before, to: after) == [.setCoverings(coverings)])
        #expect(LayoutDiff.operations(from: after, to: before) == [.setCoverings(nil)])
        after.proposedSurfaces = surfaces
        #expect(
            LayoutDiff.operations(from: before, to: after) == [.setSurfaces(surfaces), .setCoverings(coverings)])
    }

    // MARK: Ignored findings (decision 1404)

    private static func ignore(_ opening: String, note: String? = nil) -> IgnoredFinding {
        IgnoredFinding(
            identity: FindingIdentity(
                ruleID: "doorSwingClear", key: "swingReach", itemIDs: [], openingIDs: [opening], featureIDs: []),
            acceptedItemIDs: ["armchair-1"], value: 0.14, unit: .meters,
            ignoredAt: Date(timeIntervalSince1970: 1_800_000_000), note: note)
    }

    @Test func theDiffOfAnIgnoreIsOneOperation() throws {
        let before = try good()
        var after = before
        after.ignoredFindings = [Self.ignore("door-1")]
        #expect(LayoutDiff.operations(from: before, to: after) == [.ignoreFinding(Self.ignore("door-1"))])
        #expect(LayoutDiff.operations(from: after, to: after).isEmpty)
    }

    @Test func theDiffOfARestoreIsOneOperation() throws {
        let after = try good()
        var before = after
        before.ignoredFindings = [Self.ignore("door-1")]
        #expect(
            LayoutDiff.operations(from: before, to: after) == [.restoreFinding(Self.ignore("door-1").identity)])
    }

    @Test func aChangedNoteIsOneIgnoreOperation() throws {
        var before = try good()
        var after = before
        before.ignoredFindings = [Self.ignore("door-1"), Self.ignore("door-2")]
        after.ignoredFindings = [Self.ignore("door-1", note: "It opens halfway."), Self.ignore("door-2")]
        #expect(
            LayoutDiff.operations(from: before, to: after) == [
                .ignoreFinding(Self.ignore("door-1", note: "It opens halfway."))
            ])
    }

    /// Restores come before ignores, both after a `setCoverings`; ignores follow the later layout's order.
    @Test func ignoresComeLastRestoresFirst() throws {
        var before = try good()
        var after = before
        before.ignoredFindings = [Self.ignore("door-1")]
        after.ignoredFindings = [Self.ignore("door-3"), Self.ignore("door-2")]
        let coverings = [
            OpeningCovering(openingID: "window-1", covering: WindowCovering(type: .honeycomb, source: .lab))
        ]
        after.proposedCoverings = coverings
        #expect(
            LayoutDiff.operations(from: before, to: after) == [
                .setCoverings(coverings), .restoreFinding(Self.ignore("door-1").identity),
                .ignoreFinding(Self.ignore("door-3")), .ignoreFinding(Self.ignore("door-2")),
            ])
    }
}
