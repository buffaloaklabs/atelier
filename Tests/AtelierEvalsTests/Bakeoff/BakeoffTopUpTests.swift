import AtelierCore
import AtelierDesigner
import AtelierDesignerTestSupport
import Foundation
import Testing

@testable import AtelierEvals

/// The bake-off's top-up set (decision 856), over made-up listings.
struct BakeoffTopUpTests {
    static let kinds: [(type: String, name: String)] = [("SOFA", "Sofa"), ("RUG", "Area Rug"), ("BED", "Bed")]

    /// Made-up listings: per quota and kind, `tagged` whose ABO style holds the quota's first phrase and `named` whose
    /// name holds it; then plain listings no quota's words find.
    static func listings(tagged: Int = 4, named: Int = 4) -> [BakeoffListing] {
        var listings: [BakeoffListing] = []
        func add(_ id: String, name: String, type: String, styles: [String] = []) {
            listings.append(
                BakeoffListing(
                    itemID: id, name: name, productTypes: [type], styles: styles,
                    size: BakeoffSize(width: 1, depth: 0.8, height: 0.7), photoPath: "00/\(id.lowercased()).jpg"))
        }
        for (quotaIndex, quota) in BakeoffTopUp.quotas.enumerated() {
            let phrase = quota.phrases[0]
            for (kindIndex, kind) in kinds.enumerated() {
                for index in 0..<tagged {
                    add(
                        String(format: "B0T%02dK%dS%02d", quotaIndex, kindIndex, index),
                        name: "Made-Up \(kind.name) \(index)", type: kind.type, styles: [phrase.capitalized])
                }
                for index in 0..<named {
                    add(
                        String(format: "B0T%02dK%dN%02d", quotaIndex, kindIndex, index),
                        name: "Made-Up \(phrase.capitalized) \(kind.name) \(index)", type: kind.type)
                }
            }
        }
        for index in 0..<20 {
            add(String(format: "B0PLAIN%02d", index), name: "Made-Up Plain Sofa \(index)", type: "SOFA")
        }
        return listings
    }

    /// A made-up sample holding the first three listings that japandi's words find.
    static func sample(from listings: [BakeoffListing]) -> BakeoffSample {
        let held = listings.filter { $0.itemID.hasPrefix("B0T00") }.prefix(3)
        return BakeoffSample(
            seed: 1, kinds: [.sofa],
            products: held.enumerated().map { BakeoffSample.Product(listing: $1, kind: .sofa, labelOrder: $0) })
    }

    @Test func theTopUpIsSeededWhateverTheListingsOrder() {
        let listings = Self.listings()
        let sample = Self.sample(from: listings)
        let first = BakeoffTopUp.draw(from: listings, excluding: sample, seed: 5)
        #expect(first == BakeoffTopUp.draw(from: listings.reversed(), excluding: sample, seed: 5))
        #expect(first != BakeoffTopUp.draw(from: listings, excluding: sample, seed: 6))
        #expect(first.seed == 5)
        #expect(first.products.map(\.labelOrder) == Array(0..<first.products.count))
    }

    @Test func eachProfileGetsItsQuotaAndNoProductTwiceOrFromTheSample() {
        let listings = Self.listings()
        let sample = Self.sample(from: listings)
        let topUp = BakeoffTopUp.draw(from: listings, excluding: sample)
        #expect(topUp.products.count == BakeoffTopUp.quotas.map(\.count).reduce(0, +))
        #expect(topUp.products.count == 56)
        for quota in BakeoffTopUp.quotas {
            #expect(topUp.products.filter { $0.profileID == quota.profileID }.count == quota.count)
        }
        let ids = topUp.products.map(\.listing.itemID)
        #expect(Set(ids).count == ids.count)
        #expect(Set(ids).isDisjoint(with: sample.products.map(\.listing.itemID)))
        #expect(!ids.contains { $0.hasPrefix("B0PLAIN") })
    }

    /// Style-tagged matches are preferred when there are enough, taken round the kinds.
    @Test func styleTaggedMatchesComeFirstRoundTheKinds() {
        let topUp = BakeoffTopUp.draw(from: Self.listings(), excluding: BakeoffSample(seed: 1, kinds: [], products: []))
        for quota in BakeoffTopUp.quotas {
            let products = topUp.products.filter { $0.profileID == quota.profileID }
            #expect(products.allSatisfy { $0.styleTagged }, "\(quota.profileID)")
            var perKind: [FurnitureKind: Int] = [:]
            for product in products { perKind[product.kind, default: 0] += 1 }
            #expect(perKind.values.max()! - perKind.values.min()! <= 1, "\(quota.profileID): \(perKind)")
        }
    }

    /// With fewer style-tagged matches than the quota, the name's matches fill it; with too few of any, fewer.
    @Test func shortPoolsFallBackToTheWordsAndThenRunShort() {
        let few = BakeoffTopUp.draw(
            from: Self.listings(tagged: 1, named: 4), excluding: BakeoffSample(seed: 1, kinds: [], products: []))
        let japandi = few.products.filter { $0.profileID == "japandi" }
        #expect(japandi.count == 6)
        #expect(japandi.contains { !$0.styleTagged })
        let scarce = BakeoffTopUp.draw(
            from: Self.listings(tagged: 1, named: 0), excluding: BakeoffSample(seed: 1, kinds: [], products: []))
        #expect(scarce.products.filter { $0.profileID == "japandi" }.count == 3)
    }

    /// The words are whole words: "Minimal" is not minimalist, "Decorative" is not Art Deco, "Deco" is.
    @Test func phrasesMatchWholeWordsOnly() {
        let make = { (id: String, name: String) in
            BakeoffListing(
                itemID: id, name: name, productTypes: ["SOFA"], size: BakeoffSize(width: 1, depth: 1, height: 1),
                photoPath: "00/\(id).jpg")
        }
        let listings = [
            make("B0A", "Made-Up Minimal Sofa"), make("B0B", "Made-Up Decorative Sofa"),
            make("B0C", "Made-Up Deco Sofa"), make("B0D", "Made-Up Wabi-Sabi Sofa"),
        ]
        let topUp = BakeoffTopUp.draw(from: listings, excluding: BakeoffSample(seed: 1, kinds: [], products: []))
        let drawn = Dictionary(uniqueKeysWithValues: topUp.products.map { ($0.listing.itemID, $0.profileID) })
        #expect(drawn == ["B0C": "art-deco", "B0D": "japandi"])
    }

    /// The top-up's page shows its products alone, under its own storage, says it is the top-up, and reveals the
    /// judge's pick after the owner's as the labeling page does.
    @Test func theTopUpPageShowsTheTopUp() throws {
        let folder = try BakeoffTestSupport.folder()
        defer { try? FileManager.default.removeItem(at: folder.dataDirectory) }
        let sample = BakeoffTestSupport.sample
        try folder.write(sample, to: folder.sample)
        #expect(throws: LabelingPageError.topUpNotDrawn) {
            try LabelingPage.write(
                sample: sample, set: .topup, profiles: BakeoffTestSupport.profiles, folder: folder)
        }
        let topUp = BakeoffTopUp.draw(from: Self.listings(), excluding: sample)
        try folder.write(topUp, to: folder.topUp)
        let first = topUp.products[0].listing.itemID
        let html = LabelingPage.render(
            sample: sample, set: .topup, profiles: BakeoffTestSupport.profiles, suggestions: [first: ["japandi"]],
            topUp: topUp)
        #expect(html.contains("<title>Drawing Room bake-off: label the top-up set</title>"))
        #expect(html.contains("<h1>Label the top-up set</h1>"))
        #expect(html.contains("data-set=\"topup\" data-store=\"topup\" data-read=\"topup\""))
        #expect(html.components(separatedBy: "<article class=\"product\"").count - 1 == topUp.products.count)
        for product in topUp.products { #expect(html.contains("data-item=\"\(product.listing.itemID)\"")) }
        for product in sample.products { #expect(!html.contains("data-item=\"\(product.listing.itemID)\"")) }
        #expect(html.contains("data-suggestion=\"japandi\" hidden"))
        #expect(html.contains("type=\"checkbox\" name=\"also-\(first)\""))
        #expect(html.contains("value=\"none\"> <span>None of these</span>"))
        let url = try LabelingPage.write(
            sample: sample, set: .topup, profiles: BakeoffTestSupport.profiles, folder: folder)
        #expect(url.lastPathComponent == "label-topup.html")
    }

    /// The top-up's labels import beside the sample's and leave them as they were.
    @Test func topUpLabelsImportBesideTheSamples() throws {
        let folder = try BakeoffTestSupport.folder()
        defer { try? FileManager.default.removeItem(at: folder.dataDirectory) }
        let sample = BakeoffTestSupport.sample
        let topUp = BakeoffTopUp.draw(from: Self.listings(), excluding: sample)
        let profileIDs = Set(BakeoffTestSupport.profiles.map(\.id))
        let date = Date(timeIntervalSince1970: 1_796_000_000)
        let earlier = sample.products.prefix(3).map {
            LabelExport(
                itemID: $0.listing.itemID, bestFit: "japandi", taste: .neutral, notes: "", labeledAt: date,
                pickedBeforeReveal: true, firstPick: "japandi")
        }
        let file = folder.dataDirectory.appending(path: "export.json")
        try ContractCoding.encoder.encode(earlier).write(to: file)
        _ = try BakeoffLabels.import(from: file, into: folder, sample: sample, profileIDs: profileIDs)
        let before = try BakeoffLabels.load(folder)
        let product = topUp.products[0].listing.itemID
        let later = [
            LabelExport(
                itemID: product, bestFit: "rustic", taste: .wouldConsider, notes: "", labeledAt: date,
                alsoFits: ["industrial"], pickedBeforeReveal: true, firstPick: "none")
        ]
        try ContractCoding.encoder.encode(later).write(to: file)
        #expect(throws: BakeoffLabelsError.unknownProduct(itemID: product)) {
            try BakeoffLabels.import(from: file, into: folder, sample: sample, profileIDs: profileIDs)
        }
        let summary = try BakeoffLabels.import(
            from: file, into: folder, sample: sample, topUp: topUp, profileIDs: profileIDs)
        #expect(summary == .init(added: 1, replaced: 0, unchanged: 0))
        let after = try BakeoffLabels.load(folder)
        #expect(after.count == 4)
        for (id, label) in before { #expect(after[id] == label) }
        #expect(after[product]?.gradedPick == nil)
        #expect(after[product]?.bestFit == "rustic")
        #expect(after[product]?.alsoFits == ["industrial"])
    }

    /// A pass over the top-up judges its products, and the report grades them with the labeling run's.
    @Test func theReportGradesTheTopUpWithTheLabelingSet() async throws {
        let setup = try BakeoffPassTests.Setup()
        defer { setup.remove() }
        let topUp = BakeoffTopUp.draw(from: Self.listings(), excluding: BakeoffTestSupport.sample)
        try setup.folder.write(topUp, to: setup.folder.topUp)
        for product in topUp.products {
            try BakeoffTestSupport.photoData.write(to: setup.folder.photo(of: product.listing))
        }
        let model = BakeoffPassTests.always { _ in .text(BakeoffPassTests.answer) }
        let pass = setup.pass(model, name: "top", set: .topup, promptVersion: 2)
        #expect(try pass.products() == topUp.products.map(\.listing))
        let summary = try await pass.run()
        #expect(summary.calls == 56)
        _ = try await setup.pass(model, name: "lab", set: .labeling, promptVersion: 2, limit: 4).run()
        // A version 1 top-up run never joins a version 2 labeling run.
        _ = try await setup.pass(model, name: "older-top", set: .topup, limit: 2).run()
        let labels = Dictionary(
            uniqueKeysWithValues: topUp.products.prefix(5).map {
                (
                    $0.listing.itemID,
                    OwnerLabel(itemID: $0.listing.itemID, bestFit: "rustic", taste: .neutral, labeledAt: Date())
                )
            })
        try setup.folder.write(labels, to: setup.folder.labels)
        let results = try BakeoffResults.compute(folder: setup.folder, profiles: BakeoffTestSupport.profiles)
        #expect(results.arms[1]?.run == "lab + top")
        #expect(results.arms[1]?.judged == 60)
        #expect(results.arms[1]?.bestFit?.trials == 5)
        #expect(results.topUpLabeled == 5)
        #expect(results.labeledPerProfile == ["rustic": 5])
        let markdown = BakeoffReport.markdown(results)
        #expect(markdown.contains("(run lab + top, prompt version 2)"))
        #expect(markdown.contains("5 of the labeled products are the top-up's"))
        for product in topUp.products { #expect(!markdown.contains(product.listing.itemID)) }
    }
}
