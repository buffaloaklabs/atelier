import ArgumentParser
import AtelierCore
import AtelierStudio
import Foundation

extension PluginsCommand {
    /// `atelier plugins remove`.
    public struct Remove: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            commandName: "remove",
            abstract: "Remove a plugin and everything it owns.",
            discussion: """
                Deletes the plugin's products with their photos and judgments, its catalog files, its secrets in the \
                Keychain, its saved settings, its read-only copy and your acceptance. Pieces you imported from its \
                suggestions keep their data. A removal that stops part way is finished by running it again. Exit 0, \
                1 when nothing was removed, 2 on a usage error.
                """
        )

        @Argument(help: "The plugin's id.")
        var id: String

        @Flag(help: "Remove without asking.")
        var yes = false

        public init() {}

        public func run() async throws { try execute(console: .standard) }

        func execute(console: Console) throws {
            let secrets = try PluginsCommand.requireSecrets(console: console)
            let removal = PluginRemoval(
                store: PluginsCommand.suggestionStore, plugins: PluginsCommand.pluginStore, secrets: secrets)
            if !yes {
                let question =
                    "Remove \(id) and delete its products, photos, catalog files, secrets and settings? [y/N]"
                guard let answer = PluginsCommand.confirm(question) else {
                    console.error("There is no terminal to ask on; pass --yes to remove.")
                    throw ExitCode(1)
                }
                guard answer else {
                    console.output("Not removed.")
                    throw ExitCode(1)
                }
            }
            let summary: SourcePurgeSummary
            do { summary = try removal.remove(id) } catch {
                console.error(error.description)
                throw ExitCode(1)
            }
            console.output(
                "Removed \(id): \(summary.productsDropped) products, \(summary.photosDeleted) photos, "
                    + "\(summary.judgmentsDeleted) judgments and \(summary.filesDeleted) catalog files deleted.")
        }
    }
}
