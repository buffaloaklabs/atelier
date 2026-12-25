#if os(macOS)
    import AtelierCore
    import AtelierStudio
    import Foundation
    import Testing

    @testable import AtelierStudioUI

    @MainActor
    struct PieceRowTests {
        @Test func aPiecesRowIsReadWhole() {
            let piece = Piece(
                id: "made-up-sofa", name: "Made-up Sofa", kind: .sofa,
                size: ItemSize(width: 2.1336, depth: 0.9144, height: 0.8382), status: .chosen)
            #expect(
                PieceText.spoken(piece, placements: "Not placed", modelNote: nil)
                    == "Made-up Sofa, sofa, chosen, 7 feet by 3 feet by 2 feet 9 inches, Not placed")
        }
    }
#endif
