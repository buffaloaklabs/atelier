import ArgumentParser
import Foundation

/// The root `atelier` command. Subcommands are registered here as they arrive.
public struct AtelierCommand: ParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "atelier",
        abstract: "Design room layouts checked by deterministic design rules.",
        subcommands: [
            SchemaCommand.self,
            RenderCommand.self,
            CheckCommand.self,
            FixturesCommand.self,
            RulesCommand.self,
        ]
    )

    public init() {}

    /// Runs the command line, like `ParsableCommand.main()`, except that a usage error exits 2 rather than
    /// ArgumentParser's 64, so every command exits 2 on a usage or load error.
    public static func main() {
        do {
            var command = try parseAsRoot()
            try command.run()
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
