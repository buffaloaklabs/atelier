import ArgumentParser
import AtelierCore
import AtelierStudio
import Foundation

extension PluginsCommand {
    /// `atelier plugins refresh` (decision 995).
    public struct Refresh: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            commandName: "refresh",
            abstract: "Run every installed plugin whose catalog is due under its terms.",
            discussion: """
                A plugin is due when it was never run or its listings expire within a day under its refresh days. \
                Each due plugin is run as `atelier plugins run` runs it, one after another, and a complete catalog \
                is put in the suggestion index with no model call, as the Catalogs pane does; `atelier suggestions \
                index <id>` judges the new products. A plugin that changed since you accepted it, lacks a required \
                setting, or whose terms keep nothing is listed and left. Exit 0 when every run succeeded or none was \
                due, 1 when a run failed.
                """
        )

        @Flag(help: "Run every plugin that can run, due or not.")
        var all = false

        public init() {}

        public func run() async throws {
            nonisolated(unsafe) let command = self
            try await PluginsCommand.interruptible { try await command.execute(console: .standard) }
        }

        func execute(console: Console) async throws {
            let plugins = PluginsCommand.pluginStore
            let suggestions = PluginsCommand.suggestionStore
            let now = PluginsCommand.clock()
            let rows: [PluginSummary]
            do {
                rows = try PluginSummary.read(
                    store: plugins, suggestions: suggestions, secrets: PluginsCommand.secrets, now: now)
            } catch {
                console.error(error.description)
                throw ExitCode(1)
            }
            guard !rows.isEmpty else {
                console.output("No plugins are installed.")
                return
            }
            var due: [String] = []
            for row in rows {
                switch PluginRefresh.verdict(row, now: now, all: all) {
                case .due(let why):
                    console.output("\(row.id): due, \(why).")
                    due.append(row.id)
                case .notDue(let why): console.output("\(row.id): not due, \(why).")
                case .cannot(let why): console.output("\(row.id): cannot run: \(why).")
                }
            }
            guard !due.isEmpty else {
                console.output("Nothing to refresh.")
                return
            }
            guard let transport = PluginsCommand.transport else {
                console.error(
                    "No network transport is available for a plugin run (none on this platform, or none bound).")
                throw ExitCode(1)
            }
            let secrets = try PluginsCommand.requireSecrets(console: console)
            let runner = PluginRunner(
                store: suggestions, plugins: plugins, transport: transport, secrets: secrets,
                now: PluginsCommand.clock, sleep: PluginsCommand.sleep, programs: PluginsCommand.programHost)
            var failed = 0
            for id in due {
                let summary: PluginRunSummary
                do { summary = try await runner.run(id) } catch {
                    failed += 1
                    console.error("\(id): \(error.description)")
                    continue
                }
                var line =
                    "\(id): \(summary.products) products (\(summary.added) added, \(summary.removed) removed), "
                    + (summary.complete ? "complete" : "incomplete")
                if !summary.complete {
                    line +=
                        "; not indexed, since an incomplete catalog drops nothing: index it with "
                        + "`atelier suggestions index \(id)`"
                }
                if summary.complete {
                    do throws(SuggestionStoreError) {
                        let indexed = try CatalogIndexer.index(
                            id, store: suggestions, registry: SourceRegistry.loadInstalled(store: suggestions),
                            now: PluginsCommand.clock())
                        line += indexed.skipped.map { "; not indexed: \($0)" } ?? "; \(indexed.products) indexed"
                    } catch {
                        line += "; not indexed: \(error.description)"
                    }
                }
                console.output(line + ".")
            }
            console.output("Judge new products with `atelier suggestions index <id>`.")
            if failed > 0 { throw ExitCode(1) }
        }
    }
}
