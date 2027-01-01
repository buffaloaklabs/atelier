import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

@Suite("SuggestionAccessories")
struct SuggestionAccessoriesTests {
    @Test(arguments: [
        "Example Throw Pillow, Gray, 18\" x 18\"", "Slipcover: The Example Sofa", "Example Linen Duvet Cover - Queen",
        "Example Sheet Set (5 pcs) – White", "Example Outdoor Lounge Chair Cover at Made-up Store",
        "Example Side Chair Seat Cushion Replacement", "Example Rug Swatch", "Example Wool Throw", "Example Rug Pad",
        "Example Mattress Topper", "Example Bench Cushion with Ties", "PILLOWS", "Example Floral Print Throw Pillow",
        "Example Lumbar Pillow - Sofa in Hemp Blend",
        "Example Quilt and Sham Set", "Example Twin/Full Quilt", "Example Duvet Cover Set",
        "Example Pillow Cover 20x20",
        "Example Rug Pad 8x10", "Example Throw Blanket 50 x 60", "Example Fitted Sheet",
        "Example Throw Pillow Set of 2",
    ]) func aNameThatEndsInAnAccessoryIsOne(name: String) {
        #expect(SuggestionAccessories.isAccessory(name))
        #expect(SuggestionKindTable.reading(name: name, category: "Furniture > Sofas") == .notFurniture)
    }

    @Test(arguments: [
        "Example Side Chair with Seat Cushion", "Example Blanket Chest", "Example Slipcover Sofa, Ivory",
        "Example Slipcovered Bed", "Example Sofa", "Example Pillow Top Ottoman", "Example Floor Cushion",
        "Example Cushion Back Loveseat - Throw Pillows Included", "Example Bench and Cushion",
        "Example Sofa in a Cover",
        "Example Dining Set", "", " - ", ", Gray",
        "Example's Throw - Mist Rug", "Example Quilt – Oak Coffee Table", "Example Bench & Cushion",
        "Example Sofa + 2 Pillows", "Example Pillow and Blanket Storage Ottoman",
        "Example Pillow/Blanket Storage Bench", "Example Quilt and Blanket Rack", "Example Chair without Cushion",
        "Example Sofa Including Pillows", "Example Sofa plus Pillows", "Example Ottoman No Cushion",
        "Example Chair w/ Cushion", "Example Pouf Cushion", "Example Set", "20 x 20",
    ]) func anyOtherNameIsReadByItsCategory(name: String) {
        #expect(!SuggestionAccessories.isAccessory(name))
        #expect(SuggestionKindTable.reading(name: name, category: "Furniture > Sofas") == .kind(.sofa))
    }

    @Test func aCategoryOfAccessoriesMakesOneWhateverTheName() {
        for category in [
            "Slipcover", "Bed & Bath > Sheets & Sheet Sets", "Pillows & Throws", "Example > Swatches",
            "Throws, Pillows & Quilts",
        ] {
            #expect(
                SuggestionKindTable.reading(name: "Example Bed", category: category) == .notFurniture, "\(category)")
        }
        for category in [
            "Rugs & Throws", "Throws > Beds", "Bedding & Furniture", "", ">", "Pillows, Beds & Throws",
            "Cushions, Poufs & Ottomans", "Bedding, Beds", "Bedding | Beds", "Bedding: Beds", "Bedding - Beds",
        ] {
            #expect(!SuggestionAccessories.isAccessory("Example Bed", category: category), "\(category)")
        }
    }

    @Test func aSeatFiledWithCushionsIsNotOne() {
        for name in ["Example Floor Cushion", "Example Pouf, Gray", "Example Slipcovered Sofa"] {
            #expect(!SuggestionAccessories.isAccessory(name, category: "Cushions & Slipcovers"), "\(name)")
        }
        #expect(SuggestionAccessories.isAccessory("Example Ottoman Only", category: "Slipcovers"))
    }

    @Test func wallArtKeepsItsKindWhateverItsTitle() {
        #expect(!SuggestionAccessories.isAccessory("Example Magazine Cover", category: "Art Prints"))
        #expect(!SuggestionAccessories.isAccessory("Example Quilt", category: "Posters"))
        #expect(SuggestionAccessories.isAccessory("Example Throw", category: "Wall Art & Decor > Throw Blankets"))
        #expect(!SuggestionAccessories.isAccessory("Example Quilt", category: "Decor > Wall Art"))
        #expect(!SuggestionAccessories.isAccessory("Example Throw - Framed Print", category: "Decor"))
        #expect(!SuggestionAccessories.isAccessory("Example Magazine Cover", category: "Framed Prints"))
        #expect(SuggestionAccessories.isAccessory("Example Quilt", category: "Decor"))
    }
}
