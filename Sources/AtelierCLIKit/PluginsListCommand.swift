import ArgumentParser
import AtelierCore
import AtelierStudio
import Foundation

extension PluginsCommand {
    /// `atelier plugins list`.
    public struct List: AsyncParsableCommand {
        public static let configuration = CommandConfiguration(
            commandName: "list",
            abstract: "List the installed plugins with their terms and what each is missing.",
            discussion: """
                For each plugin: its name, version, tier and license, the hosts it may reach, its effective terms \
                (the manifest's with your tightenings), the newest catalog file's fetch time, product count and \
                whether it was complete, how many of its products are out of date, and which required settings have \
                no value. A plugin whose copy changed since you accepted it is marked and will not run. Makes no \
                request.
                """
        )

        @Flag(help: "Print JSON with sorted keys.")
        var json = false

        public init() {}

        public func run() async throws { try execute(console: .standard) }

        func execute(console: Console) throws {
            let store = PluginsCommand.pluginStore
            let summaries: [PluginSummary]
            let now = PluginsCommand.clock()
            do {
                summaries = try PluginSummary.read(
                    store: store, suggestions: PluginsCommand.suggestionStore, secrets: PluginsCommand.secrets, now: now
                )
            } catch {
                console.error(error.description)
                throw ExitCode(1)
            }
            var entries: [[String: Any]] = []
            var lines: [String] = []
            for plugin in summaries {
                let id = plugin.id
                let missing = plugin.missingSettings
                var entry: [String: Any] = [
                    "id": id, "name": plugin.name, "version": plugin.version, "tier": plugin.tier,
                    "license": plugin.license, "hosts": plugin.hosts, "terms": plugin.terms.words,
                    "termsVersion": plugin.manifestTerms.termsVersion, "expiredProducts": plugin.expiredProducts,
                    "missingSettings": missing, "intact": plugin.intact, "origin": plugin.origin,
                ]
                if let run = plugin.lastRun {
                    entry["products"] = run.products
                    entry["complete"] = run.complete
                    if let fetched = run.fetchedAt { entry["fetchedAt"] = PluginsCommand.iso(fetched) }
                }
                let last = PluginSummaryText.lastRun(plugin.lastRun, iso: PluginsCommand.iso)
                entries.append(entry)
                lines.append("\(id)  \(plugin.name) \(plugin.version)  (tier \(plugin.tier), \(plugin.license))")
                lines.append("  hosts: \(plugin.hosts.joined(separator: ", "))")
                lines.append("  terms: \(PluginsCommand.termsLine(plugin.terms))")
                lines.append("  last run: \(last); \(plugin.expiredProducts) out of date")
                if !missing.isEmpty {
                    lines.append(
                        "  missing settings: \(missing.joined(separator: ", ")) (set one with "
                            + "`atelier plugins set \(id) <key>`)")
                }
                if !plugin.intact { lines.append("  CHANGED since you accepted it; it will not run.") }
            }
            if json {
                let data = try JSONSerialization.data(
                    withJSONObject: entries, options: [.sortedKeys, .prettyPrinted, .withoutEscapingSlashes])
                console.output(String(decoding: data, as: UTF8.self))
            } else if lines.isEmpty {
                console.output("No plugins are installed.")
            } else {
                for line in lines { console.output(line) }
            }
        }
    }
}
