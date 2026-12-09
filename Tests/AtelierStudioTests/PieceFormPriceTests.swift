import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The piece form's price and a piece's catalog entry (decision 431).
struct PieceFormPriceTests {
    private func filledForm() -> PieceForm {
        var form = PieceForm()
        form.set(.name, to: "Made-Up Lounge Chair")
        form.set(.width, to: "33")
        form.set(.depth, to: "38")
        form.set(.height, to: "32")
        return form
    }

    @Test func proposedPriceMustBeConfirmed() throws {
        var form = filledForm()
        form.apply(PieceFormProposal(price: .init(money: Money(amount: 1899, currency: "USD"), quote: "$1,899")))
        #expect(form.price == "$1,899.00")
        guard case .failure(let problems) = form.validated() else {
            Issue.record("validated with a proposed price")
            return
        }
        #expect(problems.byField[.price] == PieceFormProblems.confirmProposed)
        form.confirm(.price)
        let draft = try form.validated().get()
        #expect(draft.price == Money(amount: 1899, currency: "USD"))
    }

    @Test func aPriceThatDoesNotReadIsAProblem() {
        var form = filledForm()
        form.set(.price, to: "about twenty")
        guard case .failure(let problems) = form.validated() else {
            Issue.record("validated")
            return
        }
        #expect(problems.byField[.price] == "Not a price.")
        form.set(.price, to: "")
        #expect((try? form.validated().get())?.price == nil)
    }

    @Test func aPiecesPriceFillsTheForm() {
        var piece = Piece(
            id: "chair", name: "Chair", kind: .armchair, size: ItemSize(width: 0.8, depth: 0.9, height: 0.8),
            status: .considering)
        piece.price = Money(amount: 120, currency: "USD")
        #expect(PieceForm(piece: piece, unit: .inches).price == "$120.00")
    }

    @Test func updateKeepsCatalogEntryID() throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let catalog = PieceCatalog(url: root.appending(path: "pieces"))
        let added = try catalog.add(
            PieceDraft(
                name: "Made-Up Lounge Chair", kind: .armchair, size: ItemSize(width: 0.84, depth: 0.97, height: 0.82),
                price: Money(amount: 1899, currency: "USD"),
                catalogEntryID: "harbor-pine-made-up-lounge-chair-0123456789"))
        #expect(added.catalogEntryID == "harbor-pine-made-up-lounge-chair-0123456789")
        var changed = added
        changed.catalogEntryID = nil
        changed.name = "Renamed Chair"
        try catalog.update(changed)
        let stored = try #require(try catalog.piece(added.id))
        #expect(stored.catalogEntryID == "harbor-pine-made-up-lounge-chair-0123456789")
        #expect(stored.price == Money(amount: 1899, currency: "USD"))
        #expect(stored.name == "Renamed Chair")
    }
}
