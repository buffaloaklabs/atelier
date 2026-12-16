import AtelierCore
import Foundation

/// Why an update asks the owner again (decision 990). Every update whose files changed asks; the reasons say what to
/// read before answering.
public enum PluginUpdateReason: String, Sendable, Equatable, CaseIterable {
    case hosts, termsVersion, terms, tier, program, files, changedCopy

    public var words: String {
        switch self {
        case .hosts: "the hosts it may reach changed"
        case .termsVersion: "the terms version changed"
        case .terms: "the terms changed"
        case .tier: "the tier changed"
        case .program: "the program changed"
        case .files: "its files changed"
        case .changedCopy: "the installed copy had changed since you accepted it"
        }
    }
}

/// What an update changes, old beside new (decision 990).
public struct PluginUpdateChanges: Sendable, Equatable {
    public var oldVersion: String?
    public var newVersion: String
    /// Every manifest field whose value differs, as a JSON Pointer; `nil` when the installed manifest does not read.
    public var changedFields: [String]?
    public var hostsAdded: [String]
    public var hostsRemoved: [String]
    public var settingsAdded: [PluginSetting]
    public var settingsRemoved: [String]
    /// Settings kept by key whose secret flag flipped: their saved value is deleted, since it was kept in the other place.
    public var settingsTurnedSecret: [String]
    public var settingsTurnedPlain: [String]
    /// The terms the manifests state, with their versions; `oldTerms` is `nil` when the installed manifest does not
    /// read, and then only the accepted version is known.
    public var oldTerms: SuggestionSourceTerms?
    public var oldTermsVersion: String
    public var newTerms: SuggestionSourceTerms
    public var oldTier: Int
    public var newTier: Int
    public var oldProgram: AcceptedProgram?
    public var newProgram: PluginProgram?
    public var programChanged: Bool
    public var oldHash: String
    public var newHash: String

    /// The settings whose saved values the update deletes: removed ones, and ones whose secret flag flipped.
    public var settingsDropped: [String] { settingsRemoved + settingsTurnedSecret + settingsTurnedPlain }
}

/// What the owner is asked to accept when a plugin is updated (decision 990): the installed plugin's record and
/// manifest, the staged new copy with its findings and hash, and what changed.
public struct PluginUpdatePlan: Sendable {
    public var id: String
    /// The trust record of the installed copy: what the owner accepted last.
    public var record: PluginTrustRecord
    /// The installed manifest, read without trusting the copy; `nil` when it does not read.
    public var oldManifest: PluginManifest?
    /// Whether the installed copy still equals what the owner accepted.
    public var intact: Bool
    public var manifest: PluginManifest
    public var findings: [ManifestFinding]
    public var treeHash: String
    public var origin: PluginOrigin
    public var staged: StagedPlugin
    public var changes: PluginUpdateChanges
    /// Why the owner is asked; empty only when nothing changed.
    public var reasons: [PluginUpdateReason]

    public var hasErrors: Bool { findings.contains { $0.severity == .error } }
    /// The new files are the files the owner accepted, and the installed copy still is: nothing to write.
    public var isUnchanged: Bool { treeHash == record.treeSHA256 && intact }
}

/// What the update did to the data a source had already fetched, when its new terms are stricter (decision 991).
public struct StoredTermsEffect: Sendable, Equatable {
    /// Catalog files whose header now carries the stricter terms.
    public var headersRewritten = 0
    /// The source's data, removed because its terms no longer let products be kept.
    public var removed: SourcePurgeSummary?
    /// Photos deleted because its terms no longer let them be kept.
    public var photosDeleted = 0
    /// What a shorter removal deadline purged.
    public var purged: SourcePurgeSummary?
    public var problems: [String] = []

    public init() {}
}

/// What an accepted update did.
public struct PluginUpdateOutcome: Sendable {
    public var installed: InstalledPlugin
    /// Settings whose saved values were deleted.
    public var settingsDropped: [String]
    /// Secrets deleted from the secret store.
    public var secretsDeleted: [String]
    public var stored: StoredTermsEffect
    /// What could not be cleaned up; the update itself is done.
    public var problems: [String]
}

/// Updates an installed plugin in place, in two steps as an install is (decision 990): `prepare` stages the new copy
/// from its recorded origin or another source and says what changed, and `accept` swaps it in, keeping the owner's
/// settings, secrets and tightenings that still apply and the data already fetched.
public struct PluginUpdater: Sendable {
    private let installer: PluginInstaller
    private let suggestions: SuggestionStore
    private let secrets: (any PluginSecretStore)?

    public init(
        store: PluginStore, fetcher: any PluginSourceFetching, now: @escaping @Sendable () -> Date,
        secrets: (any PluginSecretStore)?, suggestionStore: SuggestionStore? = nil,
        programs: (any PluginProgramHosting)? = nil
    ) {
        let suggestions = suggestionStore ?? SuggestionStore(dataDirectory: store.root.deletingLastPathComponent())
        installer = PluginInstaller(
            store: store, fetcher: fetcher, now: now, suggestionStore: suggestions, programs: programs)
        self.suggestions = suggestions
        self.secrets = secrets
    }

    private var store: PluginStore { installer.store }

    /// The source an update reads by default: the folder or the git address the plugin was installed from.
    public static func source(of origin: PluginOrigin) throws(PluginInstallError) -> PluginInstallSource {
        switch origin {
        case .folder(let path):
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: path, isDirectory: &isDirectory), isDirectory.boolValue else {
                throw .refusedSource("the folder it was installed from, \(path), is gone; name one with --from")
            }
            return .folder(URL(fileURLWithPath: path))
        case .git(let url, _):
            return try PluginInstallSource.parse(url)
        }
    }

    /// Stages plugin `id` from `source` (its recorded origin when `nil`), validates it as an install does, and says what
    /// changed. Nothing is changed. A different id is refused.
    public func prepare(
        id: String, from source: PluginInstallSource? = nil
    ) async throws(PluginInstallError) -> PluginUpdatePlan {
        guard CatalogHeader.isValidSource(id) else { throw .invalidID(id) }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: store.folder(id).path, isDirectory: &isDirectory),
            isDirectory.boolValue
        else { throw .notInstalled(id) }
        guard let record = try store.readTrust().plugins[id] else { throw .untrusted(id) }
        let resolved: PluginInstallSource
        if let source { resolved = source } else { resolved = try Self.source(of: record.origin) }
        let (staged, origin) = try await installer.stage(resolved)
        guard staged.manifest.id == id else {
            store.discard(staged)
            throw .differentID(installed: id, found: staged.manifest.id)
        }
        try await installer.probeSandbox(for: staged)
        let oldManifest = store.unverifiedManifest(id)
        let intact = (try? TreeHash.of(store.folder(id))) == record.treeSHA256
        let changes = Self.changes(from: oldManifest, record: record, to: staged.manifest, hash: staged.treeHash)
        return PluginUpdatePlan(
            id: id, record: record, oldManifest: oldManifest, intact: intact, manifest: staged.manifest,
            findings: installer.findings(for: staged, replacing: id), treeHash: staged.treeHash, origin: origin,
            staged: staged, changes: changes,
            reasons: Self.reasons(changes, record: record, oldManifest: oldManifest, intact: intact))
    }

    /// Swaps the new copy in and records the owner's acceptance, then drops the settings and secrets the new version no
    /// longer declares and applies stricter terms to the data already fetched. A plan with an error throws `invalid`;
    /// an unchanged plan writes nothing. Once the copy is swapped the update is done, and what could not be cleaned up
    /// is in the outcome's problems.
    public func accept(_ plan: PluginUpdatePlan) throws(PluginInstallError) -> PluginUpdateOutcome {
        guard !plan.hasErrors else { throw .invalid(plan.findings) }
        let id = plan.id
        guard !plan.isUnchanged else {
            store.discard(plan.staged)
            let installed = try store.verify(id)
            return PluginUpdateOutcome(
                installed: installed, settingsDropped: [], secretsDeleted: [], stored: StoredTermsEffect(),
                problems: [])
        }
        let before = SourceRegistry.loadInstalled(store: suggestions).source(id: id)?.terms
        let incoming = try store.commitIncoming(plan.staged)
        var treeHash = plan.treeHash
        if plan.manifest.tier == 2 {
            // As at install: quarantine is cleared only now the owner said yes, then the copy hashed again (decision 964).
            do {
                guard let programs = installer.programs else {
                    throw PluginInstallError.sandboxUnavailable("no program host is bound")
                }
                try programs.clearQuarantine(in: incoming)
                treeHash = try TreeHash.of(incoming)
                guard treeHash == plan.treeHash else { throw PluginInstallError.changedSinceTrusted(id) }
            } catch let error as PluginInstallError {
                store.discardFolder(incoming)
                throw error
            } catch {
                store.discardFolder(incoming)
                throw .unreadable(path: id, reason: error.localizedDescription)
            }
        }
        let newSecrets = plan.manifest.settings.filter(\.secret).map(\.key)
        let oldSecrets = Set(plan.record.secretKeys).union(plan.oldManifest?.settings.filter(\.secret).map(\.key) ?? [])
        // Until the dropped secrets are deleted the record names them too, so a removal after a crash still finds them.
        let leftover = oldSecrets.subtracting(newSecrets).sorted()
        var record = PluginTrustRecord(
            manifestSHA256: plan.staged.manifestHash, treeSHA256: treeHash,
            acceptedTermsVersion: plan.manifest.terms.termsVersion, acceptedHosts: plan.manifest.network.hosts,
            acceptedAt: installer.now(), origin: plan.origin, tightenings: plan.record.tightenings,
            secretKeys: newSecrets + leftover,
            program: plan.manifest.program.map {
                AcceptedProgram(executable: $0.executable, interpreter: $0.interpreter)
            })
        do { try store.replace(id, with: incoming, record: record) } catch {
            store.discardFolder(incoming)
            throw error
        }
        // `incoming` now holds the old copy.
        store.discardFolder(incoming)
        var problems: [String] = []

        // Settings: a plain value whose key is no longer a plain setting goes from `settings.json`, and a secret whose
        // key is no longer a secret setting goes from the secret store.
        let plainKeys = Set(plan.manifest.settings.filter { !$0.secret }.map(\.key))
        var settingsDropped = plan.changes.settingsDropped
        do {
            try store.updateSettings { file in
                guard var values = file.values[id] else { return }
                for key in values.keys where !plainKeys.contains(key) {
                    values[key] = nil
                    if !settingsDropped.contains(key) { settingsDropped.append(key) }
                }
                file.values[id] = values.isEmpty ? nil : values
            }
        } catch {
            problems.append("The saved values of dropped settings could not be deleted: \(error.description)")
        }
        var secretsDeleted: [String] = []
        var secretsLeft: [String] = []
        for key in leftover {
            guard let secrets else {
                secretsLeft.append(key)
                continue
            }
            let had = secrets.hasSecret(plugin: id, key: key)
            do {
                try secrets.remove(plugin: id, key: key)
                if had { secretsDeleted.append(key) }
            } catch {
                secretsLeft.append(key)
                problems.append(error.description)
            }
        }
        if !secretsLeft.isEmpty {
            problems.append(
                "The secret \(secretsLeft.joined(separator: ", ")) the new version no longer uses could not be deleted; "
                    + "removing the plugin deletes it.")
        }
        record.secretKeys = newSecrets + secretsLeft
        if !leftover.isEmpty {
            do { try store.updateTrust { $0.plugins[id]?.secretKeys = record.secretKeys } } catch {
                problems.append(error.description)
            }
        }
        let stored = applyStoredTerms(id: id, terms: plan.manifest.terms, before: before)
        problems += stored.problems
        return PluginUpdateOutcome(
            installed: InstalledPlugin(manifest: plan.manifest, folder: store.folder(id), record: record, intact: true),
            settingsDropped: settingsDropped, secretsDeleted: secretsDeleted, stored: stored, problems: problems)
    }

    /// Removes the staged copy of a plan the owner did not accept.
    public func discard(_ plan: PluginUpdatePlan) {
        store.discard(plan.staged)
    }

    // MARK: Stored data

    /// Applies the new manifest's terms to what the source already fetched, where they are stricter (decision 991):
    /// each catalog file's header takes the stricter terms (its own terms version kept, since its data was fetched under
    /// it), so the registry, the grace and Suggest… read them at once, as they read a tightening. Then, comparing the
    /// source's effective terms before and after: storing turned off removes the source's data, photos turned off
    /// deletes its products' photos, and a shorter grace purges what is now past it.
    func applyStoredTerms(id: String, terms: PluginTerms, before: SuggestionSourceTerms?) -> StoredTermsEffect {
        var effect = StoredTermsEffect()
        let stated = SuggestionSourceTerms(terms.catalogTerms, termsVersion: terms.termsVersion)
        let folder = suggestions.sourceFolder(id)
        let files = ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0.hasSuffix(PluginSource.fileSuffix) }.sorted()
        for name in files {
            do {
                if try Self.tightenHeader(of: folder.appending(path: name), to: stated) { effect.headersRewritten += 1 }
            } catch {
                effect.problems.append(
                    "\(id)/\(name): the header could not be rewritten: \(error.localizedDescription)")
            }
        }
        guard effect.headersRewritten > 0, let before else { return effect }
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
                effect.purged = try suggestions.purgeExpired(now: installer.now(), registry: registry)
            }
        } catch {
            effect.problems.append("\(id): the stricter terms could not be applied to its data: \(error.description)")
        }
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

    // MARK: What changed

    static func changes(
        from old: PluginManifest?, record: PluginTrustRecord, to new: PluginManifest, hash: String
    ) -> PluginUpdateChanges {
        let oldHosts = Set(record.acceptedHosts)
        let newHosts = Set(new.network.hosts)
        let oldSettings = Dictionary(
            (old?.settings ?? []).map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        let newKeys = Set(new.settings.map(\.key))
        let oldProgram =
            record.program
            ?? old?.program.map { AcceptedProgram(executable: $0.executable, interpreter: $0.interpreter) }
        return PluginUpdateChanges(
            oldVersion: old?.version, newVersion: new.version,
            changedFields: old.map { ManifestDiff.changedPaths(from: $0, to: new) },
            hostsAdded: newHosts.subtracting(oldHosts).sorted(), hostsRemoved: oldHosts.subtracting(newHosts).sorted(),
            settingsAdded: new.settings.filter { oldSettings[$0.key] == nil },
            settingsRemoved: oldSettings.keys.filter { !newKeys.contains($0) }.sorted(),
            settingsTurnedSecret: new.settings.filter { setting in
                oldSettings[setting.key].map { !$0.secret && setting.secret } ?? false
            }.map(\.key),
            settingsTurnedPlain: new.settings.filter { setting in
                oldSettings[setting.key].map { $0.secret && !setting.secret } ?? false
            }.map(\.key),
            oldTerms: old.map { SuggestionSourceTerms($0.terms.catalogTerms, termsVersion: $0.terms.termsVersion) },
            oldTermsVersion: record.acceptedTermsVersion,
            newTerms: SuggestionSourceTerms(new.terms.catalogTerms, termsVersion: new.terms.termsVersion),
            oldTier: old?.tier ?? (record.program == nil ? 1 : 2), newTier: new.tier, oldProgram: oldProgram,
            newProgram: new.program,
            programChanged: old.map { $0.program != new.program }
                ?? (oldProgram
                    != new.program.map { AcceptedProgram(executable: $0.executable, interpreter: $0.interpreter) }),
            oldHash: record.treeSHA256, newHash: hash)
    }

    static func reasons(
        _ changes: PluginUpdateChanges, record: PluginTrustRecord, oldManifest: PluginManifest?, intact: Bool
    ) -> [PluginUpdateReason] {
        var reasons: [PluginUpdateReason] = []
        if !changes.hostsAdded.isEmpty || !changes.hostsRemoved.isEmpty { reasons.append(.hosts) }
        if changes.oldTermsVersion != changes.newTerms.termsVersion { reasons.append(.termsVersion) }
        if changes.oldTerms.map({ $0 != changes.newTerms }) ?? true { reasons.append(.terms) }
        if changes.oldTier != changes.newTier { reasons.append(.tier) }
        if changes.programChanged { reasons.append(.program) }
        if changes.oldHash != changes.newHash { reasons.append(.files) }
        if !intact { reasons.append(.changedCopy) }
        // A version change alone is not a terms change: drop `.terms` when only the version differs.
        if reasons.contains(.terms), var old = changes.oldTerms {
            old.termsVersion = changes.newTerms.termsVersion
            if old == changes.newTerms { reasons.removeAll { $0 == .terms } }
        }
        return reasons
    }
}

/// The fields two manifests differ in, as JSON Pointers to the deepest object member that differs; an array that
/// differs is named whole.
enum ManifestDiff {
    static func changedPaths(from old: PluginManifest, to new: PluginManifest) -> [String] {
        guard let before = object(old), let after = object(new) else { return [""] }
        var paths: [String] = []
        compare(before, after, at: "", into: &paths)
        return paths.sorted()
    }

    private static func object(_ manifest: PluginManifest) -> Any? {
        guard let data = try? ContractCoding.encoder.encode(manifest) else { return nil }
        return try? JSONSerialization.jsonObject(with: data)
    }

    private static func compare(_ old: Any?, _ new: Any?, at path: String, into paths: inout [String]) {
        if let old = old as? [String: Any], let new = new as? [String: Any] {
            for key in Set(old.keys).union(new.keys) {
                let escaped = key.replacingOccurrences(of: "~", with: "~0").replacingOccurrences(of: "/", with: "~1")
                compare(old[key], new[key], at: "\(path)/\(escaped)", into: &paths)
            }
            return
        }
        if !same(old, new) { paths.append(path) }
    }

    private static func same(_ old: Any?, _ new: Any?) -> Bool {
        switch (old, new) {
        case (nil, nil): return true
        case (let old?, let new?): return (old as AnyObject).isEqual(new)
        default: return false
        }
    }
}
