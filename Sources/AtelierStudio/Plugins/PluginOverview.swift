import AtelierCore
import Foundation

/// One installed plugin as `atelier plugins list` and the studio's Catalogs pane show it (decision 950): its manifest,
/// the terms in force with the owner's tightenings, the newest catalog file's fetch time and counts, how many of its
/// products are out of date and which settings have a value. A setting's value never appears here.
public struct PluginSummary: Sendable, Equatable, Identifiable {
    /// What the newest catalog file says of the last run.
    public struct LastRun: Sendable, Equatable {
        public var fetchedAt: Date?
        public var products: Int
        public var complete: Bool
    }

    /// A declared setting and whether it has a value.
    public struct SettingStatus: Sendable, Equatable, Identifiable {
        public var key: String
        public var label: String
        public var secret: Bool
        public var required: Bool
        public var isSet: Bool
        /// The value of a plain setting, for its field; always `nil` for a secret.
        public var plainValue: String?
        public var id: String { key }
    }

    public var id: String
    public var name: String
    public var version: String
    public var tier: Int
    /// What kind of plugin it is, in words: a feed Drawing Room reads, or a program it runs in a sandbox (decision 976).
    public var program: AcceptedProgram?
    public var license: String
    public var hosts: [String]
    /// The terms in force: the manifest's with the owner's tightenings.
    public var terms: SuggestionSourceTerms
    public var manifestTerms: PluginTerms
    public var tightenings: TermsTightenings
    public var origin: String
    /// Whether the copy under `plugins/` is still what the owner accepted; a changed copy will not run.
    public var intact: Bool
    public var lastRun: LastRun?
    public var expiredProducts: Int
    public var settings: [SettingStatus]
    /// Whether the plugin reads the pages the owner sends (`from: "user"`) and fetches nothing (decision 999).
    public var readsSentPages = false
    /// Whether a run reads product pages (`from: "feed"` or `"sitemap"`), a crawl its terms must allow (decision 1004).
    public var crawlsPages = false
    /// The hosts whose sent pages reach no catalog because another installed plugin reads them too, each with that
    /// plugin's name (decision 999).
    public var sharedPageHosts: [String: [String]] = [:]
    /// Whether a program plugin is partway through a pass, its place kept for its next run (decision 1151).
    public var midPass = false
    /// Whether a program plugin's terms allow only its feed and it names no feed address, so it cannot run (1153).
    public var lacksFeedAddress = false
    /// The requests a second a run of it makes, after the host's ceiling: `plugins refresh` waits at least one such
    /// interval between the runs of a pass (decision 1161).
    public var requestsPerSecond = PluginCeilings.defaultRequestsPerSecond

    /// The required settings that have no value.
    public var missingSettings: [String] { settings.filter { $0.required && !$0.isSet }.map(\.key) }

    /// Every plugin installed in `store`, by ID, read at `now`; a plugin whose copy changed is marked, not dropped.
    public static func read(
        store: PluginStore, suggestions: SuggestionStore, secrets: (any PluginSecretStore)?, now: Date
    ) throws(PluginInstallError) -> [PluginSummary] {
        let plugins = try store.installed()
        let products = (try? suggestions.products()) ?? []
        let plain = ((try? store.readSettings())?.values) ?? [:]
        return plugins.map { plugin in
            let id = plugin.manifest.id
            let statuses = plugin.manifest.settings.map { setting in
                let value = plain[id]?[setting.key] ?? ""
                return SettingStatus(
                    key: setting.key, label: setting.label, secret: setting.secret, required: setting.required,
                    isSet: setting.secret
                        ? (secrets?.hasSecret(plugin: id, key: setting.key) ?? false) : !value.isEmpty,
                    plainValue: setting.secret ? nil : (value.isEmpty ? nil : value))
            }
            var last: LastRun?
            if let file = SourceRegistry.newestCatalogFile(in: suggestions.sourceFolder(id)),
                let data = try? Data(contentsOf: file)
            {
                let read = CatalogReader.read(data, expectedSource: id)
                last = LastRun(
                    fetchedAt: read.header?.fetchedAt, products: read.products.count,
                    complete: read.header?.complete ?? false)
            }
            return PluginSummary(
                id: id, name: plugin.manifest.name, version: plugin.manifest.version, tier: plugin.manifest.tier,
                program: plugin.record.program
                    ?? plugin.manifest.program.map {
                        AcceptedProgram(executable: $0.executable, interpreter: $0.interpreter)
                    },
                license: plugin.manifest.license, hosts: plugin.manifest.network.hosts,
                terms: plugin.record.tightenings.effectiveTerms(of: plugin.manifest.terms),
                manifestTerms: plugin.manifest.terms, tightenings: plugin.record.tightenings,
                origin: plugin.record.origin.words, intact: plugin.intact, lastRun: last,
                expiredProducts: products.flatMap(\.sources).filter { $0.source == id && $0.isExpired(at: now) }.count,
                settings: statuses, readsSentPages: plugin.manifest.feed?.pages?.from == .user,
                crawlsPages: plugin.manifest.feed?.pages.map { $0.from != .user } ?? false,
                sharedPageHosts: sharedHosts(of: plugin, among: plugins),
                midPass: ProgramPassState.read(
                    in: suggestions.sourceFolder(id), treeSHA256: plugin.record.treeSHA256) != nil,
                lacksFeedAddress: plugin.manifest.tier == 2
                    && plugin.record.tightenings.effectiveTerms(of: plugin.manifest.terms).automatedAccess == .feed
                    && (plugin.manifest.program?.feeds.isEmpty ?? true),
                requestsPerSecond: PluginManifestValidator.effectiveLimits(plugin.manifest.network).requestsPerSecond)
        }
    }
}

extension PluginSummary {
    /// The page host `plugin` reads (its `feed.url`'s) when another installed plugin reads it too, with their names.
    static func sharedHosts(of plugin: InstalledPlugin, among plugins: [InstalledPlugin]) -> [String: [String]] {
        guard let host = SentPageRouter.claim(of: plugin.manifest) else { return [:] }
        let others = plugins.filter {
            $0.manifest.id != plugin.manifest.id && SentPageRouter.claim(of: $0.manifest) == host
        }.map(\.manifest.name).sorted()
        return others.isEmpty ? [:] : [host: others]
    }

    /// What the Catalogs pane says of hosts two plugins read: their sent pages reach neither (decision 999).
    public var sharedPageHostWords: [String] {
        sharedPageHosts.keys.sorted().map { host in
            "Pages you send from \(host) go to no catalog: \(sharedPageHosts[host]!.joined(separator: " and ")) "
                + "reads them too."
        }
    }

    /// "Feed (tier 1)", or "Program (tier 2): a script run by /bin/sh, in a sandbox" (decision 976).
    public var kindWords: String {
        if readsSentPages { return "Pages you send (tier 1): nothing is fetched" }
        guard tier == 2 else { return "Feed (tier \(tier))" }
        let how = program.map { $0.interpreter.map { "a script run by \($0)" } ?? "a compiled program" } ?? "a program"
        return "Program (tier 2): \(how), in a sandbox"
    }
}

/// The words of a summary, shared by the CLI and the studio.
public enum PluginSummaryText {
    /// "fetched 2026-12-15T06:00:00Z, 44 products, complete", or "not run yet".
    public static func lastRun(_ run: PluginSummary.LastRun?, iso: (Date) -> String) -> String {
        guard let run else { return "not run yet" }
        let fetched = run.fetchedAt.map { "fetched \(iso($0))" } ?? "fetch time not recorded"
        return "\(fetched), \(run.products) \(run.products == 1 ? "product" : "products"), "
            + (run.complete ? "complete" : "incomplete")
    }

    /// A run's result in a line: "44 products (44 added, 0 removed), complete; 1 request, 6 KB."
    public static func runLine(_ summary: PluginRunSummary) -> String {
        let requests = "\(summary.requests) \(summary.requests == 1 ? "request" : "requests")"
        return "\(summary.products) \(summary.products == 1 ? "product" : "products") (\(summary.added) added, "
            + "\(summary.removed) removed), \(summary.complete ? "complete" : "incomplete"); \(requests), "
            + "\(ByteCountFormatter.string(fromByteCount: summary.bytes, countStyle: .file))."
    }

    /// A terms line for a person: the effective terms in words, with the version.
    public static func terms(_ terms: SuggestionSourceTerms) -> String {
        terms.words + (terms.termsVersion.map { "; terms version \($0)" } ?? "")
    }
}
