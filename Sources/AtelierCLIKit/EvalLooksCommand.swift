import ArgumentParser
import AtelierDesigner
import AtelierEvals
import Foundation
import FoundationModels

extension EvalCommand {
    /// `atelier eval looks --model <name> [--cases <file>] [--cap <n>]` (decision 2126).
    public struct Looks: AsyncParsableCommand, Sendable {
        public static let configuration = CommandConfiguration(
            abstract: "Ask one model which made-up products suit each made-up request, and count those it gets right.",
            discussion: """
                Asks --model about each request in Evals/look-requests/cases.json with the prompt a change spoken in \
                the headset uses, one counted call each and no fallback model, and prints whether it chose as \
                expected, then the total. The products' photos are drawn. A request passes when the first product, \
                good ones before close ones as the app takes them, is one of those expected and none that plainly \
                does not suit is named; where none suits, when none is named. No run directory is written. A real run needs the owner's approval.

                Exits 0 when every request has a result, passed or not; 2 on a usage or load error before any call, a \
                model that cannot see photos included; 3 when the budget stopped it; 4 when a call ended in a \
                transport or setup failure; 5 when the model's usage limit stopped it; and 130 when interrupted.
                """)

        @Option(help: "The model's name, such as claude-code:claude-sonnet-5-6.")
        var model: String

        @Option(help: "The file of cases; by default the repo's Evals/look-requests/cases.json.")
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
            let set: LookRequestSet
            do {
                let file =
                    try cases.map { URL(fileURLWithPath: $0) }
                    ?? environment.evalsDirectory(fixtures: try environment.fixtures())
                    .appending(path: "look-requests/cases.json")
                set = try LookRequestSet.load(from: file)
            } catch let error as EvalSuiteError {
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
            guard languageModel.capabilities.contains(.vision) else {
                throw ArgumentParser.ValidationError("\(descriptor.name) cannot see photos, which this eval is about.")
            }
            let accounting = CallAccounting.counted(in: try environment.ledger(cap: cap))

            var passed = 0
            var asked = 0
            var status = RunStatus.completed
            loop: for (index, request) in set.cases.enumerated() {
                let call = await LookMatchReader.outcome(
                    words: request.words, current: request.current, products: set.products(for: request),
                    model: languageModel, modelName: descriptor.name, billing: descriptor.billing,
                    accounting: accounting, classifyFailure: descriptor.classifyFailure)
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
                if let answers = call.answers {
                    asked += 1
                    let isRight = request.passes(answers)
                    if isRight { passed += 1 }
                    console.output("\(isRight ? "pass " : "FAIL ") \(line)")
                    if !isRight {
                        let best = request.best.isEmpty ? "none" : request.best.joined(separator: " or ")
                        console.output("      expected \(best)")
                    }
                    console.output("      answered \(Self.words(answers))")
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
            let missing = set.cases.count - asked
            console.output(
                "\(descriptor.name) chose as expected for \(passed) of \(asked) requests"
                    + (missing == 0 ? "." : "; \(missing) of the \(set.cases.count) have no result."))
            return status
        }

        /// "sofa-forest good, sofa-navy close (darker than asked)"
        static func words(_ answers: [LookMatchAnswer]) -> String {
            guard !answers.isEmpty else { return "none" }
            return answers.map { answer in
                "\(answer.id) \(answer.isGood ? "good" : "close")" + (answer.misses.map { " (\($0))" } ?? "")
            }.joined(separator: ", ")
        }
    }
}
