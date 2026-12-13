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
        #expect(ABOStyleTable.profile(for: "Made-Up Unknown Style") == nil)
    }

    @Test func styleTableMapsTheNewProfiles() {
        let expected: [String: String] = [
            "Scandinavian": "scandinavian", "Nordic": "scandinavian", "Industrial": "industrial",
            "Farmhouse": "farmhouse", "Modern Farmhouse": "farmhouse", "French Country": "farmhouse",
            "Coastal": "coastal", "Nautical": "coastal", "Beach": "coastal", "Traditional": "traditional",
            "Mediterranean": "mediterranean", "Rustic": "rustic", "Lodge": "rustic", "Cabin": "rustic",
            "Art Deco": "art-deco", "Art-Deco": "art-deco", "Retro": "retro", "Transitional": "transitional",
            "Modern": "modern", "Contemporary": "modern", "Minimalist": "minimalist",
            "Mid-Century Modern": "mid-century-modern", "Classical": "classical-symmetry",
        ]
        for (style, profile) in expected { #expect(ABOStyleTable.profile(for: style) == profile, "\(style)") }
        // The earlier forced mappings are gone, and some words still name none.
        #expect(ABOStyleTable.profile(for: "Retro") != "mid-century-modern")
        #expect(ABOStyleTable.profile(for: "Glam") == nil)
        #expect(ABOStyleTable.entries.contains { $0.style == "glam" && $0.profileID == nil })
    }

    @Test func aProfileThePlaybookLacksMapsToNone() {
        // main's four shipped profiles, before the twelve new ones are merged.
        let loaded: Set = ["classical-symmetry", "eclectic-bohemian", "japandi", "mid-century-modern"]
        #expect(ABOStyleTable.profile(for: "Scandinavian", among: loaded) == nil)
        #expect(ABOStyleTable.profile(for: "Japandi", among: loaded) == "japandi")
        // A listing whose first style maps to a missing profile takes its next style that maps to a loaded one.
        var listing = BakeoffTestSupport.sample.products[0].listing
        listing.styles = ["Coastal", "Bohemian"]
        #expect(BakeoffMetrics.aboProfile(listing, among: loaded) == "eclectic-bohemian")
        #expect(BakeoffMetrics.aboProfile(listing, among: loaded.union(["coastal"])) == "coastal")
        listing.styles = ["Industrial"]
        #expect(BakeoffMetrics.aboProfile(listing, among: loaded) == nil)
    }

    @Test func tableKeysAreFolded() {
        // Keys are already folded, and none repeats.
        #expect(ABOStyleTable.entries.allSatisfy { ABOStyleTable.fold($0.style) == $0.style })
        #expect(Set(ABOStyleTable.entries.map(\.style)).count == ABOStyleTable.entries.count)
    }
}
