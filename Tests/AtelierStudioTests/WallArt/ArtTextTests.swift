import Testing

@testable import AtelierStudio

/// The wall art sheet's words (decision 1196).
struct ArtTextTests {
    @Test func aspectWordsSayWiderOrTaller() {
        #expect(
            ArtText.aspectDisagrees(0.12)
                == "The picture is 12% wider for its height than the piece's size. Check the size or the crop.")
        #expect(
            ArtText.aspectDisagrees(-0.08)
                == "The picture is 8% taller for its width than the piece's size. Check the size or the crop.")
    }

    @Test func everyWholeReasonHasWords() {
        #expect(ArtText.whole(.alreadyTheArt) == "The photo is the artwork already, so it is used whole.")
        let noEdge = "No clear edge around the artwork was found. Drag the corners to crop it."
        for reason in [ArtworkFinding.Whole.noPlainMargin, .faintEdge, .tooSmall] {
            #expect(ArtText.whole(reason) == noEdge)
        }
        #expect(ArtText.found == "Cropped to the artwork. Drag a corner to adjust.")
        #expect(ArtText.imageIsDrawn == "The picture is drawn, so the model is kept but not shown.")
        #expect(ArtText.reviewLine == "Wall art is drawn as its picture, so no model is looked for.")
        #expect(ArtText.typeTheSize == "Type the artwork's width and height, frame included.")
    }
}
