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
                Each due plugin is run as `atelier plugins run` runs it, one after another; a program partway \
                through a pass is run again until the pass ends, at most 8 runs, stopping when a run fails or makes \
                no progress. A complete catalog is put in the suggestion index with no model call, as the Catalogs \
                pane does; `atelier suggestions \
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
            var due: [PluginSummary] = []
            for row in rows {
                switch PluginRefresh.verdict(row, now: now, all: all) {
                case .due(let why):
                    console.output("\(row.id): due, \(why).")
                    due.append(row)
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
            let sleep = PluginsCommand.sleep
            for row in due {
                let id = row.id
                // A program partway through a pass runs again until the pass ends, within a bound (decision 1161).
                let pause = PluginRefresh.pauseBetweenRuns(requestsPerSecond: row.requestsPerSecond)
                let passRuns = await PluginRefresh.runPass(
                    pause: { try? await sleep(pause) },
                    run: { () async throws(PluginRunError) in try await runner.run(id) })
                let several = passRuns.runs.count > 1
                for (index, summary) in passRuns.runs.enumerated() {
                    let isLast = index == passRuns.runs.count - 1
                    var line =
                        (several ? "\(id), run \(index + 1): " : "\(id): ")
                        + "\(summary.products) products (\(summary.added) added, \(summary.removed) removed), "
                        + (summary.complete ? "complete" : "incomplete")
                    if summary.passCursorAfter != nil { line += ", partway through a pass" }
                    if isLast, case .failed = passRuns.stop {
                    } else if isLast, !summary.complete {
                        line += Self.unindexedWords(id, stop: passRuns.stop)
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
                if case .failed(let error) = passRuns.stop {
                    failed += 1
                    console.error(
                        (passRuns.runs.isEmpty ? "\(id): " : "\(id), run \(passRuns.runs.count + 1): ")
                            + error.description)
                }
            }
            console.output("Judge new products with `atelier suggestions index <id>`.")
            if failed > 0 { throw ExitCode(1) }
        }

        /// Why an incomplete catalog was not indexed, and what the next refresh does with a pass still under way.
        static func unindexedWords(_ id: String, stop: PluginRefresh.PassRuns.Stop) -> String {
            var words =
                "; not indexed, since an incomplete catalog drops nothing: index it with "
                + "`atelier suggestions index \(id)`"
            switch stop {
            case .noProgress: words += "; its pass made no progress in this run, so it was not run again"
            case .runLimit:
                words +=
                    "; its pass is still under way after \(PluginRefresh.maximumPassRuns) runs, and the next refresh "
                    + "goes on with it"
            case .finished, .failed: break
            }
            return words
        }
    }
}
