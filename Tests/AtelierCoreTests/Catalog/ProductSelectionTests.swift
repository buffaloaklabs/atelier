import Foundation
import Testing

@testable import AtelierCore

/// The variant a person chose on a product page, and which hand it is (decision 541).
struct ProductSelectionTests {
    @Test(arguments: [
        ("Right Hand Facing Chaise", Handedness.right), ("left-hand facing", .left), ("LAF Sectional", .left),
        ("RHF chaise", .right), ("Chaise on Left", .left), ("chaise on the right", .right),
        ("Left-Arm Facing Loveseat", .left), ("right side chaise", .right), ("Left Facing", .left),
        ("Made-Up Sectional - Right Hand Facing Chaise / 24.5\" (Regular) / Grade 20", .right),
        ("Chaise left", .left),
    ])
    func readsHandWords(text: String, hand: Handedness) {
        #expect(Handedness.read(text) == hand)
    }

    @Test(arguments: [
        "Only 2 left in stock", "Right for small spaces", "left", "Left and right chaise available", "",
        "Left or right facing chaise", "Leftover fabric", "Copyright 2026",
    ])
    func handWordsInOrdinaryTextAreNotAHand(text: String) {
        #expect(Handedness.read(text) == nil)
    }

    @Test func handWords() {
        #expect(Handedness.left.opposite == .right)
        #expect(Handedness.right.words == "Right-hand")
        #expect(Handedness.left.words == "Left-hand")
    }

    static let selection = ProductSelection(
        options: [
            SelectedOption(name: "Cover", value: "Made-Up Snow", role: .fabric),
            SelectedOption(name: nil, value: "Right Hand Facing Chaise", role: .configuration),
            SelectedOption(name: "Legs", value: "Walnut", role: .legs),
        ], handedness: .right, variantSKU: "made-up-right-g20", variantURL: nil, sources: [.variant, .selectionLine])

    @Test func selectionSummaryJoinsValues() {
        let selection = Self.selection
        #expect(selection.summary == "Made-Up Snow · Right Hand Facing Chaise · Walnut")
        #expect(selection.legs?.value == "Walnut")
        #expect(selection.fabric?.value == "Made-Up Snow")
    }

    @Test func selectionRoundTrips() throws {
        let data = try ContractCoding.encoder.encode(Self.selection)
        #expect(try ContractCoding.decoder.decode(ProductSelection.self, from: data) == Self.selection)
        #expect(!String(decoding: data, as: UTF8.self).contains("variantURL"))
    }

    @Test func pieceAndEntryKeepTheSelection() throws {
        var piece = PieceTests.harbor
        piece.selection = Self.selection
        piece.mirrored = true
        piece.finishes = [
            AppliedFinish(
                part: .legs, optionValue: "Walnut", color: LabColor(l: 30, a: 9, b: 18),
                source: .builtIn(name: "walnut"))
        ]
        let list = PieceList(pieces: [piece])
        let data = try ContractCoding.encoder.encode(list)
        #expect(try ContractCoding.decoder.decode(PieceList.self, from: data) == list)
        #expect(try list.validated() == list)

        var entry = CatalogEntryTests.sample()
        entry.selection = Self.selection
        entry.modelHand = .left
        let entryData = try ContractCoding.encoder.encode(entry)
        #expect(try ContractCoding.decoder.decode(CatalogEntry.self, from: entryData) == entry)
        #expect(try entry.validated() == entry)
    }

    @Test func validationRefusesAnEmptyOptionAndALightnessOutOfRange() {
        var piece = PieceTests.harbor
        piece.selection = ProductSelection(
            options: [SelectedOption(name: nil, value: " ", role: .other)], handedness: nil, variantSKU: nil,
            variantURL: nil, sources: [])
        piece.finishes = [
            AppliedFinish(
                part: .upholstery, optionValue: "", color: LabColor(l: 120, a: 0, b: 0), source: .swatch(url: "x"))
        ]
        do {
            _ = try PieceList(pieces: [piece]).validated()
            Issue.record("validated")
        } catch {
            let paths = Set(error.issues.map(\.path))
            #expect(
                paths == [
                    "/pieces/0/selection/options/0/value", "/pieces/0/finishes/0/optionValue",
                    "/pieces/0/finishes/0/color/l",
                ])
        }
    }
}
