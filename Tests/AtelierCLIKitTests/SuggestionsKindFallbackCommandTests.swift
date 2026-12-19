#if os(macOS)
    import ArgumentParser
    import AtelierCore
    import AtelierDesigner
    import AtelierDesignerTestSupport
    import AtelierEvals
    import AtelierStudio
    import Foundation
    import FoundationModels
    import Testing

    @testable import AtelierCLIKit

    /// `atelier suggestions index`'s fallback kind model and keyword table (decisions 1120 and 1121) over the made-up
    /// feed, whose two unmapped products are "Linden Row Two-Seat Settee" and "Quill Studio Curved Lounge Sofa":
    /// scripted models only, a temporary data directory, no network.
    struct SuggestionsKindFallbackCommandTests {
        static let refusal = LanguageModelError.guardrailViolation(
            .init(debugDescription: "May contain unsafe content"))

        /// A scripted model that refuses every kind request, or answers it with `kind`, and judges everything else.
        static func model(profiles: [String], kind: String?) -> ScriptedLanguageModel {
            let verdicts = profiles.map { #"{"profileID": "\#($0)", "verdict": "compatible"}"# }
                .joined(separator: ", ")
            let judgment =
                #"{"verdicts": [\#(verdicts)], "kind": "sofa", "materials": ["oak"], "visualWeight": "light", "#
                + #""legs": "exposed", "ornament": "none"}"#
            return ScriptedLanguageModel { request in
                guard request.instructions.contains("You name what one product") else { return .text(judgment) }
                return kind.map { .text(#"{"kind": "\#($0)"}"#) } ?? .failure(Self.refusal)
            }
        }

        static func kindRequests(_ model: ScriptedLanguageModel) -> Int {
            model.requests.filter { $0.instructions.contains("You name what one product") }.count
        }

        /// Runs the command with `models` by name; any other name is refused.
        static func run(_ arguments: [String], data: URL, models: [String: ScriptedLanguageModel]) async throws
            -> CapturedConsole
        {
            let environment = BakeoffCommandSupport.environment(
                data: data,
                resolveModel: { name in
                    guard let model = models[name] else {
                        throw ArgumentParser.ValidationError("No model may be made here: \(name)")
                    }
                    let billing: Billing = name == "on-device" ? .onDevice : .privateCloudCompute
                    return ModelDescriptor(name: name, billing: billing, concurrency: 1) { model }
                })
            let captured = CapturedConsole()
            try await SuggestionsCommand.$photoPause.withValue(.zero) {
                try await SuggestionsCommand.$transport.withValue(StandInTransport()) {
                    try await CommandEnvironment.$current.withValue(environment) {
                        try await SuggestionsCommand.execute(arguments, console: captured.console)
                    }
                }
            }
            return captured
        }

        @Test func anOnDeviceRefusalIsAskedOfTheJudgesModelAndCounted() async throws {
            let data = try SuggestionsIndexCommandTests.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let profiles = try BakeoffCommandSupport.profileIDs(data: data)
            let onDevice = Self.model(profiles: profiles, kind: nil)
            let pcc = Self.model(profiles: profiles, kind: "loveseat")
            let captured = try await Self.run(
                ["index", "made-up", "--limit", "6"], data: data, models: ["on-device": onDevice, "pcc": pcc])
            let text = captured.outputText
            #expect(text.contains("2 kinds proposed (2 by the fallback model)"), "\(text) \(captured.errorText)")
            #expect(Self.kindRequests(onDevice) == 2)
            #expect(Self.kindRequests(pcc) == 2)
            let products = try SuggestionStore(dataDirectory: data).products()
            let settee = try #require(products.first { $0.name == "Linden Row Two-Seat Settee" })
            #expect(settee.kind == .loveseat)
            #expect(settee.kindProposedBy == .model)
            // The fallback's calls are pcc's, counted in the ledger with the judge's: 2 kinds and 2 judgments.
            let ledger = BudgetLedger(url: data.appending(path: "evals/ledger.json"), cap: nil)
            #expect(try await ledger.privateCloudComputeCallsUsed == 4)
            #expect(try await ledger.onDeviceCallsUsed == 2)
        }

        @Test func noKindFallbackGoesStraightToTheKeywords() async throws {
            let data = try SuggestionsIndexCommandTests.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let profiles = try BakeoffCommandSupport.profileIDs(data: data)
            let onDevice = Self.model(profiles: profiles, kind: nil)
            let pcc = Self.model(profiles: profiles, kind: "loveseat")
            let captured = try await Self.run(
                ["index", "made-up", "--limit", "2", "--no-kind-fallback"], data: data,
                models: ["on-device": onDevice, "pcc": pcc])
            let text = captured.outputText
            #expect(text.contains("1 kinds proposed (1 by keywords)"), "\(text) \(captured.errorText)")
            #expect(Self.kindRequests(pcc) == 0)
            let products = try SuggestionStore(dataDirectory: data).products()
            // "Two-Seat Settee" names no kind in the table; "Curved Lounge Sofa" names a sofa.
            #expect(products.first { $0.name == "Linden Row Two-Seat Settee" }?.kindReading == .unmapped)
            let sofa = try #require(products.first { $0.name == "Quill Studio Curved Lounge Sofa" })
            #expect(sofa.kind == .sofa)
            #expect(sofa.kindProposedBy == .keywords)
            let status = try await Self.run(["status"], data: data, models: [:])
            #expect(status.outputText.contains("Kinds read from keywords after the kind models refused: 1."))
            #expect(status.outputText.contains("1 kind proposed, 1 of them by keywords"), "\(status.outputText)")
        }

        @Test func aNamedFallbackModelIsAskedInsteadOfTheJudge() async throws {
            let data = try SuggestionsIndexCommandTests.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let profiles = try BakeoffCommandSupport.profileIDs(data: data)
            let onDevice = Self.model(profiles: profiles, kind: nil)
            let pcc = Self.model(profiles: profiles, kind: "sofa")
            let other = Self.model(profiles: profiles, kind: "armchair")
            let captured = try await Self.run(
                ["index", "made-up", "--limit", "4", "--kind-fallback-model", "made-up-fallback"], data: data,
                models: ["on-device": onDevice, "pcc": pcc, "made-up-fallback": other])
            #expect(captured.outputText.contains("2 by the fallback model"), "\(captured.outputText)")
            #expect(Self.kindRequests(pcc) == 0)
            #expect(Self.kindRequests(other) == 2)
        }

        @Test func aNamedFallbackAndNoFallbackContradict() async throws {
            let data = try SuggestionsIndexCommandTests.dataDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let profiles = try BakeoffCommandSupport.profileIDs(data: data)
            let model = Self.model(profiles: profiles, kind: "sofa")
            await #expect(throws: (any Error).self) {
                _ = try await Self.run(
                    ["index", "made-up", "--kind-fallback-model", "pcc", "--no-kind-fallback"], data: data,
                    models: ["on-device": model, "pcc": model])
            }
        }
    }
#endif
