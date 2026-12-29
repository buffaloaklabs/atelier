import Foundation
import Testing

@testable import AtelierCore
@testable import AtelierStudio

/// Judging the owner's pieces' styles over a seam (decisions 1060 and 1062), in a temporary folder with a made-up
/// product catalog, made-up photos and models, and `StandInPieceStyleJudge`: no model call.
final class PieceStyleJudgingTests {
    private let directory: URL
    static let date = Date(timeIntervalSince1970: 1_800_000_000)
    static let profiles: [DesignProfile] = ["japandi", "modern", "retro"].map { id in
        DesignProfile(
            id: id, title: id.capitalized, kind: .style, summary: "A made-up summary.", version: 1, sources: [],
            tendencies: [], allowsRugsOffDirections: false, allowsAngledFurniture: false,
            selection: ProfileSelection(favoredKinds: [], avoidedKinds: [], heightBias: nil), palette: [],
            materials: [], arrangement: [], avoid: [])
    }

    init() throws {
        directory = try temporaryDirectory()
    }

    deinit {
        try? FileManager.default.removeItem(at: directory)
    }

    private var pieces: PieceCatalog { PieceCatalog(url: directory.appending(path: "pieces")) }
    private var products: LocalProductCatalog {
        LocalProductCatalog(url: directory.appending(path: "catalog"), now: { Self.date })
    }

    private func file(_ name: String, _ text: String) throws -> URL {
        let url = directory.appending(path: name)
        try Data(text.utf8).write(to: url)
        return url
    }

    private func model(_ fill: UInt8 = 7) throws -> URL {
        let url = directory.appending(path: "model-\(fill).usdz")
        try (Data([0x50, 0x4B, 0x03, 0x04]) + Data(repeating: fill, count: 60)).write(to: url)
        return url
    }

    /// A catalog entry with one made-up photo holding `photo`, and a piece linked to it.
    private func pieceWithPhoto(_ name: String, photo: String = "made-up photo") throws -> Piece {
        let entry = try products.add(
            CatalogEntryDraft(
                identifiers: [ProductIdentifier.canonicalURL("https://shop.example.com/p/\(name.lowercased())")!],
                name: name, maker: "Made-up Maker", dimensions: ItemSize(width: 0.8, depth: 0.8, height: 0.8),
                price: nil, productURL: "https://shop.example.com/p/\(name.lowercased())", photoURLs: [],
                provenance: .pageModel(url: "https://models.example.com/\(name.lowercased()).usdz")),
            workingModel: try model(), fullModel: nil, photos: [try file("\(name).jpg", photo)])
        return try pieces.add(
            PieceDraft(
                name: name, maker: "Made-up Maker", kind: .armchair,
                size: ItemSize(width: 0.8, depth: 0.8, height: 0.8),
                notes: "A private note the judge never sees.", catalogEntryID: entry.id))
    }

    private func pieceWithModel(_ name: String) throws -> Piece {
        let piece = try pieces.add(
            PieceDraft(name: name, kind: .armchair, size: ItemSize(width: 0.8, depth: 0.8, height: 0.8)))
        return try pieces.attachModel(from: try model(9), to: piece.id)
    }

    private func barePiece(_ name: String) throws -> Piece {
        try pieces.add(PieceDraft(name: name, kind: .sofa, size: ItemSize(width: 2, depth: 0.9, height: 0.8)))
    }

    private static func judge(promptVersion: Int = 2, refusal: String? = nil) -> StandInPieceStyleJudge {
        StandInPieceStyleJudge(promptVersion: promptVersion, refusal: refusal) { _, profiles in
            StandInPieceStyleJudge.judgment(typical: ["japandi"], compatible: ["modern"], profiles: profiles)
        }
    }

    /// A judge that finds the made-up "broken photo" unreadable.
    private static func brokenPhotoJudge() -> StandInPieceStyleJudge {
        StandInPieceStyleJudge(
            unreadable: { $0 == Data("broken photo".utf8) },
            answer: { _, profiles in StandInPieceStyleJudge.judgment(typical: ["japandi"], profiles: profiles) })
    }

    private func pass(_ judge: StandInPieceStyleJudge) -> PieceStyleJudgingPass {
        PieceStyleJudgingPass(
            pieces: pieces, catalog: products, judge: judge, modelName: "stand-in", profiles: Self.profiles)
    }

    // MARK: Sources

    @Test func mainPhotoIsTheEntrysFirstPhoto() throws {
        let piece = try pieceWithPhoto("Chair")
        let found = try #require(PieceStyleSource.find(for: piece, catalog: products, pieces: pieces))
        #expect(found.origin == .photo)
        #expect(found.file.lastPathComponent == "1.jpg")
        #expect(found.sha256 == SHA256Digest.hex(of: Data("made-up photo".utf8)))
    }

    @Test func modelOnlyPieceFindsItsModelFile() throws {
        let piece = try pieceWithModel("Lounge")
        let found = try #require(PieceStyleSource.find(for: piece, catalog: products, pieces: pieces))
        #expect(found.origin == .modelRender)
        #expect(found.sha256 == SHA256Digest.hex(of: try Data(contentsOf: try model(9))))
    }

    @Test func bareMagicPlanPieceFindsNothing() throws {
        let piece = try barePiece("Sofa")
        #expect(PieceStyleSource.find(for: piece, catalog: products, pieces: pieces) == nil)
    }

    // MARK: The pass

    @Test func passWritesTheJudgedReading() async throws {
        let piece = try pieceWithPhoto("Chair")
        let judge = Self.judge()
        let summary = try await pass(judge).run()
        #expect(summary.judged == [piece.id])
        #expect(summary.calls == 1)
        let stored = try #require(try pieces.piece(piece.id)?.style?.judged)
        #expect(stored.origin == .photo)
        #expect(stored.model == "stand-in")
        #expect(stored.promptVersion == 2)
        #expect(stored.judgment.verdicts["japandi"] == .typical)
        #expect(try pieces.list().schemaVersion == 5)
    }

    @Test func requestTextLeavesNotesOut() async throws {
        _ = try pieceWithPhoto("Chair")
        let judge = Self.judge()
        _ = try await pass(judge).run()
        let request = try #require(judge.requests.first)
        #expect(!request.text.contains("private"))
        #expect(request.text.contains("Kind: armchair."))
        #expect(request.name == "Chair")
    }

    @Test func notJudgedAgainUnderTheSameDigestAndVersion() async throws {
        let piece = try pieceWithPhoto("Chair")
        _ = try await pass(Self.judge()).run()
        let again = try await pass(Self.judge()).run()
        #expect(again.current == [piece.id])
        #expect(again.calls == 0)
    }

    @Test func judgedAgainWhenThePhotoChanges() async throws {
        let piece = try pieceWithPhoto("Chair")
        _ = try await pass(Self.judge()).run()
        let photo = try #require(PieceStyleSource.find(for: piece, catalog: products, pieces: pieces)).file
        try Data("another made-up photo".utf8).write(to: photo)
        let again = try await pass(Self.judge()).run()
        #expect(again.judged == [piece.id])
    }

    @Test func judgedAgainWhenThePromptVersionChanges() async throws {
        let piece = try pieceWithPhoto("Chair")
        _ = try await pass(Self.judge(promptVersion: 1)).run()
        let again = try await pass(Self.judge(promptVersion: 2)).run()
        #expect(again.judged == [piece.id])
    }

    @Test func aMacWithoutThePhotoLeavesTheReadingAlone() async throws {
        let piece = try pieceWithPhoto("Chair")
        _ = try await pass(Self.judge()).run()
        let before = try pieces.piece(piece.id)?.style
        // Another Mac: the same house, an empty product catalog of its own.
        let elsewhere = PieceStyleJudgingPass(
            pieces: pieces, catalog: LocalProductCatalog(url: directory.appending(path: "other-catalog")),
            judge: Self.judge(), modelName: "stand-in", profiles: Self.profiles)
        let summary = try await elsewhere.run()
        #expect(summary.noSource == [piece.id])
        #expect(try pieces.piece(piece.id)?.style == before)
    }

    @Test func passSkipsOwnersChoiceUnlessForced() async throws {
        let piece = try pieceWithPhoto("Chair")
        let choice = PieceStyle.Choice(typical: ["retro"], date: Self.date)
        try pieces.setStyleChoice(choice, of: piece.id)
        let skipped = try await pass(Self.judge()).run()
        #expect(skipped.ownersChoice == [piece.id])
        let forced = try await pass(Self.judge()).run(pieceIDs: [piece.id], rejudge: true, includeOwnersChoice: true)
        #expect(forced.judged == [piece.id])
        let style = try #require(try pieces.piece(piece.id)?.style)
        #expect(style.choice == choice)
        #expect(style.judged != nil)
        #expect(style.origin == .owner)
    }

    @Test func passSkipsModelOnlyPiecesWithoutARenderer() async throws {
        let piece = try pieceWithModel("Lounge")
        let summary = try await pass(Self.judge()).run()
        #expect(summary.modelOnly == [piece.id])
        let render = directory.appending(path: "render.png")
        try Data("made-up render".utf8).write(to: render)
        let judge = Self.judge()
        let drawn = try await pass(judge).run(render: { _, _ in render })
        #expect(drawn.judged == [piece.id])
        #expect(judge.requests.first?.imageFile == render)
        #expect(try pieces.piece(piece.id)?.style?.judged?.origin == .modelRender)
        // The picture drawn for the judge is removed once judged (decision 1076).
        #expect(!FileManager.default.fileExists(atPath: render.path))
    }

    /// `rejudge` judges a current reading again, as `judge-styles --force` does (decision 1070).
    @Test func rejudgeJudgesACurrentReadingAgain() async throws {
        let piece = try pieceWithPhoto("Chair")
        _ = try await pass(Self.judge()).run()
        let again = try await pass(Self.judge()).run(rejudge: true)
        #expect(again.judged == [piece.id])
    }

    /// A photo that does not decode makes no call; the piece is judged on its model when one can be drawn, and never
    /// recorded as a photo's reading (decision 1072).
    @Test func anUndecodablePhotoFallsBackToTheModel() async throws {
        var piece = try pieceWithPhoto("Chair", photo: "broken photo")
        piece = try pieces.attachModel(from: try model(9), to: piece.id)
        let render = directory.appending(path: "render.png")
        try Data("made-up render".utf8).write(to: render)
        let judge = Self.brokenPhotoJudge()
        let summary = try await pass(judge).run(render: { _, _ in render })
        #expect(summary.unreadablePhotos == [piece.id])
        #expect(summary.judged == [piece.id])
        #expect(summary.calls == 1)
        #expect(judge.requests.map(\.origin) == [.modelRender])
        #expect(try pieces.piece(piece.id)?.style?.judged?.origin == .modelRender)
    }

    @Test func anUndecodablePhotoWithNoModelIsNotJudged() async throws {
        let piece = try pieceWithPhoto("Chair", photo: "broken photo")
        let judge = Self.brokenPhotoJudge()
        let summary = try await pass(judge).run()
        #expect(summary.unreadablePhotos == [piece.id])
        #expect(summary.failed == [piece.id: .setup])
        #expect(summary.calls == 0)
        #expect(judge.requests.isEmpty)
        #expect(try pieces.piece(piece.id)?.style == nil)
    }

    @Test func dryRunJudgesNothing() async throws {
        let piece = try pieceWithPhoto("Chair")
        let judge = Self.judge()
        let summary = try await pass(judge).run(dryRun: true)
        #expect(summary.wouldJudge == [piece.id])
        #expect(judge.requests.isEmpty)
        #expect(try pieces.piece(piece.id)?.style == nil)
    }

    @Test func refusalStopsThePass() async throws {
        _ = try pieceWithPhoto("Chair")
        _ = try pieceWithPhoto("Stool")
        let summary = try await pass(Self.judge(refusal: "The launch's cap is reached.")).run()
        #expect(summary.refusal == "The launch's cap is reached.")
        #expect(summary.judged.isEmpty)
        #expect(summary.calls == 0)
    }

    @Test func aFailedAnswerWritesNothing() async throws {
        let piece = try pieceWithPhoto("Chair")
        let judge = StandInPieceStyleJudge { _, _ in nil }
        let summary = try await pass(judge).run()
        #expect(summary.failed == [piece.id: .answer])
        #expect(try pieces.piece(piece.id)?.style == nil)
    }

    @Test func clearingTheChoiceKeepsTheJudgedReading() async throws {
        let piece = try pieceWithPhoto("Chair")
        _ = try await pass(Self.judge()).run()
        try pieces.setStyleChoice(PieceStyle.Choice(typical: ["retro"], date: Self.date), of: piece.id)
        try pieces.setStyleChoice(nil, of: piece.id)
        #expect(try pieces.piece(piece.id)?.style?.origin == .photo)
        let bare = try barePiece("Sofa")
        try pieces.setStyleChoice(PieceStyle.Choice(typical: ["retro"], date: Self.date), of: bare.id)
        try pieces.setStyleChoice(nil, of: bare.id)
        #expect(try pieces.piece(bare.id)?.style == nil)
    }

    /// A save that read the piece before a reading landed never writes the stale style back (decision 1076).
    @Test func updateKeepsTheStoredStyle() async throws {
        let piece = try pieceWithPhoto("Chair")
        let before = try #require(try pieces.piece(piece.id))
        _ = try await pass(Self.judge()).run()
        var edited = before
        edited.notes = "Edited in the sheet."
        try pieces.update(edited)
        #expect(try pieces.piece(piece.id)?.style?.judged != nil)
        #expect(try pieces.piece(piece.id)?.notes == "Edited in the sheet.")
    }

    // MARK: Words

    @Test func wordsForEachBasis() {
        let titles = ["japandi": "Japandi", "retro": "Retro"]
        let closest = PieceStyleBlend.Score(profileID: "japandi", score: 1, pieces: 3)
        let runnerUp = PieceStyleBlend.Score(profileID: "retro", score: 0.9, pieces: 3)
        let full = PieceStyleBlend(closest: closest, runnerUp: runnerUp, withReading: 3, placed: 4, scores: [])
        #expect(
            PieceStyleText.closestLine(full, titles: titles)
                == "Closest to your pieces: Japandi, then Retro · from 3 of 4 placed pieces")
        let weak = PieceStyleBlend(
            closest: PieceStyleBlend.Score(profileID: "japandi", score: 1, pieces: 1), runnerUp: nil, withReading: 1,
            placed: 4, scores: [])
        let tied = PieceStyleBlend(
            closest: closest, runnerUp: PieceStyleBlend.Score(profileID: "retro", score: 1, pieces: 3), withReading: 3,
            placed: 4, scores: [])
        #expect(
            PieceStyleText.closestLine(tied, titles: titles)
                == "Closest to your pieces: Japandi and Retro, tied · from 3 of 4 placed pieces")
        #expect(PieceStyleText.basis(weak) == "from 1 of 4 placed pieces, one piece alone is a weak basis")
        #expect(PieceStyleText.emptyReason(full) == nil)
        let none = PieceStyleBlend(closest: nil, runnerUp: nil, withReading: 0, placed: 0, scores: [])
        #expect(PieceStyleText.emptyReason(none)?.hasPrefix("No piece of yours is placed") == true)
        let unread = PieceStyleBlend(closest: nil, runnerUp: nil, withReading: 0, placed: 2, scores: [])
        #expect(PieceStyleText.emptyReason(unread)?.hasPrefix("Neither of the placed pieces has a style") == true)
    }

    private static func judged(
        typical: [String], compatible: [String] = [], origin: PieceStyle.Origin = .modelRender,
        model: String = "claude-code:claude-sonnet-5-5", choice: PieceStyle.Choice? = nil,
        profiles: [DesignProfile] = PieceStyleJudgingTests.profiles
    ) -> PieceStyle {
        PieceStyle(
            choice: choice,
            judged: PieceStyle.Judged(
                origin: origin,
                judgment: StandInPieceStyleJudge.judgment(
                    typical: typical, compatible: compatible, profiles: profiles),
                model: model, promptVersion: 2, sourceSHA256: String(repeating: "a", count: 64), date: Self.date))
    }

    /// The STYLE section over a judged reading: the result, where it came from and that nothing is needed, and quiet
    /// controls (decision 1399).
    @Test func readingWords() {
        let judged = Self.judged(typical: ["japandi"], compatible: ["modern", "retro"])
        #expect(PieceStyleText.headline(judged, profiles: Self.profiles) == "Japandi")
        #expect(PieceStyleText.alsoLine(judged, profiles: Self.profiles) == "Also goes with Modern and Retro")
        #expect(
            PieceStyleText.origin(judged)
                == "Judged from a picture of its model by Claude Sonnet 5.5. Already in use; change it only if it's wrong."
        )
        #expect(PieceStyleText.changeLabel(judged) == "Change…")
        #expect(PieceStyleText.clearLabel(judged) == nil)
        #expect(PieceStyleText.judgeLabel(judged, asksForModel: false) == "Judge Again")
        #expect(PieceStyleText.judgeLabel(judged, asksForModel: true) == "Judge Again…")
        let photo = Self.judged(typical: ["japandi", "retro"], origin: .photo, model: "stand-in")
        #expect(PieceStyleText.headline(photo, profiles: Self.profiles) == "Japandi and Retro")
        #expect(PieceStyleText.alsoLine(photo, profiles: Self.profiles) == nil)
        #expect(PieceStyleText.origin(photo).hasPrefix("Judged from its photo by stand-in. Already in use"))
    }

    @Test func readingWordsWithNoTypicalStyle() {
        let compatible = Self.judged(typical: [], compatible: ["japandi", "modern", "retro"])
        #expect(PieceStyleText.headline(compatible, profiles: Self.profiles) == "Not typical of any style")
        #expect(PieceStyleText.alsoLine(compatible, profiles: Self.profiles) == "Goes with Japandi, Modern and Retro")
        let off = Self.judged(typical: [])
        #expect(PieceStyleText.headline(off, profiles: Self.profiles) == "Fits none of the styles")
        #expect(PieceStyleText.alsoLine(off, profiles: Self.profiles) == nil)
    }

    @Test func ownersChoiceWords() {
        let choice = PieceStyle.Choice(typical: ["retro"], date: Self.date)
        let owner = PieceStyle(choice: choice)
        #expect(PieceStyleText.headline(owner, profiles: Self.profiles) == "Retro")
        #expect(PieceStyleText.origin(owner) == "Set by you.")
        #expect(PieceStyleText.changeLabel(owner) == "Change…")
        #expect(PieceStyleText.clearLabel(owner) == "Clear My Choice")
        #expect(PieceStyleText.judgeLabel(owner, asksForModel: false) == "Judge Style")
        let over = Self.judged(typical: ["japandi"], choice: choice)
        #expect(PieceStyleText.headline(over, profiles: Self.profiles) == "Retro")
        #expect(PieceStyleText.origin(over) == "Set by you, in place of the judge's reading.")
        #expect(PieceStyleText.clearLabel(over) == "Use the Judge's Reading")
        #expect(PieceStyleText.judgeLabel(over, asksForModel: false) == "Judge Again")
    }

    @Test func noReadingWords() {
        #expect(PieceStyleText.noStyle == "No style yet.")
        #expect(PieceStyleText.changeLabel(nil) == "Set It Myself…")
        #expect(PieceStyleText.clearLabel(nil) == nil)
        #expect(PieceStyleText.judgeLabel(nil, asksForModel: false) == "Judge Style")
        #expect(PieceStyleText.judgeLabel(nil, asksForModel: true) == "Judge Style…")
    }

    /// The personal profile is "your taste" to the owner wherever the studio speaks of a piece's style, and keeps its
    /// own title in prompts (decision 1399).
    @Test func thePersonalProfileIsYourTaste() {
        var personal = Self.profiles[0]
        personal.id = "owner"
        personal.title = "The made-up owner's taste"
        personal.kind = .personal
        let profiles = Self.profiles + [personal]
        #expect(PieceStyleText.title(of: personal, starts: true) == "Your taste")
        #expect(PieceStyleText.title(of: personal, starts: false) == "your taste")
        #expect(PieceStyleText.title(of: Self.profiles[0], starts: false) == "Japandi")
        let alone = Self.judged(typical: ["owner"], compatible: ["modern"], profiles: profiles)
        #expect(PieceStyleText.headline(alone, profiles: profiles) == "Your taste")
        let both = Self.judged(typical: ["japandi", "owner"], profiles: profiles)
        #expect(PieceStyleText.headline(both, profiles: profiles) == "Japandi and your taste")
        let compatible = Self.judged(typical: ["japandi"], compatible: ["modern", "owner"], profiles: profiles)
        #expect(PieceStyleText.alsoLine(compatible, profiles: profiles) == "Also goes with Modern and your taste")
        #expect(
            SuggestionSheetText.piecesStyleLine(personal)
                == "Ranked partly by your taste, the style closest to your pieces.")
        #expect(SuggestionSheetText.piecesStyleLine(nil) == nil)
        #expect(personal.title == "The made-up owner's taste")
    }

    @Test(arguments: [
        ("claude-code:claude-sonnet-5-5", "Claude Sonnet 5.5"), ("claude-api:claude-haiku-5-5", "Claude Haiku 5.5"),
        ("claude-fable-6", "Claude Fable 6"), ("claude-code:claude-opus-4-1-20250805", "Claude Opus 4.1"),
        ("codex:gpt-6-astra", "GPT-6 Astra"), ("codex:gpt-6.1", "GPT-6.1"),
        ("antigravity:gemini-4-neon-high", "Gemini 4 Neon High"), ("pcc", "pcc"), ("stand-in", "stand-in"),
        ("claude-code:claude", "claude-code:claude"),
        ("claude-code:claude-sonnet-5-5[1m]", "claude-code:claude-sonnet-5-5[1m]"),
        ("codex:other-model-2", "codex:other-model-2"), ("", ""),
    ])
    func modelNamesAreReadable(name: String, words: String) {
        #expect(ModelNameText.readable(name) == words)
    }

    @Test func scriptAppliesReadings() throws {
        let sofa = try barePiece("Sofa")
        let chair = try barePiece("Chair")
        let script = PieceStyleScript(
            readings: [
                .init(piece: sofa.id, origin: .photo, typical: ["japandi"], compatible: ["modern"]),
                .init(piece: chair.id, origin: .owner, typical: ["retro"]),
            ],
            placements: ["sofa-1": sofa.id])
        try script.apply(to: pieces, profiles: Self.profiles, date: Self.date)
        #expect(try pieces.piece(sofa.id)?.style?.judged?.model == "stand-in")
        #expect(try pieces.piece(sofa.id)?.style?.verdict(for: "retro") == .off)
        #expect(try pieces.piece(chair.id)?.style?.origin == .owner)
    }

    @Test func theFixtureScriptNamesFixturePiecesOnly() throws {
        let script = try PieceStyleScript.load(repoRoot.appending(path: "Fixtures/studio/piece-styles.json"))
        let catalog = try ContractCoding.decoder.decode(
            PieceList.self, from: Data(contentsOf: repoRoot.appending(path: "Fixtures/pieces/catalog.json")))
        let ids = Set(catalog.pieces.map(\.id))
        #expect(script.readings.allSatisfy { ids.contains($0.piece) })
        #expect(script.placements.values.allSatisfy { ids.contains($0) })
        #expect(script.readings.allSatisfy { $0.typical.allSatisfy(DesignProfile.isValidID) })
    }
}
