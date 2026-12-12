import AtelierCore
import Testing

@testable import AtelierEvals

/// The bake-off's kind and style tables (decision 782), over made-up listings.
struct ABOTablesTests {
    private func listing(_ type: String, _ name: String) -> BakeoffListing {
        BakeoffListing(itemID: "B0MADEUP00", name: name, productTypes: [type])
    }

    @Test func singleKindTypeMapsDirectly() {
        #expect(ABOKindTable.kind(of: listing("SOFA", "Made-Up Harbor Sofa")) == .kind(.sofa))
        #expect(ABOKindTable.kind(of: listing("RUG", "Made-Up Wool Runner")) == .kind(.rug))
        #expect(ABOKindTable.kind(of: listing("BED", "Made-Up Platform")) == .kind(.bed))
        #expect(ABOKindTable.kind(of: listing("SHOES", "Made-Up Sneaker")) == .notFurniture)
        #expect(ABOKindTable.kind(of: BakeoffListing(itemID: "B0MADEUP00")) == .notFurniture)
    }

    @Test func chairIsSplitByName() {
        #expect(ABOKindTable.kind(of: listing("CHAIR", "Made-Up Dining Chair, Set of 2")) == .kind(.diningChair))
        #expect(ABOKindTable.kind(of: listing("CHAIR", "Made-Up Accent Chair in Linen")) == .kind(.armchair))
        #expect(ABOKindTable.kind(of: listing("CHAIR", "Made-Up Club Chair")) == .kind(.armchair))
        #expect(ABOKindTable.kind(of: listing("TABLE", "Made-Up Cocktail Table")) == .kind(.coffeeTable))
        #expect(ABOKindTable.kind(of: listing("TABLE", "Made-Up End Table")) == .kind(.sideTable))
        #expect(ABOKindTable.kind(of: listing("TABLE", "Made-Up Kitchen Table")) == .kind(.diningTable))
        #expect(ABOKindTable.kind(of: listing("LAMP", "Made-Up Arc Floor Lamp")) == .kind(.floorLamp))
        #expect(ABOKindTable.kind(of: listing("SHELF", "Made-Up 5-Shelf Bookcase")) == .kind(.bookshelf))
        #expect(ABOKindTable.kind(of: listing("HOME_FURNITURE_AND_DECOR", "Made-Up TV Stand")) == .kind(.tvStand))
        #expect(
            ABOKindTable.kind(of: listing("HOME_FURNITURE_AND_DECOR", "Made-Up Chest of Drawers")) == .kind(.dresser))
    }

    @Test func chairWithNoTellingWordIsUnmapped() {
        #expect(ABOKindTable.kind(of: listing("CHAIR", "Made-Up Modern Chair")) == .unmapped)
        // Two kinds' words: no guess.
        #expect(ABOKindTable.kind(of: listing("TABLE", "Made-Up Coffee and End Table Set")) == .unmapped)
        #expect(ABOKindTable.kind(of: listing("SHELF", "Made-Up Floating Wall Shelf")) == .unmapped)
    }

    @Test func onlyCandidateKindsMap() {
        #expect(ABOKindTable.kind(of: listing("LAMP", "Made-Up Ceramic Table Lamp")) == .unmapped)
        #expect(ABOKindTable.kind(of: listing("OTTOMAN", "Made-Up Pouf")) == .unmapped)
        #expect(ABOKindTable.kind(of: listing("STOOL_SEATING", "Made-Up Bar Stool")) == .unmapped)
        #expect(ABOKindTable.candidateKinds.count == 12)
        for kind in FurnitureKind.allCases where !ABOKindTable.candidateKinds.contains(kind) {
            for type in ABOKindTable.furnitureTypes {
                #expect(ABOKindTable.kind(of: listing(type, "Made-Up \(kind.rawValue)")) != .kind(kind))
            }
        }
    }

    @Test func styleTableFoldsCase() {
        #expect(ABOStyleTable.profile(for: "Mid-Century Modern") == "mid-century-modern")
        #expect(ABOStyleTable.profile(for: "  mid century   MODERN ") == "mid-century-modern")
        #expect(ABOStyleTable.profile(for: "Bohemian") == "eclectic-bohemian")
        #expect(ABOStyleTable.profile(for: "JAPANDI") == "japandi")
        #expect(ABOStyleTable.profile(for: "Scandinavian") == "japandi")
        #expect(ABOStyleTable.profile(for: "Traditional") == "classical-symmetry")
        #expect(ABOStyleTable.profile(for: "Made-Up Unknown Style") == nil)
    }

    @Test func contemporaryIsUnmapped() {
        #expect(ABOStyleTable.profile(for: "Contemporary") == nil)
        #expect(ABOStyleTable.profile(for: "Modern") == nil)
        #expect(ABOStyleTable.entries.contains { $0.style == "contemporary" && $0.profileID == nil })
        // Every profile the table names is shipped.
        let shipped: Set = ["classical-symmetry", "eclectic-bohemian", "japandi", "mid-century-modern"]
        #expect(ABOStyleTable.entries.compactMap(\.profileID).allSatisfy(shipped.contains))
        // Keys are already folded, and none repeats.
        #expect(ABOStyleTable.entries.allSatisfy { ABOStyleTable.fold($0.style) == $0.style })
        #expect(Set(ABOStyleTable.entries.map(\.style)).count == ABOStyleTable.entries.count)
    }
}
