import Foundation
import Testing

@testable import AtelierCore

/// The prototype readings for the mid-century modern profile's targets (`CandidateTendencies`), on fixture layouts.
struct CandidateTendenciesTests {
    func readings(_ room: String, _ variant: String) throws -> [String: Double?] {
        let prepared = try PreparedRoom(fixtureCatalog.room(room))
        return CandidateTendencies.measure(try fixtureCatalog.layout(room: room, variant: variant), in: prepared)
    }

    /// `living-l-shaped/good`'s one conversation zone faces `fireplace-1`; `living-rect/good`'s media zone faces its TV;
    /// `bedroom-rect/good` has no lounge seat in a zone with a focal point.
    @Test func naturalFocusReadsFireplacesAndWindows() throws {
        #expect(try readings("living-l-shaped", "good")["naturalFocusShare"] == 1)
        #expect(try readings("living-rect", "good")["naturalFocusShare"] == 0)
        #expect(try readings("bedroom-rect", "good")["naturalFocusShare"] == .some(nil))
    }

    /// `living-rect/good` keeps its TV stand on `wall-2` and its bookshelf on `wall-1`: two walls. `bedroom-rect/good`
    /// has one case piece, its dresser, so the reading has nothing to compare.
    @Test func storageWallsCountsTheWallsCasePiecesUse() throws {
        #expect(try readings("living-rect", "good")["storageWalls"] == 2)
        #expect(try readings("bedroom-rect", "good")["storageWalls"] == .some(nil))
    }

    /// `living-rect`'s `window-1` spans z 1.5 to 2.7 on `wall-1` with a 0.76 m sill. A 1.2 m sideboard backed onto
    /// `wall-1` at z 2.1 counts when its top is at or below the sill, and a 0.5 m TV stand on `wall-2` keeps it company
    /// on a wall with no window. At 0.80 m the sideboard rises above the sill and does not count.
    @Test func aCaseUnderTheWindowCountsOnlyBelowTheSill() throws {
        let prepared = try PreparedRoom(fixtureCatalog.room("living-rect"))
        var sideboard = makeItem(
            id: "sideboard-1", kind: .sideboard, width: 1.2, depth: 0.45, position: Vec2(x: 0.225, z: 2.1),
            yawDegrees: 90)
        sideboard.size.height = 0.76
        var stand = makeItem(
            id: "tv-stand-1", kind: .tvStand, width: 1.6, depth: 0.45, position: Vec2(x: 2.1, z: 4.655),
            yawDegrees: 180)
        stand.size.height = 0.5
        let below = makeLayout(items: [sideboard, stand], roomID: "living-rect")
        #expect(CandidateTendencies.measure(below, in: prepared)["casesUnderWindows"] == 1)
        #expect(CandidateTendencies.measure(below, in: prepared)["storageWalls"] == 2)
        sideboard.size.height = 0.80
        let above = makeLayout(items: [sideboard, stand], roomID: "living-rect")
        #expect(CandidateTendencies.measure(above, in: prepared)["casesUnderWindows"] == 0)
    }

    /// `living-dining-open/good`: its dining chairs stand about 1.56 m from the nearest lounge seat (measured, not
    /// computed by hand); its sofa stands floated with the dining group behind it; one main route crosses a zone.
    /// `dining-rect/good`'s route between its passages runs clear of its one zone.
    @Test func theOpenPlanReadsItsDiningGapDividerAndRoutes() throws {
        let open = try readings("living-dining-open", "good")
        let gap = try #require(open["diningGap"] ?? nil)
        #expect(abs(gap - 1.555) < 0.001, "\(gap)")
        #expect(open["dividers"] == 1)
        #expect(open["zonesCrossed"] == 1)
        #expect(try readings("dining-rect", "good")["zonesCrossed"] == 0)
        #expect(try readings("living-rect", "good")["zonesCrossed"] == .some(nil))
    }

    /// `living-rect/good`'s rug lies under the sofa clear of the walls; `bedroom-rect/good`'s lies under the bed.
    @Test func islandRugsAreUnderSeatingAndOffTheWalls() throws {
        #expect(try readings("living-rect", "good")["islandRugShare"] == 1)
        #expect(try readings("bedroom-rect", "good")["islandRugShare"] == 0)
    }

    /// The readings do not depend on the order of the layout's items.
    @Test func readingsIgnoreItemOrder() throws {
        let prepared = try PreparedRoom(fixtureCatalog.room("living-dining-open"))
        var layout = try fixtureCatalog.layout(room: "living-dining-open", variant: "good")
        let forward = CandidateTendencies.measure(layout, in: prepared)
        layout.items.reverse()
        #expect(CandidateTendencies.measure(layout, in: prepared) == forward)
    }
}
