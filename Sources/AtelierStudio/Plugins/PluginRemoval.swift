import AtelierCore
import Foundation

/// Removes a plugin and everything it owns (decisions 913 and 915): its products with their photos and judgment lines,
/// its catalog files and source folder, its secrets, its read-only copy, its trust record and its saved setting values.
/// Pieces the owner imported from its suggestions keep their data. There is no way to keep a plugin's data.
///
/// The order is data, secrets, copy, then trust, so a failure part way leaves the copy and the trust record behind and
/// running the removal again finishes the job. An id with nothing left of it is `notInstalled`.
public struct PluginRemoval: Sendable {
    private let store: SuggestionStore
    private let plugins: PluginStore
    private let secrets: any PluginSecretStore

    public init(store: SuggestionStore, plugins: PluginStore, secrets: any PluginSecretStore) {
        self.store = store
        self.plugins = plugins
        self.secrets = secrets
    }

    public func remove(_ id: String) throws(PluginRunError) -> SourcePurgeSummary {
        guard CatalogHeader.isValidSource(id), id != MadeUpFeedReader.source else { throw .notInstalled(id) }
        // The trust file is read first: one that cannot be read refuses the removal before anything is deleted, since the
        // secret keys it records could not be found and a later run could not finish the job.
        let record: PluginTrustRecord?
        do { record = try plugins.readTrust().plugins[id] } catch {
            throw .storeFailed("\(error.description) Nothing was removed.")
        }
        guard leavesATrace(id, record: record) else { throw .notInstalled(id) }
        // Not while a run or an update of it is under way; its lock file is deleted while held (decision 1005).
        let lock: PluginLock
        do { lock = try plugins.lockPlugin(id) } catch {
            if case .busy = error { throw .busy(id) }
            throw .storeFailed(error.description)
        }
        defer { lock.release() }
        let summary: SourcePurgeSummary
        do {
            summary = try store.removeSource(id)
            let folder = store.sourceFolder(id)
            if FileManager.default.fileExists(atPath: folder.path) {
                try FileManager.default.removeItem(at: folder)
            }
        } catch {
            throw .storeFailed("\(error)")
        }
        // The secret keys recorded at install, and any the copy still declares: each removed under the id being removed.
        var keys = Set(record?.secretKeys ?? [])
        if let manifest = plugins.unverifiedManifest(id) {
            keys.formUnion(manifest.settings.filter(\.secret).map(\.key))
        }
        for key in keys.sorted() {
            do { try secrets.remove(plugin: id, key: key) } catch { throw .storeFailed(error.description) }
        }
        do {
            try plugins.remove(id)
            try plugins.updateTrust { $0.plugins[id] = nil }
            try plugins.updateSettings { $0.values[id] = nil }
            plugins.removeLockFile(id)
        } catch {
            throw .storeFailed(error.description)
        }
        return summary
    }

    /// Whether anything of `id` is left: its copy, its trust record, its source folder or an indexed product.
    private func leavesATrace(_ id: String, record: PluginTrustRecord?) -> Bool {
        if FileManager.default.fileExists(atPath: plugins.folder(id).path) { return true }
        if record != nil { return true }
        if (try? plugins.readSettings())?.values[id] != nil { return true }
        if FileManager.default.fileExists(atPath: store.sourceFolder(id).path) { return true }
        return ((try? store.products()) ?? []).contains { $0.sources.contains { $0.source == id } }
    }
}
