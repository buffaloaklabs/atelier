import AtelierCore
import Testing

@testable import AtelierStudio

@Suite struct PieceSearchTests {
    private let lamp = Piece(
        id: "lumiere", name: "Made-up Lumière", maker: "Example Works", kind: .tableLamp,
        size: ItemSize(width: 0.3, depth: 0.3, height: 0.5), notes: "By the window", status: .owned)

    @Test(arguments: [
        ("", true), ("   ", true), ("lum", true), ("LUMIERE", true), ("table lamp", true), ("lamp example", true),
        ("sofa", false), ("lamp sofa", false), ("window", false),
    ])
    func everyWordIsLookedForInTheNameMakerAndKind(text: String, found: Bool) {
        #expect(PieceSearch.matches(lamp, text) == found)
    }

    @Test func anEmptyListSaysWhatWasLookedFor() {
        #expect(PieceSearch.emptyText(" ", chosenOnly: false) == "No pieces yet.")
        #expect(PieceSearch.emptyText("", chosenOnly: true) == "No chosen pieces yet.")
        #expect(PieceSearch.emptyText(" red  sofa ", chosenOnly: false) == "No pieces match “red sofa”.")
        #expect(PieceSearch.emptyText("sofa", chosenOnly: true) == "No chosen pieces match “sofa”.")
    }
}
