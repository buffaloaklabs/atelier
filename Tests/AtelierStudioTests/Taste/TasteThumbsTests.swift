import AtelierCore
import Foundation
import Testing

@testable import AtelierStudio

/// The thumbs given in the headset (decision 2121).
struct TasteThumbsTests {
    private static let date = Date(timeIntervalSince1970: 1_800_000_000)

    private static func piece(
        _ id: String, maker: String? = "Made-Up A", page: String? = nil, status: Piece.Status = .chosen
    ) -> Piece {
        Piece(
            id: id, name: id, maker: maker, productURL: page, kind: .sofa,
            size: ItemSize(width: 2, depth: 0.9, height: 0.8), status: status)
    }

    private static func entry(_ isUp: Bool, _ maker: String? = "Made-Up A") -> TasteThumbs.Entry {
        TasteThumbs.Entry(isUp: isUp, kind: .sofa, maker: maker, givenAt: date)
    }

    private static func event(_ isUp: Bool?) -> TasteEvent {
        TasteEvent(
            date: date, house: "a", room: "living-rect", roomType: .livingRoom,
            kind: .pieceThumb(TasteEvent.PieceThumb(kind: .sofa, maker: nil, typicalOf: [], isUp: isUp)))
    }

    @Test func aProductHasOneKeyAndAPieceWithNoPageItsHouses() {
        let page = "https://shop.example.com/sofa"
        let key = TasteThumbs.key(of: Self.piece("a", page: page), house: "h")
        #expect(key == TasteThumbs.key(of: Self.piece("b", page: page), house: "other") && !key.contains("example"))
        #expect(key != TasteThumbs.key(of: Self.piece("a", page: page + "?variant=2"), house: "h"))
        var thumbs = TasteThumbs(thumbs: [
            TasteThumbs.key(of: Self.piece("a"), house: "h"): Self.entry(true), key: Self.entry(false),
        ])
        thumbs.renameHouse(from: "h", to: "n")
        #expect(thumbs.thumbs[TasteThumbs.key(of: Self.piece("a"), house: "n")]?.isUp == true)
        #expect(thumbs.thumbs.count == 2 && thumbs.thumbs[key]?.isUp == false)
    }

    @Test func suggestionsLeanTowardWhatIsLikedAndNotWhatIsDisliked() {
        let pieces = [
            Self.piece("liked", maker: "Made-Up B", status: .considering), Self.piece("disliked"), Self.piece("plain"),
        ]
        #expect(TasteThumbs().tastePieces(pieces, house: "h") == pieces)
        let thumbs = TasteThumbs(thumbs: [
            TasteThumbs.key(of: pieces[0], house: "h"): Self.entry(true, "Made-Up B"),
            TasteThumbs.key(of: pieces[1], house: "h"): Self.entry(false), "product/1": Self.entry(true, "Made-Up C"),
            "product/2": Self.entry(true, "made-up c"), "product/3": Self.entry(false, "Made-Up D"),
            "product/4": Self.entry(true, nil),
        ])
        let taste = thumbs.tastePieces(pieces, house: "h")
        #expect(taste.map(\.id) == ["liked", "plain", "one you liked"])
        #expect(
            taste[0].status == .chosen && taste[2].maker.map(DatasetText.makerKey) == DatasetText.makerKey("Made-Up C"))
    }

    @Test func theFileKeepsThumbsAndDeletingTheHistoryRemovesThem() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let log = TasteLog(directory: folder.appending(path: "taste"))
        #expect(try log.thumbs() == TasteThumbs())
        try log.setThumb(Self.entry(true), forKey: "product/1")
        try log.setThumb(Self.entry(false), forKey: "piece/old/a")
        try log.renameHouse(from: "old", to: "new", rooms: ["living-rect"])
        #expect(try log.thumbs().thumbs == ["product/1": Self.entry(true), "piece/new/a": Self.entry(false)])
        try log.setThumb(nil, forKey: "product/1")
        #expect(try log.thumbs().thumbs.count == 1)
        try log.deleteHistory(includingLearned: false, at: Self.date)
        #expect(try log.thumbs() == TasteThumbs())
    }

    /// Neither a product that cannot be found nor one that cannot be hidden loses the opinion, or is said to be hidden.
    @Test(arguments: [true, false]) func aFailureToHideKeepsTheThumb(isIndexed: Bool) throws {
        let folder = try temporaryDirectory()
        let suggestions = folder.appending(path: "suggestions")
        try FileManager.default.createDirectory(at: suggestions, withIntermediateDirectories: true)
        defer {
            try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: suggestions.path)
            try? FileManager.default.removeItem(at: folder)
        }
        var piece = Self.piece("a")
        if isIndexed {
            try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: suggestions.path)
        } else {
            piece.suggestedFrom = SuggestionOrigin(source: "made-up", itemID: "1")
            try Data("not JSON".utf8).write(to: suggestions.appending(path: "products.json"))
        }
        let taste = StandInTasteLog()
        #expect(throws: TasteThumbs.NotHidden.self) {
            try TasteThumbs.give(
                false, to: piece, productID: isIndexed ? "made-up-1" : nil, profileID: nil, key: "k",
                event: Self.event(false), in: taste, suggestions: SuggestionStore(dataDirectory: folder))
        }
        #expect(try taste.thumbs().thumbs == ["k": Self.entry(false)] && taste.appended.count == 1)
    }

    /// Taking back a thumb whose product cannot be shown again leaves it, so that it can be tried again.
    @Test func aThumbIsNotTakenBackBeforeItsProductIsShownAgain() throws {
        let folder = try temporaryDirectory()
        let store = SuggestionStore(dataDirectory: folder)
        let taste = StandInTasteLog()
        func give(_ isUp: Bool?) throws {
            try TasteThumbs.give(
                isUp, to: Self.piece("a"), productID: "made-up-1", profileID: "japandi", key: "k",
                event: Self.event(isUp), in: taste, suggestions: store)
        }
        try give(false)
        #expect(try store.dismissed(profileID: "japandi") == ["made-up-1"] && store.dismissed(profileID: nil).isEmpty)
        let feedback = try #require(
            FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.compactMap { $0 as? URL }
                .first { $0.lastPathComponent == "feedback.jsonl" })
        let aside = folder.appending(path: "aside")
        try FileManager.default.moveItem(at: feedback, to: aside)
        try FileManager.default.createDirectory(at: feedback, withIntermediateDirectories: false)
        defer { try? FileManager.default.removeItem(at: folder) }
        #expect(throws: (any Error).self) { try give(nil) }
        #expect(try taste.thumbs().thumbs["k"]?.dismissal?.productID == "made-up-1")
        try FileManager.default.removeItem(at: feedback)
        try FileManager.default.moveItem(at: aside, to: feedback)
        try give(nil)
        #expect(try store.dismissed(profileID: "japandi").isEmpty && taste.thumbs() == TasteThumbs())
    }

    /// A product the owner had dismissed stays so when the thumb is taken back.
    @Test func onlyWhatTheThumbHidIsShownAgain() throws {
        let folder = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = SuggestionStore(dataDirectory: folder)
        let taste = StandInTasteLog()
        try store.dismiss(productID: "made-up-1", profileID: nil)
        for product in ["made-up-1", "made-up-2"] {
            for isUp in [false, nil] as [Bool?] {
                try TasteThumbs.give(
                    isUp, to: Self.piece("a"), productID: product, profileID: nil, key: product,
                    event: Self.event(isUp), in: taste, suggestions: store)
                let hidden = isUp == false ? ["made-up-1", product] : ["made-up-1"]
                #expect(try store.dismissed(profileID: nil) == Set(hidden))
            }
        }
        #expect(taste.appended.count == 4)
        #expect(try taste.thumbs() == TasteThumbs())
    }
}
