import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Reading sizes from pages on its own (decisions 1130 and 1131): which products of the Size unknown section are read
/// and in what order, and each host's `robots.txt` through a stand-in network. Made-up products and hosts only.
struct SuggestionAutoSizeReadTests {
    static func unsized(_ id: String, page: String? = nil) -> SuggestionCandidate {
        var product = SuggestionMatcherTests.product(id, width: nil, depth: nil)
        if let page { product.pageURL = page }
        return SuggestionTextTests.candidate(product)
    }

    /// Every product of the section is planned, in the order shown, with no limit an opening (decision 1170).
    @Test func everyProductIsReadInTheOrderShown() {
        let shown = (1...40).map { Self.unsized("sofa-\($0)") }
        let plan = SuggestionAutoSizeRead.plan(
            sizeUnknown: shown, readable: Set(shown.map(\.id)), skipping: { _ in false })
        #expect(plan.map(\.id) == shown.map(\.id))
        // What an opening already considered is not planned again.
        let rest = SuggestionAutoSizeRead.plan(
            sizeUnknown: shown, readable: Set(shown.map(\.id)), skipping: { $0 != "sofa-39" && $0 != "sofa-40" })
        #expect(rest.map(\.id) == ["sofa-39", "sofa-40"])
    }

    @Test func sizedFailedInsecureAndUnreadableProductsAreSkipped() {
        var sized = Self.unsized("sized")
        sized.pageSize = PageSizeRecord(
            source: "made-up", itemID: "sized", productID: "sized", width: 20, depth: 9, height: nil,
            pageURL: sized.product.pageURL, readAt: Date())
        let insecure = Self.unsized("insecure", page: "http://shop.example.com/insecure")
        let failed = Self.unsized("failed")
        let hidden = Self.unsized("hidden")
        let fine = Self.unsized("fine")
        let shown = [sized, insecure, failed, hidden, fine]
        let plan = SuggestionAutoSizeRead.plan(
            sizeUnknown: shown, readable: Set(shown.map(\.id)).subtracting(["hidden"]),
            skipping: { $0 == "failed" })
        #expect(plan.map(\.id) == ["fine"])
    }

    /// An expired product, and one whose only source keeps it out of the app, is never read.
    @Test func onlyCurrentShownProductsAreReadable() {
        let now = SuggestionThumbnailsTests.now
        let current = SuggestionThumbnailsTests.product("current", sources: ["example-shown"], photo: nil)
        let expired = SuggestionThumbnailsTests.product(
            "expired", sources: ["example-shown"], photo: nil, expiresAt: now.addingTimeInterval(-60))
        let hidden = SuggestionThumbnailsTests.product("hidden", sources: ["example-hidden"], photo: nil)
        let readable = SuggestionAutoSizeRead.readable(
            [current, expired, hidden], registry: SuggestionThumbnailsTests.registry, now: now)
        #expect(readable == ["current"])
    }

    @Test func robotsTxtIsReadOncePerHostAndDecidesEachPage() async {
        let transport = StandInTransport([
            "https://shop.example.com/robots.txt": .body(Data("User-agent: *\nDisallow: /private/\n".utf8)),
            "https://gone.example.com/robots.txt": .body(Data(), status: 404),
        ])
        let robots = SuggestionRobotsCache()
        let page = URL(string: "https://shop.example.com/products/a?color=sand")!
        #expect(await robots.verdict(for: page, transport: transport) == .allowed)
        #expect(
            await robots.verdict(for: URL(string: "https://shop.example.com/private/b")!, transport: transport)
                == .disallowed)
        // A missing file allows every page, as the crawler reads it (decision 943).
        #expect(await robots.verdict(for: URL(string: "https://gone.example.com/c")!, transport: transport) == .allowed)
        let asked = transport.requests.map(\.url.absoluteString)
        #expect(asked == ["https://shop.example.com/robots.txt", "https://gone.example.com/robots.txt"])
        #expect(transport.requests.allSatisfy { $0.maximumBytes == 500_000 && $0.method == "GET" })
    }

    @Test func aRobotsTxtThatCannotBeReadIsNotKept() async {
        let transport = StandInTransport(sequences: [
            "https://shop.example.com/robots.txt": [
                .failure(.timedOut), .body(Data("down".utf8), status: 503), .body(Data("User-agent: *\n".utf8)),
            ]
        ])
        let robots = SuggestionRobotsCache()
        let page = URL(string: "https://shop.example.com/products/a")!
        guard case .unavailable = await robots.verdict(for: page, transport: transport) else {
            Issue.record("A timeout should leave the host unavailable.")
            return
        }
        guard case .unavailable = await robots.verdict(for: page, transport: transport) else {
            Issue.record("A 503 should leave the host unavailable.")
            return
        }
        #expect(await robots.verdict(for: page, transport: transport) == .allowed)
        #expect(await robots.verdict(for: page, transport: transport) == .allowed)
        #expect(transport.requests.count == 3)
    }

    @Test func theSettingIsOnUntilTurnedOff() throws {
        let suite = "atelier-auto-size-read-setting-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let setting = SuggestionAutoSizeReadSetting(defaults: defaults)
        #expect(setting.isOn)
        setting.set(false)
        #expect(!SuggestionAutoSizeReadSetting(defaults: defaults).isOn)
        setting.set(true)
        #expect(setting.isOn)
    }

    // MARK: Finding sizes (decision 1144)

    @Test func theFindingRowCountsEachProductOnce() {
        #expect(SuggestionAutoSizeRead.remaining(queued: [], reading: []) == 0)
        #expect(SuggestionAutoSizeRead.remaining(queued: ["a", "b", "c"], reading: ["c", "d"]) == 4)
        #expect(SuggestionSheetText.findingSizes(0) == nil)
        #expect(SuggestionSheetText.findingSizes(1) == "Finding sizes for 1 more product…")
        #expect(SuggestionSheetText.findingSizes(7) == "Finding sizes for 7 more products…")
    }

    // MARK: Across the product plan (decision 1232)

    static func planRow(
        _ id: String, content: ProductPlanRow.Content, sizeUnknown: [SuggestionCandidate]
    ) -> ProductPlanRow {
        ProductPlanRow(
            itemIDs: [id], kind: .sofa, itemSize: ItemSize(width: 2.1336, depth: 0.9652, height: 0.8382),
            content: content, sizeUnknown: sizeUnknown)
    }

    static func productPlan(_ rows: [ProductPlanRow]) -> ProductPlan {
        ProductPlan(
            variant: "good", rows: rows, notCovered: [], stalePins: [:], total: ProductPlanTextTests.total())
    }

    /// Gap rows first, then the rest, each in plan order; within a row the matcher's order; each product once, under
    /// the first row that lists it; each eligible as `isEligible` says.
    @Test func aPlansReadOrderPutsGapRowsFirstAndReadsEachProductOnce() {
        let proposal = ProductProposal(
            chosen: SuggestionTextTests.candidate(SuggestionMatcherTests.product("sized")), alternates: [],
            isPinned: false, isExpired: false, credits: [:])
        let insecure = Self.unsized("insecure", page: "http://shop.example.com/insecure")
        let plan = Self.productPlan([
            Self.planRow("sofa-1", content: .proposal(proposal), sizeUnknown: [Self.unsized("a"), Self.unsized("b")]),
            Self.planRow(
                "sofa-2", content: .gap(.sizesUnknown(count: 3)),
                sizeUnknown: [Self.unsized("c"), Self.unsized("b"), insecure]),
            Self.planRow("sofa-3", content: .piece(pieceID: "made-up", piece: nil), sizeUnknown: []),
            Self.planRow(
                "sofa-4", content: .gap(.noneOfKind), sizeUnknown: [Self.unsized("d"), Self.unsized("skipped")]),
            Self.planRow("sofa-5", content: .proposal(proposal), sizeUnknown: [Self.unsized("e"), Self.unsized("a")]),
        ])
        let readable: Set<String> = ["a", "b", "c", "d", "e", "insecure", "skipped"]
        let order = SuggestionAutoSizeRead.plan(across: plan, readable: readable, skipping: { $0 == "skipped" })
        #expect(order.map(\.product.id) == ["c", "b", "d", "a", "e"])
        #expect(order.map(\.rowID) == ["sofa-2", "sofa-2", "sofa-4", "sofa-1", "sofa-5"])
        // A product not readable is left out wherever it is listed.
        let fewer = SuggestionAutoSizeRead.plan(across: plan, readable: ["a", "e"], skipping: { _ in false })
        #expect(fewer.map(\.product.id) == ["a", "e"])
    }

    /// A row's last line counts its products still being found: queued by the run or clicked, each once, and only
    /// those the row lists (decision 1144's words).
    @Test func remainingCountsARowsQueuedAndClickedProducts() {
        let row = Self.planRow(
            "sofa-1", content: .gap(.sizesUnknown(count: 3)),
            sizeUnknown: [Self.unsized("a"), Self.unsized("b"), Self.unsized("c")])
        #expect(SuggestionAutoSizeRead.remaining(in: row, queued: [], reading: []) == 0)
        #expect(SuggestionAutoSizeRead.remaining(in: row, queued: ["a", "x"], reading: ["a", "c", "y"]) == 2)
        #expect(SuggestionAutoSizeRead.remaining(in: row, queued: ["a", "b", "c"], reading: []) == 3)
    }

    /// The setting governs Products' reads too (decision 1232), so its help says so.
    @Test func theSettingsHelpNamesBothViews() {
        #expect(SuggestionAutoSizeRead.settingHelp.contains("Suggest…"))
        #expect(SuggestionAutoSizeRead.settingHelp.contains("Products"))
    }
}
