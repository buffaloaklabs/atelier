import Foundation
import Testing

@testable import AtelierCore

/// The prototype readings not adopted for the mid-century modern profile (`CandidateTendencies`), on fixture layouts.
struct CandidateTendenciesTests {
    func readings(_ room: String, _ variant: String) throws -> [String: Double?] {
        let prepared = try PreparedRoom(fixtureCatalog.room(room))
        return CandidateTendencies.measure(try fixtureCatalog.layout(room: room, variant: variant), in: prepared)
    }

    /// `living-dining-open/good`: its sofa stands floated with the dining group behind it; one main route crosses a
    /// zone. `dining-rect/good`'s route between its passages runs clear of its one zone.
    @Test func theOpenPlanReadsItsDividerAndRoutes() throws {
        let open = try readings("living-dining-open", "good")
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
