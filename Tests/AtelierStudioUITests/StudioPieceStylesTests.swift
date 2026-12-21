#if os(macOS)
    import AtelierCore
    import Foundation
    import Synchronization
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// The pieces' styles in the window (decisions 1060 to 1069): the room's style from its placed pieces, the owner's
    /// choice, Judge Style and judging on add, over the fixture house, made-up readings and `StandInPieceStyleJudge`. No
    /// model is called, and the judge's model choice lives in a throwaway defaults suite.
    @MainActor
    final class StudioPieceStylesTests {
        private let house: House
        private let playbook: Playbook
        /// This test's own defaults suite, removed when it ends, never the owner's domain (decision 1076).
        private let suiteName = "atelier-test-piece-styles-\(UUID().uuidString)"

        init() throws {
            house = try smallFixtureHouse()
            playbook = try Playbook.load(from: repoRoot.appending(path: "Playbook"))
        }

        deinit {
            UserDefaults().removePersistentDomain(forName: suiteName)
        }

        private func openGood() async throws -> StudioModel {
            let model = StudioModel(house: house, playbook: playbook)
            // A made-up picture each time, since the pass removes the one it judged.
            model.styleRenderer = { _, _ in
                let url = FileManager.default.temporaryDirectory.appending(path: "atelier-test-render-\(UUID()).png")
                try? Data("made-up render".utf8).write(to: url)
                return url
            }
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
            PieceStyleJudgeSetting(defaults: UserDefaults(suiteName: suiteName))
        }

        /// A piece with a made-up model, so it has something to judge.
        private func giveModel(_ id: String) throws {
            let file = try temporaryDirectory().appending(path: "made-up.usdz")
            try (Data([0x50, 0x4B, 0x03, 0x04]) + Data(repeating: 3, count: 60)).write(to: file)
            _ = try PieceCatalog(house: house).attachModel(from: file, to: id)
        }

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

        /// The shipped playbook with one accepted learned target and no `profile.md`.
        private func playbookOfLearnedTargetsAlone() throws -> Playbook {
            let folder = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: folder) }
            var learned = LearnedTargets()
            learned.targets = [
                LearnedTargets.Target(
                    tendency: Tendency(measure: .lowness, minimum: 0.6, maximum: nil),
                    acceptedAt: Date(timeIntervalSince1970: 1_790_000_000), liked: 8, disliked: 5,
                    roomTypes: [.livingRoom])
            ]
            let file = folder.appending(path: "learned.json")
            try ContractCoding.encoder.encode(learned).write(to: file)
            return try Playbook.load(from: repoRoot.appending(path: "Playbook"), learnedTargets: file)
        }

        /// A profile of learned targets alone is a style a layout may have, and says nothing of a piece's (decision
        /// 1240).
        @Test func aProfileOfLearnedTargetsAloneIsNoPieceStyle() throws {
            let loaded = try playbookOfLearnedTargetsAlone()
            let model = StudioModel(house: house, playbook: loaded)
            #expect(model.styleChoices.last?.id == DesignProfile.learnedOnlyID)
            #expect(model.pieceStyleProfiles == model.styleChoices.dropLast())
            #expect(model.styleTitles[DesignProfile.learnedOnlyID] == nil)
        }

        /// Suggest… over a layout styled with the learned targets alone ranks by the pieces' closest style, as with no
        /// style, and checks the fit under the profile the layout is scored with (decision 1242).
        @Test func suggestRanksALearnedOnlyLayoutByItsPieces() async throws {
            let model = StudioModel(house: house, playbook: try playbookOfLearnedTargetsAlone())
            let store = SuggestionStore(dataDirectory: try temporaryDirectory())
            try SuggestionScript.read(repoRoot.appending(path: "Fixtures/studio/suggestion-script.json"))
                .install(into: store, fixturesRoot: repoRoot.appending(path: "Fixtures"), profiles: [])
            model.suggestionStore = store
            let checkedUnder = Mutex<Set<String?>>([])
            model.pieceFitChecker = { piece, layout, variant, room, profile, preferred in
                checkedUnder.withLock { _ = $0.insert(profile?.id) }
                return PieceFitCell(
                    variant: variant, pieceID: piece.id, itemID: preferred, verdict: .fits(plainScore: 0.9),
                    layout: layout,
                    report: RuleCatalog.standard.evaluate(prepared: room, layout: layout, mode: .hardOnly))
            }
            model.selectRoom("living-rect")
            await model.waitForVariants()
            model.selectVariant("good")
            model.markPieceStyle("japandi", as: .typical, of: "harbor-sofa")
            await place(model, ["sofa-1": "harbor-sofa"])
            await model.apply(.setProfile(profileID: DesignProfile.learnedOnlyID))
            #expect(model.session?.layout.provenance.profileID == DesignProfile.learnedOnlyID)
            model.selectedItemID = "sofa-1"
            model.openSuggestions()
            await model.waitForSuggestions()
            let state = try #require(model.suggestionSheet)
            #expect(state.profile == nil)
            #expect(state.piecesProfile?.id == "japandi")
            #expect(!state.candidates.isEmpty)
            #expect(checkedUnder.withLock { $0 } == [DesignProfile.learnedOnlyID])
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

        /// A critique's notes name only items locked with the same piece in every candidate (decision 1076).
        @Test func lockedItemsAreThoseEveryCandidateShares() throws {
            var first = try fixtureCatalog.layout(room: "living-rect", variant: "good")
            first.items[0].locked = true
            first.items[0].pieceID = "harbor-sofa"
            first.items[1].locked = true
            first.items[1].pieceID = "grand-sofa"
            var second = first
            second.items[1].pieceID = "long-haul-sofa"
            #expect(StudioModel.lockedItems(of: [first, first]).map(\.id) == [first.items[0].id, first.items[1].id])
            #expect(StudioModel.lockedItems(of: [first, second]).map(\.id) == [first.items[0].id])
            second.items[0].locked = false
            #expect(StudioModel.lockedItems(of: [first, second]).isEmpty)
        }

        /// Changing the last typical profile keeps the owner's other marks (decision 1074).
        @Test func changingTheLastTypicalKeepsTheChoice() async throws {
            let model = try await openGood()
            model.markPieceStyle("japandi", as: .typical, of: "harbor-sofa")
            model.markPieceStyle("modern", as: .compatible, of: "harbor-sofa")
            model.markPieceStyle("japandi", as: .compatible, of: "harbor-sofa")
            let choice = try #require(try PieceCatalog(house: house).piece("harbor-sofa")?.style?.choice)
            #expect(choice.typical.isEmpty)
            #expect(Set(choice.compatible) == ["modern", "japandi"])
            model.markPieceStyle("modern", as: nil, of: "harbor-sofa")
            model.markPieceStyle("japandi", as: nil, of: "harbor-sofa")
            let off = try #require(try PieceCatalog(house: house).piece("harbor-sofa")?.style)
            #expect(off.choice != nil)
            #expect(off.verdict(for: "japandi") == .off)
        }

        /// Compatible on a piece with no reading starts the owner's choice (decision 1074).
        @Test func compatibleOnAPieceWithNoReadingStartsAChoice() async throws {
            let model = try await openGood()
            model.markPieceStyle("modern", as: .compatible, of: "long-haul-sofa")
            let style = try #require(try PieceCatalog(house: house).piece("long-haul-sofa")?.style)
            #expect(style.choice?.typical == [])
            #expect(style.choice?.compatible == ["modern"])
        }

        /// A mark keeps the marks of profiles this Mac does not load (decision 1074).
        @Test func marksForProfilesThisMacLacksAreKept() async throws {
            let model = try await openGood()
            try PieceCatalog(house: house).setStyleChoice(
                PieceStyle.Choice(typical: ["made-up-personal"], date: Date()), of: "harbor-sofa")
            model.reloadPieces(readingPlacements: false)
            model.markPieceStyle("japandi", as: .compatible, of: "harbor-sofa")
            let choice = try #require(try PieceCatalog(house: house).piece("harbor-sofa")?.style?.choice)
            #expect(choice.typical == ["made-up-personal"])
            #expect(choice.compatible == ["japandi"])
        }

        /// A launch that names no defaults never holds a judge model (decision 1076).
        @Test func aModelWithoutDefaultsHoldsNoChoice() async throws {
            let model = try await openGood()
            model.pieceStyleJudge = judge()
            model.chooseStyleJudgeModel("stand-in")
            #expect(model.chosenStyleJudgeModel == nil)
        }

        /// A stored model that cannot read images is named as unusable and judges nothing (decision 1073).
        @Test func aStoredModelThatCannotSeeJudgesNothing() async throws {
            let model = try await openGood()
            let judge = judge()
            model.pieceStyleJudge = judge
            model.pieceStyleJudgeSetting = setting()
            model.pieceStyleJudgeSetting.choose("antigravity:made-up")
            #expect(model.unusableStyleJudgeModel?.hasPrefix("antigravity:made-up cannot judge") == true)
            try giveModel("grand-sofa")
            model.reloadPieces(readingPlacements: false)
            model.judgeStyleAfterSave("grand-sofa", isNew: true, modelChanged: false)
            await model.waitForStyleJudging()
            #expect(judge.requests.isEmpty)
        }
    }
#endif
