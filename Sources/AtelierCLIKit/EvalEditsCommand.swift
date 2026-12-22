import ArgumentParser
import AtelierCore
import AtelierDesigner
import AtelierEvals
import Foundation
import FoundationModels

extension EvalCommand {
    /// `atelier eval edits --model <name> [--cases <file>] [--cap <n>]` (decision 1216).
    public struct Edits: AsyncParsableCommand, Sendable {
        public static let configuration = CommandConfiguration(
            abstract: "Ask one model to read the made-up edit requests, and count those it reads as expected.",
            discussion: """
                Asks --model about each request in Evals/edit-requests/cases.json with the edit parser's prompt, one \
                counted call each and no fallback model, and prints whether it was read as expected, then the total. \
                An answer passes with the same edits: their types, the items, walls, openings, zones and styles they \
                name, their kinds of direction and turn, each length within 1 cm and a swap's price limit in dollars. \
                Where a question is expected, any question passes. A question and a swap's size, price and other \
                words are printed beside a pass, since all but the price are not compared. The styles are the shipped playbook's alone. No run directory is written. \
                A real run needs the owner's approval.

                Exits 0 when every request has a result, passed or not; 2 on a usage or load error before any call; 3 \
                when the budget stopped it; 4 when a call ended in a transport or setup failure; 5 when the model's \
                usage limit stopped it; and 130 when interrupted.
                """)

        @Option(help: "The model's name, such as claude-code:claude-sonnet-5-6.")
        var model: String

        @Option(help: "The file of cases; by default the repo's Evals/edit-requests/cases.json.")
        var cases: String?

        @Option(help: "The subscription call cap; defaults to ATELIER_EVAL_CALL_CAP, else 100.")
        var cap: Int?

        public init() {}

        public func run() async throws {
            let status = try await Interrupt.cancelingOnSignal { try await execute(console: .standard) }
            let code = Run.exitCode(for: status)
            if code != .success { throw code }
        }

        func execute(console: Console) async throws -> RunStatus {
            let environment = CommandEnvironment.current
            let fixtures = try environment.fixtures()
            let profiles = try shippedProfiles(environment)
            let file =
                cases.map { URL(fileURLWithPath: $0) }
                ?? environment.evalsDirectory(fixtures: fixtures).appending(path: "edit-requests/cases.json")
            let requests: [EditRequestCase]
            do {
                requests = try EditRequestCase.load(from: file, fixtures: fixtures, profiles: profiles)
            } catch {
                throw ArgumentParser.ValidationError(String(describing: error))
            }
            let descriptor = try environment.descriptor(model)
            guard descriptor.isAvailable() else {
                throw ArgumentParser.ValidationError("\(descriptor.name) is not available on this Mac.")
            }
            let languageModel: any LanguageModel
            do {
                languageModel = try descriptor.make()
            } catch {
                throw ArgumentParser.ValidationError("\(descriptor.name) could not be made: \(error)")
            }
            let accounting = CallAccounting.counted(in: try environment.ledger(cap: cap))

            var passed = 0
            var asked = 0
            var status = RunStatus.completed
            loop: for (index, request) in requests.enumerated() {
                let call = await EditParser.parse(
                    try request.input(fixtures: fixtures, profiles: profiles), model: languageModel,
                    modelName: descriptor.name, billing: descriptor.billing, accounting: accounting,
                    classifyFailure: descriptor.classifyFailure)
                if Task.isCancelled {
                    status = .canceled
                    break
                }
                if let refusal = call.refusal {
                    console.error(refusal)
                    status = .stoppedAtBudget
                    break
                }
                let line = "\(index + 1). \"\(request.words)\""
                if let answer = call.parsed {
                    asked += 1
                    if request.passes(answer) {
                        passed += 1
                        console.output("pass  \(line)")
                        for words in Self.uncompared(answer) { console.output("      \(words)") }
                    } else {
                        console.output("FAIL  \(line)")
                        console.output("      expected \(try EditCommand.json(request.expected))")
                        console.output("      answered \(try EditCommand.json(answer))")
                    }
                    continue
                }
                let failure = call.record.failure
                let words = "\(failure?.kind.rawValue ?? "answer"): \(failure?.message ?? "no answer")"
                switch failure?.kind {
                case .limit:
                    console.error("\(descriptor.name) stopped, \(words)")
                    status = .stoppedAtLimit
                    break loop
                case .transport, .setup:
                    // Says nothing about the model, so it is no result.
                    console.output("error \(line)")
                    console.output("      \(words)")
                    status = .completedWithErrors
                case .answer, .timeout, nil:
                    asked += 1
                    console.output("FAIL  \(line)")
                    console.output("      \(words)")
                }
            }
            let missing = requests.count - asked
            console.output(
                "\(descriptor.name) read \(passed) of \(asked) requests as expected"
                    + (missing == 0 ? "." : "; \(missing) of the \(requests.count) have no result."))
            return status
        }

        /// What the match rule does not compare in an answer that passed, for a reader to judge: a question, and a
        /// swap's words, with its price as the model wrote it.
        static func uncompared(_ answer: ParsedRequest) -> [String] {
            switch answer {
            case .question(let question):
                return ["asked \"\(question)\""]
            case .edits(let edits, _):
                func list(_ words: [String]) -> String { words.isEmpty ? "none" : words.joined(separator: ", ") }
                return edits.compactMap { edit in
                    guard case .swap(_, let constraint) = edit else { return nil }
                    return "size words: \(list(constraint.sizeWords.map(\.rawValue))); "
                        + "price: \(constraint.priceCeiling ?? "none"); other words: \(list(constraint.otherWords))"
                }
            }
        }

        /// The shipped styles without the owner's override or personal profile, so a result depends on no file outside
        /// the repo.
        private func shippedProfiles(_ environment: CommandEnvironment) throws -> [DesignProfile] {
            guard let shipped = Playbook.locateShipped(environment: environment.variables) else {
                throw ArgumentParser.ValidationError(
                    "No Playbook/ directory found; set ATELIER_PLAYBOOK_DIR or run in the repo.")
            }
            do {
                return BakeoffProfiles.vocabulary(try Playbook.load(from: shipped))
            } catch {
                throw ArgumentParser.ValidationError(String(describing: error))
            }
        }
    }
}
