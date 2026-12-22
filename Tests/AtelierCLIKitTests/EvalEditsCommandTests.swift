#if os(macOS)
    import ArgumentParser
    import AtelierCore
    import AtelierDesigner
    import AtelierDesignerTestSupport
    import AtelierEvals
    import Foundation
    import FoundationModels
    import Testing

    @testable import AtelierCLIKit

    /// `atelier eval edits` (decision 1216) over the made-up cases, a scripted model and a temporary data directory
    /// (`ATELIER_DATA_DIR`): no real model.
    struct EvalEditsCommandTests {
        private struct MadeUpFailure: GenerationFailureClassifying {
            var failureKind: GenerationRecord.Failure.Kind
            var rawAnswer: String? { nil }
        }

        private static func run(
            _ model: ScriptedLanguageModel, data: URL, arguments: [String] = []
        ) async throws -> (console: CapturedConsole, status: RunStatus) {
            let environment = BakeoffCommandSupport.environment(
                data: data,
                resolveModel: { name in
                    ModelDescriptor(name: name, billing: .subscription, concurrency: 1) { model }
                })
            let captured = CapturedConsole()
            let status = try await CommandEnvironment.$current.withValue(environment) {
                try await EvalCommand.Edits.parse(["--model", "made-up"] + arguments).execute(console: captured.console)
            }
            return (captured, status)
        }

        private static func counted(_ data: URL) async throws -> [String] {
            try await BudgetLedger(url: data.appending(path: "evals/ledger.json"), cap: nil).entries.map(\.model)
        }

        /// What a model that reads each request as expected answers, by the request's words. The lengths are the
        /// owner's words and Core reads them.
        private static let answers: [(words: String, answer: EditRequestWire)] = [
            (
                "Move the lounge chair six inches",
                one(
                    EditWire(
                        type: "move", itemID: "armchair-1", direction: "towardItem", targetID: "coffee-table-1",
                        distance: "six inches"))
            ),
            (
                "Move the armchair a foot",
                one(
                    EditWire(
                        type: "move", itemID: "armchair", direction: "towardItem", targetID: "sofa-1",
                        distance: "a foot"))
            ),
            (
                "Turn this to face window-1",
                one(EditWire(type: "rotate", itemID: "reading-chair-1", targetID: "window-1", turn: "faceOpening"))
            ),
            (
                "Turn the reading chair a quarter",
                one(EditWire(type: "rotate", itemID: "armchair-1", turn: "quarterLeft"))
            ),
            ("Make the rug larger", one(EditWire(type: "resize", itemID: "rug-1", resize: "larger"))),
            (
                "Make the dresser four feet wide",
                one(EditWire(type: "resize", itemID: "dresser-1", resize: "size", width: "four feet"))
            ),
            ("Take out the plant", one(EditWire(type: "remove", itemID: "plant-1"))),
            ("Remove the piano", EditRequestWire(edits: [], question: "There is no piano. What should go?")),
            ("Lock the bed", one(EditWire(type: "lock", itemID: "bed-1"))),
            ("Unlock the sofa", one(EditWire(type: "unlock", itemID: "sofa-1"))),
            ("swap this", one(EditWire(type: "swap", itemID: "sofa-1", sizeWords: ["smaller"]))),
            (
                "Replace the entry console",
                one(EditWire(type: "swap", itemID: "console-1", sizeWords: ["narrower"], priceCeiling: "$400"))
            ),
            (
                "Add a side table",
                one(EditWire(type: "add", targetID: "reading-chair-1", kind: "sideTable", zoneID: "reading"))
            ),
            ("Put an ottoman", one(EditWire(type: "add", kind: "ottoman", zoneID: "conversation"))),
            ("Make the whole room feel Japandi", one(EditWire(type: "restyle", profileID: "japandi"))),
            ("Restyle the room", one(EditWire(type: "restyle", profileID: "mid-century-modern"))),
            (
                "Turn the reading zone into",
                one(EditWire(type: "changeZoneIntent", zoneID: "reading", purpose: "work"))
            ),
            (
                "Use the reading zone for storage",
                one(EditWire(type: "changeZoneIntent", zoneID: "reading", purpose: "storage"))
            ),
            (
                "Show me another arrangement",
                one(EditWire(type: "tryAlternative", scope: "zone", scopeID: "reading"))
            ),
            ("Try a different arrangement", one(EditWire(type: "tryAlternative", scope: "room"))),
        ]

        private static func one(_ edit: EditWire) -> EditRequestWire { EditRequestWire(edits: [edit]) }

        /// A model that answers each request from `answers`, or `otherwise` for one whose words start with `except`.
        private static func model(
            except: String? = nil, otherwise: ScriptedLanguageModel.Reply = .text("Made-up prose")
        ) -> ScriptedLanguageModel {
            ScriptedLanguageModel { request in
                let words = request.prompt.split(separator: "\n").last.map(String.init) ?? ""
                if let except, words.hasPrefix("\"\(except)") { return otherwise }
                guard let entry = answers.first(where: { words.hasPrefix("\"\($0.words)") }) else {
                    return .text("No made-up answer for \(words)")
                }
                return .text(entry.answer.generatedContent.jsonString)
            }
        }

        @Test func aScriptedModelAnsweringEveryCasePassesTwenty() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let (console, status) = try await Self.run(Self.model(), data: data)
            #expect(status == .completed)
            #expect(
                console.outputText.contains("made-up read 20 of 20 requests as expected."), "\(console.outputText)")
            #expect(try await Self.counted(data) == Array(repeating: "made-up", count: 20))
            // What the match rule does not compare is printed beside a pass, for a reader to judge.
            let text = console.outputText
            #expect(text.contains("asked \"Which armchair: armchair-1 or armchair-2?\""), "\(text)")
            #expect(text.contains("asked \"There is no piano. What should go?\""), "\(text)")
            #expect(text.contains("size words: smaller; price: none; other words: none"), "\(text)")
            #expect(text.contains("size words: narrower; price: $400; other words: none"), "\(text)")
            // The ledger alone is written: no run directory.
            let evals = try FileManager.default.contentsOfDirectory(atPath: data.appending(path: "evals").path)
            #expect(evals.allSatisfy { $0.contains("ledger") }, "\(evals)")
        }

        /// The model's own failures count against it: a wrong reading, prose, a refusal.
        @Test func aWrongAnswerIsPrintedBesideTheExpectedOne() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let wrong = Self.one(EditWire(type: "tryAlternative", scope: "item", scopeID: "sofa-1"))
            let (console, status) = try await Self.run(
                Self.model(except: "swap this", otherwise: .text(wrong.generatedContent.jsonString)), data: data)
            #expect(status == .completed)
            let text = console.outputText
            #expect(text.contains(#"FAIL  11. "swap this for something smaller""#), "\(text)")
            #expect(
                text.contains(#"answered {"dropped":[],"edits":[{"scope":{"id":"sofa-1","type":"item"}"#), "\(text)")
            #expect(text.contains("made-up read 19 of 20 requests as expected."), "\(text)")

            let prose = try await Self.run(Self.model(except: "Unlock"), data: data)
            #expect(prose.status == .completed)
            #expect(prose.console.outputText.contains("made-up read 19 of 20"), "\(prose.console.outputText)")
        }

        /// A spent cap and a usage limit stop the run, and the requests left have no result.
        @Test func aStoppedRunSaysHowManyWereNotAsked() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let capped = try await Self.run(Self.model(), data: data, arguments: ["--cap", "3"])
            #expect(capped.status == .stoppedAtBudget)
            #expect(
                capped.console.outputText.contains("read 3 of 3 requests as expected; 17 of the 20 have no result."),
                "\(capped.console.outputText)")

            let limited = try await Self.run(
                Self.model(except: "Turn this", otherwise: .failure(MadeUpFailure(failureKind: .limit))), data: data)
            #expect(limited.status == .stoppedAtLimit)
            #expect(limited.console.outputText.contains("18 of the 20 have no result."))
        }

        /// A transport or setup failure says nothing about the model: the run goes on and exits 4.
        @Test(arguments: [GenerationRecord.Failure.Kind.transport, .setup])
        func aFailedCallHasNoResultAndTheRunExitsFour(kind: GenerationRecord.Failure.Kind) async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let (console, status) = try await Self.run(
                Self.model(except: "Turn this", otherwise: .failure(MadeUpFailure(failureKind: kind))), data: data)
            #expect(status == .completedWithErrors)
            #expect(EvalCommand.Run.exitCode(for: status).rawValue == 4)
            let text = console.outputText
            #expect(text.contains(#"error 3. "Turn this to face window-1""#), "\(text)")
            #expect(text.contains("read 19 of 19 requests as expected; 1 of the 20 have no result."), "\(text)")
        }

        @Test func anUnreadableCasesFileIsAUsageErrorBeforeAnyCall() async throws {
            let data = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: data) }
            let model = Self.model()
            await #expect(throws: ArgumentParser.ValidationError.self) {
                _ = try await Self.run(
                    model, data: data, arguments: ["--cases", data.appending(path: "none.json").path])
            }
            #expect(model.requests.isEmpty)
        }
    }
#endif
