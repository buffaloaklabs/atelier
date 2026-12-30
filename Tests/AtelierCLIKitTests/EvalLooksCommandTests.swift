#if os(macOS)
    import ArgumentParser
    import AtelierDesigner
    import AtelierDesignerTestSupport
    import AtelierEvals
    import Foundation
    import FoundationModels
    import Testing

    @testable import AtelierCLIKit

    /// `atelier eval looks` (decision 2126) over the made-up cases, a scripted model and a temporary data directory: no
    /// real model.
    struct EvalLooksCommandTests {
        private struct MadeUpFailure: GenerationFailureClassifying {
            var failureKind: GenerationRecord.Failure.Kind
            var rawAnswer: String? { nil }
        }

        private static func run(
            _ model: ScriptedLanguageModel, data: URL, arguments: [String] = []
        ) async throws -> (text: String, status: RunStatus) {
            let environment = BakeoffCommandSupport.environment(
                data: data,
                resolveModel: { name in
                    ModelDescriptor(name: name, billing: .subscription, concurrency: 1) { model }
                })
            let captured = CapturedConsole()
            let status = try await CommandEnvironment.$current.withValue(environment) {
                try await EvalCommand.Looks.parse(["--model", "made-up"] + arguments).execute(console: captured.console)
            }
            return (captured.outputText, status)
        }

        /// A model that names each case's expected product by its label, or `otherwise` for the case asking for `except`.
        private static func model(
            except: String? = nil, otherwise: ScriptedLanguageModel.Reply = .text("Made-up prose")
        ) throws -> ScriptedLanguageModel {
            let cases = try LookRequestSet.load(
                from: URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
                    .deletingLastPathComponent().appending(path: "Evals/look-requests/cases.json")
            ).cases
            return ScriptedLanguageModel { request in
                guard let item = cases.first(where: { request.prompt.contains("Asked for: \($0.words)\n") }) else {
                    return .text("No made-up answer")
                }
                if item.words == except { return otherwise }
                guard let best = item.best.first, let index = item.products.firstIndex(of: best) else {
                    return .text(#"{"matches": []}"#)
                }
                return .text(#"{"matches": [{"product": "p\#(index + 1)", "quality": "good", "misses": ""}]}"#)
            }
        }

        @Test func aModelThatChoosesAsExpectedPassesTwentyCountedCalls() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let model = try Self.model()
            let (text, status) = try await Self.run(model, data: data)
            #expect(status == .completed)
            #expect(text.contains("made-up chose as expected for 20 of 20 requests."), "\(text)")
            #expect(text.contains("answered sofa-forest good") && text.contains("answered none"), "\(text)")
            #expect(model.requests.allSatisfy { $0.imageCount > 0 })
            let ledger = BudgetLedger(url: data.appending(path: "evals/ledger.json"), cap: nil)
            #expect(try await ledger.entries.count == 20)
        }

        @Test func aWrongChoiceIsPrintedBesideTheExpectedOne() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let wrong = #"{"matches": [{"product": "p1", "quality": "close", "misses": "it is orange"}]}"#
            let (text, status) = try await Self.run(
                try Self.model(except: "Something greener", otherwise: .text(wrong)), data: data)
            #expect(status == .completed)
            #expect(text.contains("expected sofa-forest\n      answered sofa-rust close (it is orange)"), "\(text)")
            #expect(text.contains("19 of 20 requests."), "\(text)")
        }

        @Test func aStoppedRunSaysHowManyWereNotAskedAndAFailedCallIsNoResult() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let capped = try await Self.run(try Self.model(), data: data, arguments: ["--cap", "3"])
            #expect(capped.status == .stoppedAtBudget)
            #expect(capped.text.contains("3 of 3 requests; 17 of the 20 have no result."), "\(capped.text)")
            let failing: [(GenerationRecord.Failure.Kind, RunStatus, String)] = [
                (.limit, .stoppedAtLimit, "0 of 0 requests; 20 of the 20"),
                (.transport, .completedWithErrors, "19 of 19 requests; 1 of the 20"),
            ]
            for (kind, expected, words) in failing {
                let run = try await Self.run(
                    try Self.model(
                        except: "Something greener", otherwise: .failure(MadeUpFailure(failureKind: kind))),
                    data: data)
                #expect(run.status == expected && run.text.contains(words), "\(run.text)")
            }
        }

        @Test func aModelThatCannotSeeAndAnUnreadableFileAreRefusedBeforeAnyCall() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let blind = ScriptedLanguageModel(
                responses: [], capabilities: LanguageModelCapabilities([.guidedGeneration]))
            await #expect(throws: ArgumentParser.ValidationError.self) { _ = try await Self.run(blind, data: data) }
            let model = try Self.model()
            await #expect(throws: ArgumentParser.ValidationError.self) {
                _ = try await Self.run(
                    model, data: data, arguments: ["--cases", data.appending(path: "none.json").path])
            }
            #expect(blind.requests.isEmpty && model.requests.isEmpty)
        }
    }
#endif
