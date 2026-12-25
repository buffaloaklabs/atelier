import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The words of the inspector's History group (decision 1526).
struct HistoryTextTests {
    private func step(
        _ changes: [HistoryEntry.Change], actor: HistoryEntry.Actor = .user, request: String? = nil,
        at date: Date = Date(timeIntervalSince1970: 1_790_000_000)
    ) -> HistoryStep {
        HistoryStep(id: 1, date: date, actor: actor, request: request, changes: changes)
    }

    private func words(_ operations: EditOperation..., names: HistoryNames = HistoryNames()) -> [String] {
        HistoryText.lines(step(operations.map { .edit($0) }), names: names)
    }

    private func words(_ answer: RoomAnswer) -> [String] { HistoryText.lines(step([.roomAnswer(answer)])) }

    @Test func editsInWords() throws {
        let point = Vec2(x: 1.234, z: 2.345)
        #expect(words(.move(itemID: "sofa-1", position: point)) == ["Moved sofa-1"])
        #expect(words(.rotate(itemID: "sofa-1", yawDegrees: 22.5)) == ["Turned sofa-1 to 22.5°"])
        #expect(
            words(.resize(itemID: "sofa-1", size: ItemSize(width: 1.8288, depth: 0.9144, height: 0.762)))
                == ["Resized sofa-1 to 6′ 0″ × 3′ 0″ × 2′ 6″"])
        #expect(words(.setZonePurpose(zoneID: "zone-1", purpose: .reading)) == ["Set zone-1 to Reading"])
        #expect(words(.stand(itemID: "basket-1", on: "dresser-1")) == ["Stood basket-1 on dresser-1"])
        #expect(words(.stand(itemID: "basket-1", on: nil)) == ["Stood basket-1 on the floor"])
        #expect(words(.setSurfaces(nil)) == ["Cleared the proposed finishes"])
        #expect(words(.setCoverings([])) == ["Changed the proposed coverings"])
        #expect(words(.setProfile(profileID: nil)) == ["Cleared the style"])
        let identity = FindingIdentity(
            ruleID: "doorSwingClear", key: "intrusion", itemIDs: [], openingIDs: ["door-1"], featureIDs: [])
        #expect(words(.restoreFinding(identity)) == ["Stopped ignoring Door swing clear for door-1"])
    }

    /// A piece or style by its name, and by its ID once the catalog or the playbook no longer holds it.
    @Test func piecesAndStylesGoByName() {
        let piece = PieceAssignment(
            pieceID: "harbor-sofa", kind: .sofa, size: ItemSize(width: 2, depth: 0.9, height: 0.8))
        let names = HistoryNames(pieces: ["harbor-sofa": "Harbor Sofa"], styles: ["japandi": "Japandi"])
        let edits: [EditOperation] = [
            .setPiece(itemID: "sofa-1", piece: piece), .setProfile(profileID: "japandi"),
        ]
        let chosen = step(edits.map { .edit($0) })
        #expect(HistoryText.lines(chosen, names: names) == ["Used Harbor Sofa for sofa-1", "Set the style to Japandi"])
        #expect(HistoryText.lines(chosen) == ["Used harbor-sofa for sofa-1", "Set the style to japandi"])
    }

    @Test func changesOfOneKindAreOneLine() {
        #expect(
            words(
                .move(itemID: "a", position: .zero), .rotate(itemID: "a", yawDegrees: 90),
                .move(itemID: "b", position: .zero), .rotate(itemID: "b", yawDegrees: 0))
                == ["Moved a and b", "Turned a and b"])
        let many = ["a", "b", "c", "d", "e"].map { HistoryEntry.Change.edit(.remove(itemID: $0)) }
        #expect(HistoryText.lines(step(many)) == ["Removed a, b, c and 2 more"])
        #expect(HistoryText.lines(step(Array(many.prefix(4)))) == ["Removed a, b, c and d"])
    }

    @Test func aLongStepCountsTheRest() {
        let zones = (1...7).map {
            HistoryEntry.Change.edit(.setZonePurpose(zoneID: "zone-\($0)", purpose: .reading))
        }
        let lines = HistoryText.lines(step(zones))
        #expect(lines.count == HistoryText.maximumLines && lines.last == "3 more changes")
        #expect(HistoryText.lines(step(Array(zones.prefix(5)))).last == "Set zone-5 to Reading")
    }

    /// `LayoutDiff` writes a rider lifted by its support's new piece as a removal and a placing.
    @Test func anItemReplacedInOneStepIsChanged() throws {
        let lamp = try #require(try fixtureCatalog.layout(room: "living-rect", variant: "good").items.first)
        #expect(words(.remove(itemID: lamp.id), .place(item: lamp)) == ["Changed \(lamp.id)"])
        #expect(words(.remove(itemID: "gone-1"), .place(item: lamp)) == ["Removed gone-1", "Added \(lamp.id)"])
    }

    @Test func answersInWords() {
        #expect(words(.mainEntry(openingID: "door-1")) == ["Set door-1 as the main entry"])
        #expect(words(.door(openingID: "door-1", kind: .passage, swing: nil)) == ["Set door-1 as a passage"])
        #expect(words(.ceilingPeak(3.048)) == ["Set the ceiling's peak to 10′ 0″"])
        #expect(words(.glazed(openingID: "door-1", glazed: false)) == ["Marked door-1 as having no glass"])
        #expect(words(.removeCloset(closetID: "closet-1")) == ["Removed closet-1"])
        #expect(
            words(.removeFixedFeatures(featureIDs: ["island-1", "baseCabinet-2"], sourceUIDs: [:]))
                == ["Removed island-1 and baseCabinet-2"])
        let island = FixedFeature(
            id: "island-1", kind: .island,
            footprint: OrientedBox(center: .zero, width: 1, depth: 1, yawDegrees: 0), height: 0.9, blocksFloor: true)
        #expect(words(.setFixedFeatures([island])) == ["Set the place and size of island-1"])
        #expect(
            words(.confirmOpening(openingID: "window-1", offset: 1.23, width: 0.9)) == ["Confirmed window-1"])
        #expect(
            words(.addWayIn(kind: .door, wallID: "wall-2", offset: 1, width: 0.9, height: 2)) == [
                "Added a door on wall-2"
            ])
    }

    @Test func theTimeAndWhoProposedIt() throws {
        let zone = try #require(TimeZone(identifier: "America/Los_Angeles"))
        let date = try Date("2026-12-24T22:05:00Z", strategy: .iso8601)
        let later = try Date("2027-01-02T00:00:00Z", strategy: .iso8601)
        let user = step([], at: date)
        #expect(HistoryText.detail(user, now: date, timeZone: zone) == "Dec 24, 2:05 PM")
        // Still 2026 in Los Angeles at midnight UTC on January 1.
        #expect(
            HistoryText.detail(user, now: later.addingTimeInterval(-86400), timeZone: zone) == "Dec 24, 2:05 PM")
        #expect(HistoryText.detail(user, now: later, timeZone: zone) == "Dec 24, 2026, 2:05 PM")
        #expect(
            HistoryText.detail(step([], actor: .designer, at: date), now: date, timeZone: zone)
                == "Dec 24, 2:05 PM · proposed by the designer")
        #expect(
            HistoryText.detail(step([], actor: .solver, at: date), now: date, timeZone: zone)
                == "Dec 24, 2:05 PM · proposed by Drawing Room")
    }

    @Test func theOwnersWordsAreQuoted() {
        #expect(HistoryText.request(step([], request: "Move it")) == "“Move it”")
        #expect(HistoryText.request(step([])) == nil)
    }
}
