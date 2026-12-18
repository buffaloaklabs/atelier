#if os(macOS)
    import AtelierCore
    import AtelierDesigner
    import AtelierDesignerTestSupport
    import AtelierEvals
    import AtelierStudio
    import CoreGraphics
    import Foundation
    import FoundationModels
    import ImageIO
    import Testing

    @testable import AtelierStudioModels

    /// `StudioPieceStyleJudge` (decision 1063): the style judge through a registry name, each call counted in a ledger
    /// under a temporary data directory and capped per launch by a budget built for the test. No test calls a real
    /// model or reads the owner's ledger.
    final class StudioPieceStyleJudgeTests {
        private struct Boom: Error {}

        private let directory: URL
        private var ledgerURL: URL { directory.appending(path: "evals/ledger.json") }

        static let profiles: [DesignProfile] = ["japandi", "modern"].map { id in
            DesignProfile(
                id: id, title: id.capitalized, kind: .style, summary: "A made-up summary.", version: 1, sources: [],
                tendencies: [], allowsRugsOffDirections: false, allowsAngledFurniture: false,
                selection: ProfileSelection(favoredKinds: [], avoidedKinds: [], heightBias: nil), palette: [],
                materials: ["oak"], arrangement: [], avoid: [])
        }

        static let answer =
            #"{"verdicts": [{"profileID": "japandi", "verdict": "typical"}, {"profileID": "modern", "verdict": "off"}], "#
            + #""kind": "armchair", "materials": ["oak"], "visualWeight": "light", "legs": "exposed", "ornament": "none"}"#

        init() throws {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        deinit {
            try? FileManager.default.removeItem(at: directory)
        }

        private func judge(_ model: ScriptedLanguageModel, cap: Int = 100) -> StudioPieceStyleJudge {
            StudioPieceStyleJudge(
                budget: StudioCallBudget(
                    ledgerURL: ledgerURL, launchCap: cap,
                    descriptor: { name in
                        if name == "text-only" {
                            return ModelDescriptor(
                                name: name, billing: .subscription, concurrency: 1,
                                make: {
                                    ScriptedLanguageModel(
                                        responses: [], capabilities: LanguageModelCapabilities([.guidedGeneration]))
                                })
                        }
                        guard name == "scripted" else { throw Boom() }
                        return ModelDescriptor(name: name, billing: .subscription, concurrency: 1, make: { model })
                    },
                    modelNames: ["scripted", "text-only"]),
                now: { Date(timeIntervalSince1970: 1_800_000_000) })
        }

        /// A made-up 8-by-8 PNG.
        private func image() throws -> URL {
            let context = try #require(
                CGContext(
                    data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.setFillColor(red: 0.6, green: 0.5, blue: 0.4, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
            let url = directory.appending(path: "photo.png")
            let destination = try #require(
                CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
            CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
            #expect(CGImageDestinationFinalize(destination))
            return url
        }

        private func request() throws -> PieceStyleRequest {
            PieceStyleRequest(
                pieceID: "made-up-chair", name: "Made-up Chair", maker: "Made-up Maker", text: "Kind: armchair.",
                imageFile: try image(), origin: .photo, sourceSHA256: String(repeating: "c", count: 64))
        }

        private func entries() async throws -> [BudgetLedger.Entry] {
            try await BudgetLedger(url: ledgerURL, cap: nil).entries
        }

        @Test func judgesThroughTheLaunchBudget() async throws {
            let model = ScriptedLanguageModel(responses: [Self.answer])
            let outcome = await judge(model).judge(try request(), profiles: Self.profiles, modelName: "scripted")
            let judged = try #require(outcome.judged)
            #expect(judged.model == "scripted")
            #expect(judged.promptVersion == 2)
            #expect(judged.origin == .photo)
            #expect(judged.judgment.verdicts == ["japandi": .typical, "modern": .off])
            #expect(judged.profileVersions == ["japandi": 1, "modern": 1])
            #expect(try await entries().count == 1)
        }

        @Test func theImageIsAttached() async throws {
            let model = ScriptedLanguageModel(responses: [Self.answer])
            _ = await judge(model).judge(try request(), profiles: Self.profiles, modelName: "scripted")
            #expect(model.requests.first?.imageCount == 1)
            #expect(model.requests.first?.prompt.contains("Made-up Chair") == true)
        }

        @Test func aRefusedCallIsARefusal() async throws {
            let model = ScriptedLanguageModel(responses: [Self.answer])
            let outcome = await judge(model, cap: 0).judge(
                try request(), profiles: Self.profiles, modelName: "scripted")
            #expect(outcome.judged == nil)
            #expect(outcome.refusal?.contains("ATELIER_EVAL_CALL_CAP") == true)
            #expect(model.requests.isEmpty)
            #expect(try await entries().isEmpty)
        }

        @Test func anAnswerFailureHasNoReading() async throws {
            let model = ScriptedLanguageModel(responses: ["not JSON"])
            let outcome = await judge(model).judge(try request(), profiles: Self.profiles, modelName: "scripted")
            #expect(outcome.judged == nil)
            #expect(outcome.errorKind == .answer)
            #expect(try await entries().count == 1)
        }

        /// A model that cannot see is never offered or called (decision 1073).
        @Test func textOnlyModelsAreNotOffered() async throws {
            let model = ScriptedLanguageModel(responses: [Self.answer])
            let judge = judge(model)
            #expect(judge.modelNames == ["scripted"])
            let outcome = await judge.judge(try request(), profiles: Self.profiles, modelName: "text-only")
            #expect(outcome.refusal != nil)
            #expect(try await entries().isEmpty)
        }

        /// A photo that does not decode makes no call (decision 1072).
        @Test func anUndecodablePhotoMakesNoCall() async throws {
            let model = ScriptedLanguageModel(responses: [Self.answer])
            var request = try request()
            request.imageFile = directory.appending(path: "broken.jpg")
            try Data("not an image".utf8).write(to: request.imageFile)
            let outcome = await judge(model).judge(request, profiles: Self.profiles, modelName: "scripted")
            #expect(outcome.imageUnreadable)
            #expect(outcome.judged == nil)
            #expect(model.requests.isEmpty)
            #expect(try await entries().isEmpty)
        }

        @Test func anUnknownModelIsRefusedWithoutACall() async throws {
            let model = ScriptedLanguageModel(responses: [Self.answer])
            let outcome = await judge(model).judge(try request(), profiles: Self.profiles, modelName: "made-up")
            #expect(outcome.refusal != nil)
            #expect(try await entries().isEmpty)
        }
    }
#endif
