import AtelierCore
import Foundation

/// Why an update asks the owner again (decision 990). Every update whose files changed asks; the reasons say what to
/// read before answering.
public enum PluginUpdateReason: String, Sendable, Equatable, CaseIterable {
    case hosts, termsVersion, terms, tier, program, files, changedCopy, deletesData

    public var words: String {
        switch self {
        case .hosts: "the hosts it may reach changed"
        case .termsVersion: "the terms version changed"
        case .terms: "the terms changed"
        case .tier: "the tier changed"
        case .program: "the program changed"
        case .files: "its files changed"
        case .changedCopy: "the installed copy had changed since you accepted it"
        case .deletesData: "accepting deletes data it fetched"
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
    /// The terms the manifests state, with their versions. `oldTerms` are the ones the owner accepted, from the trust
    /// record, or from the installed manifest while the copy is intact; `nil` when neither is known, and then only the
    /// accepted version is (decision 994).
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
    /// What accepting would delete from the data the plugin already fetched (decision 994).
    public var dataLoss: StoredDataLoss

    public var hasErrors: Bool { findings.contains { $0.severity == .error } }
    /// The new files are the files the owner accepted, and the installed copy still is: nothing to write.
    public var isUnchanged: Bool { treeHash == record.treeSHA256 && intact }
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
        let changes = Self.changes(
            from: oldManifest, intact: intact, record: record, to: staged.manifest, hash: staged.treeHash)
        let loss =
            StoredTerms.afterUpdate(
                id, terms: staged.manifest.terms, tightenings: record.tightenings, suggestions: suggestions
            ).map { StoredTerms.preview(id, terms: $0, suggestions: suggestions, now: installer.now()) }
            ?? StoredDataLoss()
        var reasons = Self.reasons(changes, intact: intact)
        if !loss.isEmpty { reasons.append(.deletesData) }
        return PluginUpdatePlan(
            id: id, record: record, oldManifest: oldManifest, intact: intact, manifest: staged.manifest,
            findings: installer.findings(for: staged, replacing: id), treeHash: staged.treeHash, origin: origin,
            staged: staged, changes: changes, reasons: reasons, dataLoss: loss)
    }

    /// Swaps the new copy in and records the owner's acceptance, then drops the settings and secrets the new version no
    /// longer declares and applies its terms to the data already fetched. A plan with an error throws `invalid`. The
    /// plugin's lock is held throughout, so no run is under way (`busy`). The staged copy is hashed again before the swap
    /// and the trust record compared and swapped in one step (decision 993). An unchanged plan swaps nothing but still
    /// finishes the cleanup an interrupted update left (decision 994). Once the copy is swapped the update is done, and
    /// what could not be cleaned up is in the outcome's problems.
    public func accept(_ plan: PluginUpdatePlan) throws(PluginInstallError) -> PluginUpdateOutcome {
        guard !plan.hasErrors else { throw .invalid(plan.findings) }
        let id = plan.id
        let lock = try store.lockPlugin(id)
        defer { lock.release() }
        guard !plan.isUnchanged else {
            store.discard(plan.staged)
            let installed = try store.verify(id)
            return cleanUp(id: id, manifest: installed.manifest, record: installed.record, also: [])
        }
        let incoming = try store.commitIncoming(plan.staged)
        // As at install: quarantine is cleared only now the owner said yes (decision 964); then, for either tier, the
        // copy must still be the one the owner was shown (decision 993).
        do {
            if plan.manifest.tier == 2 {
                guard let programs = installer.programs else {
                    throw PluginInstallError.sandboxUnavailable("no program host is bound")
                }
                try programs.clearQuarantine(in: incoming)
            }
            guard try TreeHash.of(incoming) == plan.treeHash else { throw PluginInstallError.changedSinceTrusted(id) }
        } catch let error as PluginInstallError {
            store.discardFolder(incoming)
            throw error
        } catch {
            store.discardFolder(incoming)
            throw .unreadable(path: id, reason: error.localizedDescription)
        }
        let newSecrets = plan.manifest.settings.filter(\.secret).map(\.key)
        let oldSecrets = Set(plan.record.secretKeys).union(plan.oldManifest?.settings.filter(\.secret).map(\.key) ?? [])
        // Until the dropped secrets are deleted the record names them too, so a removal after a crash still finds them.
        let leftover = oldSecrets.subtracting(newSecrets).sorted()
        let record: PluginTrustRecord
        do {
            let acceptedAt = installer.now()
            record = try store.replace(id, with: incoming, expecting: plan.record) { current in
                PluginTrustRecord(
                    manifestSHA256: plan.staged.manifestHash, treeSHA256: plan.treeHash,
                    acceptedTermsVersion: plan.manifest.terms.termsVersion, acceptedHosts: plan.manifest.network.hosts,
                    acceptedAt: acceptedAt, origin: plan.origin, tightenings: current.tightenings,
                    secretKeys: newSecrets + leftover,
                    program: plan.manifest.program.map {
                        AcceptedProgram(executable: $0.executable, interpreter: $0.interpreter)
                    }, acceptedTerms: plan.manifest.terms,
                    pageReaderSince: Self.pageReaderSince(plan: plan, current: current, now: acceptedAt))
            }
        } catch {
            // A failed swap back leaves the old accepted copy in `incoming`: it is never deleted (decision 993).
            if case .updateInterrupted = error {} else { store.discardFolder(incoming) }
            throw error
        }
        // `incoming` now holds the old copy.
        store.discardFolder(incoming)
        var outcome = cleanUp(id: id, manifest: plan.manifest, record: record, also: Set(leftover))
        outcome.settingsDropped =
            plan.changes.settingsDropped
            + outcome.settingsDropped.filter { !plan.changes.settingsDropped.contains($0) }
        return outcome
    }

    /// What an accepted update leaves to do, idempotent so an unchanged update finishes what an interrupted one left
    /// (decision 994): a plain value whose key is no longer a plain setting goes from `settings.json`; a secret whose key
    /// is no longer a secret setting (those `record` lists, and `also`) goes from the secret store, the record then
    /// naming only what is left; and the manifest's terms are applied to the stored data.
    private func cleanUp(
        id: String, manifest: PluginManifest, record: PluginTrustRecord, also: Set<String>
    ) -> PluginUpdateOutcome {
        var problems: [String] = []
        var record = record
        let plainKeys = Set(manifest.settings.filter { !$0.secret }.map(\.key))
        let newSecrets = manifest.settings.filter(\.secret).map(\.key)
        var settingsDropped: [String] = []
        do {
            let saved = try store.readSettings().values[id] ?? [:]
            let stray = saved.keys.filter { !plainKeys.contains($0) }.sorted()
            if !stray.isEmpty {
                try store.updateSettings { file in
                    guard var values = file.values[id] else { return }
                    for key in stray { values[key] = nil }
                    file.values[id] = values.isEmpty ? nil : values
                }
                settingsDropped = stray
            }
        } catch {
            problems.append("The saved values of dropped settings could not be deleted: \(error.description)")
        }
        let leftover = Set(record.secretKeys).union(also).subtracting(newSecrets).sorted()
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
                    + "`atelier plugins update \(id)` tries again, and removing the plugin deletes it.")
        }
        let keys = newSecrets + secretsLeft
        if keys != record.secretKeys {
            record.secretKeys = keys
            do { try store.updateTrust { $0.plugins[id]?.secretKeys = keys } } catch {
                problems.append(error.description)
            }
        }
        let stored = StoredTerms.applyManifest(manifest.terms, to: id, suggestions: suggestions, now: installer.now())
        problems += stored.problems
        // A program's pass belongs to the copy that began it: an update starts the next run on a new pass (1151).
        let folder = suggestions.sourceFolder(id)
        if ProgramPassState.exists(in: folder), ProgramPassState.read(in: folder, treeSHA256: record.treeSHA256) == nil
        {
            ProgramPassState.clear(in: folder)
        }
        return PluginUpdateOutcome(
            installed: InstalledPlugin(manifest: manifest, folder: store.folder(id), record: record, intact: true),
            settingsDropped: settingsDropped, secretsDeleted: secretsDeleted, stored: stored, problems: problems)
    }

    /// Since when the updated plugin reads its site's sent pages (decision 1003): kept when it read the same site before,
    /// `now` when it becomes a reader or claims another site, `nil` when it reads none.
    static func pageReaderSince(plan: PluginUpdatePlan, current: PluginTrustRecord, now: Date) -> Date? {
        guard let claim = SentPageRouter.claim(of: plan.manifest) else { return nil }
        if let old = plan.oldManifest, SentPageRouter.claim(of: old) == claim, let since = current.pageReaderSince {
            return since
        }
        return now
    }

    /// Removes the staged copy of a plan the owner did not accept.
    public func discard(_ plan: PluginUpdatePlan) {
        store.discard(plan.staged)
    }

    // MARK: What changed

    /// What changed. The old side is what the owner accepted: hosts, terms, tier and program from the trust record
    /// (the installed manifest's terms only while the copy is intact and the record predates `acceptedTerms`), and the
    /// record's secret keys counted among the old settings, so every secret the update deletes is announced (decision
    /// 994).
    static func changes(
        from old: PluginManifest?, intact: Bool, record: PluginTrustRecord, to new: PluginManifest, hash: String
    ) -> PluginUpdateChanges {
        let oldHosts = Set(record.acceptedHosts)
        let newHosts = Set(new.network.hosts)
        var oldSettings = Dictionary(
            (old?.settings ?? []).map { ($0.key, $0) }, uniquingKeysWith: { first, _ in first })
        for key in record.secretKeys {
            oldSettings[key, default: PluginSetting(key: key, label: key, secret: true)].secret = true
        }
        let newKeys = Set(new.settings.map(\.key))
        let trusted = intact ? old : nil
        let newProgram = new.program.map { AcceptedProgram(executable: $0.executable, interpreter: $0.interpreter) }
        let oldTerms = record.acceptedTerms ?? trusted?.terms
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
            oldTerms: oldTerms.map { SuggestionSourceTerms($0.catalogTerms, termsVersion: $0.termsVersion) },
            oldTermsVersion: record.acceptedTermsVersion,
            newTerms: SuggestionSourceTerms(new.terms.catalogTerms, termsVersion: new.terms.termsVersion),
            oldTier: trusted?.tier ?? (record.program == nil ? 1 : 2), newTier: new.tier,
            oldProgram: record.program, newProgram: new.program,
            programChanged: trusted.map { $0.program != new.program } ?? (record.program != newProgram),
            oldHash: record.treeSHA256, newHash: hash)
    }

    static func reasons(_ changes: PluginUpdateChanges, intact: Bool) -> [PluginUpdateReason] {
        var reasons: [PluginUpdateReason] = []
        if !changes.hostsAdded.isEmpty || !changes.hostsRemoved.isEmpty { reasons.append(.hosts) }
        if changes.oldTermsVersion != changes.newTerms.termsVersion { reasons.append(.termsVersion) }
        // A version change alone is not a terms change.
        if var old = changes.oldTerms {
            old.termsVersion = changes.newTerms.termsVersion
            if old != changes.newTerms { reasons.append(.terms) }
        } else {
            reasons.append(.terms)
        }
        if changes.oldTier != changes.newTier { reasons.append(.tier) }
        if changes.programChanged { reasons.append(.program) }
        if changes.oldHash != changes.newHash { reasons.append(.files) }
        if !intact { reasons.append(.changedCopy) }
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
