import AtelierCore
import Testing

@testable import AtelierStudio

/// A piece's name shortened for a plan's label (decision 1886).
struct PlanPieceNamesTests {
    @Test(arguments: [
        ("Harbor Sofa", nil, "Harbor Sofa"),
        ("Example Works Harbor Sofa", "Example Works", "Example Works Harbor Sofa"),
        ("HARBOR Coffee table - walnut veneer 70 7/8x23 1/4 \"", "Example Works", "HARBOR Coffee table"),
        ("Gull Pendant (26\"–32\")", nil, "Gull Pendant"),
        ("Made-up Toy Box, Retro Wooden Look Storage Chest", nil, "Made-up Toy Box"),
        ("example works Colorful Diamond Rug for Halls", "Example Works", "Colorful Diamond Rug for…"),
        ("Example Works", "Example Works", "Example Works"),
        ("Supercalifragilisticexpialidocious", nil, "Supercalifragilisticexpiali…"),
        ("Two  spaces\nand a line", nil, "Two spaces and a line"),
    ])
    func aNameIsShortenedForAPlan(name: String, maker: String?, expected: String) {
        let label = PlanPieces.label(name: name, maker: maker)
        #expect(label == expected)
        #expect(label.count <= PlanPieces.longestName)
    }
}
