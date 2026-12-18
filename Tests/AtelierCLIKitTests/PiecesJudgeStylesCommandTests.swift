#if os(macOS)
    import ArgumentParser
    import AtelierCore
    import AtelierDesigner
    import AtelierDesignerTestSupport
    import AtelierEvals
    import AtelierStudio
    import CoreGraphics
    import Foundation
    import ImageIO
    import Testing

    @testable import AtelierCLIKit

    /// `atelier pieces judge-styles` (decision 1064) over a temporary data directory, a made-up product catalog and
    /// pieces folder, and a scripted model: no real model, no owner's data.
    struct PiecesJudgeStylesCommandTests {
        static let date = Date(timeIntervalSince1970: 1_800_000_000)

        /// A data directory with a catalog entry holding one made-up photo, and a pieces folder with a piece linked
        /// to it, a model-only piece and a bare one.
        /// A made-up 8-by-8 PNG.
        static func png() throws -> Data {
            let context = try #require(
                CGContext(
                    data: nil, width: 8, height: 8, bitsPerComponent: 8, bytesPerRow: 0,
                    space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue))
            context.setFillColor(red: 0.6, green: 0.5, blue: 0.4, alpha: 1)
            context.fill(CGRect(x: 0, y: 0, width: 8, height: 8))
            let data = NSMutableData()
            let destination = try #require(CGImageDestinationCreateWithData(data, "public.png" as CFString, 1, nil))
            CGImageDestinationAddImage(destination, try #require(context.makeImage()), nil)
            #expect(CGImageDestinationFinalize(destination))
            return data as Data
        }

        static func setUp(photo: Data? = nil) throws -> (data: URL, pieces: URL) {
            let data = try temporaryDirectory()
            let products = LocalProductCatalog(url: data.appending(path: "catalog"), now: { date })
            let model = data.appending(path: "model.usdz")
            try (Data([0x50, 0x4B, 0x03, 0x04]) + Data(repeating: 7, count: 60)).write(to: model)
            let photoFile = data.appending(path: "chair.png")
            try (photo ?? png()).write(to: photoFile)
            let entry = try products.add(
                CatalogEntryDraft(
                    identifiers: [ProductIdentifier.canonicalURL("https://shop.example.com/p/made-up-chair")!],
                    name: "Made-up Chair", productURL: "https://shop.example.com/p/made-up-chair",
                    provenance: .pageModel(url: "https://models.example.com/chair.usdz")),
                workingModel: model, fullModel: nil, photos: [photoFile])
            let folder = data.appending(path: "house/pieces")
            let catalog = PieceCatalog(url: folder)
            let size = ItemSize(width: 0.8, depth: 0.8, height: 0.8)
            _ = try catalog.add(
                PieceDraft(name: "Made-up Chair", kind: .armchair, size: size, catalogEntryID: entry.id))
            let lounge = try catalog.add(PieceDraft(name: "Made-up Lounge", kind: .armchair, size: size))
            _ = try catalog.attachModel(from: model, to: lounge.id)
            _ = try catalog.add(PieceDraft(name: "Made-up Sofa", kind: .sofa, size: size))
            return (data, folder)
        }

        /// A scripted model answering the judge for every loaded profile.
        static func model(profiles: [String]) -> ScriptedLanguageModel {
            let verdicts = profiles.map { #"{"profileID": "\#($0)", "verdict": "compatible"}"# }
                .joined(separator: ", ")
            let judgment =
                #"{"verdicts": [\#(verdicts)], "kind": "armchair", "materials": ["oak"], "visualWeight": "light", "#
                + #""legs": "exposed", "ornament": "none"}"#
            return ScriptedLanguageModel { _ in .text(judgment) }
        }

        static func run(
            _ arguments: [String], data: URL, model: ScriptedLanguageModel?, billing: Billing = .privateCloudCompute
        ) async throws -> CapturedConsole {
            let environment = BakeoffCommandSupport.environment(
                data: data,
                resolveModel: { name in
                    guard let model else { throw ArgumentParser.ValidationError("No model may be made here: \(name)") }
                    return ModelDescriptor(name: name, billing: billing, concurrency: 1) { model }
                })
            let captured = CapturedConsole()
            try await CommandEnvironment.$current.withValue(environment) {
                let command = try PiecesCommand.JudgeStyles.parse(arguments)
                try await command.execute(console: captured.console)
            }
            return captured
        }

        static func ledger(_ data: URL) -> BudgetLedger {
            BudgetLedger(url: data.appending(path: "evals/ledger.json"), cap: nil)
        }

        @Test func judgesAPieceWithAPhotoAndCountsTheCall() async throws {
            let (data, pieces) = try Self.setUp()
            defer { try? FileManager.default.removeItem(at: data) }
            let profiles = try BakeoffCommandSupport.profileIDs(data: data)
            let console = try await Self.run(
                ["--pieces", pieces.path], data: data, model: Self.model(profiles: profiles))
            #expect(console.outputText.contains("Judged (1): made-up-chair"))
            #expect(console.outputText.contains("Model and no photo, left for Drawing Room (1): made-up-lounge"))
            #expect(console.outputText.contains("No photo on this Mac and no model (1): made-up-sofa"))
            #expect(try await Self.ledger(data).privateCloudComputeCallsUsed == 1)
            let judged = try #require(try PieceCatalog(url: pieces).piece("made-up-chair")?.style?.judged)
            #expect(judged.model == "pcc")
            #expect(judged.origin == .photo)
            #expect(judged.promptVersion == 2)
        }

        @Test func secondRunJudgesNothing() async throws {
            let (data, pieces) = try Self.setUp()
            defer { try? FileManager.default.removeItem(at: data) }
            let model = Self.model(profiles: try BakeoffCommandSupport.profileIDs(data: data))
            _ = try await Self.run(["--pieces", pieces.path], data: data, model: model)
            let again = try await Self.run(["--pieces", pieces.path], data: data, model: model)
            #expect(again.outputText.contains("Already current (1): made-up-chair"))
            #expect(again.outputText.contains("0 calls."))
            #expect(try await Self.ledger(data).privateCloudComputeCallsUsed == 1)
        }

        @Test func leavesTheOwnersChoiceAlone() async throws {
            let (data, pieces) = try Self.setUp()
            defer { try? FileManager.default.removeItem(at: data) }
            let choice = PieceStyle.Choice(typical: ["japandi"], date: Self.date)
            try PieceCatalog(url: pieces).setStyleChoice(choice, of: "made-up-chair")
            let console = try await Self.run(
                ["--pieces", pieces.path], data: data,
                model: Self.model(profiles: try BakeoffCommandSupport.profileIDs(data: data)))
            #expect(console.outputText.contains("Style chosen by you, left alone (1): made-up-chair"))
            #expect(try PieceCatalog(url: pieces).piece("made-up-chair")?.style == PieceStyle(choice: choice))
            #expect(try await Self.ledger(data).privateCloudComputeCallsUsed == 0)
        }

        /// `--force` judges a current reading again (decision 1075).
        @Test func forceJudgesACurrentReadingAgain() async throws {
            let (data, pieces) = try Self.setUp()
            defer { try? FileManager.default.removeItem(at: data) }
            let model = Self.model(profiles: try BakeoffCommandSupport.profileIDs(data: data))
            _ = try await Self.run(["--pieces", pieces.path], data: data, model: model)
            let again = try await Self.run(["--pieces", pieces.path, "--force"], data: data, model: model)
            #expect(again.outputText.contains("Judged (1): made-up-chair"))
            #expect(try await Self.ledger(data).privateCloudComputeCallsUsed == 2)
        }

        /// No cap unless `--cap` names one (decisions 1064 and 1075).
        @Test func capRefusesPastIt() async throws {
            let (data, pieces) = try Self.setUp()
            defer { try? FileManager.default.removeItem(at: data) }
            let model = Self.model(profiles: try BakeoffCommandSupport.profileIDs(data: data))
            await #expect(throws: ExitCode.self) {
                _ = try await Self.run(
                    ["--pieces", pieces.path, "--cap", "0"], data: data, model: model, billing: .subscription)
            }
            #expect(model.requests.isEmpty)
        }

        /// A photo that does not decode makes no call (decision 1072): the made-up photo here is text.
        @Test func anUndecodablePhotoIsReported() async throws {
            let (data, pieces) = try Self.setUp(photo: Data("made-up photo, not an image".utf8))
            defer { try? FileManager.default.removeItem(at: data) }
            let model = Self.model(profiles: try BakeoffCommandSupport.profileIDs(data: data))
            let console = try await Self.run(["--pieces", pieces.path], data: data, model: model)
            #expect(
                console.outputText.contains("Photo could not be read, so no call was made on it (1): made-up-chair"))
            #expect(model.requests.isEmpty)
        }

        @Test func dryRunMakesNoCall() async throws {
            let (data, pieces) = try Self.setUp()
            defer { try? FileManager.default.removeItem(at: data) }
            let model = Self.model(profiles: try BakeoffCommandSupport.profileIDs(data: data))
            let console = try await Self.run(["--pieces", pieces.path, "--dry-run"], data: data, model: model)
            #expect(console.outputText.contains("Would judge (1): made-up-chair"))
            #expect(model.requests.isEmpty)
            #expect(try PieceCatalog(url: pieces).piece("made-up-chair")?.style == nil)
        }

        @Test func standInIsNotCounted() async throws {
            let (data, pieces) = try Self.setUp()
            defer { try? FileManager.default.removeItem(at: data) }
            let console = try await Self.run(
                ["--pieces", pieces.path, "--model", "stand-in"], data: data,
                model: Self.model(profiles: try BakeoffCommandSupport.profileIDs(data: data)), billing: .none)
            #expect(console.outputText.contains("Judged (1): made-up-chair"))
            #expect(!FileManager.default.fileExists(atPath: data.appending(path: "evals/ledger.json").path))
        }

        @Test func unknownModelIsAUsageError() async throws {
            let (data, pieces) = try Self.setUp()
            defer { try? FileManager.default.removeItem(at: data) }
            await #expect(throws: ArgumentParser.ValidationError.self) {
                _ = try await Self.run(["--pieces", pieces.path, "--model", "made-up"], data: data, model: nil)
            }
        }
    }
#endif
