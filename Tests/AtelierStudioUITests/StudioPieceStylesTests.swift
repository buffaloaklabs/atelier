#if os(macOS)
    import AtelierCore
    import Foundation
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// The pieces' styles in the window (decisions 1060 to 1069): the room's style from its placed pieces, the owner's
    /// choice, Judge Style and judging on add, over the fixture house, made-up readings and `StandInPieceStyleJudge`. No
    /// model is called, and the judge's model choice lives in a throwaway defaults suite.
    @MainActor
    struct StudioPieceStylesTests {
        private let house: House
        private let playbook: Playbook

        init() throws {
            house = try smallFixtureHouse()
            playbook = try Playbook.load(from: repoRoot.appending(path: "Playbook"))
        }

        private func openGood() async throws -> StudioModel {
            let model = StudioModel(house: house, playbook: playbook)
            model.styleRenderer = { _, _ in Self.renderFile }
            model.selectRoom("living-rect")
            await model.waitForVariants()
            return model
        }

        private func place(_ model: StudioModel, _ placements: [String: String]) async {
            for (itemID, pieceID) in placements.sorted(by: { $0.key < $1.key }) {
                guard let piece = model.pieces.first(where: { $0.id == pieceID }) else { continue }
                await model.apply(.setPiece(itemID: itemID, piece: PieceAssignment(piece)))
            }
        }

        private func judge() -> StandInPieceStyleJudge {
            StandInPieceStyleJudge(modelNames: ["stand-in"]) { _, profiles in
                StandInPieceStyleJudge.judgment(typical: ["japandi"], compatible: ["scandinavian"], profiles: profiles)
            }
        }

        private func setting() -> PieceStyleJudgeSetting {
            PieceStyleJudgeSetting(defaults: UserDefaults(suiteName: "atelier-test-\(UUID().uuidString)")!)
        }

        /// A piece with a made-up model, so it has something to judge.
        private func giveModel(_ id: String) throws {
            let file = try temporaryDirectory().appending(path: "made-up.usdz")
            try (Data([0x50, 0x4B, 0x03, 0x04]) + Data(repeating: 3, count: 60)).write(to: file)
            _ = try PieceCatalog(house: house).attachModel(from: file, to: id)
        }

        nonisolated private static let renderFile: URL = {
            let url = FileManager.default.temporaryDirectory.appending(path: "atelier-test-render-\(UUID()).png")
            try? Data("made-up render".utf8).write(to: url)
            return url
        }()

        @Test func piecesStyleFollowsTheActiveLayout() async throws {
            let script = try PieceStyleScript.load(repoRoot.appending(path: "Fixtures/studio/piece-styles.json"))
            let model = try await openGood()
            try script.apply(to: model.pieceCatalog, profiles: model.pieceStyleProfiles, date: Date())
            model.reloadPieces(readingPlacements: false)
            #expect(model.piecesStyle?.closest == nil)
            #expect(model.piecesStyleEmptyReason?.hasPrefix("No piece of yours is placed") == true)
            await place(model, script.placements)
            let blend = try #require(model.piecesStyle)
            #expect(blend.closest?.profileID == "mid-century-modern")
            #expect(blend.runnerUp?.profileID == "retro")
            #expect(blend.withReading == 3)
            #expect(blend.placed == 4)
            #expect(
                model.piecesStyleLine
                    == "Closest to your pieces: Mid-century modern, then Retro (sixties and seventies) · from 3 of 4 placed pieces"
            )
        }

        @Test func piecesStyleIsNilWithNoPlacedReading() async throws {
            let model = try await openGood()
            await place(model, ["sofa-1": "harbor-sofa"])
            #expect(model.piecesStyle?.closest == nil)
            #expect(model.piecesStyleEmptyReason?.hasPrefix("The placed piece has") == true)
            #expect(model.closestStyleID == nil)
        }

        @Test func choosingAStyleWritesTheOwnersChoice() async throws {
            let model = try await openGood()
            model.markPieceStyle("japandi", as: .typical, of: "harbor-sofa")
            model.markPieceStyle("scandinavian", as: .compatible, of: "harbor-sofa")
            let style = try #require(try PieceCatalog(house: house).piece("harbor-sofa")?.style)
            #expect(style.choice?.typical == ["japandi"])
            #expect(style.choice?.compatible == ["scandinavian"])
            await place(model, ["sofa-1": "harbor-sofa"])
            #expect(model.closestStyleID == "japandi")
            #expect(model.piecesStyle?.isWeakBasis == true)
            #expect(model.piecesStyleLine?.hasSuffix("one piece alone is a weak basis") == true)
        }

        @Test func clearingTheChoiceFallsBackToTheJudgedReading() async throws {
            try giveModel("harbor-sofa")
            let model = try await openGood()
            model.pieceStyleJudge = judge()
            model.judgePieceStyle("harbor-sofa", modelName: "stand-in")
            await model.waitForStyleJudging()
            model.markPieceStyle("retro", as: .typical, of: "harbor-sofa")
            #expect(model.pieces.first { $0.id == "harbor-sofa" }?.style?.origin == .owner)
            model.clearPieceStyleChoice(of: "harbor-sofa")
            #expect(model.pieces.first { $0.id == "harbor-sofa" }?.style?.origin == .modelRender)
        }

        @Test func judgeStyleWithoutAJudgeDoesNothing() async throws {
            let model = try await openGood()
            #expect(model.judgeStyleBlock(for: "harbor-sofa") == "No style judge is available in this launch.")
            model.judgePieceStyle("harbor-sofa", modelName: "stand-in")
            await model.waitForStyleJudging()
            #expect(model.pieces.first { $0.id == "harbor-sofa" }?.style == nil)
        }

        @Test func judgeStyleAsksForAModelFirstAndKeepsIt() async throws {
            try giveModel("harbor-sofa")
            let model = try await openGood()
            let judge = judge()
            model.pieceStyleJudge = judge
            model.pieceStyleJudgeSetting = setting()
            model.refreshStyleJudgeModel()
            #expect(model.chosenStyleJudgeModel == nil)
            // With no model chosen, Judge Style without one judges nothing.
            model.judgePieceStyle("harbor-sofa")
            await model.waitForStyleJudging()
            #expect(judge.requests.isEmpty)
            // Choosing one in the sheet judges and keeps the choice as the setting.
            model.judgePieceStyle("harbor-sofa", modelName: "stand-in")
            await model.waitForStyleJudging()
            #expect(judge.requests.count == 1)
            #expect(model.chosenStyleJudgeModel == "stand-in")
            #expect(model.pieceStyleJudgeSetting.storedModel == "stand-in")
            let judged = try #require(model.pieces.first { $0.id == "harbor-sofa" }?.style?.judged)
            #expect(judged.origin == .modelRender)
            #expect(judged.judgment.verdicts["japandi"] == .typical)
        }

        @Test func aNewPieceIsNotJudgedUntilAModelIsChosen() async throws {
            let model = try await openGood()
            let judge = judge()
            model.pieceStyleJudge = judge
            model.pieceStyleJudgeSetting = setting()
            try giveModel("grand-sofa")
            model.judgeStyleAfterSave("grand-sofa", isNew: true, modelChanged: false)
            await model.waitForStyleJudging()
            #expect(judge.requests.isEmpty)
            #expect(model.pieces.first { $0.id == "grand-sofa" }?.style == nil)
        }

        @Test func aNewPieceIsJudgedOnceAfterTheModelIsChosen() async throws {
            let model = try await openGood()
            let judge = judge()
            model.pieceStyleJudge = judge
            model.pieceStyleJudgeSetting = setting()
            model.chooseStyleJudgeModel("stand-in")
            try giveModel("grand-sofa")
            model.reloadPieces(readingPlacements: false)
            model.judgeStyleAfterSave("grand-sofa", isNew: true, modelChanged: false)
            await model.waitForStyleJudging()
            #expect(judge.requests.count == 1)
            #expect(model.pieces.first { $0.id == "grand-sofa" }?.style?.judged != nil)
            // Saved again with nothing changed: not judged again.
            model.judgeStyleAfterSave("grand-sofa", isNew: false, modelChanged: false)
            await model.waitForStyleJudging()
            #expect(judge.requests.count == 1)
        }

        @Test func aNewBarePieceIsNotJudged() async throws {
            let model = try await openGood()
            let judge = judge()
            model.pieceStyleJudge = judge
            model.pieceStyleJudgeSetting = setting()
            model.chooseStyleJudgeModel("stand-in")
            model.judgeStyleAfterSave("long-haul-sofa", isNew: true, modelChanged: false)
            await model.waitForStyleJudging()
            #expect(judge.requests.isEmpty)
        }

        @Test func ownersChoiceIsNeverJudgedInTheBackground() async throws {
            let model = try await openGood()
            let judge = judge()
            model.pieceStyleJudge = judge
            model.pieceStyleJudgeSetting = setting()
            model.chooseStyleJudgeModel("stand-in")
            try giveModel("grand-sofa")
            model.markPieceStyle("retro", as: .typical, of: "grand-sofa")
            model.judgeStyleAfterSave("grand-sofa", isNew: true, modelChanged: true)
            await model.waitForStyleJudging()
            #expect(judge.requests.isEmpty)
        }

        @Test func refusedJudgingSaysWhyInTheSheet() async throws {
            try giveModel("harbor-sofa")
            let model = try await openGood()
            model.pieceStyleJudge = StandInPieceStyleJudge(refusal: "The launch's limit is reached.") { _, _ in nil }
            model.judgePieceStyle("harbor-sofa", modelName: "stand-in")
            await model.waitForStyleJudging()
            #expect(model.pieceStyleNotes["harbor-sofa"] == "The launch's limit is reached.")
            #expect(model.judgingPieceIDs.isEmpty)
        }

        @Test func designerAndMenuNameTheClosest() async throws {
            let script = try PieceStyleScript.load(repoRoot.appending(path: "Fixtures/studio/piece-styles.json"))
            let model = try await openGood()
            try script.apply(to: model.pieceCatalog, profiles: model.pieceStyleProfiles, date: Date())
            model.reloadPieces(readingPlacements: false)
            await place(model, script.placements)
            #expect(model.closestStyleID == "mid-century-modern")
            #expect(model.runnerUpStyleID == "retro")
            let kept = try #require(model.session?.layout.items.filter { $0.id == "sofa-1" })
            let notes = model.keptPieceNotes(for: kept)
            #expect(notes["sofa-1"]?.typical == ["Mid-century modern"])
        }

        @Test func lockedItemsOfCandidatesAreEachTakenOnce() throws {
            var layout = try fixtureCatalog.layout(room: "living-rect", variant: "good")
            layout.items[0].locked = true
            let items = StudioModel.lockedItems(of: [layout, layout])
            #expect(items.map(\.id) == [layout.items[0].id])
        }
    }
#endif
