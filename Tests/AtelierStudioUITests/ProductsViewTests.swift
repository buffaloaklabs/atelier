#if os(macOS)
    import AtelierCore
    import Foundation
    import SwiftUI
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// The Products view (decision 1233) drawn over plans built here, on `example.com` addresses, with no index read,
    /// no page loaded and no model called.
    @MainActor
    struct ProductsViewTests {
        private let model: StudioModel

        init() throws {
            model = StudioModel(house: try smallFixtureHouse(), playbook: nil)
        }

        // MARK: Made-up plans

        private static let now = Date(timeIntervalSince1970: 1_797_800_000)
        private static let sofaSize = ItemSize(width: 2.1, depth: 0.9, height: 0.8)

        private static func candidate(
            _ id: String, width: Double? = 2.15, price: Decimal? = 1_899, expires: Date? = nil,
            verdict: PieceFitCell.Verdict? = .fits(plainScore: 0.81)
        ) throws -> SuggestionCandidate {
            var source = ProductSourceRef(source: "made-up", itemID: id)
            source.expiresAt = expires
            let product = SuggestionProduct(
                id: id, sources: [source], identifiers: [], name: "Made-Up \(id)", maker: "Made-Up Maker",
                category: nil, kindReading: .kind(.sofa),
                size: width.map {
                    ProductSize(width: $0, depth: 0.95, height: 0.82, readFrom: .fields, heldOut: false)
                },
                prices: price.map {
                    [
                        PriceSighting(
                            price: Money(amount: $0, currency: "USD"), seenAt: now,
                            pageURL: "https://shop.example.com/\(id)")
                    ]
                } ?? [],
                pageURL: "https://shop.example.com/\(id)", photoURL: nil)
            var candidate = SuggestionCandidate(
                product: product, judgment: nil, sizeCloseness: 1, swapped: false, style: .noProfile,
                tasteMatches: [], score: 1, heightPosition: nil)
            if let verdict {
                let layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
                candidate.fit = PieceFitCell(
                    variant: "good", pieceID: id, itemID: "sofa-1", verdict: verdict, layout: layout,
                    report: try report())
            }
            return candidate
        }

        private static func report() throws -> RuleReport {
            RuleCatalog.standard.evaluate(
                prepared: try PreparedRoom(fixtureCatalog.room("living-rect")),
                layout: try fixtureCatalog.layout(room: "living-rect", variant: "good"))
        }

        private static func row(
            items ids: [String] = ["sofa-1"], _ content: ProductPlanRow.Content,
            sizeUnknown: [SuggestionCandidate] = [], resize: ProductResizeCheck? = nil
        ) -> ProductPlanRow {
            ProductPlanRow(
                itemIDs: ids, kind: .sofa, itemSize: sofaSize, content: content, sizeUnknown: sizeUnknown,
                resize: resize)
        }

        private static func proposal(
            _ chosen: SuggestionCandidate, alternates: [SuggestionCandidate] = [], pinned: Bool = false,
            outOfDate: Bool = false
        ) -> ProductPlanRow.Content {
            .proposal(
                ProductProposal(
                    chosen: chosen, alternates: alternates, isPinned: pinned, isOutOfDate: outOfDate, credits: [:]))
        }

        private static func plan(_ rows: [ProductPlanRow], budget: Decimal? = nil) -> ProductPlan {
            ProductPlan(
                variant: "good", rows: rows, notCovered: [], stalePins: [:],
                total: ProductPlanBuilder.total(
                    of: rows, budget: budget.map { Money(amount: $0, currency: "USD") }))
        }

        private static func state(_ plan: ProductPlan?) -> StudioModel.ProductsState {
            var state = StudioModel.ProductsState(roomSlug: "living-rect", variant: "good", plan: plan)
            state.isBuilding = false
            state.awaitsPlan = false
            state.now = now
            return state
        }

        // MARK: Drawing

        private struct Drawn {
            var width: Int
            var height: Int
            var colors: Int
        }

        /// `view` drawn 440 points wide in `scheme`, at the height its content takes.
        private func draw(_ view: some View, _ scheme: ColorScheme = .light) throws -> Drawn {
            let colors = StudioColors.resolve(
                colorScheme: scheme, appearance: StudioAppearance(increasedContrast: false, reduceTransparency: false))
            let renderer = ImageRenderer(
                content: view.environment(\.colorScheme, scheme).environment(\.studioColors, colors).frame(width: 440))
            renderer.scale = 1
            let image = try #require(renderer.cgImage)
            var bytes = [UInt8](repeating: 0, count: image.width * image.height * 4)
            let space = try #require(CGColorSpace(name: CGColorSpace.sRGB))
            bytes.withUnsafeMutableBytes { buffer in
                CGContext(
                    data: buffer.baseAddress, width: image.width, height: image.height, bitsPerComponent: 8,
                    bytesPerRow: image.width * 4, space: space, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                    .draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
            }
            var distinct = Set<Int>()
            for offset in stride(from: 0, to: bytes.count, by: 4) {
                distinct.insert(Int(bytes[offset]) << 16 | Int(bytes[offset + 1]) << 8 | Int(bytes[offset + 2]))
            }
            return Drawn(width: image.width, height: image.height, colors: distinct.count)
        }

        private func draw(
            _ row: ProductPlanRow, _ scheme: ColorScheme = .light,
            change: (inout StudioModel.ProductsState) -> Void = { _ in }
        ) throws -> Drawn {
            var state = Self.state(Self.plan([row]))
            change(&state)
            return try draw(ProductRow(model: model, state: state, row: row), scheme)
        }

        // MARK: Rows

        @Test func everyRowKindRenders() throws {
            let sofa = try Self.candidate("sofa-a")
            let wide = try Self.candidate("sofa-wide", width: 2.9, verdict: nil)
            let past = try Self.candidate("sofa-past", expires: Self.now.addingTimeInterval(-86_400))
            let unsized = try Self.candidate("sofa-unsized", width: nil, verdict: nil)
            let report = try Self.report()
            let delta = ReportDelta(before: report, after: report)
            let size = ItemSize(width: 2.9, depth: 0.95, height: 0.82)
            var hidden = SuggestionHiddenCounts()
            hidden.offStyle = 2
            let piece = try #require(model.pieces.first)
            let rows: [(String, ProductPlanRow)] = [
                ("proposal", Self.row(items: ["sofa-1", "sofa-2"], Self.proposal(sofa, alternates: [wide]))),
                ("out of date pin", Self.row(Self.proposal(past, pinned: true, outOfDate: true))),
                ("piece", Self.row(.piece(pieceID: piece.id, piece: piece))),
                ("missing piece", Self.row(.piece(pieceID: "gone", piece: nil))),
                ("none of kind", Self.row(.gap(.noneOfKind))),
                ("locked", Self.row(.gap(.itemLocked))),
                ("none fits", Self.row(.gap(.noneFits(checked: 12)))),
                (
                    "resize offered",
                    Self.row(
                        .gap(.noneWithinTolerance(nearest: wide)),
                        resize: .offered(
                            operations: [.resize(itemID: "sofa-1", size: size)], size: size, delta: delta))
                ),
                (
                    "resize refused",
                    Self.row(
                        .gap(.noneWithinTolerance(nearest: wide)),
                        resize: .refused("Fits after moving side-table-1 · 0.84"))
                ),
                ("sizes unknown", Self.row(.gap(.sizesUnknown(count: 1)), sizeUnknown: [unsized])),
                ("filtered out", Self.row(.gap(.filteredOut(hidden)))),
            ]
            for scheme in [ColorScheme.light, .dark] {
                for (name, row) in rows {
                    let drawn = try draw(row, scheme)
                    // Under its heading, each row says something: a line of text at least.
                    let heading = try draw(
                        Card(padding: 12) { ProductRowHeading(model: model, row: row, isSelected: false) }, scheme)
                    #expect(drawn.height >= heading.height + 20, "\(name), \(scheme): nothing under the heading")
                    #expect(drawn.colors > 20, "\(name), \(scheme): blank")
                    #expect(drawn.width == 440, "\(name), \(scheme): \(drawn.width) wide")
                }
            }
        }

        @Test func everyProposalRowShowsItsCredit() throws {
            let chosen = try Self.candidate("sofa-a")
            let alternate = try Self.candidate("sofa-b")
            let wide = try Self.candidate("sofa-wide", width: 2.9, verdict: nil)
            let credit = ["Products from Example Lamps"]
            let row = Self.row(Self.proposal(chosen, alternates: [alternate]))
            let plain = try draw(row)
            #expect(try draw(row) { $0.credits["sofa-a"] = credit }.height > plain.height)
            // An alternate closed is one line; opened, it carries its own credit.
            #expect(try draw(row) { $0.credits["sofa-b"] = credit }.height == plain.height)
            let open = StudioModel.ProductsState.alternateKey(row: "sofa-1", product: "sofa-b")
            let opened = try draw(row) { $0.expanded = [open] }
            #expect(opened.height > plain.height)
            #expect(
                try draw(row) {
                    $0.expanded = [open]
                    $0.credits["sofa-b"] = credit
                }.height > opened.height)
            // So does the nearest product a gap names.
            let gap = Self.row(.gap(.noneWithinTolerance(nearest: wide)), resize: .refused("Does not fit"))
            #expect(try draw(gap) { $0.credits["sofa-wide"] = credit }.height > draw(gap).height)
            // The footer has every credit once, whatever is open.
            let bare = try draw(ProductsFooter(model: model, state: Self.state(nil)))
            var state = Self.state(nil)
            state.footer = "Products from Example Lamps. Prices as last seen; check the page."
            #expect(try draw(ProductsFooter(model: model, state: state)).height > bare.height)
        }

        // MARK: The header

        @Test func theHeaderShowsTheTotalAndItsNotes() throws {
            let sofa = try Self.candidate("sofa-a")
            let whole = Self.plan([Self.row(Self.proposal(sofa))])
            #expect(ProductPlanText.totalNotes(whole.total).isEmpty)
            #expect(ProductPlanText.coverage(whole) == "1 of 1 item")
            func header(_ plan: ProductPlan?) throws -> Drawn {
                try draw(ProductsHeader(model: model, state: Self.state(plan)))
            }
            let empty = try header(nil)
            let total = try header(whole)
            #expect(total.height > empty.height)
            let gapped = Self.plan([
                Self.row(Self.proposal(sofa)), Self.row(items: ["rug-1"], .gap(.noneOfKind)),
            ])
            #expect(ProductPlanText.totalNotes(gapped.total) == ["1 item has no proposal."])
            #expect(try header(gapped).height > total.height)
            // The budget's line, over or under.
            #expect(try header(Self.plan(whole.rows, budget: 1_000)).height > total.height)
        }

        // MARK: Import All

        /// The small fixture house in Products over a made-up index, with listing services whose page never loads.
        private func openProducts() async throws -> StudioModel {
            let store = SuggestionStore(dataDirectory: try temporaryDirectory())
            try SuggestionScript.read(repoRoot.appending(path: "Fixtures/studio/suggestion-script.json"))
                .install(into: store, fixturesRoot: repoRoot.appending(path: "Fixtures"), profiles: [])
            model.suggestionStore = store
            model.pieceFitChecker = { piece, layout, variant, room, _, preferred in
                PieceFitCell(
                    variant: variant, pieceID: piece.id, itemID: preferred, verdict: .fits(plainScore: 0.9),
                    layout: layout,
                    report: RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: .hardOnly))
            }
            var services = try ScriptedListingServices(
                script: ListingScript(page: "listings/pages/jsonld-product-3dmodel.page.json"),
                fixtures: try FixtureCatalog(),
                assets: try ListingScriptAssets.write(into: try temporaryDirectory().appending(path: "assets")),
                catalogURL: try temporaryDirectory().appending(path: "catalog")
            ).services
            services.pageLoader = StudioProductsTests.CountingPageLoader()
            model.listingServices = services
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.selectVariant("good")
            model.enterProducts()
            await model.waitForProductPlan()
            return model
        }

        /// What a thumb in the headset hides leaves Products once it is written (decision 2121).
        @Test func productsFollowWhatAThumbHides() async throws {
            let model = try await openProducts()
            model.taste = StandInTasteLog()
            func shown() -> [String] {
                (model.products?.plan?.rows ?? []).compactMap {
                    if case .proposal(let proposal) = $0.content { proposal.chosen.product.id } else { nil }
                }
            }
            let first = try #require(shown().first)
            let store = try #require(model.suggestionStore)
            let layout = try #require(model.session?.layout)
            let profileID = model.productsProfile(for: layout)?.id
            model.changeThumb { _ in try store.dismiss(productID: first, profileID: profileID) }
            await model.waitForTasteWrites()
            await model.waitForProductPlan()
            #expect(!shown().contains(first) && !shown().isEmpty)
        }

        @Test func importAllAsksBeforeStarting() async throws {
            let model = try await openProducts()
            let count = model.importAllCount
            #expect(count > 1)
            model.askToImportAll()
            let asked = try #require(model.products?.importAllAsked)
            #expect(asked.count == count)
            #expect(model.listingRows.isEmpty)
            // The Edit menu does nothing behind the question.
            #expect(model.isPresentingSheet)
            model.cancelImportAll()
            #expect(model.products?.importAllAsked == nil && model.listingRows.isEmpty)
            // The question's title still counts them as it goes away.
            #expect(model.products?.importAllAskedCount == count)
            model.askToImportAll()
            // The dialog clears its state as it goes down, then hands over what it asked about.
            model.cancelImportAll()
            model.confirmImportAll(asked)
            #expect(model.listingRows.count == count)
            #expect(model.importAllCount == 0)
            model.askToImportAll()
            #expect(model.products?.importAllAsked == nil)
            await model.waitForListing()
        }

        /// An out-of-date product, pinned, with its source's credit, under the layout's profile.
        @Test func thePlansCreditsExpiryAndProfileReachTheRows() async throws {
            let playbook = try Playbook.load(from: repoRoot.appending(path: "Playbook"))
            let house = try smallFixtureHouse()
            let model = StudioModel(house: house, playbook: playbook)
            let store = SuggestionStore(dataDirectory: try temporaryDirectory())
            try SuggestionScript.read(repoRoot.appending(path: "Fixtures/studio/suggestion-script.json"))
                .install(into: store, fixturesRoot: repoRoot.appending(path: "Fixtures"), profiles: [])
            try await StudioSuggestionsTests.installLamps(in: store, daysAgo: 35)
            model.suggestionStore = store
            model.pieceFitChecker = StudioProductsTests.fits
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.selectVariant("good")
            await model.apply(.setProfile(profileID: "japandi"))
            await model.waitForQueuedCommits()
            let expired = try #require(
                try store.products().first { product in
                    product.kind == .sofa && product.sources.contains { $0.source == "example-lamps" }
                })
            try store.setPin(
                expired.id,
                for: SuggestionItemKey(
                    house: house.url.lastPathComponent, room: "living-rect", variant: "good", itemID: "sofa-1"),
                keepingItems: Set(try #require(model.session?.layout).items.map(\.id)))
            model.enterProducts()
            await model.waitForProductPlan()
            let state = try #require(model.products)
            #expect(state.outOfDate.contains(expired.id))
            let current = Set(
                try store.products().filter { $0.sources.allSatisfy { $0.source == "made-up" } }.map(\.id))
            #expect(!current.isEmpty && state.outOfDate.isDisjoint(with: current))
            #expect(state.credits[expired.id] == ["Products from Example Lamps"])
            #expect(state.footer?.contains("Products from Example Lamps") == true)
            #expect(state.profile?.id == "japandi")
            let context = state.rowContext(expired.id, isOutOfDate: state.outOfDate.contains(expired.id))
            #expect(context.isOutOfDate && context.profile?.id == "japandi" && context.now == state.now)
            #expect(context.credits == ["Products from Example Lamps"])
            #expect(model.canExportShoppingList)
            model.leaveProducts()
            #expect(!model.canExportShoppingList)
        }

        /// An out-of-date product's price reads as last seen under Size unknown too (decisions 1233 and 1868).
        @Test func anOutOfDateProductOfUnknownSizeIsMarked() throws {
            let past = try Self.candidate(
                "sofa-past", width: nil, expires: Self.now.addingTimeInterval(-86_400), verdict: nil)
            #expect(SuggestionText.price(past.product, outOfDate: true).contains(", last seen "))
            #expect(!SuggestionText.price(past.product, outOfDate: false).contains(", last seen "))
        }

        @Test func theRowsOpenAndClose() async throws {
            let model = try await openProducts()
            model.toggleProductAlternate("a", row: "sofa-1")
            model.toggleProductSizeUnknown(row: "sofa-1")
            #expect(
                model.products?.expanded == [StudioModel.ProductsState.alternateKey(row: "sofa-1", product: "a")])
            #expect(model.products?.shownSizeUnknown == ["sofa-1"])
            model.toggleProductAlternate("a", row: "sofa-1")
            model.toggleProductSizeUnknown(row: "sofa-1")
            #expect(model.products?.expanded.isEmpty == true && model.products?.shownSizeUnknown.isEmpty == true)
        }
    }
#endif
