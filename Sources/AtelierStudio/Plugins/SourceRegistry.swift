import AtelierCore
import Foundation

/// The sources this installation reads: the made-up feed, and every folder under `suggestions/sources/` holding a
/// catalog file whose header names the folder (decision 912). A header is the only authority for its source's terms,
/// and the made-up source is never shadowed.
public struct SourceRegistry: Sendable {
    public var sources: [any SuggestionSource]
    /// Each folder or file the registry could not use, with why.
    public var problems: [String]
    /// Each installed plugin's name for people, by its source's ID: words to show, which nothing is decided on.
    public var names: [String: String]

    public init(sources: [any SuggestionSource], problems: [String] = [], names: [String: String] = [:]) {
        self.sources = sources
        self.problems = problems
        self.names = names
    }

    /// The registry of `store` with no owner's tightenings: the made-up source, then the installed catalogs by ID.
    public static func load(store: SuggestionStore) -> SourceRegistry {
        load(store: store, trust: nil)
    }

    /// The registry with the tightenings of `plugins/trust.json`, which sits beside the suggestion index (decision 915).
    /// It fails closed: a trust file that cannot be read loads no source that has a copy under `plugins/`, and each
    /// refusal is a problem the registry names. Only the made-up source and catalog files placed by hand, which have no
    /// copy, load then.
    public static func loadInstalled(store: SuggestionStore) -> SourceRegistry {
        let plugins = PluginStore(dataDirectory: store.root.deletingLastPathComponent())
        let installed = Set(plugins.installedIDs())
        do {
            var registry = load(store: store, trust: try plugins.readTrust(), pluginIDs: installed)
            for source in registry.sources where installed.contains(source.id) {
                registry.names[source.id] = plugins.name(of: source.id)
            }
            return registry
        } catch {
            var registry = load(store: store, trust: nil, pluginIDs: installed, trustUnreadable: true)
            registry.problems.append("plugins/trust.json: \(error.description) No installed plugin's source is loaded.")
            return registry
        }
    }

    /// The registry of `store`: the made-up source, then the installed catalogs by ID. A source with a record in
    /// `trust` has the record's tightenings applied to its header's terms. A source with a copy in `pluginIDs` and no
    /// record, or whose record cannot be read (`trustUnreadable`), is refused: only a catalog file placed by hand, with
    /// no copy, has the header's terms alone.
    public static func load(
        store: SuggestionStore, trust: PluginTrustFile?, pluginIDs: Set<String> = [], trustUnreadable: Bool = false
    ) -> SourceRegistry {
        var sources: [any SuggestionSource] = [MadeUpFeedSource()]
        var problems: [String] = []
        let root = store.root.appending(path: "sources", directoryHint: .isDirectory)
        let folders =
            ((try? FileManager.default.contentsOfDirectory(
                at: root, includingPropertiesForKeys: [.isDirectoryKey])) ?? [])
            .filter { (try? $0.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
        for folder in folders {
            let id = folder.lastPathComponent
            guard let file = newestCatalogFile(in: folder) else { continue }
            if id == MadeUpFeedReader.source {
                problems.append("\(id)/\(file.lastPathComponent): the made-up source is built in; the file is ignored.")
                continue
            }
            let read = header(of: file)
            guard let header = read.header else {
                let why = read.problems.first ?? "no header"
                problems.append("\(id)/\(file.lastPathComponent): the header does not read (\(why)).")
                continue
            }
            guard header.source == id else {
                problems.append(
                    "\(id)/\(file.lastPathComponent): the header names the source \(header.source), not the folder "
                        + "\(id); the folder is ignored.")
                continue
            }
            if pluginIDs.contains(id) && (trustUnreadable || trust?.plugins[id] == nil) {
                let why = trustUnreadable ? "the trust record cannot be read" : "it has no trust record"
                problems.append("\(id): the plugin's copy is installed but \(why); the source is not loaded.")
                continue
            }
            sources.append(PluginSource(id: id, header: header, tightenings: trust?.plugins[id]?.tightenings))
        }
        return SourceRegistry(sources: sources, problems: problems)
    }

    /// How many days after its refresh deadline an expired entry of `source` is kept: the host's
    /// `SuggestionConstants.expiredGraceDays`, capped by the source's own `removalDeadlineDays` when its effective terms
    /// state one (the owner's tightenings included), and the constant for a source this registry does not know
    /// (decision 957). `removalDeadlineDays` itself keeps its published meaning.
    public func graceDays(of source: String) -> Int {
        let constant = Int(SuggestionConstants.expiredGraceDays.value)
        guard let days = self.source(id: source)?.terms.removalDeadlineDays else { return constant }
        return min(constant, days)
    }

    /// A source in words: "a made-up feed", its plugin's name ("Example Home"), or its ID when no name is known.
    public func name(of id: String) -> String {
        id == MadeUpFeedReader.source ? "a made-up feed" : names[id] ?? id
    }

    public func source(id: String) -> (any SuggestionSource)? {
        sources.first { $0.id == id }
    }

    /// The newest catalog file in `folder`: the greatest name, since files are named by date.
    public static func newestCatalogFile(in folder: URL) -> URL? {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [])
            .filter { $0.lastPathComponent.hasSuffix(PluginSource.fileSuffix) }
            .max { $0.lastPathComponent < $1.lastPathComponent }
    }

    /// The header of a catalog file, reading no further than its first line.
    static func header(of file: URL) -> CatalogReadResult {
        guard let handle = try? FileHandle(forReadingFrom: file) else {
            return CatalogReadResult(problems: ["the file could not be opened"])
        }
        defer { try? handle.close() }
        let head = (try? handle.read(upToCount: CatalogReader.maximumLineBytes + 4)) ?? Data()
        let bytes = head.starts(with: [0xEF, 0xBB, 0xBF]) ? head.dropFirst(3) : head[...]
        var lines = bytes.split(separator: 0x0A, omittingEmptySubsequences: false)[...]
        while let first = lines.first, !first.contains(where: { $0 != 0x20 && $0 != 0x09 && $0 != 0x0D }) {
            lines = lines.dropFirst()
        }
        guard let first = lines.first else { return CatalogReadResult(problems: ["the file is empty"]) }
        return CatalogReader.read(Data(first), expectedSource: "")
    }
}
