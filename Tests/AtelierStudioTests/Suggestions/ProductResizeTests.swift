import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Resize to Fit It: an item with no product within the size tolerances resized to the nearest real product, checked
/// first by the rules (decision 1228).
struct ProductResizeTests {
    typealias Plan = ProductPlanBuilderTests

    /// The nearest product outside the tolerances for `item`, as the builder finds it.
    static func nearest(_ products: [SuggestionProduct], for item: PlacedItem) throws -> SuggestionCandidate {
        try #require(
            SuggestionMatcher.nearestOutsideTolerance(
                SuggestionQuery(item: item, profile: nil), products: products, judgments: [:]))
    }

    /// A stand-in fit check that gives every call `verdict`.
    static func stub(_ verdict: PieceFitCell.Verdict, report: RuleReport) -> ProductFitChecking {
        { piece, layout, variant, _, _, itemID in
            PieceFitCell(
                variant: variant, pieceID: piece.id, itemID: itemID, verdict: verdict, layout: layout, report: report)
        }
    }

    /// Core's delta for `operations` on the setting's layout, computed here apart from `ProductResize`.
    static func expectedDelta(_ operations: [EditOperation], _ setting: Plan.Setting) throws -> ReportDelta {
        let resized = try #require(EditApplier.apply(operations, to: setting.layout, in: setting.room).layout)
        return ReportDelta(
            before: RuleCatalog.standard.evaluate(prepared: setting.room, layout: setting.layout),
            after: RuleCatalog.standard.evaluate(prepared: setting.room, layout: resized))
    }

    static func check(
        _ nearest: SuggestionCandidate, items: [String], _ setting: Plan.Setting, layout: Layout? = nil,
        fitCheck: @escaping ProductFitChecking = ProductPlanBuilder.standardFitCheck
    ) throws -> ProductResizeCheck {
        let layout = layout ?? setting.layout
        let members = try items.map { try #require(layout.item($0)) }
        return ProductResize.check(
            nearest: nearest, items: members, layout: layout, variant: "good", room: setting.room, profile: nil,
            fitCheck: fitCheck)
    }

    /// A sofa 2.6 m wide, as the plan first had it, reaches `side-table-1` in `good` and fits only after moving it
    /// (see `aRealResizeThatPushesTheSideTableIsRefused`), so the offered one is taller instead: 1.05 m, outside the
    /// height tolerance, over the same footprint.
    @Test func aResizeIsOfferedWithCoresDelta() throws {
        let setting = try Plan.setting()
        let sofa = try #require(setting.layout.item("sofa-1"))
        var product = Plan.product("tall", like: sofa)
        product.size = ProductSize(width: 2.2, depth: 0.95, height: 1.05, readFrom: .fields, heldOut: false)
        let nearest = try Self.nearest([product], for: sofa)
        let result = try Self.check(nearest, items: ["sofa-1"], setting)
        guard case .offered(let operations, let size, let delta) = result else {
            Issue.record("\(result)")
            return
        }
        let expected = ItemSize(width: 2.2, depth: 0.95, height: 1.05)
        #expect(operations == [.resize(itemID: "sofa-1", size: expected)])
        #expect(size == expected)
        #expect(delta == (try Self.expectedDelta(operations, setting)))
    }

    @Test func aResizeIsRefusedWhenPieceFitFails() throws {
        let setting = try Plan.setting()
        let sofa = try #require(setting.layout.item("sofa-1"))
        let nearest = try Self.nearest([Plan.product("huge", like: sofa, width: 4.5)], for: sofa)
        let result = try Self.check(nearest, items: ["sofa-1"], setting)
        guard case .refused(let words) = result else {
            Issue.record("\(result)")
            return
        }
        let cell = ProductPlanBuilder.standardFitCheck(
            SuggestionMatcher.transientPiece(for: nearest, item: sofa), setting.layout, "good", setting.room, nil,
            "sofa-1")
        guard case .doesNotFit(let finding) = cell.verdict else {
            Issue.record("\(cell.verdict)")
            return
        }
        #expect(words == PieceFitText.verdict(cell))
        #expect(words.contains(RuleCatalog.displayName(of: finding.ruleID)))
    }

    @Test func aResizeThatNeedsOthersMovedIsRefused() throws {
        let setting = try Plan.setting()
        let sofa = try #require(setting.layout.item("sofa-1"))
        let nearest = try Self.nearest([Plan.product("long", like: sofa, width: 2.6)], for: sofa)
        let moving = Self.stub(.fitsAfterMoving(itemIDs: ["side-table-1"], plainScore: 0.8), report: setting.report)
        let result = try Self.check(nearest, items: ["sofa-1"], setting, fitCheck: moving)
        guard case .refused(let words) = result else {
            Issue.record("\(result)")
            return
        }
        #expect(words.contains("side-table-1"))
    }

    /// With the real `PieceFit`, a 2.6 m sofa overlaps `side-table-1`; repair would move the table, so no offer.
    @Test func aRealResizeThatPushesTheSideTableIsRefused() throws {
        let setting = try Plan.setting()
        let sofa = try #require(setting.layout.item("sofa-1"))
        let nearest = try Self.nearest([Plan.product("long", like: sofa, width: 2.6)], for: sofa)
        let result = try Self.check(nearest, items: ["sofa-1"], setting)
        guard case .refused(let words) = result else {
            Issue.record("\(result)")
            return
        }
        #expect(words.hasPrefix("Fits after moving side-table-1"))
    }

    @Test func aRugMatchedAcrossResizesToItsOwnAxes() throws {
        let setting = try Plan.setting()
        let rug = try #require(setting.layout.item("rug-1"))
        #expect(rug.size.width == 3.1 && rug.size.depth == 2.2)
        var product = Plan.product("runner", like: rug)
        product.size = ProductSize(width: 2.2, depth: 3.8, height: 0.01, readFrom: .fields, heldOut: false)
        let nearest = try Self.nearest([product], for: rug)
        #expect(nearest.swapped)
        let fits = Self.stub(.fits(plainScore: 0.9), report: setting.report)
        let result = try Self.check(nearest, items: ["rug-1"], setting, fitCheck: fits)
        guard case .offered(let operations, let size, _) = result else {
            Issue.record("\(result)")
            return
        }
        let expected = ItemSize(width: 3.8, depth: 2.2, height: 0.01)
        #expect(operations == [.resize(itemID: "rug-1", size: expected)])
        #expect(size == expected)
    }

    /// A taller chair, 1.1 m outside the height tolerance, over the same footprints, so the two resizes together add
    /// no hard failure.
    @Test func aGroupResizesEveryItemInOneOffer() throws {
        let setting = try Plan.setting()
        let armchair = try #require(setting.layout.item("armchair-1"))
        var product = Plan.product("tall", like: armchair)
        product.size = ProductSize(width: 0.85, depth: 0.85, height: 1.1, readFrom: .fields, heldOut: false)
        let nearest = try Self.nearest([product], for: armchair)
        let fits = Self.stub(.fits(plainScore: 0.9), report: setting.report)
        let result = try Self.check(nearest, items: ["armchair-1", "reading-chair-1"], setting, fitCheck: fits)
        guard case .offered(let operations, let size, let delta) = result else {
            Issue.record("\(result)")
            return
        }
        let expected = ItemSize(width: 0.85, depth: 0.85, height: 1.1)
        #expect(
            operations == [
                .resize(itemID: "armchair-1", size: expected), .resize(itemID: "reading-chair-1", size: expected),
            ])
        #expect(size == expected)
        #expect(delta == (try Self.expectedDelta(operations, setting)))
    }

    @Test func aGroupIsRefusedWhenOneMemberDoesNotFit() throws {
        let setting = try Plan.setting()
        let armchair = try #require(setting.layout.item("armchair-1"))
        let nearest = try Self.nearest([Plan.product("wide", like: armchair, width: 1.2)], for: armchair)
        let report = setting.report
        let second: ProductFitChecking = { piece, layout, variant, _, _, itemID in
            PieceFitCell(
                variant: variant, pieceID: piece.id, itemID: itemID,
                verdict: itemID == "reading-chair-1" ? .itemLocked("reading-chair-1") : .fits(plainScore: 0.9),
                layout: layout, report: report)
        }
        let result = try Self.check(nearest, items: ["armchair-1", "reading-chair-1"], setting, fitCheck: second)
        guard case .refused(let words) = result else {
            Issue.record("\(result)")
            return
        }
        #expect(words == "reading-chair-1 is locked")
    }

    /// Two armchairs side by side, 5 cm apart, each `.fits` resized alone (stubbed), overlap once both are widened to
    /// 1.2 m: the combined layout adds a hard failure, so no offer.
    @Test func aGroupWhoseResizedMembersCollideIsRefused() throws {
        let setting = try Plan.setting()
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
        let before = RuleCatalog.standard.evaluate(prepared: setting.room, layout: layout)
        #expect(before.isValid)

        let nearest = try Self.nearest([Plan.product("wide", like: left, width: 1.2)], for: left)
        let fits = Self.stub(.fits(plainScore: 0.9), report: before)
        let result = try Self.check(nearest, items: ["chair-a", "chair-b"], setting, layout: layout, fitCheck: fits)
        guard case .refused(let words) = result else {
            Issue.record("\(result)")
            return
        }
        #expect(words.hasPrefix("The resized items fail: "))
        #expect(words.contains(RuleCatalog.displayName(of: "noOverlap")))
    }

    @Test func theBuilderSetsResizeOnlyOnTheNearestGap() throws {
        let setting = try Plan.setting()
        let sofa = try #require(setting.layout.item("sofa-1"))
        let armchair = try #require(setting.layout.item("armchair-1"))
        var tall = Plan.product("tall", like: sofa)
        tall.size = ProductSize(width: 2.2, depth: 0.95, height: 1.05, readFrom: .fields, heldOut: false)
        let products = [tall, Plan.product("chair", like: armchair, width: 0.83)]
        let plan = ProductPlanBuilder.build(setting.input(products), fitCheck: setting.stub().check)
        guard case .noneWithinTolerance = Plan.gap(plan, "sofa-1") else {
            Issue.record("\(Plan.summary(plan))")
            return
        }
        guard case .offered(let operations, _, _) = Plan.row(plan, "sofa-1")?.resize else {
            Issue.record("\(String(describing: Plan.row(plan, "sofa-1")?.resize))")
            return
        }
        #expect(operations == [.resize(itemID: "sofa-1", size: ItemSize(width: 2.2, depth: 0.95, height: 1.05))])
        #expect(Plan.proposal(plan, "armchair-1") != nil)
        for row in plan.rows where row.id != "sofa-1" {
            #expect(row.resize == nil, "\(row.id)")
        }

        // A `noneFits` gap row carries no offer.
        let failing = ProductPlanBuilder.build(
            setting.input([Plan.product("c1", like: armchair, width: 0.83)]),
            fitCheck: setting.stub(failing: ["c1"]).check)
        guard case .noneFits = Plan.gap(failing, "armchair-1") else {
            Issue.record("\(Plan.summary(failing))")
            return
        }
        #expect(Plan.row(failing, "armchair-1")?.resize == nil)
    }

    @Test func nothingIsAppliedByTheCheck() throws {
        let setting = try Plan.setting()
        let original = try fixtureCatalog.layout(room: "living-rect", variant: "good")
        let sofa = try #require(setting.layout.item("sofa-1"))
        let nearest = try Self.nearest([Plan.product("long", like: sofa, width: 2.6)], for: sofa)
        _ = try Self.check(nearest, items: ["sofa-1"], setting)
        #expect(setting.layout == original)
        #expect(setting.layout.item("sofa-1")?.size.width == 2.2)
    }
}
