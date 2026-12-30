import ArgumentParser
import AtelierCore
import AtelierStudio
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
            --prepared prepares the room once before the timed runs instead of in each run. --drag <item-id> \
            prepares the room once and, as a drag does, moves the item 1 to 20 cm each run through the edit applier, \
            so no two runs in a row see the same layout, and times the edit, a hard-only evaluation and the mode's \
            together; --scene adds building the plan scene, in the classic look or, with --look blueprint, as \
            the studio draws it during a drag. Run it in a release build. Exits 2 on a usage or load \
            error, or when the drag's edit is refused.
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

    @Option(help: "Drag this item: move it a little each run and time the edit with the evaluation.")
    var drag: String?

    @Flag(help: "With --drag, also build the plan scene each run.")
    var scene = false

    @Option(help: "With --scene, the plan's look: classic, or blueprint as the studio draws a drag.")
    var look = "classic"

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
        case room, layout, runs, warmUp, mode, prepared, drag, scene, look
    }

    public func validate() throws {
        guard runs >= 1 else { throw ArgumentParser.ValidationError("--runs must be at least 1.") }
        guard warmUp >= 0 else { throw ArgumentParser.ValidationError("--warm-up must be at least 0.") }
        guard !scene || drag != nil else { throw ArgumentParser.ValidationError("--scene needs --drag.") }
        guard PlanOptions.Look(rawValue: look) != nil else {
            throw ArgumentParser.ValidationError("--look must be classic or blueprint.")
        }
        guard look == "classic" || scene else { throw ArgumentParser.ValidationError("--look needs --scene.") }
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
        // One run of the benchmark; `run` counts every run, warm-up included, from 0.
        let step: (_ run: Int) throws -> Void
        if let drag {
            let preparedRoom = try prepare(loadedRoom, errors: &errors)
            step = try dragStep(drag, layout: loadedLayout, in: preparedRoom, mode: mode, errors: &errors)
        } else if prepared {
            let preparedRoom = try prepare(loadedRoom, errors: &errors)
            step = { _ in _ = RuleCatalog.standard.evaluate(prepared: preparedRoom, layout: loadedLayout, mode: mode) }
        } else {
            step = { _ in _ = RuleCatalog.standard.evaluate(room: loadedRoom, layout: loadedLayout, mode: mode) }
        }
        do {
            for run in 0..<warmUp { try step(run) }
            let clock = ContinuousClock()
            var milliseconds: [Double] = []
            for run in warmUp..<(warmUp + runs) {
                var failure: (any Error)?
                let elapsed = clock.measure {
                    do { try step(run) } catch { failure = error }
                }
                if let failure { throw failure }
                let (seconds, attoseconds) = elapsed.components
                milliseconds.append(Double(seconds) * 1000 + Double(attoseconds) / 1e15)
            }
            let mean = milliseconds.reduce(0, +) / Double(milliseconds.count)
            var setting = drag != nil || prepared ? "prepared room" : "room prepared each run"
            if let drag { setting += ", dragging \(drag)" }
            if scene { setting += ", with plan scene" }
            print(
                String(
                    format: "mean %.3f ms · minimum %.3f ms · maximum %.3f ms (%d runs after %d warm-up, mode %@, %@)",
                    mean,
                    milliseconds.min() ?? 0, milliseconds.max() ?? 0, runs, warmUp, self.mode.rawValue, setting),
                to: &output)
        } catch let refusal as DragRefused {
            print(refusal.message, to: &errors)
            throw ExitCode(2)
        }
    }

    /// The room prepared once, or exit 2 saying why it could not be.
    private func prepare(_ room: Room, errors: inout some TextOutputStream) throws -> PreparedRoom {
        do {
            return try PreparedRoom(room)
        } catch {
            print("Room \(self.room) could not be prepared, \(error)", to: &errors)
            throw ExitCode(2)
        }
    }

    /// One frame of a drag: run `run` moves `itemID` from where the layout has it by `0.01 × (1 + run % 20)` meters
    /// along +x, so consecutive runs never repeat a position, through `EditApplier`, then evaluates the result with
    /// `.hardOnly` and with `mode`, and with `--scene` builds the plan scene with the mode's report. Run 0's edit is
    /// checked here, so an unknown item or a refused move exits before anything is timed.
    private func dragStep(
        _ itemID: String, layout: Layout, in room: PreparedRoom, mode: EvaluationMode,
        errors: inout some TextOutputStream
    ) throws -> (Int) throws -> Void {
        let start = layout.item(itemID)?.position ?? Vec2(x: 0, z: 0)
        let scene = self.scene
        let edit: (Int) throws -> Layout = { run in
            let position = start + Vec2(x: 0.01 * Double(1 + run % 20), z: 0)
            let result = EditApplier.apply([.move(itemID: itemID, position: position)], to: layout, in: room)
            if let refusal = result.refused.first { throw DragRefused(message: "The drag \(refusal.message).") }
            guard let edited = result.layout else {
                throw DragRefused(
                    message: (["The drag's edit does not validate:"] + result.issues.map { "  \($0)" })
                        .joined(separator: "\n"))
            }
            return edited
        }
        do {
            _ = try edit(0)
        } catch let refusal as DragRefused {
            print(refusal.message, to: &errors)
            throw ExitCode(2)
        }
        var options = look == "blueprint" ? PlanOptions.canvas : PlanOptions()
        options.placesLabelsOnce = true
        return { [options] run in
            let edited = try edit(run)
            _ = RuleCatalog.standard.evaluate(prepared: room, layout: edited, mode: .hardOnly)
            let report = RuleCatalog.standard.evaluate(prepared: room, layout: edited, mode: mode)
            if scene {
                _ = PlanSceneBuilder.build(room: room.room, layout: edited, report: report, options: options)
            }
        }
    }
}

/// Why a drag's edit was refused or did not validate.
private struct DragRefused: Error {
    var message: String
}
