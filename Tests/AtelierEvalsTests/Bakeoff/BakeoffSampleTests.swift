import AtelierCore
import Testing

@testable import AtelierEvals

/// The bake-off's seeded sample (decision 782), over made-up listings.
struct BakeoffSampleTests {
    /// Made-up listings: per kind, `count` listings across five styles and some with none, each with a photo and a
    /// size unless `bare`.
    static func listings(perKind counts: [(type: String, name: String, count: Int)]) -> [BakeoffListing] {
        let styles = ["Modern", "Mid-Century Modern", "Bohemian", "Traditional", "Japandi", "Rustic"]
        var listings: [BakeoffListing] = []
        for (kindIndex, entry) in counts.enumerated() {
            for index in 0..<entry.count {
                let styled = index % 3 != 0
                listings.append(
                    BakeoffListing(
                        itemID: String(format: "B0K%02dI%04d", kindIndex, index),
                        name: "Made-Up \(entry.name) \(index)",
                        productTypes: [entry.type],
                        styles: styled ? [styles[(index / 3) % styles.count]] : [],
                        size: BakeoffSize(width: 1, depth: 0.8, height: 0.7),
                        photoPath: "0\(kindIndex)/made-up-\(kindIndex)-\(index).jpg"))
            }
        }
        return listings
    }

    static let nineKinds: [(type: String, name: String, count: Int)] = [
        ("SOFA", "Sofa", 90), ("RUG", "Area Rug", 85), ("BED", "Bed", 80), ("CHAIR", "Dining Chair", 75),
        ("CHAIR", "Accent Chair", 70), ("TABLE", "Coffee Table", 65), ("TABLE", "End Table", 60),
        ("LAMP", "Floor Lamp", 55), ("TABLE", "Dining Table", 20),
    ]

    @Test func sampleIsSeeded() {
        let listings = Self.listings(perKind: Self.nineKinds)
        let first = BakeoffSample.draw(from: listings, seed: 7)
        #expect(first == BakeoffSample.draw(from: listings.reversed(), seed: 7))
        #expect(first != BakeoffSample.draw(from: listings, seed: 8))
        #expect(first.products.count == 240)
        #expect(first.products.map(\.labelOrder) == Array(0..<240))
    }

    @Test func sampleTakesTheKindsWithMostStyledListings() {
        let sample = BakeoffSample.draw(from: Self.listings(perKind: Self.nineKinds), seed: 1)
        #expect(
            sample.kinds == [.sofa, .rug, .bed, .diningChair, .armchair, .coffeeTable, .sideTable, .floorLamp])
        #expect(!sample.products.contains { $0.kind == .diningTable })
        for kind in sample.kinds {
            #expect(sample.products.filter { $0.kind == kind }.count == 30)
        }
    }

    @Test func atMostAThirdHaveNoStyle() {
        let sample = BakeoffSample.draw(from: Self.listings(perKind: Self.nineKinds), seed: 3)
        for kind in sample.kinds {
            let products = sample.products.filter { $0.kind == kind }
            #expect(products.filter { $0.listing.styles.isEmpty }.count <= 10)
            // The five most common styles of the kind are all drawn from.
            let styles = Set(products.compactMap { $0.listing.styles.first })
            #expect(styles.count >= 5)
        }
    }

    @Test func everySampledProductHasAPhotoAndSize() {
        var listings = Self.listings(perKind: Self.nineKinds)
        for index in listings.indices where index % 4 == 0 { listings[index].photoPath = nil }
        for index in listings.indices where index % 5 == 0 { listings[index].size?.depth = nil }
        let sample = BakeoffSample.draw(from: listings, seed: 2)
        #expect(!sample.products.isEmpty)
        #expect(sample.products.allSatisfy { $0.listing.hasPhotoAndSize })
    }

    @Test func firstTwentyCoverEveryKind() {
        let sample = BakeoffSample.draw(from: Self.listings(perKind: Self.nineKinds), seed: 5)
        let pilot = sample.products.filter { $0.labelOrder < 20 }
        #expect(pilot.count == 20)
        #expect(Set(pilot.map(\.kind)) == Set(sample.kinds))
    }

    @Test func throughputSetIsDisjoint() {
        let listings = Self.listings(perKind: Self.nineKinds)
        let sample = BakeoffSample.draw(from: listings, seed: 1)
        let throughput = BakeoffSample.throughputSet(from: listings, excluding: sample, count: 100, seed: 1)
        #expect(throughput.count == 100)
        let sampled = Set(sample.products.map(\.listing.itemID))
        #expect(throughput.allSatisfy { !sampled.contains($0.itemID) && $0.hasPhotoAndSize })
        #expect(Set(throughput.map(\.itemID)).count == 100)
        #expect(throughput == BakeoffSample.throughputSet(from: listings, excluding: sample, count: 100, seed: 1))
    }

    @Test func countsCountWhatTheSampleNeeds() {
        var listings = Self.listings(perKind: [("SOFA", "Sofa", 6), ("SHOES", "Sneaker", 2)])
        listings[1].photoPath = nil
        let counts = BakeoffCounts(listings: listings)
        let sofa = counts.kinds.first { $0.name == "sofa" }
        #expect(sofa?.listings == 6)
        #expect(sofa?.withStyle == 4)
        #expect(sofa?.withPhoto == 5)
        #expect(sofa?.eligible == 5)
        #expect(sofa?.eligibleWithStyle == 3)
        #expect(counts.productTypes.first { $0.name == "SHOES" }?.listings == 2)
        #expect(counts.styles["sofa"]?.map(\.count).reduce(0, +) == 4)
    }
}
