import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// Whether a listing's model is mirrored to the hand chosen on its page, and what the placing step says of its hand
/// (decision 545).
struct FinishPlanTests {
    static let right = SelectionPhotoMatchTests.rightSnowWalnut

    @Test func mirrorsWhenTheHandsDiffer() {
        #expect(FinishPlan.mirror(selectionHand: .right, modelHand: .left, kind: .sectional) == (true, nil))
        #expect(FinishPlan.mirror(selectionHand: .left, modelHand: .right, kind: nil) == (true, nil))
        #expect(FinishPlan.mirror(selectionHand: .right, modelHand: .right, kind: .sectional) == (false, nil))
    }

    @Test func doesNotMirrorWhenEitherHandIsUnknown() {
        #expect(
            FinishPlan.mirror(selectionHand: .right, modelHand: nil, kind: .sectional)
                == (false, "Drawing Room does not know which hand the model shows; use Mirror if it is wrong."))
        #expect(
            FinishPlan.mirror(selectionHand: nil, modelHand: .left, kind: .sectional)
                == (false, "The page did not say which hand."))
        #expect(
            FinishPlan.mirror(selectionHand: nil, modelHand: nil, kind: .sectional)
                == (false, "The page did not say which hand."))
        // A kind that comes in no hand says nothing of it.
        #expect(FinishPlan.mirror(selectionHand: nil, modelHand: nil, kind: .coffeeTable) == (false, nil))
    }

    @Test func handLineWords() {
        #expect(
            SelectionText.handLine(selection: Self.right, modelHand: .right, mirrored: false, kind: .sectional)
                == "Right-hand chaise.")
        #expect(
            SelectionText.handLine(selection: Self.right, modelHand: .left, mirrored: true, kind: .sectional)
                == "Right-hand chaise, mirrored from the left-hand model.")
        #expect(
            SelectionText.handLine(selection: Self.right, modelHand: .left, mirrored: false, kind: .sectional)
                == "Shows a left-hand chaise; the page chose right-hand.")
        #expect(
            SelectionText.handLine(selection: Self.right, modelHand: nil, mirrored: false, kind: .sectional)
                == "Right-hand chosen; the model's hand is not known.")
        #expect(
            SelectionText.handLine(selection: Self.right, modelHand: nil, mirrored: true, kind: .sectional)
                == "Right-hand chosen; the model's hand is not known, and it is mirrored.")
        #expect(
            SelectionText.handLine(selection: nil, modelHand: nil, mirrored: false, kind: .sectional)
                == "Hand not known.")
        #expect(SelectionText.handLine(selection: nil, modelHand: nil, mirrored: false, kind: .coffeeTable) == nil)
        #expect(
            SelectionText.handLine(selection: nil, modelHand: nil, mirrored: true, kind: .coffeeTable) == "Mirrored.")
        #expect(
            SelectionText.handLine(selection: nil, modelHand: .left, mirrored: true, kind: .sectional)
                == "Shows a right-hand model, mirrored.")
    }

    // MARK: Finishes (decision 547)

    private static let swatch = URL(string: "https://img.example.com/swatches/made-up-snow.jpg")!
    private static let photo = URL(string: "https://img.example.com/p/made-up-sofa-snow.jpg")!

    private static func listing(swatches: [URL]?, swatchMeters: Double? = nil) -> ProductListing {
        ProductListing(
            photos: [URL(string: "https://img.example.com/p/made-up-sofa-slate.jpg")!, photo],
            productURL: "https://shop.example.com/p/made-up-sofa",
            selection: right,
            photoTexts: [
                "https://img.example.com/p/made-up-sofa-slate.jpg": "Made-up sofa in Made-Up Slate",
                photo.absoluteString: "Made-up sofa in Made-Up Snow",
            ], swatches: swatches, swatchMeters: swatchMeters)
    }

    /// A Cylindo viewer's model is made in the page's fabric and legs, so nothing is finished and one sentence says
    /// so (decision 858).
    @Test func theMakersOwnModelIsNotFinished() {
        let choice = FinishPlan.finishes(
            selection: Self.right, listing: Self.listing(swatches: [Self.swatch]), kind: .sectional,
            makersOwnModel: true)
        #expect(choice == FinishPlan.Choice(sentences: [FinishPlan.makersOwnModelSentence]))
        #expect(
            FinishPlan.makersOwnModelSentence == "The model is the maker's own, in the fabric and legs the page shows.")
        #expect(FinishPlan.finishes(selection: nil, listing: nil, makersOwnModel: true) == FinishPlan.Choice())
    }

    @Test func theSwatchIsPreferredToAPhoto() {
        let withSwatch = FinishPlan.finishes(selection: Self.right, listing: Self.listing(swatches: [Self.swatch]))
        #expect(withSwatch.fabric == .swatch(Self.swatch) && withSwatch.sentences.isEmpty)
        #expect(
            FinishPlan.line(.upholstery, choice: withSwatch)
                == "Fabric: Made-Up Snow, from the page's swatch, at an assumed 4″ across.")
        let stated = FinishPlan.finishes(
            selection: Self.right, listing: Self.listing(swatches: [Self.swatch], swatchMeters: 0.1524))
        #expect(
            FinishPlan.line(.upholstery, choice: stated)
                == "Fabric: Made-Up Snow, from the page's swatch, at 6″ across.")
        // With no swatch, the photo whose words name the fabric, not the other fabric's.
        let withPhoto = FinishPlan.finishes(selection: Self.right, listing: Self.listing(swatches: nil))
        #expect(withPhoto.fabric == .photo(Self.photo))
        #expect(
            FinishPlan.line(.upholstery, choice: withPhoto)
                == "Fabric: Made-Up Snow, a woven stand-in in the color of a photo of it (approximate).")
        #expect(withPhoto.legs?.name == "walnut")
        #expect(FinishPlan.line(.legs, choice: withPhoto) == "Legs: built-in walnut (approximate).")
        #expect(withPhoto.parts == [.upholstery, .legs])
    }

    @Test func unknownFinishIsSaidNotGuessed() {
        let selection = ProductSelection(
            options: [
                SelectedOption(name: "Cover", value: "Made-Up Moss", role: .fabric),
                SelectedOption(name: "Legs", value: "Made-Up Driftwood", role: .legs),
            ], handedness: nil, variantSKU: nil, variantURL: nil, sources: [.controls])
        let choice = FinishPlan.finishes(selection: selection, listing: nil)
        #expect(choice.parts.isEmpty)
        #expect(
            choice.sentences == [
                "The page shows no swatch or photo of the fabric, Made-Up Moss, so the model keeps its own.",
                "The page's leg finish, Made-Up Driftwood, is not one Drawing Room knows; the legs keep the model's color.",
            ])
        let noFabric = ProductSelection(
            options: [SelectedOption(name: nil, value: "Right Hand Facing Chaise", role: .configuration)],
            handedness: .right, variantSKU: nil, variantURL: nil, sources: [.controls])
        #expect(
            FinishPlan.finishes(selection: noFabric, listing: nil).sentences == ["The page did not say which fabric."])
        #expect(FinishPlan.finishes(selection: nil, listing: nil) == FinishPlan.Choice(sentences: []))
    }

    /// A fabric is offered only for a kind that may be upholstered; a table's "Color" naming a built-in finish is its
    /// legs' (decision 555).
    @Test func aTableIsOfferedNoFabric() {
        let table = ProductSelection(
            options: [SelectedOption(name: "Color", value: "Walnut", role: .fabric)], handedness: nil,
            variantSKU: nil, variantURL: nil, sources: [.controls])
        let choice = FinishPlan.finishes(
            selection: table, listing: Self.listing(swatches: [Self.swatch]), kind: .coffeeTable)
        #expect(choice.parts == [.legs] && choice.fabric == nil && choice.legsValue == "Walnut")
        #expect(choice.sentences.isEmpty)
        let sofa = FinishPlan.finishes(
            selection: Self.right, listing: Self.listing(swatches: [Self.swatch]), kind: .sofa)
        #expect(sofa.parts == [.upholstery, .legs])
        let named = ProductSelection(
            options: [SelectedOption(name: "Color", value: "Made-Up Moss", role: .fabric)], handedness: nil,
            variantSKU: nil, variantURL: nil, sources: [.controls])
        #expect(FinishPlan.finishes(selection: named, listing: nil, kind: .sideTable) == FinishPlan.Choice())
    }

    /// A value naming a fabric or a material never takes the legs' role (decision 555).
    @Test func aMaterialIsNeverTheLegs() {
        #expect(SelectionReader.role(name: nil, value: "Walnut Velvet") != .legs)
        #expect(SelectionReader.role(name: "Finish", value: "Ebony Bouclé") != .legs)
        #expect(SelectionReader.role(name: nil, value: "Walnut") == .legs)
    }

    @Test func theFinishesSavedAreThoseBaked() throws {
        let choice = FinishPlan.finishes(selection: Self.right, listing: Self.listing(swatches: [Self.swatch]))
        let model = URL(fileURLWithPath: "/made-up/working.usdz")
        let color = LabColor(l: 80, a: 1, b: 8)
        let both = FinishedModel(
            working: model, full: nil, mirrored: false, recolored: [.upholstery, .legs], fabricColor: color)
        let applied = FinishPlan.applied(choice, finished: both)
        #expect(
            applied == [
                AppliedFinish(
                    part: .upholstery, optionValue: "Made-Up Snow", color: color,
                    source: .swatch(url: Self.swatch.absoluteString)),
                AppliedFinish(
                    part: .legs, optionValue: "Walnut", color: try #require(BuiltInFinish.match("walnut")).color,
                    source: .builtIn(name: "walnut")),
            ])
        let legsOnly = FinishedModel(working: model, full: nil, mirrored: false, recolored: [.legs])
        #expect(FinishPlan.applied(choice, finished: legsOnly).map(\.part) == [.legs])
    }
}
