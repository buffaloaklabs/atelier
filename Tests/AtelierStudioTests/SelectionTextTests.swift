import AtelierCore
import Testing

@testable import AtelierStudio

/// The selection in the review's words (decision 542).
struct SelectionTextTests {
    static let snowAndWalnut = ProductSelection(
        options: [
            SelectedOption(name: nil, value: "Made-Up Snow", role: .fabric),
            SelectedOption(name: nil, value: "Right Hand Facing Chaise", role: .configuration),
            SelectedOption(name: "Pick your legs", value: "Walnut", role: .legs),
        ], handedness: .right, variantSKU: nil, variantURL: nil, sources: [.selectionLine])

    @Test func aFullSelectionIsOneLine() {
        #expect(
            SelectionText.lines(Self.snowAndWalnut, kind: .sectional)
                == ["Selected: Made-Up Snow · Right Hand Facing Chaise · Walnut"])
    }

    @Test func selectionLinesSayWhatWasNotRead() {
        let fabricOnly = ProductSelection(
            options: [SelectedOption(name: "Fabric", value: "Made-Up Moss", role: .fabric)], handedness: nil,
            variantSKU: nil, variantURL: nil, sources: [.controls])
        #expect(
            SelectionText.lines(fabricOnly, kind: .sofa) == [
                "Selected: Made-Up Moss", "The page did not say which legs.",
                "The page did not say which configuration.",
            ])
        #expect(SelectionText.lines(fabricOnly, kind: .armchair).last == "The page did not say which legs.")
        #expect(SelectionText.lines(fabricOnly, kind: .floorLamp) == ["Selected: Made-Up Moss"])
    }

    @Test func noSelectionSaysNothing() {
        #expect(SelectionText.lines(nil, kind: .sofa).isEmpty)
    }
}
