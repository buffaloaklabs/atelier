import AtelierCore
import Foundation

/// What stricter terms did to the data a source had already fetched (decisions 991 and 992).
public struct StoredTermsEffect: Sendable, Equatable {
    /// Catalog files whose header now carries the stricter terms (an update only).
    public var headersRewritten = 0
    /// The source's data, removed because its terms no longer let products be kept.
    public var removed: SourcePurgeSummary?
    /// Photos deleted because its terms no longer let them be kept.
    public var photosDeleted = 0
    /// What a shorter removal deadline purged.
    public var purged: SourcePurgeSummary?
    public var problems: [String] = []

    public init() {}

    /// Whether anything was deleted or rewritten.
    public var isEmpty: Bool { self == StoredTermsEffect() }
}

/// Stricter terms applied to the data a source already fetched, shared by `plugins update` (decision 991) and the
/// owner's tightenings, in the CLI and the Catalogs pane (decision 992): comparing the source's effective terms before
/// and after, storing turned off removes the source's data, photos turned off deletes its products' photos, and a
/// shorter grace (a shorter removal deadline) purges what is now past it. Looser terms change nothing stored.
public enum StoredTerms {
    /// Compares `before`, the source's effective terms from the registry before the change, with the registry's now,
    /// and applies the difference. A source the registry does not know (never run) has nothing stored.
    public static func enforce(
        _ id: String, before: SuggestionSourceTerms?, suggestions: SuggestionStore, now: Date
    ) -> StoredTermsEffect {
        var effect = StoredTermsEffect()
        guard let before else { return effect }
        let registry = SourceRegistry.loadInstalled(store: suggestions)
        guard let after = registry.source(id: id)?.terms else { return effect }
        do {
            if before.mayStoreProducts && !after.mayStoreProducts {
                effect.removed = try suggestions.removeSource(id)
                return effect
            }
            if before.mayKeepPhotos && !after.mayKeepPhotos {
                effect.photosDeleted = try suggestions.deletePhotos(ofSource: id)
            }
            let graceBefore = min(Int(SuggestionConstants.expiredGraceDays.value), before.removalDeadlineDays ?? .max)
            if registry.graceDays(of: id) < graceBefore {
                effect.purged = try suggestions.purgeExpired(now: now, registry: registry)
            }
        } catch {
            effect.problems.append("\(id): the stricter terms could not be applied to its data: \(error.description)")
        }
        return effect
    }

    /// A source's effective terms as the registry reads them now; `nil` when it has no catalog file.
    public static func current(_ id: String, suggestions: SuggestionStore) -> SuggestionSourceTerms? {
        SourceRegistry.loadInstalled(store: suggestions).source(id: id)?.terms
    }

    /// An update's new manifest terms applied to what `id` already fetched (decision 991): each catalog file's header
    /// takes the stricter of its terms and `terms` (its own terms version kept, since its data was fetched under it), so
    /// the registry, the grace and Suggest… read them at once, as they read a tightening; then `enforce`.
    public static func applyManifest(
        _ terms: PluginTerms, to id: String, before: SuggestionSourceTerms?, suggestions: SuggestionStore, now: Date
    ) -> StoredTermsEffect {
        var rewritten = 0
        var problems: [String] = []
        let stated = SuggestionSourceTerms(terms.catalogTerms, termsVersion: terms.termsVersion)
        let folder = suggestions.sourceFolder(id)
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0.hasSuffix(PluginSource.fileSuffix) }.sorted()
        for name in files {
            do {
                if try tightenHeader(of: folder.appending(path: name), to: stated) { rewritten += 1 }
            } catch {
                problems.append("\(id)/\(name): the header could not be rewritten: \(error.localizedDescription)")
            }
        }
        var effect =
            rewritten > 0 ? enforce(id, before: before, suggestions: suggestions, now: now) : StoredTermsEffect()
        effect.headersRewritten = rewritten
        effect.problems = problems + effect.problems
        return effect
    }

    /// Rewrites `file`'s header with the stricter of its terms and `terms`, when that differs; the rest of the file
    /// byte for byte. Returns whether it wrote. A new attribution replaces the old one, since the source now asks for
    /// those words.
    static func tightenHeader(of file: URL, to terms: SuggestionSourceTerms) throws -> Bool {
        let data = try Data(contentsOf: file)
        let end = data.firstIndex(of: 0x0A) ?? data.endIndex
        guard let header = CatalogReader.read(Data(data[..<end]), expectedSource: "").header else { return false }
        let current = SuggestionSourceTerms(header.terms, termsVersion: header.termsVersion)
        var stricter = current.stricter(than: terms)
        stricter.attribution = terms.attribution ?? current.attribution
        let catalogTerms = CatalogTerms(stricter)
        guard catalogTerms != header.terms else { return false }
        var rewritten = header
        rewritten.terms = catalogTerms
        let encoder = ContractCoding.encoder
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        var bytes = try encoder.encode(CatalogLine.header(rewritten))
        bytes.append(data[end...])
        try CatalogWriter.write(bytes, to: file)
        return true
    }
}

extension TermsTightening {
    /// Records `tightenings` for plugin `id` in `trust.json` and applies them to what it already stored, as an update's
    /// stricter terms are (decision 992). The one way the CLI and the Catalogs pane save a tightening. Nothing is written
    /// when they equal what is recorded.
    public static func record(
        _ tightenings: TermsTightenings, for id: String, plugins: PluginStore, suggestions: SuggestionStore, now: Date
    ) throws(PluginInstallError) -> StoredTermsEffect {
        guard try plugins.readTrust().plugins[id]?.tightenings != tightenings else { return StoredTermsEffect() }
        let before = StoredTerms.current(id, suggestions: suggestions)
        try plugins.updateTrust { file throws(PluginInstallError) in
            guard file.plugins[id] != nil else { throw .notInstalled(id) }
            file.plugins[id]?.tightenings = tightenings
        }
        return StoredTerms.enforce(id, before: before, suggestions: suggestions, now: now)
    }

    /// What applying a tightening did to stored data, in sentences; empty when it did nothing.
    public static func effectLines(_ effect: StoredTermsEffect) -> [String] {
        var lines: [String] = []
        if let removed = effect.removed {
            lines.append(
                "Products are no longer kept: \(removed.productsDropped) products, \(removed.photosDeleted) photos and "
                    + "\(removed.filesDeleted) catalog files were deleted.")
        }
        if effect.photosDeleted > 0 {
            lines.append("Photos are no longer kept: \(effect.photosDeleted) photos were deleted.")
        }
        if let purged = effect.purged, !purged.isEmpty {
            lines.append("The shorter removal deadline dropped \(purged.sourceEntriesDropped) expired listings.")
        }
        return lines + effect.problems
    }
}
