import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Normalizing feed records into the index's products (decision 868).
struct SuggestionNormalizerTests {
    static let seen = Date(timeIntervalSince1970: 1_797_000_000)

    static func record(
        _ itemID: String, source: String = "made-up", category: String? = "Furniture > Living Room > Sofas",
        fields: FeedDimensions = FeedDimensions(width: "86 in", depth: "38 in", height: "31 in"),
        description: String = "", price: Money? = Money(amount: 1899, currency: "USD"),
        identifiers: [ProductIdentifier] = []
    ) -> FeedRecord {
        FeedRecord(
            source: source, itemID: itemID, identifiers: identifiers, name: "Made-Up \(itemID)",
            maker: "Made-Up Maker", category: category, dimensionFields: fields, description: description,
            price: price, pageURL: "https://shop.example.com/\(itemID)",
            photoURLs: ["https://img.example.com/\(itemID).jpg"], evidence: ["style": "Japandi"])
    }

    @Test func idIsStable() {
        let id = SuggestionNormalizer.productID(source: "made-up", itemID: "MU-0001")
        #expect(id == SuggestionNormalizer.productID(source: "made-up", itemID: "MU-0001"))
        #expect(id.hasPrefix("made-up-"))
        #expect(id.count == "made-up-".count + 10)
    }

    @Test func sizeFromFieldsBeforeText() throws {
        let products = SuggestionNormalizer.normalize(
            [Self.record("A", description: "W 50 in, D 20 in")], source: "made-up", into: [], seenAt: Self.seen)
        let size = try #require(products.first?.size)
        #expect(size.readFrom == .fields)
        #expect(abs((size.width ?? 0) - 2.1844) < 0.0005)
        #expect(products.first?.kind == .sofa)
    }

    @Test func sizeFromTextWhenNoFields() throws {
        let products = SuggestionNormalizer.normalize(
            [Self.record("A", fields: FeedDimensions(), description: "88\"W x 39\"D x 34\"H")], source: "made-up",
            into: [], seenAt: Self.seen)
        let size = try #require(products.first?.size)
        #expect(size.readFrom == .text)
        #expect(size.isMatchable(as: .sofa))
    }

    @Test func anAccessorysNameWinsOverAKindProposedEarlier() throws {
        var record = Self.record("A", category: "Decor > Accents")
        var first = SuggestionNormalizer.normalize([record], source: "made-up", into: [], seenAt: Self.seen)
        #expect(first[0].kindReading == .unmapped)
        first[0] = SuggestionNormalizer.proposing(.kind(.plant), for: first[0])
        #expect(
            SuggestionNormalizer.normalize([record], source: "made-up", into: first, seenAt: Self.seen)[0].kind
                == .plant)
        record.name = "Made-Up Throw Pillow, Gray"
        let again = try #require(
            SuggestionNormalizer.normalize([record], source: "made-up", into: first, seenAt: Self.seen).first)
        #expect(again.kindReading == .notFurniture && !again.kindProposed && again.kindProposedBy == nil)
    }

    @Test func noSizeWhenNeitherReads() {
        let products = SuggestionNormalizer.normalize(
            [Self.record("A", fields: FeedDimensions(), description: "84 x 38 x 30 in")], source: "made-up",
            into: [], seenAt: Self.seen)
        #expect(products.first?.size == nil)
    }

    @Test func outlandishSizeIsHeldOut() throws {
        let products = SuggestionNormalizer.normalize(
            [Self.record("A", fields: FeedDimensions(width: "150 in", depth: "40 in"))], source: "made-up", into: [],
            seenAt: Self.seen)
        let size = try #require(products.first?.size)
        #expect(size.heldOut)
        #expect(!size.isMatchable(as: .sofa))
    }

    /// A plant's height alone is a size (decision 2146); a sofa's is none.
    @Test func aPlantKeepsItsHeightAlone() throws {
        let tall = FeedDimensions(height: "60 in")
        let plant = SuggestionNormalizer.size(
            of: Self.record("P", category: "Plants", fields: tall), kind: .plant)
        #expect(abs((plant?.height ?? 0) - 1.524) < 0.0005)
        #expect(plant?.isMatchable(as: .plant) == true)
        let written = SuggestionNormalizer.size(
            of: Self.record("P", category: "Plants", fields: FeedDimensions(), description: "60\"H"), kind: .plant)
        #expect(written?.readFrom == .text && written?.isMatchable(as: .plant) == true)
        #expect(SuggestionNormalizer.size(of: Self.record("S", fields: tall), kind: .sofa) == nil)
    }

    /// A pile height kept while the kind was unknown does not hide the size in a rug's name (decision 2146).
    @Test func aHeightAloneGivesWayToARugsName() throws {
        var record = Self.record("R", category: "Made-Up Things", fields: FeedDimensions(height: "0.4 in"))
        record.name = "Made-Up Rug 8' x 10'"
        let product = try #require(
            SuggestionNormalizer.normalize([record], source: "made-up", into: [], seenAt: Self.seen).first)
        #expect(product.kind == nil && product.size?.width == nil && product.size?.height != nil)
        let rug = SuggestionNormalizer.proposing(.kind(.rug), for: product)
        #expect(rug.size?.readFrom == .name && rug.size?.isMatchable(as: .rug) == true)
        #expect(SuggestionNormalizer.proposing(.kind(.plant), for: product).size?.width == nil)
        #expect(SuggestionNormalizer.proposing(.kind(.sofa), for: product).size == nil)
    }

    /// A lamp sized by its width and height takes the fuller size its page gave (decision 2146).
    @Test func aFullerPageSizeWinsOverAPartialOne() throws {
        let lamp = SuggestionMatcherTests.product("lamp", kind: .tableLamp, width: 0.35, depth: nil, height: 0.6)
        #expect(SuggestionPageSizes.none.applied(to: lamp).product.size?.width == 0.35)
        let sizes = SuggestionPageSizes([
            PageSizeRecord(
                source: "made-up", itemID: "lamp", productID: "lamp", width: 0.36, depth: 0.3, height: 0.6,
                pageURL: lamp.pageURL, readAt: Self.seen)
        ])
        let read = sizes.applied(to: lamp)
        #expect(read.product.size?.depth == 0.3 && read.record != nil)
        let flat = PageSizeRecord(
            source: "made-up", itemID: "lamp", productID: "lamp", width: 0.3048, depth: 0.3048, height: nil,
            pageURL: lamp.pageURL, readAt: Self.seen)
        #expect(!SuggestionPageSizeReading.size(of: flat, kind: .tableLamp).isMatchable(as: .tableLamp))
        #expect(
            SuggestionText.pageSizeRead(
                flat, name: "Made-Up Lamp", itemID: "table-lamp-1", listed: false, heldOut: false, isPartial: true)
                == "Read 1\u{2032} 0\u{2033} × 1\u{2032} 0\u{2033} × ? from the page of Made-Up Lamp; its height is not "
                + "given, so its size stays unknown.")
    }

    @Test func twoSourcesShareAGTINAndMerge() throws {
        let gtin = try #require(ProductIdentifier.gtin("2000000000015"))
        let first = SuggestionNormalizer.normalize(
            [Self.record("A", identifiers: [gtin])], source: "made-up", into: [], seenAt: Self.seen)
        let merged = SuggestionNormalizer.normalize(
            [Self.record("Z9", source: "other", identifiers: [gtin])], source: "other", into: first,
            seenAt: Self.seen)
        #expect(merged.count == 1)
        #expect(merged[0].id == first[0].id)
        #expect(merged[0].aliases == [SuggestionNormalizer.productID(source: "other", itemID: "Z9")])
        #expect(merged[0].sources.map(\.source) == ["made-up", "other"])
    }

    /// A record joins the first product that shares a strong identifier without conflicting in another, one made
    /// earlier in the same pass included, and a product found by its entry keeps it whatever its identifiers say
    /// (decision 1763).
    @Test func aRecordJoinsTheFirstProductThatDoesNotConflict() throws {
        let shared = ProductIdentifier.retailerID(retailer: "made-up", id: "1")
        let one = try #require(ProductIdentifier.gtin("2000000000015"))
        let two = try #require(ProductIdentifier.gtin("2000000000022"))
        let records = [
            Self.record("A", identifiers: [shared, one]), Self.record("B", identifiers: [shared, two]),
            // Conflicts with A's GTIN, so it is B's.
            Self.record("C", identifiers: [two, shared]),
            // Names no GTIN, so nothing conflicts and A is first.
            Self.record("D", identifiers: [shared]),
        ]
        let first = SuggestionNormalizer.normalize(records, source: "made-up", into: [], seenAt: Self.seen)
        #expect(first.map { $0.sources.map(\.itemID) } == [["A", "D"], ["B", "C"]])
        // Known entries stay where they are, D with an identifier of B's too.
        let again = SuggestionNormalizer.normalize(
            [Self.record("D", identifiers: [shared, two])] + records.dropLast(), source: "made-up", into: first,
            seenAt: Self.seen)
        #expect(again.map { $0.sources.map(\.itemID) } == [["A", "D"], ["B", "C"]])
    }

    @Test func aURLAloneDoesNotMerge() throws {
        let page = try #require(ProductIdentifier.canonicalURL("https://shop.example.com/a"))
        let first = SuggestionNormalizer.normalize(
            [Self.record("A", identifiers: [page])], source: "made-up", into: [], seenAt: Self.seen)
        let second = SuggestionNormalizer.normalize(
            [Self.record("B", source: "other", identifiers: [page])], source: "other", into: first,
            seenAt: Self.seen)
        #expect(second.count == 2)
    }

    @Test func droppedWhenTheFeedNoLongerListsIt() {
        let first = SuggestionNormalizer.normalize(
            [Self.record("A"), Self.record("B")], source: "made-up", into: [], seenAt: Self.seen)
        let second = SuggestionNormalizer.normalize(
            [Self.record("B")], source: "made-up", into: first, seenAt: Self.seen)
        #expect(second.map(\.id) == [SuggestionNormalizer.productID(source: "made-up", itemID: "B")])
    }

    @Test func priceSightingAddedOnlyWhenChanged() {
        let first = SuggestionNormalizer.normalize([Self.record("A")], source: "made-up", into: [], seenAt: Self.seen)
        let same = SuggestionNormalizer.normalize(
            [Self.record("A")], source: "made-up", into: first, seenAt: Self.seen.addingTimeInterval(86_400))
        #expect(same[0].prices.count == 1)
        let changed = SuggestionNormalizer.normalize(
            [Self.record("A", price: Money(amount: 1699, currency: "USD"))], source: "made-up", into: same,
            seenAt: Self.seen.addingTimeInterval(172_800))
        #expect(changed[0].prices.map(\.price.amount) == [1899, 1699])
        #expect(changed[0].usdPrice == Money(amount: 1699, currency: "USD"))
    }

    @Test func aProposedKindSurvivesTheNextPass() {
        let first = SuggestionNormalizer.normalize(
            [Self.record("A", category: "Furniture > Statement Seating")], source: "made-up", into: [],
            seenAt: Self.seen)
        #expect(first[0].kindReading == .unmapped)
        let proposed = [SuggestionNormalizer.proposing(.kind(.sofa), for: first[0])]
        let second = SuggestionNormalizer.normalize(
            [Self.record("A", category: "Furniture > Statement Seating")], source: "made-up", into: proposed,
            seenAt: Self.seen)
        #expect(second[0].kindReading == .kind(.sofa))
        #expect(second[0].kindProposed)
    }
}
