import AtelierCore
import Foundation

/// What the owner is asked to accept: the manifest, the host's findings on it, the folder's tree hash and where it came
/// from. Nothing is installed until `PluginInstaller.accept`.
public struct PluginInstallPlan: Sendable {
    public var manifest: PluginManifest
    public var findings: [ManifestFinding]
    public var treeHash: String
    public var origin: PluginOrigin
    /// The staged copy `accept` commits and `discard` removes.
    public var staged: StagedPlugin

    /// Whether any finding is an error, which blocks acceptance.
    public var hasErrors: Bool { findings.contains { $0.severity == .error } }
}

/// Installs a plugin in two steps, so the owner sees what they accept first (decision 915): `prepare` stages and
/// validates, `accept` commits the host's read-only copy and records the owner's acceptance. A git source is checked out
/// into a folder inside the plugin store, copied through the same staging as a folder, and the checkout removed.
public struct PluginInstaller: Sendable {
    let store: PluginStore
    let fetcher: any PluginSourceFetching
    let now: @Sendable () -> Date
    let programs: (any PluginProgramHosting)?
    /// The ids of the folders under `suggestions/sources/`, which a plugin may not take: its catalog files would land in
    /// or beside another source's.
    private let sourcesRoot: URL

    public init(
        store: PluginStore, fetcher: any PluginSourceFetching, now: @escaping @Sendable () -> Date,
        suggestionStore: SuggestionStore? = nil, programs: (any PluginProgramHosting)? = nil
    ) {
        self.programs = programs
        self.store = store
        self.fetcher = fetcher
        self.now = now
        sourcesRoot = (suggestionStore ?? SuggestionStore(dataDirectory: store.root.deletingLastPathComponent())).root
            .appending(path: "sources", directoryHint: .isDirectory)
    }

    /// Stages `source` (fetching a git one first), validates its manifest and returns what the owner is asked to
    /// accept. Nothing is installed.
    public func prepare(_ source: PluginInstallSource) async throws(PluginInstallError) -> PluginInstallPlan {
        let (staged, origin) = try await stage(source)
        try await probeSandbox(for: staged)
        return PluginInstallPlan(
            manifest: staged.manifest, findings: findings(for: staged, replacing: nil), treeHash: staged.treeHash,
            origin: origin, staged: staged)
    }

    /// Copies `source` into a staging folder, checking a git address out first, and says where it came from. Shared
    /// with `PluginUpdater` (decision 990).
    func stage(_ source: PluginInstallSource) async throws(PluginInstallError) -> (StagedPlugin, PluginOrigin) {
        switch source {
        case .folder(let folder):
            return (try store.stage(folder), .folder(folder.path))
        case .git(let url):
            let checkout = store.root.appending(path: ".checkout-\(UUID().uuidString)", directoryHint: .isDirectory)
            do {
                try FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: true)
            } catch {
                throw .unwritable(path: store.root.path, reason: error.localizedDescription)
            }
            defer { try? FileManager.default.removeItem(at: checkout) }
            let result = try await fetcher.fetch(.https(url), into: checkout)
            return (try store.stage(result.folder), .git(url: url.absoluteString, commit: result.commit))
        }
    }

    /// For a program plugin, refuses (and discards the staged copy) when the sandbox is not available here.
    func probeSandbox(for staged: StagedPlugin) async throws(PluginInstallError) {
        guard staged.manifest.tier == 2 else { return }
        switch await programs?.probeSandbox() ?? .unavailable("no program host is bound") {
        case .available: break
        case .unavailable(let why):
            store.discard(staged)
            throw .sandboxUnavailable(why)
        }
    }

    /// The validator's and the program's findings on a staged manifest. The ids already taken are the installed
    /// plugins and the folders under `suggestions/sources/`, apart from `replacing`, the plugin an update replaces,
    /// whose own id and source folder are its to keep.
    func findings(for staged: StagedPlugin, replacing: String?) -> [ManifestFinding] {
        let folders = ((try? FileManager.default.contentsOfDirectory(atPath: sourcesRoot.path)) ?? []).filter {
            !$0.hasPrefix(".")
        }
        var taken = Set(store.installedIDs()).union(folders)
        if let replacing { taken.remove(replacing) }
        return PluginManifestValidator.validate(staged.manifest, installedIDs: taken)
            + ProgramFiles.findings(for: staged.manifest, in: staged.folder)
    }

    /// Commits the staged plugin and records the owner's acceptance: hosts, terms version, hashes and origin. A plan with
    /// an error finding throws `invalid`, and a failure to record the acceptance removes the copy again.
    public func accept(_ plan: PluginInstallPlan) throws(PluginInstallError) -> InstalledPlugin {
        guard !plan.hasErrors else { throw .invalid(plan.findings) }
        let id = plan.manifest.id
        try store.commit(plan.staged, id: id)
        let treeHash = plan.treeHash
        // The owner has accepted the plugin: only now is a program's quarantine mark cleared from the host's own copy
        // (decision 964); then, for either tier, the copy must still be the one the owner was shown, since the staged
        // folder sat writable while they read (decision 1000).
        do {
            if plan.manifest.tier == 2 {
                guard let programs else { throw PluginInstallError.sandboxUnavailable("no program host is bound") }
                try programs.clearQuarantine(in: store.folder(id))
            }
            guard try TreeHash.of(store.folder(id)) == plan.treeHash else {
                throw PluginInstallError.changedSinceTrusted(id)
            }
        } catch let error as PluginInstallError {
            try? store.remove(id)
            throw error
        } catch {
            try? store.remove(id)
            throw .unreadable(path: id, reason: error.localizedDescription)
        }
        let acceptedAt = now()
        let record = PluginTrustRecord(
            manifestSHA256: plan.staged.manifestHash, treeSHA256: treeHash,
            acceptedTermsVersion: plan.manifest.terms.termsVersion, acceptedHosts: plan.manifest.network.hosts,
            acceptedAt: acceptedAt, origin: plan.origin,
            secretKeys: plan.manifest.settings.filter(\.secret).map(\.key),
            program: plan.manifest.program.map {
                AcceptedProgram(executable: $0.executable, interpreter: $0.interpreter)
            }, acceptedTerms: plan.manifest.terms,
            pageReaderSince: SentPageRouter.claim(of: plan.manifest) == nil ? nil : acceptedAt)
        do {
            try store.updateTrust { $0.plugins[id] = record }
        } catch {
            try? store.remove(id)
            throw error
        }
        return InstalledPlugin(manifest: plan.manifest, folder: store.folder(id), record: record, intact: true)
    }

    /// Removes the staged copy of a plan the owner did not accept.
    public func discard(_ plan: PluginInstallPlan) {
        store.discard(plan.staged)
    }
}
