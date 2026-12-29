import Foundation
import Testing

@testable import AtelierStudio

/// A row's hint and VoiceOver label (decision 610), and the line paid generations wait in (decision 611).
struct ImportRowStatusTests {
    @Test func hintsSayTheStepInAFewWords() {
        #expect(ImportRowText.hint(.waiting) == nil)
        #expect(ImportRowText.hint(.working("Reading the page…")) == "Reading the page…")
        #expect(ImportRowText.hint(.generating(fraction: 0.42)) == "Generating · 42%")
        #expect(ImportRowText.hint(.generating(fraction: nil)) == "Generating…")
        #expect(ImportRowText.hint(.retexturing(fraction: 1.4)) == "Retexturing · 100%")
        #expect(ImportRowText.hint(.waitingToGenerate) == "Waiting to generate")
        #expect(ImportRowText.hint(.waitingToEdit) == "Waiting to edit")
        #expect(
            ImportRowText.accessibilityLabel(name: "Chair", status: .waitingToEdit, detail: nil)
                == "Chair, Waiting to edit")
        #expect(ImportRowText.hint(.needsYou(.choosePhoto)) == "Choose a photo to generate from")
        #expect(ImportRowText.hint(.needsYou(.readyToPlace)) == "Ready to place")
        #expect(ImportRowText.hint(.failed(hint: "Couldn't read the page", reason: "x")) == "Couldn't read the page")
    }

    @Test func theLabelNamesTheStateInWords() {
        #expect(
            ImportRowText.accessibilityLabel(name: "Made-Up Chair", status: .needsYou(.choosePhoto), detail: nil)
                == "Made-Up Chair, Needs you, Choose a photo to generate from")
        #expect(
            ImportRowText.accessibilityLabel(name: "Made-Up Chair", status: .waiting, detail: "Sent today")
                == "Made-Up Chair, Waiting, Sent today")
        // The state's name is not said twice.
        #expect(
            ImportRowText.accessibilityLabel(name: "Chair", status: .waitingToGenerate, detail: nil)
                == "Chair, Waiting to generate")
    }

    @Test func failuresHaveShortHints() {
        #expect(ImportRowText.failureHint(.pageUnreadable("long reason")) == "Couldn't read the page")
        #expect(ImportRowText.failureHint(.noProduct("Nothing to buy here.")) == "No product found on the page")
        // A site that turned the app away says so (decision 1556).
        for status in [nil, 403] {
            let refusal = PageLoadError.blocked(site: "shop.example.com", status: status)
            #expect(ImportRowText.failureHint(.noProduct(refusal.description)) == "The site refused the page")
        }
        #expect(ImportRowText.failureHint(.capReached("cap")) == "This month's cap is reached")
        #expect(ImportRowText.failureHint(.generation(.timedOut)) == "Generation failed")
    }

    /// A wall art search ends at its photos, for the owner to confirm the picture's crop and size (decision 1197).
    @Test func aWallArtSearchNeedsThePictureConfirmed() {
        let photo = URL(filePath: "/made-up/0-art.jpg")
        let decision = ImportDecision(.wallArt(photos: [photo]))
        #expect(decision == .confirmPicture)
        #expect(ImportRowText.hint(.needsYou(decision)) == "Picture found: confirm its crop and size.")
        #expect(ImportDecision(.none(reason: "made-up")) == .noModel)
        #expect(
            ImportRowText.accessibilityLabel(name: "Made-Up Print", status: .needsYou(.confirmPicture), detail: nil)
                == "Made-Up Print, Needs you, Picture found: confirm its crop and size.")
    }

    /// Wall art that found no photo asks for one, and never says no model was found (decision 1199).
    @Test func wallArtWithNoPhotoAsksForOne() {
        let decision = ImportDecision(.none(reason: "made-up"), isWallArt: true)
        #expect(decision == .dropPicture)
        #expect(ImportRowText.hint(.needsYou(decision)) == "No photo found: drop the artwork's photo.")
        #expect(ImportDecision(.none(reason: "made-up"), isWallArt: false) == .noModel)
        let photo = URL(filePath: "/made-up/0-art.jpg")
        #expect(ImportDecision(.wallArt(photos: [photo]), isWallArt: true) == .confirmPicture)
    }

    @Test func atMostTheLimitRunAndTheRestWaitInOrder() {
        var line = GenerationLine<Int>(limit: 2)
        #expect(line.request(1) && line.request(2))
        #expect(!line.request(3) && !line.request(4))
        #expect(line.position(of: 3) == 1 && line.position(of: 4) == 2)
        // Asking again changes nothing.
        #expect(line.request(1) && !line.request(3) && line.waiting == [3, 4])
        #expect(line.finish(1) == [3])
        #expect(line.running == [2, 3] && line.waiting == [4])
        // Taking one out of line starts nothing and costs nothing.
        #expect(line.finish(4).isEmpty)
        #expect(line.finish(2).isEmpty && line.finish(3).isEmpty)
        #expect(line.running.isEmpty && line.waiting.isEmpty)
    }

    @Test func eightGenerationsRunAtOnceAndThreePagesAreRead() {
        var line = GenerationLine<Int>()
        #expect((1...9).map { line.request($0) } == Array(repeating: true, count: 8) + [false])
        #expect(GenerationLine<Int>.pageLimit == 3)
    }
}
