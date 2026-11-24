import ArgumentParser
import AtelierDesigner
import AtelierEvals
import Foundation
import FoundationModels

/// `atelier models`: the models the other commands can name, and a one-call probe of each.
public struct ModelsCommand: AsyncParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "models",
        abstract: "List the models by name, or probe one with a single tiny call.",
        subcommands: [List.self, Probe.self]
    )

    public init() {}

    /// `atelier models list`.
    public struct List: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            abstract: "List the known model names, each with its billing and how many calls may run at once.",
            discussion: """
                claude-code:<model-id> and codex:<model-id> accept model IDs beyond those listed. Subscription calls \
                count against ATELIER_EVAL_CALL_CAP; Private Cloud Compute and API calls are counted apart.
                """
        )

        public init() {}

        public func run() async throws {
            try await run(console: .standard)
        }

        func run(console: Console) async throws {
            let environment = CommandEnvironment.current
            for name in environment.knownModels {
                do {
                    let descriptor = try environment.resolveModel(name)
                    console.output(
                        "\(name)  \(ModelsCommand.words(descriptor.billing))  concurrency \(descriptor.concurrency)")
                } catch {
                    console.output("\(name)  unavailable: \(error)")
                }
            }
        }
    }

    /// `atelier models probe <name>`.
    public struct Probe: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            abstract: "Make one tiny structured call to a model and report its answer, latency and tokens.",
            discussion: """
                The call is counted in the budget ledger. Exits 0 when the model answers, 1 when the call fails (the \
                error is printed in full, with its kind), and 3 when the budget is spent.
                """
        )

        @Argument(help: "The model's name, such as claude-code:claude-sonnet-5-5 or pcc.")
        var name: String

        @Option(help: "The subscription call cap; defaults to ATELIER_EVAL_CALL_CAP, else 100.")
        var cap: Int?

        public init() {}

        public func run() async throws {
            try await run(console: .standard)
        }

        /// The probe's question. It asks for American English and says the answer has no units.
        static let instructions = "You are a helpful assistant. Answer in American English."
        static let prompt = "Name one primary color in a single lowercase word. The answer has no units."

        func run(console: Console) async throws {
            let environment = CommandEnvironment.current
            let descriptor = try environment.descriptor(name)
            // A model that cannot be made never reaches a call, so nothing is reserved for it, as in `EvalRunner`.
            let model: any LanguageModel
            do {
                model = try descriptor.make()
            } catch {
                console.error("\(name) failed (\(GenerationRecord.Failure.Kind.setup.rawValue)): \(error)")
                throw ExitCode.failure
            }
            let ledger = try environment.ledger(cap: cap)
            let reservation: BudgetLedger.Reservation
            do {
                reservation = try await ledger.reserve(model: name, billing: descriptor.billing)
            } catch let error as BudgetError {
                console.error(error.description)
                throw ExitCode(3)
            }
            let clock = ContinuousClock()
            let start = clock.now
            do {
                let session = LanguageModelSession(model: model, instructions: Self.instructions)
                let response = try await session.respond(to: Self.prompt, generating: ProbeAnswer.self)
                let seconds = ModelsCommand.seconds(clock.now - start)
                await ledger.settle(reservation, succeeded: true)
                let usage = response.usage
                console.output(
                    "\(name) answered \(response.rawContent.jsonString) in \(String(format: "%.1f", seconds)) s: "
                        + "\(usage.input.totalTokenCount) in (\(usage.input.cachedTokenCount) cached), "
                        + "\(usage.output.totalTokenCount) out (\(usage.output.reasoningTokenCount) reasoning).")
            } catch {
                var (failure, raw) = DirectLayoutGenerator.failure(for: error)
                if let kind = descriptor.classifyFailure?(error) { failure.kind = kind }
                if failure.beforeModelCall {
                    await ledger.release(reservation)
                } else {
                    await ledger.settle(reservation, succeeded: false)
                }
                console.error("\(name) failed (\(failure.kind.rawValue)): \(failure.message)")
                if let raw, !raw.isEmpty { console.error("Raw answer: \(raw)") }
                throw ExitCode.failure
            }
        }
    }

    static func seconds(_ duration: Duration) -> Double {
        Double(duration.components.seconds) + Double(duration.components.attoseconds) / 1e18
    }

    static func words(_ billing: Billing) -> String {
        switch billing {
        case .subscription: "subscription"
        case .api: "API"
        case .privateCloudCompute: "Private Cloud Compute"
        case .none: "free"
        }
    }
}

/// The probe's structured answer.
@Generable
struct ProbeAnswer {
    @Guide(description: "One primary color, in one lowercase word.")
    var color: String
}
