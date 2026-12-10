import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// A photo's words against the selection, and the ranking that puts the selection's hand first (decision 543).
struct SelectionPhotoMatchTests {
    static let rightSnowWalnut = ProductSelection(
        options: [
            SelectedOption(name: "Pick your cover", value: "Made-Up Snow", role: .fabric),
            SelectedOption(name: nil, value: "Right Hand Facing Chaise", role: .configuration),
            SelectedOption(name: "Pick your legs", value: "Walnut", role: .legs),
        ], handedness: .right, variantSKU: nil, variantURL: nil, sources: [.controls])

    static let clean = PhotoStats(pixelWidth: 1600, pixelHeight: 1600, borderWhiteness: 0.99, coverage: 0.45)
    static let notClean = PhotoStats(pixelWidth: 1600, pixelHeight: 1000, borderWhiteness: 0.2, coverage: 0.95)

    static func match(_ hand: SelectionPhotoMatch.Hand, legs: Bool? = nil, fabric: Bool? = nil) -> SelectionPhotoMatch {
        SelectionPhotoMatch(hand: hand, legs: legs, fabric: fabric)
    }

    @Test func handOutranksCleanliness() {
        let stats = [Self.clean, Self.clean, Self.notClean]
        let matches = [Self.match(.other), Self.match(.unknown), Self.match(.same)]
        #expect(ProductPhotoRanking.rank(stats, matches: matches) == [2, 1, 0])
        #expect(ProductPhotoRanking.preselected(stats, matches: matches) == 1)
    }

    @Test func aCleanPhotoOfTheOtherHandIsPreselectedOnlyWithoutACleanOneOfThisHand() {
        let stats = [Self.clean, Self.notClean]
        #expect(ProductPhotoRanking.preselected(stats, matches: [Self.match(.other), Self.match(.same)]) == 0)
        let three = [Self.clean, Self.notClean, Self.clean]
        let matches = [Self.match(.other), Self.match(.same), Self.match(.same)]
        #expect(ProductPhotoRanking.preselected(three, matches: matches) == 2)
    }

    @Test func legsThenFabricBreakTiesWithinAHand() {
        let stats = [Self.clean, Self.clean, Self.clean, Self.clean]
        let matches = [
            Self.match(.same, legs: false, fabric: true), Self.match(.same, legs: nil, fabric: true),
            Self.match(.same, legs: true, fabric: false), Self.match(.same, legs: true, fabric: true),
        ]
        #expect(ProductPhotoRanking.rank(stats, matches: matches) == [3, 2, 1, 0])
    }

    @Test func tinyPhotosStillRankLast() {
        let tiny = PhotoStats(pixelWidth: 300, pixelHeight: 300, borderWhiteness: 0.99, coverage: 0.45)
        #expect(
            ProductPhotoRanking.rank([tiny, Self.notClean], matches: [Self.match(.same), Self.match(.other)]) == [1, 0])
    }

    @Test func aPhotoNamingTheOtherFabricAndLegsSaysWhatMatched() {
        let m = SelectionPhotoMatch.match(
            text: "Made-Up Slate with walnut Legs - Right Hand Facing Chaise - Regular Arm Height",
            selection: Self.rightSnowWalnut)
        #expect(m.hand == .same && m.legs == true && m.fabric == false)
        #expect(m.reason == "Right-hand chaise, walnut legs")
    }

    @Test func theOtherHandSaysItIsMirrored() {
        let m = SelectionPhotoMatch.match(
            text: "Made-Up Snow with Black Ash Legs - Left Hand Facing Chaise | snow-left.jpg",
            selection: Self.rightSnowWalnut)
        #expect(m.hand == .other && m.photoHand == .left && m.legs == false && m.fabric == true)
        #expect(m.reason == "Left-hand chaise: mirrored after generating")
    }

    @Test func wordsNamingNothingMatchNothing() {
        let m = SelectionPhotoMatch.match(text: "A living room | room-1.jpg", selection: Self.rightSnowWalnut)
        #expect(m == SelectionPhotoMatch(hand: .unknown))
    }

    @Test func noSelectionRanksAsBefore() {
        let photos = [
            PhotoStats(pixelWidth: 1200, pixelHeight: 1200, borderWhiteness: 0.2, coverage: 0.9),
            PhotoStats(pixelWidth: 1200, pixelHeight: 1200, borderWhiteness: 0.99, coverage: 0.7),
            PhotoStats(pixelWidth: 1200, pixelHeight: 1200, borderWhiteness: 0.98, coverage: 0.42),
        ]
        #expect(ProductPhotoRanking.rank(photos, matches: [nil, nil, nil]) == ProductPhotoRanking.rank(photos))
        #expect(ProductPhotoRanking.rank(photos) == [2, 1, 0])
    }

    // MARK: Busy photos (decision 544)

    static let words = PhotoContent(textCharacters: 14, salientObjects: 1)
    static let plain = PhotoContent(textCharacters: 0, salientObjects: 1)
    static let several = PhotoContent(textCharacters: 3, salientObjects: 4)

    @Test func aBusyPhotoRanksAfterAPlainOneOfTheSameHand() {
        let stats = [Self.clean, Self.clean, Self.clean]
        let matches = [Self.match(.same), Self.match(.same), Self.match(.other)]
        let contents = [Self.words, Self.plain, Self.plain]
        #expect(ProductPhotoRanking.rank(stats, matches: matches, contents: contents) == [1, 2, 0])
        #expect(ProductPhotoRanking.preselected(stats, matches: matches, contents: contents) == 1)
    }

    @Test func aBusyPhotoStillBeatsNoPhoto() {
        let stats = [Self.notClean, Self.clean]
        let contents = [Self.words, Self.several]
        #expect(ProductPhotoRanking.preselected(stats, matches: [], contents: contents) == 1)
        let offer = GenerationOffer(
            photos: [URL(filePath: "/a.jpg"), URL(filePath: "/b.jpg")], stats: stats, preselected: 1,
            estimate: Money(amount: 0.3, currency: "USD"), monthToDate: Money(amount: 0, currency: "USD"),
            cap: Money(amount: 10, currency: "USD"), contents: contents)
        #expect(offer.line(at: 1) == "Shows several pieces, ranked lower")
        #expect(offer.line(at: 0) == "Shows words, ranked lower")
    }

    @Test func busyMeansWordsOrSeveralPieces() {
        #expect(PhotoContent(textCharacters: 8, salientObjects: 1).busyReason == nil)
        #expect(PhotoContent(textCharacters: 9, salientObjects: 1).busyReason == "Shows words")
        #expect(PhotoContent(textCharacters: 0, salientObjects: 2).busyReason == "Shows several pieces")
        #expect(!Self.plain.isBusy)
    }

    @Test func noCheckerRanksAsBefore() {
        let stats = [Self.notClean, Self.clean]
        #expect(ProductPhotoRanking.rank(stats, matches: [], contents: []) == ProductPhotoRanking.rank(stats))
        #expect(ProductPhotoRanking.rank(stats, matches: [], contents: [nil, nil]) == ProductPhotoRanking.rank(stats))
    }
}
