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
    private let store: PluginStore
    private let fetcher: any PluginSourceFetching
    private let now: @Sendable () -> Date

    public init(store: PluginStore, fetcher: any PluginSourceFetching, now: @escaping @Sendable () -> Date) {
        self.store = store
        self.fetcher = fetcher
        self.now = now
    }

    /// Stages `source` (fetching a git one first), validates its manifest and returns what the owner is asked to
    /// accept. Nothing is installed.
    public func prepare(_ source: PluginInstallSource) async throws(PluginInstallError) -> PluginInstallPlan {
        let staged: StagedPlugin
        let origin: PluginOrigin
        switch source {
        case .folder(let folder):
            staged = try store.stage(folder)
            origin = .folder(folder.path)
        case .git(let url):
            let checkout = store.root.appending(path: ".checkout-\(UUID().uuidString)", directoryHint: .isDirectory)
            do {
                try FileManager.default.createDirectory(at: store.root, withIntermediateDirectories: true)
            } catch {
                throw .unwritable(path: store.root.path, reason: error.localizedDescription)
            }
            defer { try? FileManager.default.removeItem(at: checkout) }
            let result = try await fetcher.fetch(.https(url), into: checkout)
            staged = try store.stage(result.folder)
            origin = .git(url: url.absoluteString, commit: result.commit)
        }
        let taken = Set(store.installedIDs())
        return PluginInstallPlan(
            manifest: staged.manifest, findings: PluginManifestValidator.validate(staged.manifest, installedIDs: taken),
            treeHash: staged.treeHash, origin: origin, staged: staged)
    }

    /// Commits the staged plugin and records the owner's acceptance: hosts, terms version, hashes and origin. A plan with
    /// an error finding throws `invalid`, and a failure to record the acceptance removes the copy again.
    public func accept(_ plan: PluginInstallPlan) throws(PluginInstallError) -> InstalledPlugin {
        guard !plan.hasErrors else { throw .invalid(plan.findings) }
        let id = plan.manifest.id
        try store.commit(plan.staged, id: id)
        let record = PluginTrustRecord(
            manifestSHA256: plan.staged.manifestHash, treeSHA256: plan.treeHash,
            acceptedTermsVersion: plan.manifest.terms.termsVersion, acceptedHosts: plan.manifest.network.hosts,
            acceptedAt: now(), origin: plan.origin)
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
