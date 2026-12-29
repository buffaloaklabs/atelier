#if os(macOS)
    import AtelierCore
    import Foundation
    import Synchronization
    import Testing

    @testable import AtelierStudio
    @testable import AtelierStudioUI

    /// Judge Styles of All Pieces… (decision 1396): the question's count, the pieces left alone, Stop and a usage limit,
    /// over the fixture house, made-up models and `StandInPieceStyleJudge`. No model is called, and the judge's model
    /// choice lives in a throwaway defaults suite.
    @MainActor
    final class StudioJudgeAllStylesTests {
        private let house: House
        private let playbook: Playbook
        /// This test's own defaults suite, removed when it ends, never the owner's domain.
        private let suiteName = "atelier-test-judge-all-styles-\(UUID().uuidString)"

        init() throws {
            house = try smallFixtureHouse()
            playbook = try Playbook.load(from: repoRoot.appending(path: "Playbook"))
        }

        deinit {
            UserDefaults().removePersistentDomain(forName: suiteName)
        }

        private func open(judge: any PieceStyleJudging, chosen: String? = "stand-in") async throws -> StudioModel {
            let model = StudioModel(house: house, playbook: playbook)
            // A made-up picture each time, since the pass removes the one it judged.
            model.styleRenderer = { _, _ in
                let url = FileManager.default.temporaryDirectory.appending(path: "atelier-test-render-\(UUID()).png")
                try? Data("made-up render".utf8).write(to: url)
                return url
            }
            model.pieceStyleJudge = judge
            model.pieceStyleJudgeSetting = PieceStyleJudgeSetting(defaults: UserDefaults(suiteName: suiteName))
            if let chosen { model.chooseStyleJudgeModel(chosen) }
            model.selectRoom("living-rect")
            await model.waitForVariants()
            return model
        }

        private func judge() -> StandInPieceStyleJudge {
            StandInPieceStyleJudge(modelNames: ["stand-in"]) { _, profiles in
                StandInPieceStyleJudge.judgment(typical: ["japandi"], profiles: profiles)
            }
        }

        /// Pieces with a made-up model each, so they have something to judge.
        private func giveModels(_ ids: [String]) throws {
            for id in ids {
                let file = try temporaryDirectory().appending(path: "made-up.usdz")
                try (Data([0x50, 0x4B, 0x03, 0x04]) + Data(id.utf8) + Data(repeating: 3, count: 60)).write(to: file)
                _ = try PieceCatalog(house: house).attachModel(from: file, to: id)
            }
        }

        private func piece(_ model: StudioModel, _ id: String) -> Piece? {
            model.pieces.first { $0.id == id }
        }

        @Test func theQuestionCountsThePiecesToJudge() async throws {
            try giveModels(["grand-sofa", "long-haul-sofa"])
            let judge = judge()
            let model = try await open(judge: judge)
            #expect(model.canJudgeAllStyles)
            await model.requestJudgeAllStyles()
            let question = try #require(model.judgeAllStylesQuestion)
            #expect(question.pieceIDs == ["grand-sofa", "long-haul-sofa"])
            #expect(question.noSource.sorted() == ["harbor-sofa", "paper-shade-lamp", "reading-lounge-chair"])
            #expect(question.modelName == "stand-in")
            #expect(JudgeAllStylesText.title(question) == "Judge the styles of 2 pieces?")
            let message = JudgeAllStylesText.message(question, modelName: "stand-in")
            #expect(
                message.hasPrefix(
                    "Drawing Room asks stand-in to judge each from its photo, or from a picture of its model: one call "
                        + "each, counted in the ledger."))
            #expect(
                JudgeAllStylesText.message(question, modelName: "claude-code:claude-sonnet-5-5")
                    .hasPrefix("Drawing Room asks Claude Sonnet 5.5 to judge each"))
            #expect(message.contains("one call each, counted in the ledger"))
            #expect(message.contains("3 pieces have no photo or model"))
            // Asking makes no call.
            #expect(judge.requests.isEmpty)
            model.cancelJudgeAllStyles()
            #expect(model.judgeAllStylesQuestion == nil)
            #expect(model.judgeAllStyles == nil)
        }

        /// The house neither moves nor is switched while styles are judged, since each reading is written into its
        /// pieces, and no judging starts while it moves (decision 1935).
        @Test func theHouseStaysPutWhileStylesAreJudged() async throws {
            try giveModels(["grand-sofa"])
            let gate = StepGate()
            let judge = StandInPieceStyleJudge(modelNames: ["stand-in"]) { _, profiles in
                await gate.wait()
                return StandInPieceStyleJudge.judgment(typical: ["japandi"], profiles: profiles)
            }
            let model = try await open(judge: judge)
            #expect(model.canSwitchHouse)
            model.isMovingHouse = true
            #expect(!model.canJudgeAllStyles)
            model.judgePieceStyle("grand-sofa")
            #expect(!model.isJudgingStyles)
            model.isMovingHouse = false

            await model.requestJudgeAllStyles()
            model.startJudgeAllStyles(modelName: "stand-in")
            #expect(!model.canSwitchHouse)
            gate.open()
            await model.waitForJudgeAllStyles()
            #expect(model.canSwitchHouse)
            #expect(piece(model, "grand-sofa")?.style?.judged != nil)
        }

        @Test func theCommandIsOffWithoutAJudge() async throws {
            let model = StudioModel(house: house, playbook: playbook)
            model.selectRoom("living-rect")
            await model.waitForVariants()
            #expect(!model.canJudgeAllStyles)
            await model.requestJudgeAllStyles()
            #expect(model.judgeAllStylesQuestion == nil)
        }

        @Test func withNoModelChosenTheQuestionAsksAndJudgeKeepsTheChoice() async throws {
            try giveModels(["grand-sofa"])
            let judge = judge()
            let model = try await open(judge: judge, chosen: nil)
            await model.requestJudgeAllStyles()
            let question = try #require(model.judgeAllStylesQuestion)
            #expect(question.modelName == nil)
            model.startJudgeAllStyles(modelName: "stand-in")
            await model.waitForJudgeAllStyles()
            #expect(model.pieceStyleJudgeSetting.storedModel == "stand-in")
            #expect(judge.requests.map(\.pieceID) == ["grand-sofa"])
        }

        @Test func ownersChoicesAndCurrentReadingsAreLeftAlone() async throws {
            try giveModels(["grand-sofa", "long-haul-sofa", "harbor-sofa"])
            let judge = judge()
            let model = try await open(judge: judge)
            // The owner's choice on one, a current reading on another.
            model.markPieceStyle("retro", as: .typical, of: "grand-sofa")
            model.judgePieceStyle("long-haul-sofa")
            await model.waitForStyleJudging()
            let earlier = try #require(piece(model, "long-haul-sofa")?.style?.judged)
            #expect(judge.requests.count == 1)
            await model.requestJudgeAllStyles()
            let question = try #require(model.judgeAllStylesQuestion)
            #expect(question.pieceIDs == ["harbor-sofa"])
            #expect(question.ownersChoice == 1)
            #expect(question.alreadyJudged == 1)
            #expect(
                JudgeAllStylesText.message(question, modelName: "stand-in").hasSuffix(
                    "1 piece whose style you chose and 1 piece already judged are left alone."))
            var single = question
            single.ownersChoice = 0
            #expect(
                JudgeAllStylesText.message(single, modelName: "stand-in").hasSuffix(
                    "1 piece already judged is left alone."))
            model.startJudgeAllStyles(modelName: "stand-in")
            await model.waitForJudgeAllStyles()
            #expect(judge.requests.map(\.pieceID) == ["long-haul-sofa", "harbor-sofa"])
            #expect(piece(model, "grand-sofa")?.style?.choice?.typical == ["retro"])
            #expect(piece(model, "grand-sofa")?.style?.judged == nil)
            #expect(piece(model, "long-haul-sofa")?.style?.judged == earlier)
            let run = try #require(model.judgeAllStyles)
            #expect(run.judged == ["harbor-sofa"])
            #expect(run.end == .complete)
        }

        @Test func piecesWithNoSourceAreSkippedAndCounted() async throws {
            try giveModels(["grand-sofa"])
            let judge = judge()
            let model = try await open(judge: judge)
            await model.requestJudgeAllStyles()
            model.startJudgeAllStyles(modelName: "stand-in")
            await model.waitForJudgeAllStyles()
            #expect(judge.requests.map(\.pieceID) == ["grand-sofa"])
            let run = try #require(model.judgeAllStyles)
            #expect(run.judged == ["grand-sofa"])
            #expect(run.skipped.count == 4)
            let lines = JudgeAllStylesText.summary(run, names: model.pieceNames)
            #expect(lines.first == "Styles judged: 1 of 1.")
            #expect(lines.contains("4 skipped, with no photo or model."))
            #expect(piece(model, "harbor-sofa")?.style == nil)
        }

        @Test func aFailureIsToldInTheSheetsWords() async throws {
            try giveModels(["grand-sofa", "long-haul-sofa"])
            let judge = StandInPieceStyleJudge(modelNames: ["stand-in"]) { request, profiles in
                request.pieceID == "grand-sofa"
                    ? nil : StandInPieceStyleJudge.judgment(typical: ["japandi"], profiles: profiles)
            }
            let model = try await open(judge: judge)
            await model.requestJudgeAllStyles()
            model.startJudgeAllStyles(modelName: "stand-in")
            await model.waitForJudgeAllStyles()
            let run = try #require(model.judgeAllStyles)
            #expect(run.judged == ["long-haul-sofa"])
            #expect(run.failures == [.init(pieceID: "grand-sofa", words: PieceSheetText.judgeFailure(.answer))])
            let lines = JudgeAllStylesText.summary(run, names: model.pieceNames)
            #expect(lines.contains("1 failed:"))
            #expect(lines.contains("Grand Sofa: " + PieceSheetText.judgeFailure(.answer)))
        }

        @Test func stopEndsAfterTheCallInFlight() async throws {
            try giveModels(["grand-sofa", "long-haul-sofa", "harbor-sofa"])
            let gate = Gate()
            let judge = StandInPieceStyleJudge(modelNames: ["stand-in"]) { _, profiles in
                await gate.wait()
                return StandInPieceStyleJudge.judgment(typical: ["japandi"], profiles: profiles)
            }
            let model = try await open(judge: judge)
            await model.requestJudgeAllStyles()
            model.startJudgeAllStyles(modelName: "stand-in")
            for _ in 0..<500 where judge.requests.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
            #expect(judge.requests.count == 1)
            let running = try #require(model.judgeAllStyles)
            #expect(JudgeAllStylesText.progress(running) == "Judging styles: 1 of 3…")
            #expect(model.judgingPieceIDs.count == 1)
            model.stopJudgeAllStyles()
            #expect(model.judgeAllStyles?.stopRequested == true)
            await gate.open()
            await model.waitForJudgeAllStyles()
            #expect(judge.requests.count == 1)
            let run = try #require(model.judgeAllStyles)
            #expect(run.judged.count == 1)
            #expect(run.end == .stopped)
            #expect(model.judgingPieceIDs.isEmpty)
            #expect(JudgeAllStylesText.summary(run, names: model.pieceNames).first?.hasPrefix("Stopped") == true)
            // The reading made before the stop is kept.
            #expect(piece(model, run.judged[0])?.style?.judged != nil)
            model.dismissJudgeAllStyles()
            #expect(model.judgeAllStyles == nil)
        }

        @Test func aStopDuringTheLastCallSaysStopped() async throws {
            try giveModels(["grand-sofa"])
            let gate = Gate()
            let judge = StandInPieceStyleJudge(modelNames: ["stand-in"]) { _, profiles in
                await gate.wait()
                return StandInPieceStyleJudge.judgment(typical: ["japandi"], profiles: profiles)
            }
            let model = try await open(judge: judge)
            await model.requestJudgeAllStyles()
            model.startJudgeAllStyles(modelName: "stand-in")
            for _ in 0..<500 where judge.requests.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
            model.stopJudgeAllStyles()
            await gate.open()
            await model.waitForJudgeAllStyles()
            let run = try #require(model.judgeAllStyles)
            #expect(run.judged == ["grand-sofa"])
            #expect(run.end == .stopped)
            #expect(JudgeAllStylesText.summary(run, names: model.pieceNames).first?.hasPrefix("Stopped") == true)
        }

        @Test func aPieceJudgedElsewhereDuringTheRunIsPassedOverAndTold() async throws {
            try giveModels(["grand-sofa", "long-haul-sofa"])
            let gate = Gate()
            let judge = StandInPieceStyleJudge(modelNames: ["stand-in"]) { _, profiles in
                await gate.wait()
                return StandInPieceStyleJudge.judgment(typical: ["japandi"], profiles: profiles)
            }
            let model = try await open(judge: judge)
            await model.requestJudgeAllStyles()
            #expect(model.judgeAllStylesQuestion?.pieceIDs == ["grand-sofa", "long-haul-sofa"])
            model.startJudgeAllStyles(modelName: "stand-in")
            for _ in 0..<500 where judge.requests.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
            // Judge Style from the second piece's sheet while the run judges the first.
            model.judgePieceStyle("long-haul-sofa")
            for _ in 0..<500 where judge.requests.count < 2 { try await Task.sleep(for: .milliseconds(10)) }
            await gate.open()
            await model.waitForJudgeAllStyles()
            await model.waitForStyleJudging()
            #expect(judge.requests.count == 2)
            let run = try #require(model.judgeAllStyles)
            #expect(run.judged == ["grand-sofa"])
            #expect(run.passedOver == ["long-haul-sofa"])
            #expect(
                JudgeAllStylesText.summary(run, names: model.pieceNames).contains(
                    "1 judged elsewhere during the run."))
        }

        @Test func twoQuickStartsMakeOneQuestionAndOneRun() async throws {
            try giveModels(["grand-sofa", "long-haul-sofa"])
            let judge = judge()
            let model = try await open(judge: judge)
            async let first: Void = model.requestJudgeAllStyles()
            async let second: Void = model.requestJudgeAllStyles()
            _ = await (first, second)
            #expect(model.judgeAllStylesQuestion?.pieceIDs == ["grand-sofa", "long-haul-sofa"])
            model.startJudgeAllStyles(modelName: "stand-in")
            model.startJudgeAllStyles(modelName: "stand-in")
            await model.requestJudgeAllStyles()
            #expect(model.judgeAllStylesQuestion == nil)
            await model.waitForJudgeAllStyles()
            #expect(judge.requests.map(\.pieceID) == ["grand-sofa", "long-haul-sofa"])
            #expect(model.judgeAllStyles?.judged == ["grand-sofa", "long-haul-sofa"])
        }

        /// Once a quit has begun, neither the question's Judge nor a piece's own starts a call (decision 1505).
        @Test func quittingStartsNoJudging() async throws {
            try giveModels(["grand-sofa", "long-haul-sofa"])
            let judge = judge()
            let model = try await open(judge: judge)
            await model.requestJudgeAllStyles()
            await model.stopEverything(endChildProcesses: {})
            model.startJudgeAllStyles(modelName: "stand-in")
            #expect(model.judgeAllStyles == nil)
            model.judgePieceStyle("grand-sofa")
            await model.waitForJudgeAllStyles()
            await model.waitForStyleJudging()
            #expect(judge.requests.isEmpty)
        }

        @Test func quittingDuringTheRunAsksThenStopsIt() async throws {
            try giveModels(["grand-sofa", "long-haul-sofa"])
            let gate = Gate()
            let judge = StandInPieceStyleJudge(modelNames: ["stand-in"]) { _, profiles in
                await gate.wait()
                return StandInPieceStyleJudge.judgment(typical: ["japandi"], profiles: profiles)
            }
            let model = try await open(judge: judge)
            #expect(model.quitQuestion == nil)
            await model.requestJudgeAllStyles()
            model.startJudgeAllStyles(modelName: "stand-in")
            for _ in 0..<500 where judge.requests.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
            #expect(model.quitQuestion == "Piece styles are being judged. Stop and quit?")
            var asked: String?
            let replied = Mutex<Bool?>(nil)
            let answer = StudioQuit.shouldTerminate(
                model: model, services: StudioServices(), bound: .milliseconds(200),
                confirm: {
                    asked = $0
                    return true
                },
                reply: { quit in replied.withLock { $0 = quit } })
            #expect(answer == .terminateLater)
            #expect(asked == "Piece styles are being judged. Stop and quit?")
            for _ in 0..<500 where replied.withLock({ $0 }) == nil { try await Task.sleep(for: .milliseconds(10)) }
            #expect(replied.withLock { $0 } == true)
            #expect(model.judgeAllStyles?.stopRequested == true)
            await gate.open()
            await model.waitForJudgeAllStyles()
            // The call in flight ended the run; the second piece was never asked about.
            #expect(judge.requests.count == 1)
            #expect(model.judgeAllStyles?.end == .stopped)
        }

        @Test func closingTheWindowWhileAPieceIsJudgedAsksAndStopsIt() async throws {
            try giveModels(["grand-sofa"])
            let gate = Gate()
            let judge = StandInPieceStyleJudge(modelNames: ["stand-in"]) { _, profiles in
                await gate.wait()
                return StandInPieceStyleJudge.judgment(typical: ["japandi"], profiles: profiles)
            }
            let model = try await open(judge: judge)
            model.judgePieceStyle("grand-sofa")
            for _ in 0..<500 where judge.requests.isEmpty { try await Task.sleep(for: .milliseconds(10)) }
            #expect(model.quitQuestion == "Piece styles are being judged. Stop and quit?")
            var asked: String?
            let quit = Mutex(false)
            let closes = StudioQuit.shouldClose(
                model: model, services: StudioServices(), bound: .milliseconds(200),
                confirm: {
                    asked = $0
                    return true
                }, quit: { quit.withLock { $0 = true } })
            #expect(!closes)
            #expect(asked == "Piece styles are being judged. Stop and quit?")
            for _ in 0..<500 where !quit.withLock({ $0 }) { try await Task.sleep(for: .milliseconds(10)) }
            #expect(quit.withLock { $0 })
            await gate.open()
            await model.waitForStyleJudging()
            #expect(model.judgingPieceIDs.isEmpty)
            #expect(model.quitQuestion == nil)
        }

        @Test func aUsageLimitEndsTheRunAndKeepsWhatWasJudged() async throws {
            try giveModels(["grand-sofa", "long-haul-sofa", "harbor-sofa"])
            let judge = LimitedJudge(answersBeforeLimit: 1)
            let model = try await open(judge: judge)
            await model.requestJudgeAllStyles()
            let question = try #require(model.judgeAllStylesQuestion)
            #expect(question.pieceIDs.count == 3)
            model.startJudgeAllStyles(modelName: "stand-in")
            await model.waitForJudgeAllStyles()
            #expect(judge.calls == 2)
            let run = try #require(model.judgeAllStyles)
            #expect(run.end == .usageLimit)
            #expect(run.judged == [question.pieceIDs[0]])
            #expect(piece(model, question.pieceIDs[0])?.style?.judged != nil)
            #expect(piece(model, question.pieceIDs[2])?.style == nil)
            let lines = JudgeAllStylesText.summary(run, names: model.pieceNames)
            #expect(lines.first?.contains("usage limit") == true)
            #expect(lines.first?.contains("kept") == true)
        }

        @Test func aRefusalEndsTheRun() async throws {
            try giveModels(["grand-sofa", "long-haul-sofa"])
            let judge = StandInPieceStyleJudge(refusal: "The launch's limit is reached.") { _, _ in nil }
            let model = try await open(judge: judge)
            await model.requestJudgeAllStyles()
            model.startJudgeAllStyles(modelName: "stand-in")
            await model.waitForJudgeAllStyles()
            let run = try #require(model.judgeAllStyles)
            #expect(run.end == .refused("The launch's limit is reached."))
            #expect(run.judged.isEmpty)
            #expect(run.position == 1)
        }

        /// `--judge-all-styles` needs `--piece-styles`, so its stand-in judge sits over the made-up house.
        @Test func theScreenshotOptionNeedsThePieceStyles() throws {
            let house = ["--fixture-house", "/made-up/house", "--room", "living-rect"]
            #expect(
                throws: StudioLaunchOptions.ParseError.conflicting("--judge-all-styles", "without --piece-styles")
            ) {
                try StudioLaunchOptions.parse(["app"] + house + ["--judge-all-styles", "ask"])
            }
            #expect(throws: StudioLaunchOptions.ParseError.invalidValue("--judge-all-styles", "maybe")) {
                try StudioLaunchOptions.parse(["app"] + house + ["--judge-all-styles", "maybe"])
            }
            let options = try StudioLaunchOptions.parse(
                ["app"] + house + [
                    "--piece-styles", "Fixtures/studio/piece-styles.json", "--judge-all-styles", "judging",
                ])
            #expect(options.judgeAllStyles == .judging)
            #expect(!options.readsHouseLocation)
        }

        @Test func nothingToJudgeSaysSo() async throws {
            let model = try await open(judge: judge())
            await model.requestJudgeAllStyles()
            let question = try #require(model.judgeAllStylesQuestion)
            #expect(question.pieceIDs.isEmpty)
            #expect(JudgeAllStylesText.title(question) == "No piece's style needs judging.")
        }
    }

    /// Holds each caller until opened.
    private actor Gate {
        private var isOpen = false
        private var waiting: [CheckedContinuation<Void, Never>] = []

        func wait() async {
            if isOpen { return }
            await withCheckedContinuation { waiting.append($0) }
        }

        func open() {
            isOpen = true
            for continuation in waiting { continuation.resume() }
            waiting = []
        }
    }

    /// A made-up judge whose model reaches its usage limit after `answersBeforeLimit` answers.
    private final class LimitedJudge: PieceStyleJudging, Sendable {
        let modelNames = ["stand-in"]
        let promptVersion = 2
        private let answersBeforeLimit: Int
        private let count = Mutex(0)

        init(answersBeforeLimit: Int) {
            self.answersBeforeLimit = answersBeforeLimit
        }

        var calls: Int { count.withLock { $0 } }

        func judge(_ request: PieceStyleRequest, profiles: [DesignProfile], modelName: String) async
            -> PieceStyleOutcome
        {
            let call = count.withLock { value in
                value += 1
                return value
            }
            guard call <= answersBeforeLimit else {
                return PieceStyleOutcome(judged: nil, errorKind: .quotaLimitReached)
            }
            return PieceStyleOutcome(
                judged: PieceStyle.Judged(
                    origin: request.origin,
                    judgment: StandInPieceStyleJudge.judgment(typical: ["japandi"], profiles: profiles),
                    model: modelName, promptVersion: promptVersion,
                    profileVersions: Dictionary(profiles.map { ($0.id, $0.version) }, uniquingKeysWith: { a, _ in a }),
                    sourceSHA256: request.sourceSHA256, date: Date(timeIntervalSince1970: 1_800_000_000)))
        }
    }
#endif
