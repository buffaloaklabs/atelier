import ArgumentParser
import Foundation

/// The root `atelier` command. Subcommands are registered here as they arrive.
public struct AtelierCommand: AsyncParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "atelier",
        abstract: "Design room layouts checked by deterministic design rules.",
        subcommands: [
            SchemaCommand.self,
            RenderCommand.self,
            ExportCommand.self,
            CheckCommand.self,
            RepairCommand.self,
            FixturesCommand.self,
            RulesCommand.self,
            CaptureCommand.self,
            PiecesCommand.self,
            CatalogCommand.self,
            ListingCommand.self,
            ModelsCommand.self,
            DesignCommand.self,
            CritiqueCommand.self,
            EditCommand.self,
            EvalCommand.self,
            BenchCommand.self,
            SolveCommand.self,
            PlaybookCommand.self,
            ProfilesCommand.self,
            SuggestionsCommand.self,
            PluginsCommand.self,
            TasteCommand.self,
        ]
    )

    public init() {}

    /// Runs the command line (the process's arguments when `arguments` is nil), like `ParsableCommand.main()`, awaiting
    /// an async subcommand, except that a usage error exits 2 rather than ArgumentParser's 64, so every command exits 2
    /// on a usage or load error.
    ///
    /// It has its own name because ArgumentParser's `main()` and `main(_:)` would win overload resolution at a call
    /// site and refuse an async root.
    public static func start(_ arguments: [String]? = nil) async {
        do {
            var command = try parseAsRoot(arguments)
            if var asyncCommand = command as? any AsyncParsableCommand {
                try await asyncCommand.run()
            } else {
                try command.run()
            }
        } catch {
            // A command's own `ExitCode` has already said what went wrong.
            guard !(error is ExitCode), exitStatus(for: error) == 2 else { exit(withError: error) }
            FileHandle.standardError.write(Data((fullMessage(for: error) + "\n").utf8))
            Foundation.exit(2)
        }
    }

    /// The process exit status for an error a command threw: 2 for a usage error, otherwise ArgumentParser's.
    static func exitStatus(for error: any Error) -> Int32 {
        let code = exitCode(for: error)
        return code == .validationFailure ? 2 : code.rawValue
    }
}
