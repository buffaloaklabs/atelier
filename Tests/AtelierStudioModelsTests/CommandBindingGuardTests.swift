import AtelierTestSupport
import Foundation
import Testing

/// A command a test may run only over stand-ins, and what each run of it must stand inside.
struct BoundCommand {
    /// How a test names the command: a call that makes it, `ListingCommand.Generate.parse`, or that runs it,
    /// `PluginsCommand.execute`.
    var call: String
    /// The command on a command line, as a test's array of arguments spells it.
    var words: String?
    /// The task-locals each run is enclosed in, as `Command.$part`.
    var parts: [String]

    private static let environment = "CommandEnvironment.$current"

    static let generate = BoundCommand(
        call: "ListingCommand.Generate.parse", words: #""listing", "generate""#,
        parts: ["ListingCommand.$generator", "ListingCommand.$spending", environment])
    static let editPhoto = BoundCommand(
        call: "ListingCommand.EditPhoto.parse", words: #""listing", "edit-photo""#,
        parts: ["ListingCommand.$editor", "ListingCommand.$spending", environment])
    static let read = BoundCommand(
        call: "ListingCommand.Read.parse", words: #""listing", "read""#,
        parts: ["ListingCommand.$pageLoader", "ListingCommand.$datasets"])
    static let model = BoundCommand(
        call: "ListingCommand.Model.parse", words: #""listing", "model""#, parts: ["ListingCommand.$transport"])
    static let isolate = BoundCommand(
        call: "ListingCommand.Isolate.parse", words: #""listing", "isolate""#,
        parts: ["ListingCommand.$subjectFinder"])
    static let plugins = BoundCommand(
        call: "PluginsCommand.execute", words: nil,
        parts: ["transport", "secrets", "sourceFetcher", "programHost"].map { "PluginsCommand.$" + $0 } + [environment])
    // Written in two parts, so `SuggestionGuardTests` does not take this file for one that runs the command.
    static let suggestions = BoundCommand(call: "Suggestions" + "Command.execute", words: nil, parts: [environment])
    static let bakeoff = BoundCommand(call: "Suggestions" + "Command.Bakeoff.execute", words: nil, parts: [environment])
    static let judgeStyles = BoundCommand(call: "PiecesCommand.JudgeStyles.parse", words: nil, parts: [environment])

    static let all = [generate, editPhoto, read, model, isolate, plugins, suggestions, bakeoff, judgeStyles]

    /// Each run in `text` that is not inside every binding, in words. A binding elsewhere in the file, or outside a
    /// detached task the run is in, does not count. `unboundOnPurpose` names the functions that test the refusal.
    func unboundRuns(in text: String, unboundOnPurpose: Set<String> = []) -> [String] {
        guard text.contains(call) || words.map({ text.contains($0) }) == true else { return [] }
        let source = SwiftSource(text)
        var runs = words.map(source.mentions(of:)) ?? []
        for place in source.calls(to: call) {
            if let method = source.chainedMethod(after: place) {
                if ["execute", "run"].contains(method) { runs.append(place) }
            } else if !call.hasSuffix(".parse") || source.functionName(around: place) == nil {
                runs.append(place)
            } else {
                // The command is kept under a name, so any run on a name in the same function may be of it.
                for method in ["execute", "run"] {
                    runs += source.callsOnNames(of: method, inTheFunctionAround: place)
                }
            }
        }
        return runs.compactMap { run in
            if let function = source.functionName(around: run), unboundOnPurpose.contains(function) { return nil }
            let heads = source.enclosingHeads(of: run)
            // A detached task starts without the task-locals around it.
            let detached = heads.lastIndex { $0.contains("Task.detached") || $0.contains("DispatchQueue") }
            let inherited = heads[(detached.map { $0 + 1 } ?? 0)...]
            let missing = parts.filter { part in !inherited.contains { $0.contains(part + ".withValue(") } }
            return missing.isEmpty ? nil : "line \(run.line): \(call) outside \(missing.joined(separator: ", "))"
        }
    }
}

/// Every run of a command with a live part, in every test, is inside the stand-ins' bindings: each call, where a
/// file-wide search let a file with one bound call hold an unbound one (decision 2051).
struct CommandBindingGuardTests {
    /// The tests of the refusal itself, which bind nothing or leave a part out. Each binds a temporary data directory.
    static let unboundOnPurpose: Set<String> = [
        "aCommandWithNothingBoundFailsClearlyAndReachesNothing", "generateWithNothingBoundRefuses",
        "editPhotoWithNothingBoundRefuses", "readModelAndIsolateWithNothingBoundRefuse",
    ]

    static func unboundRuns(of command: BoundCommand) throws -> [String] {
        try ListingGuardTests.testFiles().flatMap { name, text in
            command.unboundRuns(in: text, unboundOnPurpose: unboundOnPurpose).map { "\(name) \($0)" }
        }
    }

    @Test(arguments: BoundCommand.all.indices)
    func everyRunIsInsideItsStandIns(index: Int) throws {
        let found = try Self.unboundRuns(of: BoundCommand.all[index])
        #expect(found.isEmpty, "\(found)")
    }

    /// The executables' entry alone binds the live parts, and both of them do.
    @Test func bothExecutablesBindTheLiveParts() throws {
        let root = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .deletingLastPathComponent()
        for path in ["Sources/atelier/main.swift", "Tools/AtelierSignedCLI/Sources/main.swift"] {
            let text = try String(contentsOf: root.appending(path: path), encoding: .utf8)
            let entry = "await AtelierCommand.with" + "LiveParts { await AtelierCommand.start() }"
            #expect(text.contains(entry), "\(path)")
        }
    }

    // MARK: The guard itself

    private static let command = BoundCommand(
        call: "Made.Go.parse", words: #""made", "go""#, parts: ["Made.$part", "World.$current"])

    @Test(arguments: [
        "try await Made.Go.parse([]).execute(console: console)",
        "let go = try Made.Go.parse([])\ntry await go.run()",
        #"try await run(["made", "go", "--yes"])"#,
    ])
    func eachWayOfRunningACommandIsSeen(run: String) {
        func found(_ body: String) -> [String] {
            Self.command.unboundRuns(in: "struct T {\n@Test func made() async throws {\n\(body)\n}\n}")
        }
        func inside(_ head: String, _ body: String) -> String { "\(head) {\n\(body)\n}" }
        let world = "try await World.$current.withValue(world)"
        let part = "try await Made.$part.withValue({ _ in nil })"
        #expect(found(run).count == 1)
        #expect(found(inside(world, inside(part, run))).isEmpty)
        #expect(found(inside(world, run)) == found(inside(world, run)).filter { $0.contains("Made.$part") })
        #expect(found(inside(world, run)).count == 1)
        // Bound for another call in the same function, and lost in a detached task.
        #expect(found(inside(world, inside(part, "try await other()")) + "\n" + run).count == 1)
        #expect(found(inside(world, inside(part, inside("let task = Task.detached", run)))).count == 1)
        #expect(found(inside("let task = Task.detached", inside(world, inside(part, run)))).isEmpty)
    }

    @Test func aCommandOnlyParsedIsNotARunAndARefusalTestIsLetThrough() {
        let parsed = "struct T {\n@Test func made() {\n#expect(throws: E.self) { try Made.Go.parse([]) }\n}\n}"
        #expect(Self.command.unboundRuns(in: parsed).isEmpty)
        let refusal = "struct T {\n@Test func refuses() async throws {\ntry await Made.Go.parse([]).execute()\n}\n}"
        #expect(Self.command.unboundRuns(in: refusal).count == 1)
        #expect(Self.command.unboundRuns(in: refusal, unboundOnPurpose: ["refuses"]).isEmpty)
    }
}
