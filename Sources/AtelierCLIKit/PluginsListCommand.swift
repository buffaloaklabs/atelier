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
                whether it was complete, how many of its products have expired, and which required settings have \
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
            let plugins: [InstalledPlugin]
            do { plugins = try store.installed() } catch {
                console.error(error.description)
                throw ExitCode(1)
            }
            let suggestions = PluginsCommand.suggestionStore
            let products = (try? suggestions.products()) ?? []
            let now = PluginsCommand.clock()
            var entries: [[String: Any]] = []
            var lines: [String] = []
            for plugin in plugins {
                let id = plugin.manifest.id
                let terms = plugin.record.tightenings.effectiveTerms(of: plugin.manifest.terms)
                let missing = PluginsCommand.missingSettings(of: plugin, store: store, secrets: PluginsCommand.secrets)
                let expired = products.flatMap(\.sources).filter { $0.source == id && $0.isExpired(at: now) }.count
                var entry: [String: Any] = [
                    "id": id, "name": plugin.manifest.name, "version": plugin.manifest.version,
                    "tier": plugin.manifest.tier, "license": plugin.manifest.license,
                    "hosts": plugin.manifest.network.hosts, "terms": terms.words,
                    "termsVersion": plugin.manifest.terms.termsVersion, "expiredProducts": expired,
                    "missingSettings": missing, "intact": plugin.intact, "origin": plugin.record.origin.words,
                ]
                var last = "not run yet"
                if let file = SourceRegistry.newestCatalogFile(in: suggestions.sourceFolder(id)),
                    let data = try? Data(contentsOf: file)
                {
                    let read = CatalogReader.read(data, expectedSource: id)
                    entry["products"] = read.products.count
                    entry["complete"] = read.header?.complete ?? false
                    if let fetched = read.header?.fetchedAt {
                        entry["fetchedAt"] = PluginsCommand.iso(fetched)
                        last = "fetched \(PluginsCommand.iso(fetched))"
                    } else {
                        last = "fetch time not recorded"
                    }
                    last +=
                        ", \(read.products.count) products, \(read.header?.complete == true ? "complete" : "incomplete")"
                }
                entries.append(entry)
                lines.append(
                    "\(id)  \(plugin.manifest.name) \(plugin.manifest.version)  (tier \(plugin.manifest.tier), "
                        + "\(plugin.manifest.license))")
                lines.append("  hosts: \(plugin.manifest.network.hosts.joined(separator: ", "))")
                lines.append("  terms: \(PluginsCommand.termsLine(terms))")
                lines.append("  last run: \(last); \(expired) expired")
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
