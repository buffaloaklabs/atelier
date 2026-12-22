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

    /// `StudioPhotoInstructor` (decision 1333): the photo-instruction reader through a registry name, each call counted
    /// in a ledger under a temporary data directory and capped per launch by a budget built for the test. No test calls
    /// a real model or reads the owner's ledger.
    final class StudioPhotoInstructorTests {
        private struct Boom: Error {}

        private let directory: URL
        private var ledgerURL: URL { directory.appending(path: "evals/ledger.json") }

        static let answer =
            #"{"instruction": "Isolate the chair; remove the plant.", "keep": [1, 5], "needsEdit": false}"#

        init() throws {
            directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }

        deinit {
            try? FileManager.default.removeItem(at: directory)
        }

        private func instructor(_ model: ScriptedLanguageModel, cap: Int = 100) -> StudioPhotoInstructor {
            StudioPhotoInstructor(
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
                    modelNames: ["text-only", "scripted"]))
        }

        /// A made-up 8-by-8 PNG.
        private func image(_ name: String) throws -> URL {
            let context = try #require(
                CGContext(
                    data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.setFillColor(red: 0.6, green: 0.5, blue: 0.4, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
            let url = directory.appending(path: name)
            let destination = try #require(
                CGImageDestinationCreateWithURL(url as CFURL, "public.png" as CFString, 1, nil))
            CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
            #expect(CGImageDestinationFinalize(destination))
            return url
        }

        private func request() throws -> PhotoInstructionRequest {
            PhotoInstructionRequest(
                productName: "Made-up Chair", kind: "armchair", selectionLines: ["Color: Oatmeal."],
                photo: try image("photo.png"), markedPhoto: try image("marked.png"), numbers: [1, 2, 3],
                instruction: nil)
        }

        private func entries() async throws -> [BudgetLedger.Entry] {
            try await BudgetLedger(url: ledgerURL, cap: nil).entries
        }

        /// A model that cannot see is never offered or called.
        @Test func onlyModelsThatCanSeeAreOffered() async throws {
            let model = ScriptedLanguageModel(responses: [Self.answer])
            let instructor = instructor(model)
            #expect(instructor.modelNames == ["scripted"])
            let outcome = await instructor.read(try request(), modelName: "text-only")
            #expect(outcome.reading == nil)
            #expect(outcome.refusal != nil)
            #expect(try await entries().isEmpty)
        }

        @Test func aCallIsCountedOnce() async throws {
            let model = ScriptedLanguageModel(responses: [Self.answer])
            let outcome = await instructor(model).read(try request(), modelName: "scripted")
            let reading = try #require(outcome.reading)
            #expect(reading.instruction == "Isolate the chair; remove the plant.")
            #expect(reading.keep == [1])
            #expect(!reading.needsEdit)
            #expect(reading.model == "scripted")
            #expect(model.requests.count == 1)
            #expect(model.requests.first?.imageCount == 2)
            #expect(try await entries().count == 1)
        }

        /// A photo's reading and a request to the designer count toward one launch cap (decisions 1212 and 1333).
        @Test func theDesignerConversationSharesTheCap() async throws {
            let photo = ScriptedLanguageModel(responses: [Self.answer])
            let onDevice = ScriptedLanguageModel(responses: [#"{"edits": [{"type": "lock", "itemID": "sofa-1"}]}"#])
            let budget = StudioCallBudget(
                ledgerURL: ledgerURL, launchCap: 1,
                descriptor: { name in
                    switch name {
                    case "scripted":
                        ModelDescriptor(name: name, billing: .subscription, concurrency: 1, make: { photo })
                    case "on-device":
                        ModelDescriptor(name: name, billing: .onDevice, concurrency: 1, make: { onDevice })
                    default: throw Boom()
                    }
                },
                modelNames: ["scripted"])
            let first = await StudioPhotoInstructor(budget: budget).read(try request(), modelName: "scripted")
            #expect(first.reading != nil && budget.sinceLaunch == 1)
            let catalog = FixtureCatalog(root: repoRoot.appending(path: "Fixtures"))
            let asked = await StudioEditParser(budget: budget).parse(
                EditParseRequest(
                    room: try PreparedRoom(catalog.room("living-rect")),
                    layout: try catalog.layout(room: "living-rect", variant: "good"), selectedItemID: nil,
                    profiles: [], housePieces: [], turns: [], words: "Lock the made-up sofa"),
                chosen: nil)
            #expect(asked.parsed == nil && asked.failure?.contains("ATELIER_EVAL_CALL_CAP") == true)
            #expect(onDevice.requests.isEmpty)
            #expect(try await entries().count == 1)
        }

        @Test func aRefusedCallMakesNoReading() async throws {
            let model = ScriptedLanguageModel(responses: [Self.answer])
            let outcome = await instructor(model, cap: 0).read(try request(), modelName: "scripted")
            #expect(outcome.reading == nil)
            #expect(outcome.refusal?.contains("ATELIER_EVAL_CALL_CAP") == true)
            #expect(model.requests.isEmpty)
            #expect(try await entries().isEmpty)
        }

        @Test func anUndecodablePhotoMakesNoCall() async throws {
            let model = ScriptedLanguageModel(responses: [Self.answer])
            var request = try request()
            request.markedPhoto = directory.appending(path: "broken.jpg")
            try Data("not an image".utf8).write(to: request.markedPhoto)
            let outcome = await instructor(model).read(request, modelName: "scripted")
            #expect(outcome.reading == nil)
            #expect(model.requests.isEmpty)
            #expect(try await entries().isEmpty)
        }

        @Test func anAnswerFailureMakesNoReading() async throws {
            let model = ScriptedLanguageModel(responses: ["not JSON"])
            let outcome = await instructor(model).read(try request(), modelName: "scripted")
            #expect(outcome.reading == nil)
            #expect(outcome.refusal == nil)
            #expect(try await entries().count == 1)
        }
    }
#endif
