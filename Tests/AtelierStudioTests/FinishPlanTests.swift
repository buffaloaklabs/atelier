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
}
