import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Products sold in several sizes (decisions 1140 to 1144): each entry's size, price and page kept as a variant, the
/// size in a rug's name read by Core, the variant closest to the item suggested, a page's several sizes kept, and the
/// words. Made-up products only.
struct SuggestionSizeVariantTests {
    static let seen = Date(timeIntervalSince1970: 1_797_000_000)
    static let maker = "Example Maker"
    static let part = ProductIdentifier.makerPart(maker: maker, mpn: "EX-RUG-1")!

    /// One size of a made-up rug, its size only in its name.
    static func rugLine(_ itemID: String, _ size: String, price: Decimal) -> FeedRecord {
        FeedRecord(
            source: "example-rugs", itemID: itemID, identifiers: [part],
            name: "Example Rug - \(size) - \(maker)", maker: maker, category: "Home Accessories > Floor Coverings",
            dimensionFields: FeedDimensions(), description: "", price: Money(amount: price, currency: "USD"),
            pageURL: "https://rugs.example.com/products/example-rug?size=\(itemID)", photoURLs: [], evidence: [:])
    }

    static let lines = [
        rugLine("R-5-8", "5' X 8'", price: 300),
        rugLine("R-6-9", "6' X 9'", price: 420),
        rugLine("R-93-13", "9'3\" X 13'", price: 990),
        rugLine("R-710-RD", "7'10\" Round", price: 510),
        rugLine("R-27-76", "2'7\" X 7'6\"", price: 150),
    ]

    static func rugs() -> [SuggestionProduct] {
        SuggestionNormalizer.normalize(lines, source: "example-rugs", into: [], seenAt: seen)
    }

    static func rugItem(width: Double, depth: Double) -> PlacedItem {
        PlacedItem(
            id: "rug-1", kind: .rug, name: "Rug", size: ItemSize(width: width, depth: depth, height: 0.01),
            position: Vec2(x: 2, z: 2), yawDegrees: 0, placedBy: .user)
    }

    private func feet(_ feet: Double, _ inches: Double = 0) -> Double {
        feet * Length.metersPerFoot + inches * Length.metersPerInch
    }

    // MARK: The index

    @Test func floorCoveringsAreRugs() {
        #expect(SuggestionKindTable.reading(category: "Home Accessories > Floor Coverings") == .kind(.rug))
        #expect(SuggestionKindTable.reading(category: "Home > Rugs & Runners") == .kind(.rug))
        #expect(SuggestionKindTable.reading(category: "Home > Runners") == .kind(.rug))
    }

    @Test func mergedEntriesKeepEachSizeAsAVariant() throws {
        let products = Self.rugs()
        #expect(products.count == 1)
        let rug = try #require(products.first)
        #expect(rug.kind == .rug)
        let variants = try #require(rug.variants)
        #expect(variants.map(\.entry.itemID) == ["R-5-8", "R-6-9", "R-93-13", "R-710-RD", "R-27-76"])
        #expect(variants.allSatisfy { $0.size?.readFrom == .name })
        let big = try #require(variants[2].size)
        #expect(abs((big.width ?? 0) - feet(13)) < 1e-6)
        #expect(abs((big.depth ?? 0) - feet(9, 3)) < 1e-6)
        #expect(big.height == nil)
        let round = try #require(variants[3].size)
        #expect(round.isRound == true && round.width == round.depth)
        #expect(variants[1].price?.price.amount == 420)
        #expect(variants[1].pageURL.hasSuffix("size=R-6-9"))
        #expect(SuggestionProduct.distinctSizeCount(rug.sizeVariants) == 5)
    }

    @Test func aSingleRugIsSizedByItsNameAndOtherKindsAreNot() throws {
        let rug = SuggestionNormalizer.normalize(
            [Self.rugLine("R-5-8", "5' X 8'", price: 300)], source: "example-rugs", into: [], seenAt: Self.seen)
        #expect(rug.first?.variants == nil)
        #expect(rug.first?.size?.readFrom == .name)
        var art = Self.rugLine("ART-1", "2' X 3'", price: 80)
        art.category = "Decor > Wall Art"
        let framed = SuggestionNormalizer.normalize([art], source: "example-rugs", into: [], seenAt: Self.seen)
        #expect(framed.first?.size == nil)
    }

    @Test func aProposedRugIsSizedByItsName() throws {
        var line = Self.rugLine("R-6-9", "6' X 9'", price: 420)
        line.category = "Home > Textiles"
        let product = try #require(
            SuggestionNormalizer.normalize([line], source: "example-rugs", into: [], seenAt: Self.seen).first)
        #expect(product.size == nil)
        let proposed = SuggestionNormalizer.proposing(.kind(.rug), for: product)
        #expect(proposed.size?.readFrom == .name)
    }

    @Test func anEntryDroppedFromItsSourceTakesItsVariant() throws {
        let complete = Array(Self.lines.prefix(2))
        let products = SuggestionNormalizer.normalize(
            complete, source: "example-rugs", into: Self.rugs(), seenAt: Self.seen)
        #expect(products.first?.variants?.count == 2)
        let one = SuggestionNormalizer.normalize(
            [Self.lines[0]], source: "example-rugs", into: products, seenAt: Self.seen)
        #expect(one.first?.variants == nil)
        // The price is the size left's, not the dropped size's (decision 1585).
        #expect(one.first?.usdPrice?.amount == 300)
        #expect(one.first?.prices.map(\.price.amount) == [300])
    }

    @Test func thePriceIsTheOneSeenOnTheProductsOwnPage() throws {
        let rug = try #require(Self.rugs().first)
        #expect(rug.pageURL.hasSuffix("size=R-5-8") && rug.usdPrice?.amount == 300)
    }

    // MARK: Sizes that share one page (decision 1976)

    static let sharedPage = "https://rugs.example.com/products/example-rug"

    /// One size of the rug, on the page every size shares; `price` nil for a row that gives none in US dollars.
    static func sharedLine(_ itemID: String, _ size: String, price: Decimal?) -> FeedRecord {
        var line = rugLine(itemID, size, price: price ?? 1)
        line.pageURL = sharedPage
        if price == nil { line.price = nil }
        return line
    }

    static func normalized(
        _ lines: [FeedRecord], into products: [SuggestionProduct] = [], seenAt: Date = seen
    ) -> [SuggestionProduct] {
        SuggestionNormalizer.normalize(lines, source: "example-rugs", into: products, seenAt: seenAt)
    }

    @Test func anUnpricedSizeTakesNoPriceFromAnotherOnItsPage() throws {
        let lines = [
            Self.sharedLine("R-5-8", "5' X 8'", price: 300), Self.sharedLine("R-93-13", "9'3\" X 13'", price: nil),
        ]
        var products = Self.normalized(lines)
        for _ in 0..<2 {
            let rug = try #require(products.first)
            #expect(products.count == 1)
            #expect(rug.variants?.map { $0.price?.price.amount } == [300, nil])
            #expect(rug.prices.count == 1)
            let query = SuggestionQuery(
                item: Self.rugItem(width: 3.9, depth: 2.8), profile: nil, budget: Money(amount: 400, currency: "USD"))
            let list = SuggestionMatcher.candidates(query, products: products, judgments: [:])
            #expect(list.candidates.isEmpty && list.hidden.unpriced == 1)
            products = Self.normalized(lines, into: products)
        }
    }

    @Test func pricesOnASharedPageAreAddedOnlyWhenTheyChange() throws {
        let lines = [
            Self.sharedLine("R-5-8", "5' X 8'", price: 300), Self.sharedLine("R-93-13", "9'3\" X 13'", price: 800),
        ]
        let first = Self.normalized(lines)
        let again = Self.normalized(lines, into: first, seenAt: Self.seen.addingTimeInterval(86_400))
        let rug = try #require(again.first)
        #expect(rug.prices.count == 2)
        #expect(rug.variants?.map { $0.price?.price.amount } == [300, 800])
        #expect(rug.variants?.allSatisfy { $0.price?.seenAt == Self.seen } == true)
        // A price that did change is added once, for its own size.
        var dearer = lines
        dearer[0] = Self.sharedLine("R-5-8", "5' X 8'", price: 350)
        let changed = try #require(Self.normalized(dearer, into: again).first)
        #expect(changed.prices.count == 3)
        #expect(changed.variants?.map { $0.price?.price.amount } == [350, 800])
    }

    /// An index an earlier build wrote gave the unpriced size the other's price; the next pass takes it away and keeps
    /// the price that was seen.
    @Test func aPriceAnEarlierBuildGaveTheWrongSizeIsTakenAway() throws {
        let lines = [
            Self.sharedLine("R-5-8", "5' X 8'", price: 300), Self.sharedLine("R-93-13", "9'3\" X 13'", price: nil),
        ]
        var stored = Self.normalized(lines)
        let other = stored[0].variants?[0].price
        stored[0].variants?[1].price = other
        let rug = try #require(Self.normalized(lines, into: stored).first)
        #expect(rug.variants?.map { $0.price?.price.amount } == [300, nil])
        #expect(rug.prices.map(\.price.amount) == [300])
    }

    /// A size alone on its page keeps the last price seen there though its row gives none, as before.
    @Test func aSizeWithItsOwnPageKeepsItsPrice() throws {
        var lines = Array(Self.lines.prefix(2))
        let stored = Self.normalized(lines)
        lines[1].price = nil
        let rug = try #require(Self.normalized(lines, into: stored).first)
        #expect(rug.variants?.map { $0.price?.price.amount } == [300, 420])
        #expect(rug.prices.count == 2)
    }

    /// With no size to match by, the product is shown as its first entry, with that entry's price.
    @Test func aProductWithNoReadableSizeShowsItsFirstEntrysPrice() throws {
        let rug = try #require(
            Self.normalized([
                Self.sharedLine("R-A", "Small", price: 300), Self.sharedLine("R-B", "Large", price: 800),
            ]).first)
        #expect(rug.sizeVariants.isEmpty && rug.usdPrice?.amount == 300)
        #expect(rug.shownEntry?.itemID == "R-A")
        let unpriced = try #require(
            Self.normalized([
                Self.sharedLine("R-A", "Small", price: nil), Self.sharedLine("R-B", "Large", price: 800),
            ]).first)
        #expect(unpriced.latestPrice == nil)
    }

    /// The size chosen shows its own price and entry, whichever sizes share its page.
    @Test func theChosenSizeOfASharedPageShowsItsOwnPrice() throws {
        let products = Self.normalized([
            Self.sharedLine("R-5-8", "5' X 8'", price: 300), Self.sharedLine("R-93-13", "9'3\" X 13'", price: 800),
        ])
        let candidate = try #require(
            SuggestionMatcher.candidates(
                SuggestionQuery(item: Self.rugItem(width: 3.9, depth: 2.8), profile: nil), products: products,
                judgments: [:]
            ).candidates.first)
        #expect(candidate.product.usdPrice?.amount == 800)
        #expect(candidate.product.shownEntry?.itemID == "R-93-13")
        let encoded = String(decoding: try ContractCoding.encoder.encode(products), as: UTF8.self)
        #expect(!encoded.contains("presentedEntry"))
    }

    /// A size that goes takes its price with it though another size has its page.
    @Test func aDroppedSizeLeavesNoPriceOnThePageItShared() throws {
        let small = Self.sharedLine("R-5-8", "5' X 8'", price: 300)
        let both = Self.normalized([small, Self.sharedLine("R-93-13", "9'3\" X 13'", price: 800)])
        let left = try #require(Self.normalized([small], into: both).first)
        #expect(left.variants == nil && left.prices.map(\.price.amount) == [300])
        let unpriced = Self.sharedLine("R-93-13", "9'3\" X 13'", price: nil)
        let other = try #require(Self.normalized([unpriced], into: Self.normalized([small, unpriced])).first)
        #expect(other.latestPrice == nil)
    }

    // MARK: Entries a list may not show (decision 1586)

    /// One rug listed by two sources: 5' x 8' by `first`, 6' x 9' by `other`, whose entry expires at `otherExpiresAt`.
    static func sharedRug(
        _ other: String, otherExpiresAt: Date?, first firstSource: String = "example-furniture"
    ) -> [SuggestionProduct] {
        var small = lines[0]
        small.source = firstSource
        var big = lines[1]
        big.source = other
        let first = SuggestionNormalizer.normalize([small], source: small.source, into: [], seenAt: seen)
        var both = SuggestionNormalizer.normalize([big], source: other, into: first, seenAt: seen)
        for index in both[0].sources.indices where both[0].sources[index].source == other {
            both[0].sources[index].expiresAt = otherExpiresAt
        }
        return both
    }

    static func hiddenRegistry() throws -> SourceRegistry {
        SourceRegistry.load(
            store: try SourceRegistryTests.store([
                "example-furniture/2026-12-01.catalog.jsonl": SourceRegistryTests.header(source: "example-furniture"),
                "example-hidden/2026-12-01.catalog.jsonl": SourceRegistryTests.header(source: "example-hidden")
                    .replacingOccurrences(of: "\"mayShowInApp\":true", with: "\"mayShowInApp\":false"),
                "example-credit/2026-12-01.catalog.jsonl":
                    SourceRegistryTests.header(source: "example-credit", attribution: "Example Co."),
            ]))
    }

    static func bigRugCandidate(_ products: [SuggestionProduct]) -> SuggestionCandidate? {
        SuggestionMatcher.candidates(
            SuggestionQuery(item: rugItem(width: 2.65, depth: 1.8), profile: nil), products: products, judgments: [:]
        ).candidates.first
    }

    @Test func aSizeOfASourceTheStudioMayNotShowIsNeverSuggested() throws {
        let registry = try Self.hiddenRegistry()
        let products = Self.sharedRug("example-hidden", otherExpiresAt: nil)
        #expect(products.count == 1 && products[0].variants?.count == 2)
        let shown = SuggestionSources.showable(products, registry: registry, now: Self.seen)
        #expect(shown.count == 1 && shown[0].id == products[0].id)
        #expect(shown[0].sources.map(\.source) == ["example-furniture"])
        #expect(shown[0].sizeVariants.allSatisfy { $0.entry.source == "example-furniture" })
        #expect(shown[0].usdPrice?.amount == 300)
        #expect(Self.bigRugCandidate(shown)?.product.pageURL.hasSuffix("size=R-6-9") != true)
    }

    @Test func anExpiredSizeIsNotSuggestedWhileAnotherIsCurrent() throws {
        let registry = try Self.hiddenRegistry()
        let now = Self.seen.addingTimeInterval(86_400)
        let products = Self.sharedRug("example-credit", otherExpiresAt: Self.seen)
        for shown in [
            SuggestionSources.showable(products, registry: registry, now: now),
            SuggestionSources.listed(products, now: now),
        ] {
            #expect(shown.first?.sources.map(\.source) == ["example-furniture"])
            #expect(shown.first?.usdPrice?.amount == 300)
            // The expired size itself is gone, with its price, though a variant's own entry holds no `expiresAt`.
            #expect(shown.first?.variants == nil && shown.first?.sizeVariants.isEmpty == true)
            #expect(shown.first?.prices.map(\.price.amount) == [300])
            #expect(Self.bigRugCandidate(shown)?.product.pageURL.hasSuffix("size=R-6-9") != true)
        }
    }

    /// A hidden first entry gives way to an out-of-date one, which the row then shows.
    @Test func anExpiredEntryIsShownInPlaceOfAHiddenFirstOne() throws {
        let registry = try Self.hiddenRegistry()
        let now = Self.seen.addingTimeInterval(86_400)
        let products = Self.sharedRug("example-credit", otherExpiresAt: Self.seen, first: "example-hidden")
        let shown = try #require(
            SuggestionSources.showable(products, registry: registry, now: now).first)
        #expect(shown.sources.map(\.source) == ["example-credit"])
        #expect(shown.name == Self.lines[1].name && shown.pageURL == Self.lines[1].pageURL)
        #expect(abs((shown.size?.width ?? 0) - feet(9)) < 1e-6)
        #expect(shown.prices.map(\.price.amount) == [420])
        #expect(shown.shownEntry?.source == "example-credit" && shown.variants == nil)
        #expect(SuggestionAttribution.isOutOfDate(shown, now: now, registry: registry))
    }

    /// An index an earlier version purged holds the size of an entry that is gone; no list offers it.
    @Test func aSizeWithNoEntryIsNeverSuggested() throws {
        var products = Self.sharedRug("example-credit", otherExpiresAt: nil)
        products[0].sources.removeLast()
        #expect(products[0].variants?.count == 2)
        let shown = SuggestionSources.showable(products, registry: try Self.hiddenRegistry(), now: Self.seen)
        #expect(shown.count == 1 && shown.first?.variants == nil)
        #expect(shown.first?.prices.map(\.price.amount) == [300])
    }

    @Test func theChosenSizesSourceIsCredited() throws {
        let registry = try Self.hiddenRegistry()
        let candidate = try #require(Self.bigRugCandidate(Self.sharedRug("example-credit", otherExpiresAt: nil)))
        #expect(candidate.sizeChoice?.variant.entry.source == "example-credit")
        #expect(
            SuggestionAttribution.credits(
                for: candidate.product, registry: registry) == ["Example Co."])
    }

    // MARK: A source removed (decision 1590)

    @Test func aRemovedSourceLeavesNothingAnotherSourceHas() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        var products = Self.sharedRug("example-credit", otherExpiresAt: nil)
        products[0].evidence = ["example-furniture.style": "Calm", "example-credit.style": "Bold"]
        try store.write(products: products)
        _ = try store.removeSource("example-furniture")
        let left = try #require(try store.products().first)
        #expect(left.id == products[0].id)
        #expect(left.name == Self.lines[1].name && left.pageURL == Self.lines[1].pageURL)
        #expect(left.usdPrice?.amount == 420 && left.prices.count == 1)
        #expect(abs((left.size?.width ?? 0) - feet(9)) < 1e-6)
        #expect(left.evidence == ["example-credit.style": "Bold"])
        #expect(left.variants == nil)
    }

    @Test func aFileOfVersionOneIsStillRead() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        try store.write(products: Self.rugs())
        var text = try String(contentsOf: store.productsFile, encoding: .utf8)
        #expect(text.contains("\"schemaVersion\" : 2"))
        text = text.replacingOccurrences(of: "\"schemaVersion\" : 2", with: "\"schemaVersion\" : 1")
        try text.write(to: store.productsFile, atomically: true, encoding: .utf8)
        #expect(try store.products().first?.variants?.count == 5)
    }

    // MARK: Matching

    @Test func theSizeClosestToTheItemIsSuggestedWithItsPriceAndPage() throws {
        let list = SuggestionMatcher.candidates(
            SuggestionQuery(item: Self.rugItem(width: 2.65, depth: 1.8), profile: nil), products: Self.rugs(),
            judgments: [:])
        let candidate = try #require(list.candidates.first)
        #expect(candidate.sizeChoice?.variant.entry.itemID == "R-6-9")
        #expect(candidate.sizeChoice?.sizeCount == 5)
        #expect(candidate.product.pageURL.hasSuffix("size=R-6-9"))
        #expect(candidate.product.usdPrice?.amount == 420)
        #expect(SuggestionText.sizeChoice(candidate) == "6′ 0″ × 9′ 0″ · 1 of 5 sizes")
        // The fit check puts that size on the item.
        let piece = SuggestionMatcher.transientPiece(for: candidate, item: Self.rugItem(width: 2.65, depth: 1.8))
        #expect(abs(piece.size.width - feet(9)) < 1e-6)
        #expect(abs(piece.size.depth - feet(6)) < 1e-6)
    }

    @Test func aBigRoomTakesTheBigSize() throws {
        let list = SuggestionMatcher.candidates(
            SuggestionQuery(item: Self.rugItem(width: 3.9, depth: 2.8), profile: nil), products: Self.rugs(),
            judgments: [:])
        let candidate = try #require(list.candidates.first)
        #expect(SuggestionText.sizeChoice(candidate) == "9′ 3″ × 13′ 0″ · 1 of 5 sizes")
        #expect(candidate.product.usdPrice?.amount == 990)
    }

    @Test func theBudgetReadsTheChosenSizesPrice() {
        let query = SuggestionQuery(
            item: Self.rugItem(width: 3.9, depth: 2.8), profile: nil, budget: Money(amount: 500, currency: "USD"))
        let list = SuggestionMatcher.candidates(query, products: Self.rugs(), judgments: [:])
        #expect(list.candidates.isEmpty)
        #expect(list.hidden.overBudget == 1)
    }

    @Test func noSizeNearTheItemIsAnotherSize() {
        let list = SuggestionMatcher.candidates(
            SuggestionQuery(item: Self.rugItem(width: 1.2, depth: 1.2), profile: nil), products: Self.rugs(),
            judgments: [:])
        #expect(list.candidates.isEmpty && list.sizeUnknown.isEmpty)
        #expect(list.hidden.sizeMismatch == 1)
    }

    @Test func entriesOfOneSizeSayNothingOfSizesAndTheCheaperIsShown() throws {
        let lines = [Self.rugLine("A-6-9", "6' X 9'", price: 480), Self.rugLine("B-6-9", "6' x 9'", price: 410)]
        let products = SuggestionNormalizer.normalize(lines, source: "example-rugs", into: [], seenAt: Self.seen)
        let list = SuggestionMatcher.candidates(
            SuggestionQuery(item: Self.rugItem(width: 2.65, depth: 1.8), profile: nil), products: products,
            judgments: [:])
        let candidate = try #require(list.candidates.first)
        #expect(candidate.product.usdPrice?.amount == 410)
        #expect(SuggestionText.sizeChoice(candidate) == nil)
    }

    // MARK: Import

    @Test func theOriginRecordsTheChosenEntryAndSize() throws {
        let list = SuggestionMatcher.candidates(
            SuggestionQuery(item: Self.rugItem(width: 2.65, depth: 1.8), profile: nil), products: Self.rugs(),
            judgments: [:])
        let candidate = try #require(list.candidates.first)
        let origin = try #require(
            SuggestionOrigin.make(from: candidate, registry: SourceRegistry(sources: []), now: Self.seen))
        #expect(origin.source == "example-rugs")
        #expect(origin.itemID == "R-6-9")
        #expect(abs((origin.width ?? 0) - feet(9)) < 1e-6)
        #expect(abs((origin.depth ?? 0) - feet(6)) < 1e-6)
        var form = PieceForm(unit: .centimeters)
        form.set(.depth, to: "180")
        let proposal = try #require(origin.sizeProposal(missingFrom: form))
        #expect(proposal.width?.meters == origin.width)
        #expect(proposal.depth == nil)
        #expect(proposal.height == nil)
    }

    // MARK: Pages

    static func product(_ kind: FurnitureKind) -> SuggestionProduct {
        SuggestionProduct(
            id: "example-rugs-page", sources: [ProductSourceRef(source: "example-rugs", itemID: "PAGE-1")],
            identifiers: [], name: "Example Page Rug", maker: maker, category: nil, kindReading: .kind(kind),
            size: nil, prices: [], pageURL: "https://rugs.example.com/products/page-rug", photoURL: nil)
    }

    static let groupPage = ProductPage(
        finalURL: "https://rugs.example.com/products/page-rug",
        jsonLD: [
            """
            {"@context": "https://schema.org", "@type": "ProductGroup", "name": "Example Page Rug",
             "brand": {"@type": "Brand", "name": "Example Maker"},
             "hasVariant": [
               {"@type": "Product", "name": "Example Page Rug - 5' x 8'",
                "url": "https://rugs.example.com/products/page-rug?size=5x8",
                "offers": {"@type": "Offer", "price": "320.00", "priceCurrency": "USD"}},
               {"@type": "Product", "name": "Example Page Rug - 8' x 10'",
                "url": "https://rugs.example.com/products/page-rug?size=8x10",
                "offers": {"@type": "Offer", "price": "640.00", "priceCurrency": "USD"}},
               {"@type": "Product", "name": "Example Page Rug - 6' Round",
                "url": "https://elsewhere.example.net/page-rug-round",
                "offers": {"@type": "Offer", "price": "380.00", "priceCurrency": "USD"}}
             ]}
            """
        ])

    @Test func aPageKeepsEverySizeItOffers() throws {
        let listing = ListingParser.parse(Self.groupPage)
        #expect(listing.variantSizes?.count == 3)
        let record = try #require(
            SuggestionPageSizeReading.record(from: listing, product: Self.product(.rug), readAt: Self.seen))
        let options = try #require(record.options)
        #expect(options.count == 3)
        #expect(options[0].price?.amount == 320)
        #expect(options[1].pageURL == "https://rugs.example.com/products/page-rug?size=8x10")
        // A variant's page on another host is not taken.
        #expect(options[2].pageURL == nil)
        #expect(options[2].isRound == true)
        // The record is read as the first size offered, none being chosen.
        #expect(abs(record.width - feet(8)) < 1e-6)
        // Another kind takes no plan size from a variant's name.
        #expect(
            SuggestionPageSizeReading.record(from: listing, product: Self.product(.wallArt), readAt: Self.seen) == nil)
    }

    @Test func aPagesSizesAreMatchedLikeAnIndexsVariants() throws {
        let listing = ListingParser.parse(Self.groupPage)
        let record = try #require(
            SuggestionPageSizeReading.record(from: listing, product: Self.product(.rug), readAt: Self.seen))
        let list = SuggestionMatcher.candidates(
            SuggestionQuery(item: Self.rugItem(width: 3.05, depth: 2.4), profile: nil),
            products: [Self.product(.rug)], judgments: [:], pageSizes: SuggestionPageSizes([record]))
        let candidate = try #require(list.candidates.first)
        #expect(candidate.pageSize == record)
        #expect(candidate.product.pageURL == "https://rugs.example.com/products/page-rug?size=8x10")
        #expect(candidate.product.usdPrice?.amount == 640)
        #expect(SuggestionText.sizeChoice(candidate) == "8′ 0″ × 10′ 0″ · 1 of 3 sizes")
        #expect(SuggestionPageSizeReading.isListed(record, kind: .rug, item: Self.rugItem(width: 3.05, depth: 2.4)))
        #expect(
            SuggestionText.pageSizeRead(record, name: "Example Page Rug", itemID: "rug-1", listed: true, heldOut: false)
                == "Read 3 sizes from the page of Example Page Rug; the one closest to rug-1 is listed with its "
                + "suggestions.")
    }

    @Test func aPageSizesFileOfVersionOneIsStillRead() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        try store.write(products: [Self.product(.rug)])
        try FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: true)
        let old = """
            {"schemaVersion": 1, "sizes": [{"source": "example-rugs", "itemID": "PAGE-1", "productID": "example-rugs-page",
             "width": 2.4, "depth": 1.5, "pageURL": "https://rugs.example.com/products/page-rug",
             "readAt": "2026-12-14T10:00:00Z"}]}
            """
        try Data(old.utf8).write(to: store.pageSizesFile)
        let sizes = try store.pageSizes()
        #expect(sizes.count == 1 && sizes.first?.options == nil)
        let record = PageSizeRecord(
            source: "example-rugs", itemID: "PAGE-1", productID: "example-rugs-page", width: 2.4, depth: 1.5,
            height: nil, pageURL: "https://rugs.example.com/products/page-rug", readAt: Self.seen,
            options: [PageSizeOption(width: 2.4, depth: 1.5), PageSizeOption(width: 3, depth: 2.4)])
        try store.recordPageSize(record)
        #expect(try store.pageSizes() == [record])
        #expect(try String(contentsOf: store.pageSizesFile, encoding: .utf8).contains("\"schemaVersion\" : 2"))
    }

    /// The screenshot's made-up rug, sold in six sizes, is suggested for the Japandi layout's rug at 6′ × 9′.
    @Test func theScriptsRugIsSuggestedAtItsClosestSize() throws {
        let store = SuggestionStore(dataDirectory: try temporaryDirectory())
        try SuggestionScript.read(repoRoot.appending(path: "Fixtures/studio/suggestion-script.json"))
            .install(into: store, fixturesRoot: repoRoot.appending(path: "Fixtures"), profiles: [])
        let list = SuggestionMatcher.candidates(
            SuggestionQuery(item: Self.rugItem(width: 2.65, depth: 1.8), profile: nil), products: try store.products(),
            judgments: [:])
        let rug = try #require(list.candidates.first { $0.sizeChoice != nil })
        #expect(SuggestionText.sizeChoice(rug) == "6′ 0″ × 9′ 0″ · 1 of 6 sizes")
        #expect(rug.product.pageURL.hasSuffix("?size=6x9"))
        #expect(SuggestionText.price(rug.product).hasPrefix("$460.00"))
    }

    /// A page that lists its sizes in feet and inches offers each, the round one as round (decision 2025).
    @Test func aPagesListInFeetAndInchesIsEverySize() throws {
        let listing = ListingParser.parse(
            ProductPage(
                finalURL: "https://rugs.example.com/products/page-rug",
                visibleText: "4' x 6'\n5'3\" x 7'7\"\n7'10\" x 10'\n8' Round"))
        let record = try #require(
            SuggestionPageSizeReading.record(from: listing, product: Self.product(.rug), readAt: Self.seen))
        #expect(record.options?.count == 4)
        #expect(record.options?.filter { $0.isRound == true }.count == 1)
    }
}
