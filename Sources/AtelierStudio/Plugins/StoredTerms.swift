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
    /// Listings whose expiry moved earlier, under a shorter refresh limit (decision 1030).
    public var expiryMoved = 0
    public var problems: [String] = []

    public init() {}

    /// Whether anything was deleted or rewritten.
    public var isEmpty: Bool { self == StoredTermsEffect() }
}

/// What applying terms would delete from a source's stored data, counted before anything is deleted (decision 994).
public struct StoredDataLoss: Sendable, Equatable {
    /// Every stored product of the source goes, because its terms no longer let products be kept.
    public var removesAll = false
    /// The source's listings that go, products whose only source it is, and their photos, judgments and catalog files.
    public var listings = 0
    public var products = 0
    public var photos = 0
    public var judgments = 0
    public var catalogFiles = 0

    public init() {}

    public var isEmpty: Bool { self == StoredDataLoss() }

    /// The loss in a sentence, or `nil` when there is none.
    public var words: String? {
        if removesAll {
            return "accepting deletes its \(counted(listings, "stored listing")): \(counted(products, "product")), "
                + "\(counted(photos, "photo")), \(counted(judgments, "style judgment")) and "
                + counted(catalogFiles, "catalog file")
        }
        return photos > 0 ? "accepting deletes \(counted(photos, "photo"))" : nil
    }
}

/// Terms applied to the data a source already fetched, shared by `plugins update` (decisions 991 and 994) and the
/// owner's tightenings, in the CLI and the Catalogs pane (decision 992). It reads the terms in force alone, so applying
/// them again does nothing more: where they do not let products be kept, the source's data is removed; where they do
/// not let photos be kept, its products' photos are deleted (a photo another source may keep stays); where they set a
/// shorter refresh limit than its listings were stamped with, their `expiresAt` moves earlier and never later
/// (decision 1030). A listing's age deletes nothing (decision 1868). `preview` counts what this would delete under terms
/// not yet in force, for the question before an update.
public enum StoredTerms {
    /// Applies the source's terms in force, as the registry reads them now. A source the registry does not know (never
    /// run) has nothing stored.
    public static func enforce(_ id: String, suggestions: SuggestionStore) -> StoredTermsEffect {
        var effect = StoredTermsEffect()
        let registry = SourceRegistry.loadInstalled(store: suggestions)
        guard let terms = registry.source(id: id)?.terms else { return effect }
        do {
            if !terms.mayStoreProducts {
                // A program's pass is part of what it stored (decision 1151).
                ProgramPassState.clear(in: suggestions.sourceFolder(id))
                let stored = try suggestions.products().contains { $0.sources.contains { $0.source == id } }
                if stored || SourceRegistry.newestCatalogFile(in: suggestions.sourceFolder(id)) != nil {
                    effect.removed = try suggestions.removeSource(id)
                }
                return effect
            }
            if !terms.mayKeepPhotos {
                effect.photosDeleted = try suggestions.deletePhotos(ofSource: id, registry: registry)
            }
            if let days = terms.refreshDays {
                effect.expiryMoved = try suggestions.shortenExpiry(source: id, refreshDays: days)
            }
        } catch {
            effect.problems.append("\(id): its terms could not be applied to its data: \(error.description)")
        }
        return effect
    }

    /// What `enforce` would delete if `terms` were the source's terms in force, counted without deleting; nothing when
    /// the source has nothing stored.
    public static func preview(
        _ id: String, terms: SuggestionSourceTerms, suggestions: SuggestionStore
    ) -> StoredDataLoss {
        var loss = StoredDataLoss()
        let registry = SourceRegistry.loadInstalled(store: suggestions)
        guard registry.source(id: id) != nil, let products = try? suggestions.products() else { return loss }
        let judged = (try? suggestions.judgments()) ?? [:]
        let mine = products.filter { $0.sources.contains { $0.source == id } }
        if !terms.mayStoreProducts {
            let gone = Set(mine.filter { !$0.sources.contains { $0.source != id } }.map(\.id))
            loss.removesAll = true
            loss.listings = mine.count
            loss.products = gone.count
            loss.photos = suggestions.photoFiles(of: gone)
            loss.judgments = gone.filter { judged[$0] != nil }.count
            loss.catalogFiles =
                ((try? FileManager.default.contentsOfDirectory(atPath: suggestions.sourceFolder(id).path)) ?? [])
                .filter { $0.hasSuffix(PluginSource.fileSuffix) }.count
            return loss
        }
        if !terms.mayKeepPhotos, let owners = try? suggestions.photoOwners(ofSource: id, registry: registry) {
            loss.photos = suggestions.photoFiles(of: owners)
        }
        return loss
    }

    /// A source's effective terms as the registry reads them now; `nil` when it has no catalog file.
    public static func current(_ id: String, suggestions: SuggestionStore) -> SuggestionSourceTerms? {
        SourceRegistry.loadInstalled(store: suggestions).source(id: id)?.terms
    }

    /// A manifest's terms applied to what `id` already fetched (decisions 991 and 994): each catalog file's header
    /// takes the stricter of its terms and `terms` (its own terms version kept, since its data was fetched under it), so
    /// the registry and Suggest… read them at once, as they read a tightening; then `enforce`. Idempotent.
    public static func applyManifest(
        _ terms: PluginTerms, to id: String, suggestions: SuggestionStore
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
        var effect = enforce(id, suggestions: suggestions)
        effect.headersRewritten = rewritten
        effect.problems = problems + effect.problems
        return effect
    }

    /// The terms the registry will read for `id` once `terms` are a manifest's and `tightenings` the owner's: the
    /// stricter of what is in force now and those (decision 994). `nil` when the source has no catalog file.
    public static func afterUpdate(
        _ id: String, terms: PluginTerms, tightenings: TermsTightenings, suggestions: SuggestionStore
    ) -> SuggestionSourceTerms? {
        current(id, suggestions: suggestions)?.stricter(than: tightenings.effectiveTerms(of: terms))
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
    /// With `expecting`, the tightenings the owner saw when asked: when the record's differ, nothing is written or
    /// deleted (`tighteningsChanged`), so a question answered late cannot undo a tightening made meanwhile (decision
    /// 1005).
    public static func record(
        _ tightenings: TermsTightenings, for id: String, plugins: PluginStore, suggestions: SuggestionStore,
        expecting: TermsTightenings? = nil
    ) throws(PluginInstallError) -> StoredTermsEffect {
        let recorded = try plugins.readTrust().plugins[id]?.tightenings
        if let expecting, recorded != expecting { throw .tighteningsChanged(id) }
        guard recorded != tightenings else { return StoredTermsEffect() }
        // Not while a run of the plugin fetches, which would write a catalog file after the deletion (decision 996).
        let lock = try plugins.lockPlugin(id)
        defer { lock.release() }
        try plugins.updateTrust { file throws(PluginInstallError) in
            guard file.plugins[id] != nil else { throw .notInstalled(id) }
            if let expecting, file.plugins[id]?.tightenings != expecting { throw .tighteningsChanged(id) }
            file.plugins[id]?.tightenings = tightenings
        }
        return StoredTerms.enforce(id, suggestions: suggestions)
    }

    /// What recording `tightenings` for plugin `id` would delete from its stored data, counted without deleting: the
    /// question the Catalogs pane asks before a tightening that deletes (decision 997).
    public static func preview(
        _ tightenings: TermsTightenings, for id: String, suggestions: SuggestionStore
    ) -> StoredDataLoss {
        guard let current = StoredTerms.current(id, suggestions: suggestions) else { return StoredDataLoss() }
        return StoredTerms.preview(id, terms: tightenings.applied(to: current), suggestions: suggestions)
    }

    /// What applying a tightening did to stored data, in sentences; empty when it did nothing.
    public static func effectLines(_ effect: StoredTermsEffect) -> [String] {
        var lines: [String] = []
        if let removed = effect.removed {
            lines.append(
                "Products are no longer kept: \(counted(removed.productsDropped, "product")), "
                    + "\(counted(removed.photosDeleted, "photo")) and \(counted(removed.filesDeleted, "catalog file")) "
                    + "were deleted.")
        }
        if effect.photosDeleted > 0 {
            lines.append("Photos are no longer kept: \(effect.photosDeleted) photos were deleted.")
        }
        if effect.expiryMoved > 0 {
            lines.append("\(effect.expiryMoved) listings now go out of date sooner, under the shorter refresh limit.")
        }
        return lines + effect.problems
    }
}
