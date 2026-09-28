import ArgumentParser

/// The root `atelier` command. Subcommands are registered here as they arrive.
public struct AtelierCommand: ParsableCommand {
    public static let configuration = CommandConfiguration(
        commandName: "atelier",
        abstract: "Design room layouts checked by deterministic design rules.",
        subcommands: [
            SchemaCommand.self,
            RenderCommand.self,
        ]
    )

    public init() {}
}
