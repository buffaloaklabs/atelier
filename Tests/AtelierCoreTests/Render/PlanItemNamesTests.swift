import AtelierCore
import Testing

/// What a layout's items are called on the plan and beside it (decision 1887).
struct PlanItemNamesTests {
    private func names(_ pieces: [String: String]) throws -> PlanItemNames {
        var layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        for index in layout.items.indices {
            layout.items[index].pieceID = pieces[layout.items[index].id]
        }
        return PlanItemNames(layout: layout, pieceNames: ["harbor-sofa": "Harbor Sofa", "unnamed": ""])
    }

    @Test func anItemIsCalledByItsPieceElseItsID() throws {
        let names = try names(["sofa-1": "harbor-sofa", "armchair-1": "unnamed", "rug-1": "gone"])
        #expect(names["sofa-1"] == "Harbor Sofa")
        #expect(names["armchair-1"] == "armchair-1" && names["rug-1"] == "rug-1" && names["door-1"] == "door-1")
        #expect(names.names == ["sofa-1": "Harbor Sofa"])
    }

    @Test func aSentenceNamesWholeIDsOnly() throws {
        let names = try names(["sofa-1": "harbor-sofa"])
        #expect(names.naming("sofa-1 is 1′ 2″ from coffee-table-1.") == "Harbor Sofa is 1′ 2″ from coffee-table-1.")
        #expect(
            names.naming("(sofa-1), sofa-12, big-sofa-1: sofa-1") == "(Harbor Sofa), sofa-12, big-sofa-1: Harbor Sofa")
        #expect(names.naming("sofa-1's front") == "Harbor Sofa's front")
        #expect(names.naming("") == "")
        #expect(PlanItemNames().naming("sofa-1") == "sofa-1")
    }

    @Test func itemsOfOnePieceAreToldApart() throws {
        let names = try names(["sofa-1": "harbor-sofa", "armchair-1": "harbor-sofa"])
        #expect(names["sofa-1"] == "Harbor Sofa sofa-1" && names["armchair-1"] == "Harbor Sofa armchair-1")
        #expect(names.naming("sofa-1 and armchair-1") == "Harbor Sofa sofa-1 and Harbor Sofa armchair-1")
    }
}
