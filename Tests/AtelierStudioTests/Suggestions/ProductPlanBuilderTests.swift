import AtelierCore
import Foundation
import Synchronization
import Testing

@testable import AtelierStudio

/// A whole layout's product plan from the suggestion index, with no model call (decisions 1225 and 1226).
struct ProductPlanBuilderTests {
    static let now = Date(timeIntervalSince1970: 1_797_000_000)

    /// A stand-in for `PieceFit`: every product fits but those named, and each call is recorded as
    /// `<product>@<item>`.
    final class FitStub: Sendable {
        let failing: Set<String>
        let calls = Mutex<[String]>([])
        let report: RuleReport

        init(failing: Set<String> = [], report: RuleReport) {
            self.failing = failing
            self.report = report
        }

        var check: ProductFitChecking {
            { [self] piece, layout, variant, _, _, itemID in
                let product = String(piece.id.dropFirst("suggestion-".count))
                let item = itemID ?? ""
                calls.withLock { $0.append("\(product)@\(item)") }
                let fails = failing.contains(product) || failing.contains("\(product)@\(item)")
                return PieceFitCell(
                    variant: variant, pieceID: piece.id, itemID: itemID,
                    verdict: fails ? .cannotPlace("stand-in") : .fits(plainScore: 0.9), layout: layout, report: report)
            }
        }

        func calls(on item: String) -> [String] {
            calls.withLock { $0 }.filter { $0.hasSuffix("@\(item)") }
        }
    }

    struct Setting {
        var room: PreparedRoom
        var layout: Layout
        var registry: SourceRegistry
        var report: RuleReport

        func stub(failing: Set<String> = []) -> FitStub { FitStub(failing: failing, report: report) }

        func input(
            _ products: [SuggestionProduct], layout: Layout? = nil, pieces: [Piece] = [], pins: [String: String] = [:],
            roomBudget: Money? = nil
        ) -> ProductPlanInput {
            ProductPlanInput(
                room: room, layout: layout ?? self.layout, variant: "good", pieces: pieces, profile: nil,
                piecesProfile: nil, products: products, judgments: [:], roomBudget: roomBudget, pins: pins,
                registry: registry, now: ProductPlanBuilderTests.now)
        }
    }

    static func setting() throws -> Setting {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        let hidden = SourceRegistryTests.header(source: "example-hidden")
            .replacingOccurrences(of: #""mayShowInApp":true"#, with: #""mayShowInApp":false"#)
        let registry = SourceRegistry.load(
            store: try SourceRegistryTests.store(["example-hidden/2026-12-01.catalog.jsonl": hidden]))
        let report = RuleCatalog.standard.evaluate(prepared: room, layout: layout)
        return Setting(room: room, layout: layout, registry: registry, report: report)
    }

    /// A made-up product of `item`'s kind and size.
    static func product(
        _ id: String, like item: PlacedItem, width: Double? = nil, price: Decimal? = 100, currency: String = "USD",
        maker: String = "Made-Up Maker", source: String = "made-up", expiresAt: Date? = nil
    ) -> SuggestionProduct {
        var product = SuggestionMatcherTests.product(
            id, kind: item.kind, width: width ?? item.size.width, depth: item.size.depth, height: item.size.height,
            price: price, currency: currency, maker: maker)
        product.sources = [ProductSourceRef(source: source, itemID: id, expiresAt: expiresAt)]
        return product
    }

    static func sofas(_ ids: [String], in layout: Layout, price: Decimal? = 1500) -> [SuggestionProduct] {
        let sofa = layout.item("sofa-1")!
        return ids.map { product($0, like: sofa, price: price) }
    }

    static func row(_ plan: ProductPlan, _ id: String) -> ProductPlanRow? {
        plan.rows.first { $0.id == id }
    }

    static func proposal(_ plan: ProductPlan, _ id: String) -> ProductProposal? {
        guard case .proposal(let proposal) = row(plan, id)?.content else { return nil }
        return proposal
    }

    static func gap(_ plan: ProductPlan, _ id: String) -> ProductPlanGap? {
        guard case .gap(let gap) = row(plan, id)?.content else { return nil }
        return gap
    }

    /// Each row in words: its items, then the chosen product and alternates, the piece, or the gap.
    static func summary(_ plan: ProductPlan) -> [String] {
        plan.rows.map { row in
            let items = row.itemIDs.joined(separator: "+")
            switch row.content {
            case .piece(let pieceID, let piece): return "\(items): piece \(pieceID) \(piece == nil ? "missing" : "")"
            case .proposal(let proposal):
                let alternates = proposal.alternates.map(\.product.id).joined(separator: ",")
                let pinned = proposal.isPinned ? " pinned" : ""
                return "\(items): \(proposal.chosen.product.id) [\(alternates)]\(pinned)"
            case .gap(let gap): return "\(items): gap \(gap)"
            }
        }
    }

    static func usd(_ amount: Decimal) -> Money { Money(amount: amount, currency: "USD") }

    @Test func everyUnpiecedItemOfACatalogKindGetsARow() throws {
        let setting = try Self.setting()
        let plan = ProductPlanBuilder.build(setting.input([]), fitCheck: setting.stub().check)
        #expect(plan.rows.count == 11)
        #expect(plan.notCovered == ["tv-1"])
        #expect(plan.itemCount == 12)
        #expect(plan.coveredItemCount == 0)
        #expect(
            plan.rows.map(\.id) == [
                "tv-stand-1", "sofa-1", "coffee-table-1", "armchair-1", "side-table-1", "table-lamp-1", "rug-1",
                "floor-lamp-1", "bookshelf-1", "plant-1", "ceiling-light-1",
            ])
        #expect(Self.row(plan, "armchair-1")?.itemIDs == ["armchair-1", "reading-chair-1"])
        #expect(plan.variant == "good")
        #expect(ProductPlanBuilder.catalogKinds.contains(.sofa))
        #expect(!ProductPlanBuilder.catalogKinds.contains(.tv))
    }

    @Test func theTwoArmchairsShareOneProductWithACount() throws {
        let setting = try Self.setting()
        let armchair = try #require(setting.layout.item("armchair-1"))
        let stub = setting.stub()
        let plan = ProductPlanBuilder.build(
            setting.input([Self.product("chair", like: armchair, width: 0.83, price: 500)]), fitCheck: stub.check)
        let row = try #require(Self.row(plan, "armchair-1"))
        #expect(row.count == 2)
        #expect(Self.proposal(plan, "armchair-1")?.chosen.product.id == "chair")
        #expect(Self.proposal(plan, "armchair-1")?.chosen.fit?.itemID == "armchair-1")
        // Checked on both chairs, as the layout is.
        #expect(stub.calls(on: "armchair-1") == ["chair@armchair-1"])
        #expect(stub.calls(on: "reading-chair-1") == ["chair@reading-chair-1"])
        #expect(plan.total.proposed == Self.usd(1000))
        #expect(plan.total.amount == Self.usd(1000))
        #expect(plan.coveredItemCount == 2)
    }

    @Test func aGroupFitsOnlyWhenEveryMemberFits() throws {
        let setting = try Self.setting()
        let armchair = try #require(setting.layout.item("armchair-1"))
        let products = [
            Self.product("a1", like: armchair, width: 0.83), Self.product("a2", like: armchair, width: 0.83),
        ]
        let plan = ProductPlanBuilder.build(
            setting.input(products), fitCheck: setting.stub(failing: ["a1@reading-chair-1"]).check)
        #expect(Self.proposal(plan, "armchair-1")?.chosen.product.id == "a2")
        #expect(Self.proposal(plan, "armchair-1")?.alternates.isEmpty == true)
    }

    @Test func aProposalIsTheFirstThatFitsAndTwoAlternatesFollow() throws {
        let setting = try Self.setting()
        let stub = setting.stub(failing: ["s1"])
        let plan = ProductPlanBuilder.build(
            setting.input(Self.sofas(["s1", "s2", "s3", "s4", "s5"], in: setting.layout)), fitCheck: stub.check)
        let proposal = try #require(Self.proposal(plan, "sofa-1"))
        #expect(proposal.chosen.product.id == "s2")
        #expect(proposal.alternates.map(\.product.id) == ["s3", "s4"])
        #expect(proposal.alternates.allSatisfy { $0.fit.map(SuggestionFitCheck.fits) == true })
        #expect(!proposal.isPinned)
        #expect(!proposal.isOutOfDate)
        // It stops at one chosen and two alternates.
        #expect(stub.calls(on: "sofa-1") == ["s1@sofa-1", "s2@sofa-1", "s3@sofa-1", "s4@sofa-1"])
        #expect(Set(proposal.credits.keys) == ["s2", "s3", "s4"])
    }

    /// Side tables 0.45 and 0.70 m wide: two groups. `x`, 0.575 m wide and by the maker of an owned piece, ranks first
    /// for both.
    static func twoSideTableGroups(_ setting: Setting) throws -> (
        layout: Layout, products: [SuggestionProduct],
        pieces: [Piece]
    ) {
        var layout = setting.layout
        let index = try #require(layout.items.firstIndex { $0.id == "side-table-1" })
        layout.items[index].size.width = 0.45
        var second = layout.items[index]
        second.id = "side-table-2"
        second.size.width = 0.70
        second.position = Vec2(x: second.position.x + 0.5, z: second.position.z)
        layout.items.insert(second, at: index + 1)
        let narrow = layout.items[index]
        let products =
            [Self.product("x", like: narrow, width: 0.575, maker: "Taste Maker")]
            + ["a1", "a2", "a3"].map { Self.product($0, like: narrow) }
            + ["b1", "b2", "b3"].map { Self.product($0, like: second) }
        let owned = Piece(
            id: "owned-lamp", name: "Owned Lamp", maker: "Taste Maker", kind: .floorLamp,
            size: ItemSize(width: 0.3, depth: 0.3, height: 1.5), status: .owned)
        return (layout, products, [owned])
    }

    @Test func aProductIsNeverProposedForTwoGroups() throws {
        let setting = try Self.setting()
        let (layout, products, pieces) = try Self.twoSideTableGroups(setting)
        let plan = ProductPlanBuilder.build(
            setting.input(products, layout: layout, pieces: pieces), fitCheck: setting.stub().check)
        let first = try #require(Self.proposal(plan, "side-table-1"))
        let second = try #require(Self.proposal(plan, "side-table-2"))
        #expect(first.chosen.product.id == "x")
        #expect(first.alternates.map(\.product.id) == ["a1", "a2"])
        #expect(second.chosen.product.id == "b1")
        #expect(second.alternates.map(\.product.id) == ["b2", "b3"])
        #expect(!([second.chosen] + second.alternates).contains { $0.product.id == "x" })
    }

    @Test func aPinnedProductWinsWhileItIsListedAndFits() throws {
        let setting = try Self.setting()
        let plan = ProductPlanBuilder.build(
            setting.input(Self.sofas(["s1", "s2", "s3", "s4"], in: setting.layout), pins: ["sofa-1": "s3"]),
            fitCheck: setting.stub().check)
        let proposal = try #require(Self.proposal(plan, "sofa-1"))
        #expect(proposal.chosen.product.id == "s3")
        #expect(proposal.isPinned)
        #expect(proposal.alternates.map(\.product.id) == ["s1", "s2"])
        #expect(plan.stalePins.isEmpty)
    }

    /// Pins are claimed first: the group that pins `x` gets it though an earlier group ranks it first, and that group
    /// is offered neither it as its chosen nor as an alternate.
    @Test func aPinnedProductIsTakenFromTheGroupThatRankedItFirst() throws {
        let setting = try Self.setting()
        let (layout, products, pieces) = try Self.twoSideTableGroups(setting)
        let plan = ProductPlanBuilder.build(
            setting.input(products, layout: layout, pieces: pieces, pins: ["side-table-2": "x"]),
            fitCheck: setting.stub().check)
        let first = try #require(Self.proposal(plan, "side-table-1"))
        let second = try #require(Self.proposal(plan, "side-table-2"))
        #expect(second.chosen.product.id == "x")
        #expect(second.isPinned)
        #expect(first.chosen.product.id == "a1")
        #expect(first.alternates.map(\.product.id) == ["a2", "a3"])
        #expect(plan.stalePins.isEmpty)
    }

    @Test func aPinThatNoLongerFitsYieldsToTheRankingAndIsReportedStale() throws {
        let setting = try Self.setting()
        let stub = setting.stub(failing: ["P"])
        let plan = ProductPlanBuilder.build(
            setting.input(Self.sofas(["P", "s1", "s2", "s3"], in: setting.layout), pins: ["sofa-1": "P"]),
            fitCheck: stub.check)
        #expect(plan.stalePins == ["sofa-1": "P"])
        let proposal = try #require(Self.proposal(plan, "sofa-1"))
        #expect(proposal.chosen.product.id == "s1")
        #expect(!proposal.isPinned)
        #expect(proposal.alternates.map(\.product.id) == ["s2", "s3"])
        // The pin's failed check is not repeated by the ranking.
        #expect(stub.calls(on: "sofa-1").filter { $0 == "P@sofa-1" }.count == 1)

        // A pin whose product is no longer listed is stale too.
        let unlisted = ProductPlanBuilder.build(
            setting.input(Self.sofas(["s1"], in: setting.layout), pins: ["sofa-1": "gone"]),
            fitCheck: setting.stub().check)
        #expect(unlisted.stalePins == ["sofa-1": "gone"])
        #expect(Self.proposal(unlisted, "sofa-1")?.chosen.product.id == "s1")

        // So is one listed at a size outside the item's tolerances.
        let sofa = try #require(setting.layout.item("sofa-1"))
        let resized = ProductPlanBuilder.build(
            setting.input(
                [Self.product("wide", like: sofa, width: 3.0)] + Self.sofas(["s1"], in: setting.layout),
                pins: ["sofa-1": "wide"]),
            fitCheck: setting.stub().check)
        #expect(resized.stalePins == ["sofa-1": "wide"] && resized.dormantPins.isEmpty)
    }

    // MARK: Pins kept, dormant (decision 1225)

    /// The row shows its ordinary ranking, and the pin is reported dormant, never stale.
    static func expectDormant(
        _ input: ProductPlanInput, _ setting: Setting, pin: String = "P", chosen: String? = "s1",
        because reason: InactivePin.Reason, named name: String? = "P",
        fitCheck: ProductFitChecking? = nil, sourceLocation: SourceLocation = #_sourceLocation
    ) {
        let plan = ProductPlanBuilder.build(input, fitCheck: fitCheck ?? setting.stub().check)
        #expect(plan.stalePins.isEmpty, sourceLocation: sourceLocation)
        #expect(plan.dormantPins == ["sofa-1": pin], sourceLocation: sourceLocation)
        #expect(proposal(plan, "sofa-1")?.chosen.product.id == chosen, sourceLocation: sourceLocation)
        #expect(proposal(plan, "sofa-1")?.isPinned != true, sourceLocation: sourceLocation)
        // The row says which pin has no effect, and why (decision 1487).
        let named = name.map { id in input.products.first { $0.id == id }?.name ?? "no such product" }
        #expect(
            row(plan, "sofa-1")?.inactivePins == [
                InactivePin(itemID: "sofa-1", productID: pin, name: named, reason: reason)
            ], sourceLocation: sourceLocation)
    }

    @Test func aPinWhoseSizeIsUnreadableIsKept() throws {
        let setting = try Self.setting()
        var products = Self.sofas(["P", "s1"], in: setting.layout)
        products[0].size = nil
        Self.expectDormant(setting.input(products, pins: ["sofa-1": "P"]), setting, because: .sizeUnknown)
    }

    @Test func aPinOnAProductNoLongerFurnitureIsKept() throws {
        let setting = try Self.setting()
        var products = Self.sofas(["P", "s1"], in: setting.layout)
        products[0].kindReading = .notFurniture
        Self.expectDormant(setting.input(products, pins: ["sofa-1": "P"]), setting, because: .otherKind)
    }

    /// The caller leaves a hidden source's products out; the index still holds them.
    @Test func aPinWhoseSourceIsHiddenIsKept() throws {
        let setting = try Self.setting()
        let sofa = try #require(setting.layout.item("sofa-1"))
        var input = setting.input(Self.sofas(["s1"], in: setting.layout), pins: ["sofa-1": "P"])
        input.indexedIDs = ["P", "s1"]
        Self.expectDormant(input, setting, because: .notShown, named: nil)
        // The builder's own filter tells the same.
        let hidden = Self.product("P", like: sofa, source: "example-hidden")
        Self.expectDormant(
            setting.input([hidden] + Self.sofas(["s1"], in: setting.layout), pins: ["sofa-1": "P"]), setting,
            because: .notShown, named: nil)
    }

    @Test func aPinOverItsItemsBudgetIsKept() throws {
        let setting = try Self.setting()
        let sofa = try #require(setting.layout.item("sofa-1"))
        var input = setting.input(
            [Self.product("P", like: sofa, price: 2000)] + Self.sofas(["s1"], in: setting.layout),
            pins: ["sofa-1": "P"])
        input.itemBudgets = ["sofa-1": Self.usd(1600)]
        Self.expectDormant(input, setting, because: .overBudget)
        input.products[0] = Self.product("P", like: sofa, price: nil)
        Self.expectDormant(input, setting, because: .unpriced)
    }

    @Test func aDismissedPinIsKept() throws {
        let setting = try Self.setting()
        var input = setting.input(Self.sofas(["P", "s1"], in: setting.layout), pins: ["sofa-1": "P"])
        input.dismissed = ["P"]
        Self.expectDormant(input, setting, because: .dismissed)
    }

    /// The plan lists what Not Interested keeps out of its rows, the product a row with nothing closer would name among
    /// it, and not one that Show Again would not bring back (decision 2100).
    @Test func theDismissedProductsTheRowsWouldShowAreListed() throws {
        let setting = try Self.setting()
        var input = setting.input(Self.sofas(["P", "s1"], in: setting.layout))
        input.dismissed = ["P"]
        #expect(
            ProductPlanBuilder.build(input, fitCheck: setting.stub().check).dismissed.map(\.product.id) == ["P"])

        let sofa = try #require(setting.layout.item("sofa-1"))
        let near = Self.product("near", like: sofa, width: sofa.size.width + 0.5)
        let far = Self.product("far", like: sofa, width: sofa.size.width + 1)
        input = setting.input([near, far])
        input.dismissed = ["near"]
        let plan = ProductPlanBuilder.build(input, fitCheck: setting.stub().check)
        guard case .noneWithinTolerance(let nearest)? = Self.gap(plan, "sofa-1") else {
            Issue.record("sofa-1 has no nearest product")
            return
        }
        #expect(nearest.product.id == "far")
        #expect(plan.dismissed.map(\.product.id) == ["near"])

        // With a sofa of the right size proposed, no near miss is shown, so none is listed.
        input = setting.input([near] + Self.sofas(["s1"], in: setting.layout))
        input.dismissed = ["near"]
        #expect(ProductPlanBuilder.build(input, fitCheck: setting.stub().check).dismissed.isEmpty)
    }

    @Test func anOffStylePinIsKept() throws {
        let setting = try Self.setting()
        let profile = try #require(
            try Playbook.load(from: repoRoot.appending(path: "Playbook")).profiles.first { $0.id == "japandi" })
        var input = setting.input(Self.sofas(["P", "s1"], in: setting.layout), pins: ["sofa-1": "P"])
        input.profile = profile
        input.judgments = [
            "P": SuggestionJudgmentLine(
                productID: "P",
                judgment: StyleJudgment(
                    verdicts: [profile.id: .off], kind: .sofa, notFurniture: false, materials: [],
                    visualWeight: .light, legs: .exposed, ornament: .none, droppedMaterials: 0),
                model: "stand-in", promptVersion: 2, promptHash: "h", profileVersions: [profile.id: profile.version],
                photoSHA256: nil, date: Self.now)
        ]
        Self.expectDormant(input, setting, because: .offStyle)
    }

    /// A layout that fails before the product goes in says nothing about the product.
    @Test func aPinThatCouldNotBeCheckedIsKept() throws {
        let setting = try Self.setting()
        let failing: ProductFitChecking = { piece, layout, variant, _, _, itemID in
            PieceFitCell(
                variant: variant, pieceID: piece.id, itemID: itemID, verdict: .layoutAlreadyFails, layout: layout,
                report: setting.report)
        }
        Self.expectDormant(
            setting.input(Self.sofas(["P", "s1"], in: setting.layout), pins: ["sofa-1": "P"]), setting, chosen: nil,
            because: .notChecked, fitCheck: failing)
    }

    /// Two rows pin one product: the first holds it, and the other's pin waits.
    @Test func aPinAnotherRowClaimedIsKept() throws {
        let setting = try Self.setting()
        let (layout, products, pieces) = try Self.twoSideTableGroups(setting)
        let plan = ProductPlanBuilder.build(
            setting.input(
                products, layout: layout, pieces: pieces, pins: ["side-table-1": "x", "side-table-2": "x"]),
            fitCheck: setting.stub().check)
        #expect(Self.proposal(plan, "side-table-1")?.isPinned == true)
        #expect(Self.proposal(plan, "side-table-2")?.chosen.product.id == "b1")
        #expect(plan.stalePins.isEmpty && plan.dormantPins == ["side-table-2": "x"])
        #expect(Self.row(plan, "side-table-1")?.inactivePins == [])
        #expect(Self.row(plan, "side-table-2")?.inactivePins.map(\.reason) == [.pinnedElsewhere])
    }

    /// A locked item's pin waits for the lock, and a group's later pin for its earlier one; a pin that is to be deleted
    /// is not told (decision 1487).
    @Test func pinsWithNoEffectSaySo() throws {
        let setting = try Self.setting()
        var locked = setting.layout
        locked.items[try #require(locked.items.firstIndex { $0.id == "sofa-1" })].locked = true
        let sofas = Self.sofas(["P", "s1"], in: locked)
        let plan = ProductPlanBuilder.build(
            setting.input(sofas, layout: locked, pins: ["sofa-1": "P"]), fitCheck: setting.stub().check)
        #expect(Self.row(plan, "sofa-1")?.inactivePins.map(\.reason) == [.itemLocked])
        #expect(plan.dormantPins.isEmpty && plan.stalePins.isEmpty)

        let (layout, chairs) = try Self.twoCloseArmchairs(setting)
        let pair = ProductPlanBuilder.build(
            setting.input(chairs, layout: layout, pins: ["chair-a": "slim", "chair-b": "wide"]),
            fitCheck: setting.stub().check)
        #expect(Self.proposal(pair, "chair-a")?.isPinned == true)
        let behind = try #require(Self.row(pair, "chair-a")?.inactivePins.first)
        #expect(behind.itemID == "chair-b" && behind.reason == .behind(itemID: "chair-a"))
        #expect(
            ProductPlanText.inactivePin(behind)
                == "The pinned \(chairs[0].name) isn't used now: the pin on chair-a comes first.")

        let stale = ProductPlanBuilder.build(
            setting.input(sofas, pins: ["sofa-1": "gone"]), fitCheck: setting.stub().check)
        #expect(Self.row(stale, "sofa-1")?.inactivePins == [])
        #expect(
            ProductPlanText.inactivePin(
                InactivePin(itemID: "sofa-1", productID: "P", name: nil, reason: .notShown))
                == "The pinned product isn't used now: its catalog does not show it.")
    }

    // MARK: A group checked together (decision 1225)

    /// `good` with only two armchairs, 5 cm apart: a chair 0.95 m wide fits each alone (stubbed) and overlaps the
    /// other's; one 0.83 m wide fits both together.
    static func twoCloseArmchairs(_ setting: Setting) throws -> (layout: Layout, products: [SuggestionProduct]) {
        var layout = setting.layout
        var left = try #require(layout.item("armchair-1"))
        left.id = "chair-a"
        left.zoneID = nil
        left.yawDegrees = 0
        left.position = Vec2(x: 1.5, z: 2.0)
        var right = left
        right.id = "chair-b"
        right.position = Vec2(x: 2.4, z: 2.0)
        layout.items = [left, right]
        layout.zones = []
        layout = try layout.validated(in: setting.room.room)
        #expect(RuleCatalog.standard.evaluate(prepared: setting.room, layout: layout).isValid)
        return (layout, [product("wide", like: left, width: 0.95), product("slim", like: left, width: 0.83)])
    }

    @Test func aGroupsProductMustFitItsItemsTogether() throws {
        let setting = try Self.setting()
        let (layout, products) = try Self.twoCloseArmchairs(setting)
        // The wide one ranks first, for its maker.
        let taste = Piece(
            id: "owned-lamp", name: "Owned Lamp", maker: "Taste Maker", kind: .floorLamp,
            size: ItemSize(width: 0.3, depth: 0.3, height: 1.5), status: .owned)
        var wide = products[0]
        wide.maker = "Taste Maker"
        wide.makerKey = DatasetText.makerKey("Taste Maker")
        let stub = setting.stub()
        let plan = ProductPlanBuilder.build(
            setting.input([wide, products[1]], layout: layout, pieces: [taste]), fitCheck: stub.check)
        #expect(stub.calls(on: "chair-b").contains("wide@chair-b"))
        #expect(Self.row(plan, "chair-a")?.itemIDs == ["chair-a", "chair-b"])
        #expect(Self.proposal(plan, "chair-a")?.chosen.product.id == "slim")
        #expect(Self.proposal(plan, "chair-a")?.alternates.isEmpty == true)

        // Alone, it is a product checked that does not fit.
        let alone = ProductPlanBuilder.build(setting.input([wide], layout: layout), fitCheck: setting.stub().check)
        guard case .noneFits(checked: 1) = Self.gap(alone, "chair-a") else {
            Issue.record("\(Self.summary(alone))")
            return
        }
    }

    @Test func aPinnedProductMustFitItsItemsTogetherToo() throws {
        let setting = try Self.setting()
        let (layout, products) = try Self.twoCloseArmchairs(setting)
        let plan = ProductPlanBuilder.build(
            setting.input(products, layout: layout, pins: ["chair-a": "wide"]), fitCheck: setting.stub().check)
        #expect(plan.stalePins == ["chair-a": "wide"])
        #expect(Self.proposal(plan, "chair-a")?.chosen.product.id == "slim")
    }

    /// The one product of the size is another row's: the gap says so, and offers no resize.
    @Test func productsTakenByOtherRowsAreSaidToBe() throws {
        let setting = try Self.setting()
        let (layout, products, _) = try Self.twoSideTableGroups(setting)
        let first = try #require(layout.item("side-table-1"))
        let shared = products.filter { $0.id == "x" } + [Self.product("far", like: first, width: 1.4)]
        let plan = ProductPlanBuilder.build(setting.input(shared, layout: layout), fitCheck: setting.stub().check)
        #expect(Self.proposal(plan, "side-table-1")?.chosen.product.id == "x")
        guard case .takenByOthers(count: 1) = Self.gap(plan, "side-table-2") else {
            Issue.record("\(Self.summary(plan))")
            return
        }
        #expect(Self.row(plan, "side-table-2")?.resize == nil)
        let row = try #require(Self.row(plan, "side-table-2"))
        #expect(
            ProductPlanText.gap(.takenByOthers(count: 1), row: row)
                == "The product of this size is proposed for another item.")
        #expect(
            ProductPlanText.gap(.takenByOthers(count: 2), row: row)
                == "The products of this size are proposed for other items.")
    }

    @Test func anItemWithAPieceIsListedWithThePiecesPrice() throws {
        let setting = try Self.setting()
        var layout = setting.layout
        let index = try #require(layout.items.firstIndex { $0.id == "sofa-1" })
        layout.items[index].pieceID = "harbor-sofa"
        let piece = Piece(
            id: "harbor-sofa", name: "Harbor Sofa", kind: .sofa, size: layout.items[index].size, status: .chosen,
            price: Self.usd(1200))
        let stub = setting.stub()
        let plan = ProductPlanBuilder.build(
            setting.input(Self.sofas(["s1"], in: layout), layout: layout, pieces: [piece]), fitCheck: stub.check)
        let row = try #require(Self.row(plan, "sofa-1"))
        guard case .piece(let pieceID, let found) = row.content else {
            Issue.record("not a piece row: \(row.content)")
            return
        }
        #expect(pieceID == "harbor-sofa")
        #expect(found?.name == "Harbor Sofa")
        #expect(row.sizeUnknown.isEmpty)
        #expect(stub.calls(on: "sofa-1").isEmpty)
        #expect(plan.total.pieces == Self.usd(1200))
        #expect(plan.total.amount == Self.usd(1200))
        #expect(plan.total.unpricedItems == 0)
        #expect(plan.coveredItemCount == 1)
        #expect(plan.rows.count == 11)
    }

    /// Money already spent is not in the total or the room's budget, priced or not (decision 1420).
    @Test(arguments: [Decimal(1200), nil]) func anOwnedPieceIsLeftOutOfTheTotalAndTheBudget(price: Decimal?) throws {
        let setting = try Self.setting()
        var layout = setting.layout
        let index = try #require(layout.items.firstIndex { $0.id == "sofa-1" })
        layout.items[index].pieceID = "harbor-sofa"
        let piece = Piece(
            id: "harbor-sofa", name: "Harbor Sofa", kind: .sofa, size: layout.items[index].size, status: .owned,
            price: price.map(Self.usd))
        let plan = ProductPlanBuilder.build(
            setting.input([], layout: layout, pieces: [piece]), fitCheck: setting.stub().check)
        let total = ProductPlanBuilder.total(of: plan.rows, budget: Self.usd(1000))
        #expect(total.ownedItems == 1)
        #expect(total.amount == Self.usd(0) && total.pieces == Self.usd(0))
        #expect(total.excess == nil)
        #expect(total.unpricedItems == 0)
        #expect(plan.coveredItemCount == 1)
    }

    @Test func aMissingPieceIsListedUnpriced() throws {
        let setting = try Self.setting()
        var layout = setting.layout
        let index = try #require(layout.items.firstIndex { $0.id == "tv-1" })
        layout.items[index].pieceID = "gone"
        let plan = ProductPlanBuilder.build(setting.input([], layout: layout), fitCheck: setting.stub().check)
        // A piece row even for a kind no catalog holds.
        #expect(plan.notCovered.isEmpty)
        #expect(plan.rows.count == 12)
        guard case .piece(let pieceID, let piece) = Self.row(plan, "tv-1")?.content else {
            Issue.record("not a piece row")
            return
        }
        #expect(pieceID == "gone")
        #expect(piece == nil)
        #expect(plan.total.unpricedItems == 1)
        #expect(plan.total.pieces == Self.usd(0))
    }

    @Test func theThreeNoMatchOutcomes() throws {
        let setting = try Self.setting()
        let sofa = try #require(setting.layout.item("sofa-1"))
        func unsized(_ id: String) -> SuggestionProduct {
            var product = Self.product(id, like: sofa)
            product.size = nil
            return product
        }
        let unknown = ProductPlanBuilder.build(
            setting.input([unsized("u1"), unsized("u2")]), fitCheck: setting.stub().check)
        guard case .sizesUnknown(let count) = Self.gap(unknown, "sofa-1") else {
            Issue.record("\(Self.summary(unknown))")
            return
        }
        #expect(count == 2)
        #expect(Self.row(unknown, "sofa-1")?.sizeUnknown.map(\.product.id) == ["u1", "u2"])

        let wide = ProductPlanBuilder.build(
            setting.input([Self.product("w1", like: sofa, width: 2.9), Self.product("w2", like: sofa, width: 3.0)]),
            fitCheck: setting.stub().check)
        guard case .noneWithinTolerance(let nearest) = Self.gap(wide, "sofa-1") else {
            Issue.record("\(Self.summary(wide))")
            return
        }
        #expect(nearest.product.id == "w1")

        let none = ProductPlanBuilder.build(setting.input([]), fitCheck: setting.stub().check)
        guard case .noneOfKind = Self.gap(none, "sofa-1") else {
            Issue.record("\(Self.summary(none))")
            return
        }
        #expect(none.total.itemsWithoutProposal == 12)
    }

    @Test func noneFitsWhenEveryCheckedCandidateFails() throws {
        let setting = try Self.setting()
        let sofa = try #require(setting.layout.item("sofa-1"))
        var unsized = Self.product("u1", like: sofa)
        unsized.size = nil
        let plan = ProductPlanBuilder.build(
            setting.input(Self.sofas(["s1", "s2", "s3"], in: setting.layout) + [unsized]),
            fitCheck: setting.stub(failing: ["s1", "s2", "s3"]).check)
        guard case .noneFits(let checked) = Self.gap(plan, "sofa-1") else {
            Issue.record("\(Self.summary(plan))")
            return
        }
        #expect(checked == 3)
        // The row keeps the products whose size is unknown.
        #expect(Self.row(plan, "sofa-1")?.sizeUnknown.map(\.product.id) == ["u1"])
    }

    @Test func atMostTwelveCandidatesAreCheckedPerGroup() throws {
        let setting = try Self.setting()
        let ids = (1...20).map { String(format: "s%02d", $0) }
        let stub = setting.stub(failing: Set(ids))
        let plan = ProductPlanBuilder.build(setting.input(Self.sofas(ids, in: setting.layout)), fitCheck: stub.check)
        #expect(ProductPlanBuilder.checkedPerGroup == 12)
        #expect(stub.calls(on: "sofa-1").count == 12)
        guard case .noneFits(let checked) = Self.gap(plan, "sofa-1") else {
            Issue.record("\(Self.summary(plan))")
            return
        }
        #expect(checked == 12)
    }

    @Test func aLockedItemSaysUnlockAndUncoveredKindsAreLeftOut() throws {
        let setting = try Self.setting()
        var layout = setting.layout
        for id in ["sofa-1", "plant-1"] {
            let index = try #require(layout.items.firstIndex { $0.id == id })
            layout.items[index].locked = true
        }
        let stub = setting.stub()
        let plan = ProductPlanBuilder.build(
            setting.input(Self.sofas(["s1"], in: layout), layout: layout), fitCheck: stub.check)
        guard case .itemLocked = Self.gap(plan, "sofa-1") else {
            Issue.record("\(Self.summary(plan))")
            return
        }
        #expect(stub.calls(on: "sofa-1").isEmpty)
        // With nothing of its kind, a locked item says so first.
        guard case .noneOfKind = Self.gap(plan, "plant-1") else {
            Issue.record("\(Self.summary(plan))")
            return
        }
        #expect(plan.notCovered == ["tv-1"])
        #expect(Self.row(plan, "tv-1") == nil)
    }

    @Test func theTotalCountsCurrentDollarPricesTimesCount() throws {
        let setting = try Self.setting()
        let layout = setting.layout
        let armchair = try #require(layout.item("armchair-1"))
        let table = try #require(layout.item("coffee-table-1"))
        let products =
            Self.sofas(["s1"], in: layout) + [
                Self.product("chair", like: armchair, width: 0.83, price: 500),
                Self.product("table", like: table, price: nil),
            ]
        let plan = ProductPlanBuilder.build(setting.input(products), fitCheck: setting.stub().check)
        #expect(
            plan.total
                == ProductPlanTotal(
                    amount: Self.usd(2500), proposed: Self.usd(2500), pieces: Self.usd(0), unpricedItems: 1,
                    itemsWithoutProposal: 8, budget: nil, excess: nil))
        #expect(plan.coveredItemCount == 4)
    }

    /// An out-of-date product is proposed on its rank, marked, and its price counts (decision 1868).
    @Test func anOutOfDateProductIsProposedMarkedAndCounted() throws {
        let setting = try Self.setting()
        let sofa = try #require(setting.layout.item("sofa-1"))
        let old = Self.product("E", like: sofa, price: 900, expiresAt: Self.now.addingTimeInterval(-40 * 86_400))
        let products = [old] + Self.sofas(["s1", "s2"], in: setting.layout)

        for pins in [[:], ["sofa-1": "E"]] {
            let plan = ProductPlanBuilder.build(setting.input(products, pins: pins), fitCheck: setting.stub().check)
            let proposal = try #require(Self.proposal(plan, "sofa-1"))
            #expect(proposal.chosen.product.id == "E")
            #expect(proposal.isPinned == !pins.isEmpty && proposal.isOutOfDate)
            #expect(proposal.credits["E"] != nil)
            #expect(plan.total.outOfDateItems == 1 && plan.total.unpricedItems == 0)
            #expect(plan.total.amount == Self.usd(900))
            #expect(plan.stalePins.isEmpty)
        }
    }

    @Test func anotherCurrencyIsSaidAndNotSummed() throws {
        let setting = try Self.setting()
        let sofa = try #require(setting.layout.item("sofa-1"))
        let plan = ProductPlanBuilder.build(
            setting.input([Self.product("eur", like: sofa, price: 1000, currency: "EUR")]),
            fitCheck: setting.stub().check)
        #expect(Self.proposal(plan, "sofa-1")?.chosen.product.id == "eur")
        #expect(plan.total.amount == Self.usd(0))
        #expect(plan.total.proposed == Self.usd(0))
        #expect(plan.total.unpricedItems == 0)
        let note = "1 item is priced in another currency and is left out of the total."
        #expect(ProductPlanText.totalNotes(plan.total).first == note)

        // A piece priced in another currency is told apart from an unpriced one too.
        var layout = setting.layout
        let index = try #require(layout.items.firstIndex { $0.id == "sofa-1" })
        layout.items[index].pieceID = "euro-sofa"
        let piece = Piece(
            id: "euro-sofa", name: "Euro Sofa", kind: .sofa, size: sofa.size, status: .chosen,
            price: Money(amount: 800, currency: "EUR"))
        let withPiece = ProductPlanBuilder.build(
            setting.input([], layout: layout, pieces: [piece]), fitCheck: setting.stub().check)
        #expect(withPiece.total.pieces == Self.usd(0))
        #expect(withPiece.total.unpricedItems == 0)
        #expect(ProductPlanText.totalNotes(withPiece.total).first == note)
    }

    @Test func aRoomBudgetMarksTheExcessAndFiltersNothing() throws {
        let setting = try Self.setting()
        let armchair = try #require(setting.layout.item("armchair-1"))
        let products =
            Self.sofas(["s1", "s2"], in: setting.layout) + [
                Self.product("chair", like: armchair, width: 0.83, price: 500)
            ]
        let without = ProductPlanBuilder.build(setting.input(products), fitCheck: setting.stub().check)
        let over = ProductPlanBuilder.build(
            setting.input(products, roomBudget: Self.usd(2000)), fitCheck: setting.stub().check)
        let under = ProductPlanBuilder.build(
            setting.input(products, roomBudget: Self.usd(3000)), fitCheck: setting.stub().check)
        #expect(Self.summary(over) == Self.summary(without))
        #expect(without.total.budget == nil)
        #expect(without.total.excess == nil)
        #expect(over.total.amount == Self.usd(2500))
        #expect(over.total.budget == Self.usd(2000))
        #expect(over.total.excess == Self.usd(500))
        #expect(under.total.budget == Self.usd(3000))
        #expect(under.total.excess == nil)
    }

    @Test func aNonShowableSourceIsNeverProposed() throws {
        let setting = try Self.setting()
        let sofa = try #require(setting.layout.item("sofa-1"))
        let hidden = Self.product("A-hidden", like: sofa, source: "example-hidden")
        let plan = ProductPlanBuilder.build(
            setting.input([hidden] + Self.sofas(["s1"], in: setting.layout)), fitCheck: setting.stub().check)
        let proposal = try #require(Self.proposal(plan, "sofa-1"))
        #expect(proposal.chosen.product.id == "s1")
        #expect(proposal.alternates.isEmpty)

        let alone = ProductPlanBuilder.build(setting.input([hidden]), fitCheck: setting.stub().check)
        guard case .noneOfKind = Self.gap(alone, "sofa-1") else {
            Issue.record("\(Self.summary(alone))")
            return
        }
    }

    @Test func theRealFitCheckProposesASofaFromTheMadeUpFeed() throws {
        let setting = try Self.setting()
        let feed = try Data(contentsOf: repoRoot.appending(path: "Fixtures/suggestions/made-up-feed.csv"))
        let products = SuggestionNormalizer.normalize(
            MadeUpFeedReader.read(feed).records, source: "made-up", into: [],
            seenAt: Date(timeIntervalSince1970: 1_797_120_000))
        let input = setting.input(products)
        let plan = ProductPlanBuilder.build(input)
        let proposal = try #require(Self.proposal(plan, "sofa-1"), "\(Self.summary(plan))")
        #expect(proposal.chosen.product.sources.first?.source == "made-up")
        #expect(proposal.chosen.fit.map(SuggestionFitCheck.fits) == true)
        let again = ProductPlanBuilder.build(input)
        #expect(Self.summary(again) == Self.summary(plan))
        #expect(again.total == plan.total)
    }

    // MARK: Closets (decision 1315)

    /// `bedroom-closets`' `dresser-in-walk-in`: `dresser-1` in the room and `dresser-2`, its twin, in the walk-in.
    static func closetSetting() throws -> Setting {
        let room = try PreparedRoom(fixtureCatalog.room("bedroom-closets"))
        let layout = try fixtureCatalog.layout(room: "bedroom-closets", variant: "dresser-in-walk-in")
        return Setting(
            room: room, layout: layout, registry: try setting().registry,
            report: RuleCatalog.standard.evaluate(prepared: room, layout: layout))
    }

    /// Furniture in a closet is a row like any other, its product checked by the rules where it stands: grouped with
    /// its twin in the room, and a piece row once it names one.
    @Test func furnitureInAClosetHasItsRow() throws {
        let setting = try Self.closetSetting()
        let dresser = try #require(setting.layout.item("dresser-2"))
        let products = [Self.product("made-up-dresser", like: dresser)]
        let plan = ProductPlanBuilder.build(setting.input(products))
        #expect(Self.row(plan, "dresser-1")?.itemIDs == ["dresser-1", "dresser-2"])
        #expect(Self.proposal(plan, "dresser-1")?.chosen.product.id == "made-up-dresser", "\(Self.summary(plan))")
        #expect(plan.total.proposed == Self.usd(200))

        var placed = setting.layout
        let index = try #require(placed.items.firstIndex { $0.id == "dresser-2" })
        placed.items[index].pieceID = "made-up-piece"
        let withPiece = ProductPlanBuilder.build(setting.input(products, layout: placed))
        #expect(Self.summary(withPiece).contains("dresser-2: piece made-up-piece missing"))
        #expect(Self.row(withPiece, "dresser-1")?.itemIDs == ["dresser-1"])
    }

    /// The walk-in is 1.6 m wide, so a dresser 1.9 m wide is never offered for the one in it.
    @Test func aProductTooWideForTheClosetIsNotOfferedAsAResize() throws {
        let setting = try Self.closetSetting()
        let dresser = try #require(setting.layout.item("dresser-2"))
        let nearest = try ProductResizeTests.nearest([Self.product("wide", like: dresser, width: 1.9)], for: dresser)
        guard case .refused = try ProductResizeTests.check(nearest, items: ["dresser-2"], setting) else {
            Issue.record("A dresser wider than its closet was offered")
            return
        }
    }
}
