import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// `PieceForm`: a piece's fields in inches or centimeters, warnings for sizes unusual for the kind, and a model's
/// proposals marked until the owner confirms each (decision 308).
struct PieceFormTests {
    private func isClose(_ value: Double?, _ expected: Double) -> Bool {
        value.map { abs($0 - expected) < 1e-9 } ?? false
    }

    @Test func bareNumbersTakeTheFormsUnit() {
        var form = PieceForm(unit: .inches)
        form.set(.width, to: "84")
        #expect(isClose(form.meters(.width), 2.1336))
        form.setUnit(.centimeters)
        #expect(form.width == "213.4")
        #expect(isClose(form.meters(.width), 2.134))
        form.set(.depth, to: "94")
        #expect(isClose(form.meters(.depth), 0.94))
        form.setUnit(.inches)
        #expect(form.depth == "37")
    }

    @Test func lengthsWithUnitsParseInEitherUnit() {
        for unit in PieceForm.Unit.allCases {
            var form = PieceForm(unit: unit)
            form.set(.width, to: "7' 0\"")
            #expect(isClose(form.meters(.width), 2.1336))
            form.set(.width, to: "213 cm")
            #expect(isClose(form.meters(.width), 2.13))
            for text in ["wide", "0", "-3", "7 m", ""] {
                form.set(.width, to: text)
                #expect(form.meters(.width) == nil, "\(text)")
            }
        }
    }

    @Test func aProposedFieldBlocksSavingUntilConfirmed() {
        var form = PieceForm(unit: .inches)
        form.apply(
            PieceFormProposal(
                name: "Harbor Loveseat", maker: "Made-up Maker", kind: .loveseat,
                width: .init(meters: 1.6256, quote: "64\"W"), depth: nil, height: nil, productURL: nil, notes: nil,
                dropped: []))
        #expect(form.width == "64" && form.kind == .loveseat)
        form.set(.depth, to: "36")
        form.set(.height, to: "33")
        guard case .failure(let problems) = form.validated() else {
            Issue.record("saved a proposed field")
            return
        }
        #expect(Set(problems.fields) == [.name, .maker, .kind, .width])
        #expect(problems.byField[.width] == "Confirm the proposed value.")
        for field in [PieceForm.Field.name, .maker, .kind, .width] { form.confirm(field) }
        let draft = try? form.validated().get()
        #expect(draft?.size.width == 1.6256)
        #expect(draft?.name == "Harbor Loveseat" && draft?.kind == .loveseat)
    }

    @Test func typingOverAProposedFieldConfirmsIt() {
        var form = PieceForm(unit: .inches)
        form.apply(PieceFormProposal(name: "Harbor Loveseat", kind: .loveseat))
        #expect(form.proposed == [.name, .kind])
        form.set(.name, to: "Harbor Loveseat, Linen")
        form.setKind(.sofa)
        #expect(form.proposed.isEmpty)
        #expect(form.kind == .sofa)
    }

    @Test func aProposalKeepsFieldsItLacks() {
        var form = PieceForm(unit: .inches)
        form.set(.maker, to: "Made-up Maker")
        form.apply(PieceFormProposal(name: "Harbor Loveseat"))
        #expect(form.maker == "Made-up Maker" && form.proposed == [.name])
    }

    @Test func aLengthOutsideTheUsualRangeWarnsButSaves() {
        var form = PieceForm(unit: .inches)
        form.set(.name, to: "Tiny Sofa")
        form.setKind(.sofa)
        form.set(.width, to: "84 cm")
        form.set(.depth, to: "37")
        form.set(.height, to: "33")
        #expect(form.warnings.keys.sorted { $0.rawValue < $1.rawValue } == [.width])
        #expect(form.warnings[.width]?.hasPrefix("Narrower than the usual sofa") == true)
        #expect((try? form.validated().get()) != nil)
    }

    @Test func aProductURLMustBeAWebAddress() {
        var form = PieceForm(unit: .inches)
        form.set(.name, to: "Harbor Sofa")
        for (name, value) in [(PieceForm.Field.width, "84"), (.depth, "37"), (.height, "33")] {
            form.set(name, to: value)
        }
        for bad in ["example.com", "file:///x"] {
            form.set(.productURL, to: bad)
            guard case .failure(let problems) = form.validated() else {
                Issue.record("took \(bad)")
                continue
            }
            #expect(problems.fields == [.productURL])
        }
        form.set(.productURL, to: "https://example.com/p")
        #expect((try? form.validated().get())?.productURL == "https://example.com/p")
    }

    @Test func aPieceFillsTheForm() {
        let piece = Piece(
            id: "harbor-sofa", name: "Harbor Sofa", kind: .sofa,
            size: ItemSize(width: 2.134, depth: 0.94, height: 0.838), status: .chosen)
        let form = PieceForm(piece: piece, unit: .centimeters)
        #expect(form.width == "213.4" && form.depth == "94" && form.height == "83.8")
        #expect(form.status == .chosen && form.proposed.isEmpty)
    }

    @Test func theSampleProposalDecodes() throws {
        let url = repoRoot.appending(path: "Fixtures/pieces/sample-proposal.json")
        let proposal = try JSONDecoder().decode(PieceFormProposal.self, from: Data(contentsOf: url))
        #expect(proposal.kind == .loveseat && proposal.width?.quote == "64\"W")
    }

    @Test func anUnconfirmedHeightIsClearedOnlyByTypingOrConfirmingIt() {
        var piece = Piece(
            id: "sofa", name: "Sofa · Made-up Hall", kind: .sofa, size: ItemSize(width: 2.1, depth: 0.9, height: 0.85),
            status: .owned, heightUnconfirmed: true)
        var form = PieceForm(piece: piece, unit: .inches)
        #expect(form.heightUnconfirmed)
        form.set(.name, to: "Sofa")
        form.set(.width, to: "80")
        form.setUnit(.centimeters)
        #expect(form.heightUnconfirmed)
        if case .failure = form.validated() { Issue.record("an unconfirmed height must not block a save") }
        form.set(.height, to: "86")
        #expect(!form.heightUnconfirmed)
        form = PieceForm(piece: piece, unit: .inches)
        form.confirmHeight()
        #expect(!form.heightUnconfirmed)
        piece.heightUnconfirmed = nil
        #expect(!PieceForm(piece: piece, unit: .inches).heightUnconfirmed)
    }

    /// Confirm All clears every proposed mark and keeps each value as proposed; an unmeasured height stays for its own
    /// Confirm (decision 705).
    @Test func confirmAllConfirmsEveryProposedFieldAndKeepsTheirValues() {
        let piece = Piece(
            id: "sofa", name: "Sofa · Made-up Hall", kind: .sofa, size: ItemSize(width: 2.1, depth: 0.9, height: 0.85),
            status: .owned, heightUnconfirmed: true)
        var form = PieceForm(piece: piece, unit: .inches)
        form.apply(PieceFormProposal(name: "Made-up Sofa", maker: "Made-up Maker", kind: .loveseat))
        #expect(form.proposed == [.name, .maker, .kind])
        form.confirmAll()
        #expect(form.proposed.isEmpty)
        #expect(form.text(.name) == "Made-up Sofa" && form.kind == .loveseat)
        #expect(form.heightUnconfirmed)
    }
}
