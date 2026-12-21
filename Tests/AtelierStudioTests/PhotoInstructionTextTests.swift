import AtelierCore
import AtelierStudio
import Testing

/// The words about a photo's instruction, each the spec's sentence.
struct PhotoInstructionTextTests {
    private static let clean = PhotoStats(pixelWidth: 1200, pixelHeight: 1200, borderWhiteness: 0.99, coverage: 0.45)
    private static let calm = PhotoContent(textCharacters: 0, salientObjects: 1)
    private static func parts(_ count: Int) -> PhotoSubjects {
        PhotoSubjects(
            (1...count).map { PhotoSubject(number: $0, x: 0.1, y: 0.1, width: 0.3, height: 0.3, share: 0.1) })
    }

    @Test func aCleanPhotoWithOnePartNeedsNoInstruction() {
        #expect(!PhotoInstructionText.needsInstruction(stats: Self.clean, content: Self.calm, subjects: Self.parts(1)))
        #expect(!PhotoInstructionText.needsInstruction(stats: nil, content: nil, subjects: nil))
    }

    @Test(arguments: [0, 1, 2])
    func twoPartsABusyPhotoOrAnUncleanOneNeedOne(_ reason: Int) {
        let stats =
            reason == 2
            ? PhotoStats(pixelWidth: 1200, pixelHeight: 1200, borderWhiteness: 0.3, coverage: 0.9) : Self.clean
        let content = reason == 1 ? PhotoContent(textCharacters: 40, salientObjects: 1) : Self.calm
        let subjects = Self.parts(reason == 0 ? 2 : 1)
        #expect(PhotoInstructionText.needsInstruction(stats: stats, content: content, subjects: subjects))
    }

    @Test func theTemplateNamesTheKindElseTheProduct() {
        #expect(PhotoInstructionText.template(kind: .armchair) == "Isolate the armchair.")
        #expect(PhotoInstructionText.template(kind: .coffeeTable) == "Isolate the coffee table.")
        #expect(PhotoInstructionText.template(kind: nil) == "Isolate the product.")
        #expect(PhotoInstructionText.template(kind: .other) == "Isolate the product.")
    }

    @Test func cleanedCutsToOneLineOfFiveHundredCharacters() {
        #expect(
            PhotoInstructionText.cleaned("  Isolate the chair;\n\nremove the plant.\r\n ")
                == "Isolate the chair; remove the plant.")
        let long = String(repeating: "a", count: 600)
        #expect(PhotoInstructionText.cleaned(long).count == GenerationInput.maximumInstructionLength)
        #expect(PhotoInstructionText.cleaned(" \n ") == "")
    }

    @Test func theSentencesAreTheSpecs() {
        #expect(PhotoInstructionText.label == "Instructions for this photo (optional)")
        #expect(PhotoInstructionText.placeholder == "Isolate the chair, or remove the books on the table")
        #expect(PhotoInstructionText.keptLine(kept: 2, of: 4) == "Kept 2 of 4 parts. Click a part to keep or drop it.")
        #expect(
            PhotoInstructionText.noModelLine
                == "No model read the instruction. The largest part was kept; click parts to change it.")
        #expect(PhotoInstructionText.cannotCutOutLine == "Cutting out can't remove something that covers the product.")
        #expect(PhotoInstructionText.nothingFoundLine == "Drawing Room found nothing to cut out in this photo.")
        #expect(
            PhotoInstructionText.tooSmallLine(180)
                == "The part kept is only 180 pixels across, too small to generate from.")
        #expect(PhotoInstructionText.minimumShortSide == 256)
        #expect(PhotoInstructionText.warningShortSide == 512)
    }
}
