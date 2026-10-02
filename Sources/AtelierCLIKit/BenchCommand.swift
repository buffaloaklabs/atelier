import ArgumentParser
import AtelierCore
import Foundation

/// `atelier bench`: times rule evaluation of one layout, for checking that a change to the rules keeps them fast.
///
/// Run it in a release build: `swift run --configuration release atelier bench living-rect good`.
public struct BenchCommand: ParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "bench",
        abstract: "Time rule evaluation of a layout.",
        discussion: """
            Evaluates the layout with the design rules, first --warm-up times untimed, then --runs times, and prints \
            the mean, minimum and maximum time of one evaluation in milliseconds. --mode picks the evaluation mode; \
            --prepared prepares the room once before the timed runs instead of in each run. Run it in a release \
            build. Exits 2 on a usage or load error.
            """
    )

    @Argument(help: "A fixture room, such as living-rect, or a path to a room JSON file.")
    var room: String

    @Argument(help: "A layout: a variant of the fixture room, such as good, or a path to a layout JSON file.")
    var layout: String

    @Option(help: "How many timed evaluations to run.")
    var runs = 20

    @Option(name: .customLong("warm-up"), help: "How many untimed evaluations to run first.")
    var warmUp = 5

    @Option(help: "The evaluation mode: full, hard-only, first-hard-failure or scores.")
    var mode: Mode = .full

    @Flag(help: "Prepare the room once, before the timed runs, rather than in each run.")
    var prepared = false

    /// `EvaluationMode` as the command line spells it.
    enum Mode: String, ExpressibleByArgument, CaseIterable {
        case full
        case hardOnly = "hard-only"
        case firstHardFailure = "first-hard-failure"
        case scores

        var evaluation: EvaluationMode {
            switch self {
            case .full: .full
            case .hardOnly: .hardOnly
            case .firstHardFailure: .firstHardFailure
            case .scores: .scores
            }
        }
    }

    /// Where fixture names are looked up; tests point it at the repo's fixtures.
    var fixturesRoot: URL?

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case room, layout, runs, warmUp, mode, prepared
    }

    public func validate() throws {
        guard runs >= 1 else { throw ArgumentParser.ValidationError("--runs must be at least 1.") }
        guard warmUp >= 0 else { throw ArgumentParser.ValidationError("--warm-up must be at least 0.") }
    }

    public func run() throws {
        var output = StandardOutput()
        var errors = StandardError()
        try run(output: &output, errors: &errors)
    }

    /// Runs the command, writing the timings to `output` and problems to `errors`.
    func run(output: inout some TextOutputStream, errors: inout some TextOutputStream) throws {
        let loader = InputLoader(fixturesRoot: fixturesRoot)
        let loadedRoom: Room
        let loadedLayout: Layout
        do {
            loadedRoom = try loader.room(room)
            loadedLayout = try loader.layout(layout, roomArgument: room, room: loadedRoom)
        } catch {
            print(error.description, to: &errors)
            throw ExitCode(2)
        }
        let mode = self.mode.evaluation
        let evaluate: () -> RuleReport
        if prepared {
            let preparedRoom: PreparedRoom
            do {
                preparedRoom = try PreparedRoom(loadedRoom)
            } catch {
                print("Room \(room) could not be prepared, \(error)", to: &errors)
                throw ExitCode(2)
            }
            evaluate = { RuleCatalog.standard.evaluate(prepared: preparedRoom, layout: loadedLayout, mode: mode) }
        } else {
            evaluate = { RuleCatalog.standard.evaluate(room: loadedRoom, layout: loadedLayout, mode: mode) }
        }
        for _ in 0..<warmUp { _ = evaluate() }
        let clock = ContinuousClock()
        var milliseconds: [Double] = []
        for _ in 0..<runs {
            let elapsed = clock.measure { _ = evaluate() }
            let (seconds, attoseconds) = elapsed.components
            milliseconds.append(Double(seconds) * 1000 + Double(attoseconds) / 1e15)
        }
        let mean = milliseconds.reduce(0, +) / Double(milliseconds.count)
        print(
            String(
                format: "mean %.3f ms · minimum %.3f ms · maximum %.3f ms (%d runs after %d warm-up, mode %@, %@)",
                mean,
                milliseconds.min() ?? 0, milliseconds.max() ?? 0, runs, warmUp, self.mode.rawValue,
                prepared ? "prepared room" : "room prepared each run"),
            to: &output)
    }
}
