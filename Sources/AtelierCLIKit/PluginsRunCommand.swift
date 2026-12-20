import ArgumentParser
import AtelierCore
import AtelierStudio
import Foundation

extension PluginsCommand {
    /// `atelier plugins run`.
    public struct Run: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            commandName: "run",
            abstract: "Fetch a plugin's feed under the host's policy and write its catalog snapshot.",
            discussion: """
                Checks that the plugin's copy is what you accepted, fetches its feed over https from the hosts it \
                declared (one request at a time, within its pace and size limits), translates it and writes \
                suggestions/sources/<id>/<date>.catalog.jsonl as a full snapshot. A feed that cannot be read, or \
                holds no valid product, writes nothing; a run cut short by --limit or the plugin's maximum, or whose \
                rows were mostly invalid, is written incomplete and drops no product. Index the file with `atelier \
                suggestions index <id>`. Exit 0, 1 when the run wrote nothing, 2 on a usage error.
                """
        )

        @Argument(help: "The plugin's id.")
        var id: String

        @Option(help: "Read at most this many products; the snapshot is written incomplete.")
        var limit: Int?

        public init() {}

        public func run() async throws {
            nonisolated(unsafe) let command = self
            try await PluginsCommand.interruptible { try await command.execute(console: .standard) }
        }

        func execute(console: Console) async throws {
            guard limit.map({ $0 >= 1 }) ?? true else {
                console.error("--limit must be positive.")
                throw ExitCode(2)
            }
            guard let transport = PluginsCommand.transport else {
                console.error(
                    "No network transport is available for a plugin run (none on this platform, or none bound).")
                throw ExitCode(1)
            }
            let secrets = try PluginsCommand.requireSecrets(console: console)
            let runner = PluginRunner(
                store: PluginsCommand.suggestionStore, plugins: PluginsCommand.pluginStore, transport: transport,
                secrets: secrets, now: PluginsCommand.clock, sleep: PluginsCommand.sleep,
                programs: PluginsCommand.programHost)
            let summary: PluginRunSummary
            do { summary = try await runner.run(id, limit: limit) } catch {
                console.error(error.description)
                if case .settingMissing(let key) = error {
                    console.error("Set it with `atelier plugins set \(id) \(key)`.")
                }
                throw ExitCode(1)
            }
            console.output(
                "Wrote \(summary.file.path): \(summary.products) products (\(summary.added) added, "
                    + "\(summary.removed) removed), \(summary.complete ? "complete" : "incomplete"); "
                    + "\(Self.counted(summary.requests, "request")), \(ByteCountFormatter.string(fromByteCount: summary.bytes, countStyle: .file))."
            )
            if !summary.complete {
                console.output("The snapshot is incomplete, so no product it does not list was dropped.")
            }
            if !summary.problems.isEmpty {
                console.output("\(Self.counted(summary.problems.count, "problem")):")
                for problem in summary.problems.prefix(20) { console.output("  \(problem)") }
                if summary.problems.count > 20 { console.output("  and \(summary.problems.count - 20) more.") }
            }
            console.output("Index it with `atelier suggestions index \(id)`.")
        }

        /// A count with its noun, singular for one: "1 request", "5 requests".
        static func counted(_ count: Int, _ noun: String) -> String {
            "\(count) \(noun)\(count == 1 ? "" : "s")"
        }
    }
}
