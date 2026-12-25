import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// A layout's shopping list as Markdown and CSV (decision 1229).
struct ShoppingListTests {
    static let utc = TimeZone(identifier: "UTC")!
    /// 2026-12-20T00:00:00Z.
    static let now = Date(timeIntervalSince1970: 1_797_724_800)

    static func day(_ text: String) -> Date {
        let formatter = ISO8601DateFormatter()
        return formatter.date(from: text + "T12:00:00Z")!
    }

    static func inches(_ width: Double, _ depth: Double, _ height: Double?) -> (Double, Double, Double?) {
        (width * 0.0254, depth * 0.0254, height.map { $0 * 0.0254 })
    }

    static func usd(_ amount: String) -> Money { Money(amount: Decimal(string: amount)!, currency: "USD") }

    static func product(
        _ id: String, name: String, maker: String, kind: FurnitureKind, inches size: (Double, Double, Double?),
        price: String?, seen: String, source: String = "made-up", affiliateURL: String? = nil
    ) -> SuggestionProduct {
        let (width, depth, height) = inches(size.0, size.1, size.2)
        let pageURL = "https://shop.example.com/\(id)"
        return SuggestionProduct(
            id: id, sources: [ProductSourceRef(source: source, itemID: id)], identifiers: [], name: name,
            maker: maker, category: nil, kindReading: .kind(kind),
            size: ProductSize(width: width, depth: depth, height: height, readFrom: .fields),
            prices: price.map { [PriceSighting(price: usd($0), seenAt: day(seen), pageURL: pageURL)] } ?? [],
            pageURL: pageURL, photoURL: nil, affiliateURL: affiliateURL)
    }

    static func proposalRow(
        _ ids: [String], _ product: SuggestionProduct, expired: Bool = false, credits: [String] = []
    ) -> ProductPlanRow {
        let candidate = SuggestionTextTests.candidate(product)
        let proposal = ProductProposal(
            chosen: candidate, alternates: [], isPinned: expired, isExpired: expired,
            credits: [product.id: credits])
        let kind = product.kind ?? .other
        return ProductPlanRow(
            itemIDs: ids, kind: kind, itemSize: ItemSize(width: 1, depth: 1, height: 1), content: .proposal(proposal))
    }

    static func registry() throws -> SourceRegistry {
        let hidden = SourceRegistryTests.header(source: "example-hidden")
            .replacingOccurrences(of: #""mayShowInApp":true"#, with: #""mayShowInApp":false"#)
        let credited = SourceRegistryTests.header(
            source: "example-furniture", attribution: "Data from Example Furniture")
        return SourceRegistry.load(
            store: try SourceRegistryTests.store([
                "example-hidden/2026-12-01.catalog.jsonl": hidden,
                "example-furniture/2026-12-01.catalog.jsonl": credited,
            ]))
    }

    static let rug = product(
        "rug-a", name: "Made-Up Wool Rug", maker: "Example Weavers", kind: .rug, inches: (96, 120, nil),
        price: "899.99", seen: "2026-12-15", source: "example-furniture",
        affiliateURL: "https://affiliate.example.com/rug-a?ref=made-up")

    /// The fixed plan: a decided sofa, two armchairs sharing a product, a credited rug, an expired side table and a
    /// floor lamp with no proposal.
    static func plan(extraRows: [ProductPlanRow] = []) -> ProductPlan {
        let sofa = Piece(
            id: "harbor-sofa", name: "Harbor Sofa", maker: "Made-Up Works",
            productURL: "https://shop.example.com/harbor", kind: .sofa,
            size: ItemSize(width: 84 * 0.0254, depth: 38 * 0.0254, height: 33 * 0.0254), status: .chosen,
            price: usd("1899"))
        let chair = product(
            "chair-a", name: #"Made-Up "Lounge", Chair"#, maker: "Made-Up Maker", kind: .armchair,
            inches: (32, 34, 30), price: "450", seen: "2026-12-13")
        let table = product(
            "table-a", name: "Made-Up Side Table", maker: "Made-Up Maker", kind: .sideTable, inches: (20, 20, 24),
            price: "120", seen: "2026-12-01")
        let rows =
            [
                ProductPlanRow(
                    itemIDs: ["sofa-1"], kind: .sofa, itemSize: sofa.size,
                    content: .piece(pieceID: sofa.id, piece: sofa)),
                proposalRow(["armchair-1", "reading-chair-1"], chair),
                proposalRow(["rug-1"], rug, credits: ["Data from Example Furniture"]),
                proposalRow(["side-table-1"], table, expired: true),
                ProductPlanRow(
                    itemIDs: ["floor-lamp-1"], kind: .floorLamp,
                    itemSize: ItemSize(width: 0.4, depth: 0.4, height: 1.6),
                    content: .gap(.noneFits(checked: 12))),
            ] + extraRows
        return ProductPlan(
            variant: "good", rows: rows, notCovered: ["tv-1"], stalePins: [:],
            total: ProductPlanBuilder.total(of: rows, budget: usd("5500")))
    }

    static func list(_ plan: ProductPlan = plan()) throws -> ShoppingList {
        ShoppingList.make(plan: plan, roomSlug: "living-rect", variant: "good", registry: try registry(), now: now)
    }

    @Test func theShoppingListsMarkdownForGoodIsExact() throws {
        let expected = """
            # Shopping list: living-rect / good

            Made December 20, 2026. Prices are as seen on the dates given; check each page before buying.

            ## Decided

            | Items | Product | Maker | Size | Count | Price | Seen | Page | Credit |
            | --- | --- | --- | --- | --- | --- | --- | --- | --- |
            | sofa-1 | Harbor Sofa | Made-Up Works | 7′ 0″ × 3′ 2″ × 2′ 9″ | 1 | $1,899 |  | https://shop.example.com/harbor |  |

            ## Proposed

            | Items | Product | Maker | Size | Count | Price | Seen | Page | Credit |
            | --- | --- | --- | --- | --- | --- | --- | --- | --- |
            | armchair-1, reading-chair-1 | Made-Up "Lounge", Chair | Made-Up Maker | 2′ 8″ × 2′ 10″ × 2′ 6″ | 2 | $450 | Dec 13, 2026 | https://shop.example.com/chair-a |  |
            | rug-1 | Made-Up Wool Rug | Example Weavers | 8′ 0″ × 10′ 0″ × ? | 1 | $899.99 | Dec 15, 2026 | https://shop.example.com/rug-a | Data from Example Furniture |
            | side-table-1 | Made-Up Side Table | Made-Up Maker | 1′ 8″ × 1′ 8″ × 2′ 0″ | 1 | $120, as last seen | Dec 1, 2026 | https://shop.example.com/table-a |  |

            ## Still to find

            - floor-lamp-1 (floor lamp): None of the 12 closest products fits this layout.

            **Total: $3,698.99** (proposed $1,799.99, decided $1,899).

            - 1 item has no current price.
            - 1 item has no proposal.
            - 1 proposal has expired and is left out of the total.

            """
        #expect(try Self.list().markdown(timeZone: Self.utc) == expected)
    }

    @Test func theCSVQuotesCommasAndQuotesInNames() throws {
        let csv = try Self.list().csv(timeZone: Self.utc)
        let lines = csv.components(separatedBy: "\r\n")
        #expect(
            lines.first
                == "section,items,kind,product,maker,size,count,unit_price,currency,price_status,price_seen,page,credit"
        )
        #expect(
            lines[2]
                == #"proposed,armchair-1 reading-chair-1,armchair,"Made-Up ""Lounge"", Chair",Made-Up Maker,2′ 8″ × 2′ 10″ × 2′ 6″,2,450.00,USD,current,2026-12-13,https://shop.example.com/chair-a,"#
        )
        #expect(
            lines[1]
                == "decided,sofa-1,sofa,Harbor Sofa,Made-Up Works,7′ 0″ × 3′ 2″ × 2′ 9″,1,1899.00,USD,current,,https://shop.example.com/harbor,"
        )
        #expect(lines[5] == "to find,floor-lamp-1,floorLamp,,,,1,,,none,,,")
        #expect(lines.count == 7)
        #expect(lines.last == "")
    }

    @Test func anExpiredProductIsAsLastSeenAndNotInTheTotal() throws {
        let list = try Self.list()
        let table = try #require(list.lines.first { $0.itemIDs == ["side-table-1"] })
        #expect(table.priceStatus == .asLastSeen)
        #expect(table.unitPrice == Self.usd("120"))
        #expect(table.priceSeen == Self.day("2026-12-01"))
        #expect(list.total.proposed == Self.usd("1799.99"))
        #expect(list.total.expiredProposals == 1)
        #expect(try Self.list().csv(timeZone: Self.utc).contains(",120.00,USD,as last seen,2026-12-01,"))
    }

    @Test func aNonShowableSourceNeverAppears() throws {
        let hidden = Self.product(
            "hidden-lamp", name: "Made-Up Hidden Lamp", maker: "Made-Up Secret Maker", kind: .tableLamp,
            inches: (12, 12, 20), price: "75", seen: "2026-12-10", source: "example-hidden")
        let list = try Self.list(Self.plan(extraRows: [Self.proposalRow(["table-lamp-1"], hidden)]))
        let lamp = try #require(list.lines.first { $0.itemIDs == ["table-lamp-1"] })
        #expect(lamp.section == .toFind)
        #expect(lamp.note == "No product can be shown for this item.")
        #expect(lamp.name == nil && lamp.maker == nil && lamp.page == nil && lamp.unitPrice == nil)
        var expected = Self.plan().total
        expected.itemsWithoutProposal += 1
        #expect(list.total == expected)
        #expect(list.markdown(timeZone: Self.utc).contains("- table-lamp-1"))
        #expect(list.markdown(timeZone: Self.utc).contains("No product can be shown for this item."))
        for text in [list.markdown(timeZone: Self.utc), list.csv(timeZone: Self.utc)] {
            #expect(!text.contains("Hidden Lamp"))
            #expect(!text.contains("Secret Maker"))
            #expect(!text.contains("hidden-lamp"))
            #expect(!text.contains("$75"))
        }
    }

    static func nearestRow(_ product: SuggestionProduct) -> ProductPlanRow {
        ProductPlanRow(
            itemIDs: ["table-lamp-1"], kind: .tableLamp, itemSize: ItemSize(width: 0.3, depth: 0.3, height: 0.5),
            content: .gap(.noneWithinTolerance(nearest: SuggestionTextTests.candidate(product))))
    }

    /// The nearest product of a row still to find is named only under its source's terms, with the credit they ask.
    @Test func theNearestProductFollowsItsSourcesTerms() throws {
        func lamp(source: String) -> SuggestionProduct {
            Self.product(
                "far-lamp", name: "Made-Up Far Lamp", maker: "Made-Up Secret Maker", kind: .tableLamp,
                inches: (30, 30, 50), price: "75", seen: "2026-12-10", source: source)
        }
        let hidden = try Self.list(Self.plan(extraRows: [Self.nearestRow(lamp(source: "example-hidden"))]))
        #expect(
            hidden.lines.first { $0.itemIDs == ["table-lamp-1"] }?.note == "No product can be shown for this item.")
        #expect(!hidden.markdown(timeZone: Self.utc).contains("Far Lamp"))
        #expect(!hidden.csv(timeZone: Self.utc).contains("Far Lamp"))
        #expect(hidden.total.itemsWithoutProposal == Self.plan().total.itemsWithoutProposal + 1)

        let credited = try Self.list(Self.plan(extraRows: [Self.nearestRow(lamp(source: "example-furniture"))]))
        let markdown = credited.markdown(timeZone: Self.utc)
        let line = try #require(markdown.split(separator: "\n").first { $0.hasPrefix("- table-lamp-1") })
        #expect(line.contains("The nearest is Made-Up Far Lamp"))
        #expect(line.hasSuffix(" Data from Example Furniture"))
    }

    /// An owned piece stays on the list, marked, and out of its total (decision 1420).
    @Test func anOwnedPieceIsMarkedOwnedAndNotCounted() throws {
        func owned(price: Money?) -> ProductPlanRow {
            let piece = Piece(
                id: "own-stand", name: "Made-Up Own Stand", kind: .tvStand,
                size: ItemSize(width: 1.6, depth: 0.4, height: 0.5), status: .owned, price: price)
            return ProductPlanRow(
                itemIDs: ["tv-stand-1"], kind: .tvStand, itemSize: piece.size,
                content: .piece(pieceID: piece.id, piece: piece))
        }
        let list = try Self.list(Self.plan(extraRows: [owned(price: Self.usd("300"))]))
        #expect(list.total.amount == Self.plan().total.amount)
        #expect(list.markdown(timeZone: Self.utc).contains("- 1 item you own is left out of the total."))
        #expect(list.markdown(timeZone: Self.utc).contains(" | 1 | Owned, $300 |  |  |  |"))
        #expect(list.csv(timeZone: Self.utc).contains(",1,300.00,USD,owned,,,\r\n"))
        let unpriced = try Self.list(Self.plan(extraRows: [owned(price: nil)]))
        #expect(unpriced.markdown(timeZone: Self.utc).contains(" | 1 | Owned, no price |  |  |  |"))
        #expect(unpriced.csv(timeZone: Self.utc).contains(",1,,,owned,,,\r\n"))
        // A piece only chosen is not marked.
        #expect(list.lines.first { $0.itemIDs == ["sofa-1"] }?.priceStatus == .current)
    }

    /// A spreadsheet reads a field that starts with one of these as a formula; the amounts stay numbers.
    @Test func aTextFieldThatReadsAsAFormulaIsQuoted() throws {
        let names = ["=HYPERLINK(1)", "+1 Chair", "-Chair", "@Chair"]
        let list = ShoppingList(
            roomSlug: "living-rect", variant: "good", madeAt: Self.now,
            lines: names.map { name in
                ShoppingList.Line(
                    section: .proposed, itemIDs: ["sofa-1"], kind: .sofa, name: name, maker: "=Maker", count: 1,
                    unitPrice: Self.usd("-5"), priceStatus: .current, page: "=page", credit: "@credit")
            }, total: Self.plan().total)
        let records = list.csv(timeZone: Self.utc).components(separatedBy: "\r\n").dropFirst().prefix(4)
        #expect(
            Array(records)
                == names.map { "proposed,sofa-1,sofa,'\($0),'=Maker,,1,-5.00,USD,current,,'=page,'@credit" })
    }

    @Test func theCreditIsPrintedWhereTheTermsAskForIt() throws {
        let list = try Self.list()
        #expect(list.lines.first { $0.itemIDs == ["rug-1"] }?.credit == "Data from Example Furniture")
        #expect(list.lines.filter { $0.credit != nil }.count == 1)
        #expect(
            list.csv(timeZone: Self.utc).contains(",https://shop.example.com/rug-a,Data from Example Furniture\r\n"))
        #expect(list.markdown(timeZone: Self.utc).contains("| Data from Example Furniture |"))
    }

    /// A row with one source's name and another's size owes both credits, as a proposal and as the nearest product.
    @Test func bothSourcesOfARowAreCredited() throws {
        let registry = SourceRegistry.load(
            store: try SourceRegistryTests.store([
                "example-furniture/2026-12-01.catalog.jsonl":
                    SourceRegistryTests.header(source: "example-furniture", attribution: "Data from Example Furniture"),
                "example-credit/2026-12-01.catalog.jsonl":
                    SourceRegistryTests.header(source: "example-credit", attribution: "Example Co."),
            ]))
        let rug = try #require(SuggestionSizeVariantTests.sharedRug("example-credit", otherExpiresAt: nil).first)
        let shown = rug.presenting(try #require(rug.variants?.last))
        let plan = Self.plan(extraRows: [Self.proposalRow(["rug-2"], shown), Self.nearestRow(shown)])
        let list = ShoppingList.make(
            plan: plan, roomSlug: "living-rect", variant: "good", registry: registry, now: Self.now)
        let both = "Example Co. · Data from Example Furniture"
        #expect(list.lines.first { $0.itemIDs == ["rug-2"] }?.credit == both)
        #expect(list.lines.first { $0.itemIDs == ["table-lamp-1"] }?.note?.hasSuffix(" \(both)") == true)
    }

    @Test func noAffiliateLinkIsWritten() throws {
        let list = try Self.list()
        #expect(list.lines.first { $0.itemIDs == ["rug-1"] }?.page == "https://shop.example.com/rug-a")
        for text in [list.markdown(timeZone: Self.utc), list.csv(timeZone: Self.utc)] {
            #expect(text.contains("https://shop.example.com/rug-a"))
            #expect(!text.contains("affiliate.example.com"))
            #expect(!text.contains("ref=made-up"))
        }
    }

    @Test func filesGoUnderExportsShopping() {
        let data = URL(fileURLWithPath: "/tmp/made-up-data", isDirectory: true)
        let urls = ShoppingList.fileURLs(dataDirectory: data, roomSlug: "living-rect", variant: "good")
        #expect(urls.markdown.path == "/tmp/made-up-data/exports/shopping/living-rect-good.md")
        #expect(urls.csv.path == "/tmp/made-up-data/exports/shopping/living-rect-good.csv")
    }

    @Test func writeMakesTheFolder() throws {
        let data = try temporaryDirectory()
        let list = try Self.list()
        let urls = ShoppingList.fileURLs(dataDirectory: data, roomSlug: "living-rect", variant: "good")
        try list.write(markdown: urls.markdown, csv: urls.csv, timeZone: Self.utc)
        #expect(try String(contentsOf: urls.markdown, encoding: .utf8) == list.markdown(timeZone: Self.utc))
        #expect(try String(contentsOf: urls.csv, encoding: .utf8) == list.csv(timeZone: Self.utc))
        // A second write replaces both files.
        try list.write(markdown: urls.markdown, csv: urls.csv, timeZone: Self.utc)
        let left = try FileManager.default.contentsOfDirectory(atPath: urls.markdown.deletingLastPathComponent().path)
        #expect(left.sorted() == ["living-rect-good.csv", "living-rect-good.md"])
    }
}
