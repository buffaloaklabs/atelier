import ArgumentParser
import AtelierCore
import AtelierDesigner
import AtelierDesignerTestSupport
import AtelierEvals
import Foundation
import Synchronization
import Testing

@testable import AtelierCLIKit

#if os(macOS)
    import AtelierDevModels
#endif

/// Text a command wrote, collected from any task.
final class CapturedConsole: Sendable {
    private let output = Mutex("")
    private let errors = Mutex("")

    var console: Console {
        Console(
            output: { [self] line in self.output.withLock { $0 += line + "\n" } },
            errors: { [self] line in self.errors.withLock { $0 += line + "\n" } })
    }

    var outputText: String { output.withLock { $0 } }
    var errorText: String { errors.withLock { $0 } }
}

/// The commands that call models, run against a `ScriptedLanguageModel` through a registry override, in a temporary
/// data directory.
struct ModelCommandsTests {
    /// An environment whose data directory is `data`, whose fixtures are the repo's, and whose models are all
    /// `model`, billed to a subscription.
    private func environment(
        data: URL,
        model: ScriptedLanguageModel = ScriptedLanguageModel { _ in .text(ScriptedProposals.livingRect) },
        cap: Int? = nil
    ) -> CommandEnvironment {
        var variables = [
            "ATELIER_DATA_DIR": data.path, "ATELIER_FIXTURES_DIR": fixturesRoot.path,
            "ATELIER_EVALS_DIR": fixturesRoot.deletingLastPathComponent().appendingPathComponent("Evals").path,
        ]
        if let cap { variables["ATELIER_EVAL_CALL_CAP"] = "\(cap)" }
        return CommandEnvironment(
            variables: variables, knownModels: ["scripted:one"],
            resolveModel: { name in
                ModelDescriptor(name: name, billing: .subscription, concurrency: 2) { model }
            })
    }

    private func ledgerCount(_ data: URL) throws -> Int {
        let url = data.appendingPathComponent("evals/ledger.json")
        let object = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? [String: Any]
        return object?["subscriptionCalls"] as? Int ?? -1
    }

    @Test func modelsListPrintsBillingAndConcurrency() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let captured = CapturedConsole()
        try await CommandEnvironment.$current.withValue(environment(data: data)) {
            try await ModelsCommand.List.parse([]).run(console: captured.console)
        }
        let line = try #require(captured.outputText.split(separator: "\n").first { $0.hasPrefix("scripted:one") })
        #expect(line.contains("subscription"))
        #expect(line.contains("concurrency 2"))

        #if os(macOS)
            // The real registry lists the bake-off's models with their billing.
            let real = CapturedConsole()
            let registry = CommandEnvironment(
                variables: ["ATELIER_DATA_DIR": data.path], knownModels: ModelRegistry.knownNames,
                resolveModel: { try ModelRegistry.descriptor(named: $0, environment: [:]) })
            try await CommandEnvironment.$current.withValue(registry) {
                try await ModelsCommand.List.parse([]).run(console: real.console)
            }
            let opus = try #require(
                real.outputText.split(separator: "\n").first { $0.hasPrefix("claude-code:claude-opus-5-5") })
            #expect(opus.contains("subscription"))
            #expect(real.outputText.contains("pcc"))
        #endif
    }

    @Test func modelsProbeMakesOneCountedCall() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let model = ScriptedLanguageModel([
            .text(#"{"color":"Blue"}"#, usage: ScriptedUsage(inputTokens: 40, outputTokens: 7))
        ])
        let captured = CapturedConsole()
        try await CommandEnvironment.$current.withValue(environment(data: data, model: model)) {
            try await ModelsCommand.Probe.parse(["scripted:one"]).run(console: captured.console)
        }
        #expect(captured.outputText.contains("Blue"), "\(captured.outputText)")
        #expect(captured.outputText.contains("40 in"))
        #expect(captured.outputText.contains("7 out"))
        #expect(try ledgerCount(data) == 1)
    }

    @Test func probeOfAModelThatCannotBeMadeCountsNoCall() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        struct Unmakeable: Error, CustomStringConvertible {
            var description: String { "no such model" }
        }
        let environment = CommandEnvironment(
            variables: ["ATELIER_DATA_DIR": data.path], knownModels: [],
            resolveModel: { name in
                ModelDescriptor(name: name, billing: .subscription, concurrency: 1) { throw Unmakeable() }
            })
        let captured = CapturedConsole()
        await #expect(throws: ExitCode.failure) {
            try await CommandEnvironment.$current.withValue(environment) {
                try await ModelsCommand.Probe.parse(["broken"]).run(console: captured.console)
            }
        }
        #expect(captured.errorText.contains("setup"), "\(captured.errorText)")
        #expect(captured.errorText.contains("no such model"))
        #expect(!FileManager.default.fileExists(atPath: data.appendingPathComponent("evals/ledger.json").path))
    }

    @Test func designCommandWritesLayoutAndPrintsReport() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let layoutURL = data.appendingPathComponent("out/layout.json")
        let planURL = data.appendingPathComponent("out/plan.svg")
        let captured = CapturedConsole()
        try await CommandEnvironment.$current.withValue(environment(data: data)) {
            try await DesignCommand.parse([
                "living-rect", "--brief", "A place to watch movies.", "--model", "scripted:one", "--output",
                layoutURL.path, "--plan", planURL.path, "--no-image",
            ]).run(console: captured.console)
        }
        let layout = try ContractCoding.decoder.decode(Layout.self, from: Data(contentsOf: layoutURL))
        #expect(!layout.items.isEmpty)
        let svg = try String(contentsOf: planURL, encoding: .utf8)
        #expect(svg.contains(SVGPlanWriter.rootClass))
        #expect(captured.outputText.contains("VALID") || captured.outputText.contains("INVALID"))
        #expect(captured.outputText.contains("soft score"))
        #expect(try ledgerCount(data) == 1)
    }

    @Test func evalRunWritesResultsAndReport() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let captured = CapturedConsole()
        let status = try await CommandEnvironment.$current.withValue(environment(data: data)) {
            try await EvalCommand.Run.parse([
                "--cases", "living-rect--*", "--models", "scripted:one", "--name", "smoke", "--no-image",
            ]).execute(console: captured.console)
        }
        #expect(status == .completed, "\(captured.errorText)")
        let runs = try FileManager.default.contentsOfDirectory(atPath: data.appendingPathComponent("evals").path)
            .filter { $0.hasSuffix("-smoke") }
        let run = data.appendingPathComponent("evals/\(try #require(runs.first))")
        let results = try String(contentsOf: run.appendingPathComponent("results.jsonl"), encoding: .utf8)
        #expect(results.split(separator: "\n").count == 2)
        let report = try String(contentsOf: run.appendingPathComponent("report.html"), encoding: .utf8)
        #expect(report.contains("scripted:one"))
        #expect(captured.outputText.contains(run.path))
        #expect(try ledgerCount(data) == 2)
    }

    @Test func casesTakesSeveralCommaSeparatedGlobs() {
        let ids = ["living-rect--a", "living-rect--b", "office-small--c", "dining-rect--d"]
        #expect(
            ids.filter { EvalCommand.Run.matches($0, cases: "office-small--*, dining-rect--d") }
                == ["office-small--c", "dining-rect--d"])
        #expect(ids.filter { EvalCommand.Run.matches($0, cases: "*") } == ids)
    }

    @Test func evalRunExitsThreeAtBudget() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let captured = CapturedConsole()
        let command = try EvalCommand.Run.parse([
            "--cases", "living-rect--*", "--models", "scripted:one", "--name", "capped", "--no-image",
        ])
        let status = try await CommandEnvironment.$current.withValue(environment(data: data, cap: 1)) {
            try await command.execute(console: captured.console)
        }
        #expect(status == .stoppedAtBudget)
        #expect(EvalCommand.Run.exitCode(for: status) == ExitCode(3))
        #expect(EvalCommand.Run.exitCode(for: .completedWithErrors) == ExitCode(4))
        #expect(EvalCommand.Run.exitCode(for: .completed) == .success)
        #expect(try ledgerCount(data) == 1)
        // `--cap` wins over the environment.
        let second = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: second) }
        let capped = try await CommandEnvironment.$current.withValue(environment(data: second, cap: 50)) {
            try await EvalCommand.Run.parse([
                "--cases", "living-rect--*", "--models", "scripted:one", "--cap", "0", "--no-image",
            ]).execute(console: CapturedConsole().console)
        }
        #expect(capped == .stoppedAtBudget)
    }

    @Test func evalRunStoppedByAUsageLimitPrintsTheVendorsMessageOnceAndExitsFive() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        struct UsageLimit: GenerationFailureClassifying, CustomStringConvertible {
            var failureKind: GenerationRecord.Failure.Kind { .limit }
            var rawAnswer: String? { nil }
            var precedesModelCall: Bool { true }
            var description: String { "You've hit your usage limit. … try again at 8:00 PM." }
        }
        let limited = ScriptedLanguageModel { _ in .failure(UsageLimit()) }
        let captured = CapturedConsole()
        let status = try await CommandEnvironment.$current.withValue(environment(data: data, model: limited)) {
            try await EvalCommand.Run.parse([
                "--cases", "living-rect--*", "--models", "scripted:one", "--name", "limit", "--no-image",
            ]).execute(console: captured.console)
        }
        #expect(status == .stoppedAtLimit)
        #expect(EvalCommand.Run.exitCode(for: status) == ExitCode(5))
        let text = captured.outputText + captured.errorText
        #expect(text.components(separatedBy: "try again at 8:00 PM").count - 1 == 1, "\(text)")
        #expect(text.contains("--resume"))
        // The calls did no model work, so none is counted.
        if FileManager.default.fileExists(atPath: data.appendingPathComponent("evals/ledger.json").path) {
            #expect(try ledgerCount(data) == 0)
        }
    }

    @Test func recordManualCountsACallMadeByHand() async throws {
        let data = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: data) }
        let captured = CapturedConsole()
        try await CommandEnvironment.$current.withValue(environment(data: data, cap: 1)) {
            for _ in 0..<2 {
                try await EvalCommand.RecordManual.parse([
                    "--model", "scripted:one", "--note", "probe of the CLI by hand", "--date", "2026-09-28T04:30:00Z",
                ]).run(console: captured.console)
            }
        }
        // Counted even past the cap.
        #expect(try ledgerCount(data) == 2)
        #expect(captured.outputText.contains("2 subscription calls"))
    }

    @Test func interruptCancelsTheWork() async throws {
        // The signal arrives from another task while the work sleeps. SIGUSR1 stands in for SIGINT, so a stray
        // signal after the handler is removed cannot stop the test run. The bound is far below the sleep but loose,
        // because the rest of the suite can keep the cooperative pool busy for seconds.
        let clock = ContinuousClock()
        let start = clock.now
        do {
            try await Interrupt.cancelingOnSignal(SIGUSR1) {
                Task.detached {
                    try? await Task.sleep(for: .milliseconds(200))
                    kill(getpid(), SIGUSR1)
                }
                try await Task.sleep(for: .seconds(120))
            }
            Issue.record("the work was not canceled")
        } catch {
            #expect(error is CancellationError)
        }
        #expect(clock.now - start < .seconds(60))
    }

    @Test func aSecondInterruptEndsTheWaitAtOnce() async throws {
        // Work that ignores cancellation, as a run does while its calls in flight wind down. The first signal cancels
        // it; the second calls `onRepeat`, which in the CLI ends the process. SIGUSR2 stands in for SIGINT.
        let waiting = Mutex<CheckedContinuation<Int, Never>?>(nil)
        let signals = Mutex(0)
        let work: @Sendable () async -> Int = {
            Task.detached {
                try? await Task.sleep(for: .milliseconds(200))
                kill(getpid(), SIGUSR2)
                try? await Task.sleep(for: .milliseconds(200))
                kill(getpid(), SIGUSR2)
            }
            return await withCheckedContinuation { continuation in waiting.withLock { $0 = continuation } }
        }
        let value = try await Interrupt.cancelingOnSignal(
            SIGUSR2, onSignal: { signals.withLock { $0 += 1 } },
            onRepeat: {
                waiting.withLock { waiting in
                    waiting?.resume(returning: 2)
                    waiting = nil
                }
            }, work)
        #expect(value == 2)
        #expect(signals.withLock { $0 } == 1)
    }

    #if os(macOS)
        /// An interruptible command ends only the process groups its own work started. Every test in this target
        /// shares one test process, so when `cancelingOnSignal` ended every tracked group, the interrupt tests above
        /// terminated whatever stand-in CLI another test had in flight (`critiqueCommandPrintsTheRoundsAndChoice` lost a
        /// call under load). Here a call outside the command is in flight while the command finishes. The command listens
        /// for SIGURG, which no other test raises and whose default action is to discard it, so a signal meant for
        /// another test running beside this one can neither reach this command nor end the test process.
        @Test func anInterruptibleCommandEndsOnlyTheProcessesItsWorkStarted() async throws {
            let directory = try temporaryDirectory()
            defer { try? FileManager.default.removeItem(at: directory) }
            let started = directory.appending(path: "started")
            let call = Task {
                try await SystemSubprocess(timeout: .seconds(120)).run(
                    executable: "/bin/sh", arguments: ["-c", "touch started; sleep 3; echo finished"], stdin: Data(),
                    workingDirectory: directory, environment: ["PATH": "/usr/bin:/bin"])
            }
            for _ in 0..<6000 where !FileManager.default.fileExists(atPath: started.path) {
                try await Task.sleep(for: .milliseconds(10))
            }
            guard FileManager.default.fileExists(atPath: started.path) else {
                call.cancel()
                _ = try? await call.value
                Issue.record("the call outside the command never started")
                return
            }
            try await Interrupt.cancelingOnSignal(SIGURG) {}
            let output = try await call.value
            #expect(output.status == 0, "the call outside the command ended with status \(output.status)")
            #expect(String(decoding: output.stdout, as: UTF8.self) == "finished\n")
        }
    #endif
}
