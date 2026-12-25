import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The product plan in words (decision 1229).
struct ProductPlanTextTests {
    static func usd(_ amount: Decimal) -> Money { Money(amount: amount, currency: "USD") }

    static func total(
        amount: Decimal = 0, unpriced: Int = 0, withoutProposal: Int = 0, expired: Int = 0, owned: Int = 0,
        budget: Money? = nil
    ) -> ProductPlanTotal {
        let excess = budget.flatMap { amount > $0.amount ? usd(amount - $0.amount) : nil }
        return ProductPlanTotal(
            amount: usd(amount), proposed: usd(amount), pieces: usd(0), unpricedItems: unpriced,
            itemsWithoutProposal: withoutProposal, expiredProposals: expired, ownedItems: owned, budget: budget,
            excess: excess)
    }

    static func row(
        _ ids: [String] = ["sofa-1"], kind: FurnitureKind = .sofa, content: ProductPlanRow.Content
    ) -> ProductPlanRow {
        ProductPlanRow(
            itemIDs: ids, kind: kind, itemSize: ItemSize(width: 2.1336, depth: 0.9652, height: 0.8382),
            content: content)
    }

    static func gapRow(_ gap: ProductPlanGap, kind: FurnitureKind = .sofa) -> ProductPlanRow {
        row(kind: kind, content: .gap(gap))
    }

    @Test func summaryReadsCoveredOfItemsAndTheTotal() {
        let product = SuggestionMatcherTests.product("a")
        let candidate = SuggestionTextTests.candidate(product)
        let proposal = ProductProposal(
            chosen: candidate, alternates: [], isPinned: false, isExpired: false, credits: [:])
        let plan = ProductPlan(
            variant: "good",
            rows: [
                Self.row(["sofa-1"], content: .proposal(proposal)),
                Self.row(["armchair-1", "reading-chair-1"], kind: .armchair, content: .proposal(proposal)),
                Self.row(["rug-1"], kind: .rug, content: .gap(.noneOfKind)),
            ],
            notCovered: ["tv-1"], stalePins: [:], total: Self.total(amount: 6240))
        #expect(ProductPlanText.summary(plan) == "Products: 3 of 4 items, $6,240")
        #expect(ProductPlanText.total(Self.total(amount: 6240)) == "$6,240")
        #expect(ProductPlanText.total(Self.total(amount: Decimal(string: "1899.5")!)) == "$1,899.50")
    }

    @Test func totalNotesSayWhatWasLeftOut() {
        #expect(ProductPlanText.totalNotes(Self.total()) == [])
        #expect(
            ProductPlanText.totalNotes(Self.total(unpriced: 1, owned: 1)) == [
                "1 item you own is left out of the total.", "1 item has no current price.",
            ])
        #expect(ProductPlanText.totalNotes(Self.total(owned: 2)) == ["2 items you own are left out of the total."])
        #expect(
            ProductPlanText.totalNotes(Self.total(unpriced: 1, withoutProposal: 1, expired: 1)) == [
                "1 item has no current price.", "1 item has no proposal.",
                "1 proposal has expired and is left out of the total.",
            ])
        #expect(
            ProductPlanText.totalNotes(Self.total(unpriced: 3, withoutProposal: 2, expired: 2)) == [
                "3 items have no current price.", "2 items have no proposal.",
                "2 proposals have expired and are left out of the total.",
            ])
        #expect(ProductPlanText.budget(Self.total(amount: 6240)) == nil)
        #expect(
            ProductPlanText.budget(Self.total(amount: 6240, budget: Self.usd(5500)))
                == "$740 over the room's budget of $5,500")
        #expect(
            ProductPlanText.budget(Self.total(amount: 5240, budget: Self.usd(5500)))
                == "$260 under the room's budget of $5,500")
        #expect(
            ProductPlanText.budget(Self.total(amount: 5500, budget: Self.usd(5500)))
                == "At the room's budget of $5,500")
        #expect(ProductPlanText.count(Self.row(content: .gap(.noneOfKind))) == nil)
        #expect(ProductPlanText.count(Self.row(["a", "b"], content: .gap(.noneOfKind))) == "× 2")
        #expect(ProductPlanText.resizeButton == "Resize to Fit It")
        #expect(ProductPlanText.catalogsHint == "Settings › Catalogs")
    }

    @Test func everyGapHasItsWords() {
        func words(_ gap: ProductPlanGap, kind: FurnitureKind = .sofa) -> String {
            ProductPlanText.gap(gap, row: Self.gapRow(gap, kind: kind))
        }
        #expect(
            words(.noneOfKind, kind: .floorLamp)
                == "The installed catalogs hold no floor lamps. Add one in Settings › Catalogs.")
        #expect(words(.noneOfKind) == "The installed catalogs hold no sofas. Add one in Settings › Catalogs.")
        #expect(words(.itemLocked) == "sofa-1 is locked. Unlock it to see products that fit.")
        #expect(words(.noneFits(checked: 12)) == "None of the 12 closest products fits this layout.")
        let nearest = SuggestionTextTests.candidate(
            SuggestionMatcherTests.product("wide", width: 2.1336 + 0.0508, depth: 0.9652, height: 0.8382))
        #expect(
            words(.noneWithinTolerance(nearest: nearest))
                == "No product is close to this size. The nearest is Made-Up wide, 2″ wider.")
        #expect(
            words(.sizesUnknown(count: 3))
                == "3 products of this kind have no size yet. Open Products in the studio to read their sizes.")
        #expect(
            words(.sizesUnknown(count: 1))
                == "1 product of this kind has no size yet. Open Products in the studio to read its size.")
        var hidden = SuggestionHiddenCounts()
        hidden.ofKind = 4
        hidden.sizeMismatch = 2
        hidden.offStyle = 1
        #expect(
            words(.filteredOut(hidden, expired: 1))
                == "Every product of this kind is hidden: 2 in another size, 1 off the style, 1 expired.")
        #expect(
            words(.filteredOut(SuggestionHiddenCounts(), expired: 2))
                == "Every product of this kind is hidden: 2 expired.")
    }

    /// A refusal may read "Fits after moving …", which alone would seem an offer.
    @Test func aRefusedResizeSaysItIsNotOffered() {
        #expect(
            ProductPlanText.resizeRefused("Fits after moving side-table-1 · 0.84")
                == "Not offered: Fits after moving side-table-1 · 0.84")
    }

    @Test func anOfferedResizeSaysItsSizeAndTheScore() throws {
        let room = try PreparedRoom(fixtureCatalog.room("living-rect"))
        let report = RuleCatalog.standard.evaluate(
            prepared: room, layout: try fixtureCatalog.layout(room: "living-rect", variant: "good"))
        var delta = ReportDelta(before: report, after: report)
        let size = ItemSize(width: 2.1336, depth: 0.9144, height: 0.8128)
        delta.scoreBefore = 0.81
        delta.scoreAfter = 0.77
        #expect(
            ProductPlanText.resizeOffer(size: size, delta: delta)
                == "Resizes to 7′ 0″ × 3′ 0″ × 2′ 8″; the score goes from 0.81 to 0.77.")
        delta.scoreAfter = 0.812
        #expect(ProductPlanText.resizeOffer(size: size, delta: delta).hasSuffix("; the score stays 0.81."))
    }

    @Test func importAllAsksWithItsCount() {
        #expect(ProductPlanText.importAllQuestion(9) == "Start 9 imports?")
        #expect(
            ProductPlanText.importAllMessage(9)
                == "Each reads its product's page, at most three at a time. A model to be generated is priced and asked "
                + "for before any payment.")
        // Each page read also asks the reading model once; a saved piece is judged only with a judge model chosen.
        #expect(
            ProductPlanText.importAllMessage(9, asksModel: true)
                == "Each reads its product's page, at most three at a time, and asks the reading model about it once. A "
                + "model to be generated is priced and asked for before any payment.")
        #expect(
            ProductPlanText.importAllMessage(9, asksModel: true, judgesStyle: true)
                == "Each reads its product's page, at most three at a time, and asks the reading model about it once. "
                + "Each piece you save then has its style judged by the judge model once. A model to be generated is "
                + "priced and asked for before any payment.")
        #expect(ProductPlanText.importAllQuestion(1) == "Start 1 import?")
        #expect(ProductPlanText.importAllMessage(1).hasPrefix("It reads its product's page. A model"))
        #expect(
            ProductPlanText.importAllMessage(1, asksModel: true)
                .hasPrefix("It reads its product's page and asks the reading model about it once."))
    }

    @Test func aPinDeletedNamesItsProductAndItem() {
        #expect(
            ProductPlanText.pinRemoved(product: "Made-Up Sofa", itemID: "sofa-1", isListed: true)
                == "Made-Up Sofa is no longer pinned to sofa-1: it does not fit there.")
        #expect(
            ProductPlanText.pinRemoved(product: "MU-0001", itemID: "sofa-1", isListed: false)
                == "MU-0001 is no longer pinned to sofa-1: no installed catalog lists it.")
    }

    /// Only the open view, reading sizes on its own, says that it does (decision 1235).
    @Test func unknownSizesSayTheyAreReadOnlyWhileTheyAre() {
        let row = Self.gapRow(.sizesUnknown(count: 3))
        #expect(
            ProductPlanText.gap(.sizesUnknown(count: 3), row: row, readsSizes: true)
                == "3 products of this kind have no size yet. Their sizes are read while this view is open.")
        #expect(
            ProductPlanText.gap(.sizesUnknown(count: 1), row: row, readsSizes: true)
                == "1 product of this kind has no size yet. Its size is read while this view is open.")
    }

    /// With reads on their own off, the words do not say sizes are being read.
    @Test func unknownSizesSayHowToReadThemWhenNothingDoes() {
        let row = Self.gapRow(.sizesUnknown(count: 3))
        #expect(
            ProductPlanText.gap(.sizesUnknown(count: 3), row: row, readsSizes: false)
                == "3 products of this kind have no size yet. Read Size from Page reads one at a time.")
        #expect(
            ProductPlanText.gap(.sizesUnknown(count: 1), row: row, readsSizes: false)
                == "1 product of this kind has no size yet. Read Size from Page reads it.")
    }
}
