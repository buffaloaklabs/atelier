import AtelierCore
import Foundation
import Synchronization

/// A plugin copied into a staging folder, validated as far as its shape and not yet installed.
public struct StagedPlugin: Sendable {
    public var folder: URL
    public var manifest: PluginManifest
    /// The tree hash of `folder`.
    public var treeHash: String
    /// SHA-256 of `plugin.json`'s bytes.
    public var manifestHash: String
}

/// An installed plugin: its manifest, its read-only copy and what the owner accepted.
public struct InstalledPlugin: Sendable {
    public var manifest: PluginManifest
    public var folder: URL
    public var record: PluginTrustRecord
    /// Whether the copy's tree hash still equals the accepted one.
    public var intact: Bool
}

/// The plugins on this Mac, `ATELIER_DATA_DIR/plugins/` (decision 915): each plugin's host-owned read-only copy in
/// `<id>/`, `trust.json` beside them with what the owner accepted, and `settings.json` with the non-secret values of
/// their settings. A plugin runs only from its copy, and only while the copy's tree hash equals the accepted one. Every
/// write to `trust.json` or `settings.json` holds an exclusive `flock` on `.lock` and goes through a temporary file.
public struct PluginStore: Sendable {
    /// The most files a plugin may hold.
    public static let maximumFiles = 500
    /// The most bytes a plugin may hold.
    public static let maximumBytes = 20 * 1024 * 1024

    public let root: URL

    public init(dataDirectory: URL) {
        root = dataDirectory.appending(path: "plugins", directoryHint: .isDirectory)
    }

    public var trustFile: URL { root.appending(path: "trust.json") }
    public var settingsFile: URL { root.appending(path: "settings.json") }
    private var lockFile: URL { root.appending(path: ".lock") }

    public func folder(_ id: String) -> URL { root.appending(path: id, directoryHint: .isDirectory) }

    // MARK: Staging and committing

    /// Copies `source` into a fresh staging folder inside `root`: a link or special file, a name that is not ordinary,
    /// more than 500 files or 20 MiB, or a missing or unreadable `plugin.json` refuses it, and a `.git` folder is
    /// skipped. Returns the staging folder, the manifest it holds and the tree hash. A failure leaves nothing behind.
    public func stage(_ source: URL) throws(PluginInstallError) -> StagedPlugin {
        let fileManager = FileManager.default
        let sourceRoot = source.standardizedFileURL
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: sourceRoot.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            throw .notADirectory(sourceRoot.path)
        }
        let staging = root.appending(path: ".staging-\(UUID().uuidString)", directoryHint: .isDirectory)
        do {
            try fileManager.createDirectory(at: staging, withIntermediateDirectories: true)
            try copy(from: sourceRoot, to: staging)
            let manifestURL = staging.appending(path: "plugin.json")
            guard fileManager.fileExists(atPath: manifestURL.path) else { throw PluginInstallError.missingManifest }
            let data: Data
            do { data = try Data(contentsOf: manifestURL) } catch {
                throw PluginInstallError.unreadable(path: "plugin.json", reason: error.localizedDescription)
            }
            let manifest: PluginManifest
            do { manifest = try PluginManifest.read(data) } catch { throw PluginInstallError.invalidManifest(error) }
            let tree: String
            do { tree = try TreeHash.of(staging) } catch let error as PluginInstallError { throw error } catch {
                throw PluginInstallError.unreadable(path: staging.lastPathComponent, reason: error.localizedDescription)
            }
            return StagedPlugin(
                folder: staging, manifest: manifest, treeHash: tree, manifestHash: SHA256Digest.hex(of: data))
        } catch let error as PluginInstallError {
            try? fileManager.removeItem(at: staging)
            throw error
        } catch {
            try? fileManager.removeItem(at: staging)
            throw .unwritable(path: staging.path, reason: error.localizedDescription)
        }
    }

    /// Moves a staged plugin to `folder(id)` and makes it read-only: files 0444 and folders 0555. Refuses an invalid id
    /// and one already installed.
    public func commit(_ staged: StagedPlugin, id: String) throws(PluginInstallError) {
        guard CatalogHeader.isValidSource(id), id != MadeUpFeedReader.source else { throw .invalidID(id) }
        let destination = folder(id)
        guard !FileManager.default.fileExists(atPath: destination.path) else { throw .idTaken(id) }
        try place(staged, at: destination)
    }

    /// Moves a staged update to a hidden folder beside the installed copy and makes it read-only, as `commit` does, for
    /// `replace` to swap in (decision 990). The folder is named `.incoming-<id>-<uuid>`, so the sweep can tell whose
    /// update it belongs to (decision 993). Returns the folder.
    public func commitIncoming(_ staged: StagedPlugin) throws(PluginInstallError) -> URL {
        let destination = root.appending(
            path: "\(Self.incomingPrefix)\(staged.manifest.id)-\(UUID().uuidString)", directoryHint: .isDirectory)
        try place(staged, at: destination)
        return destination
    }

    static let incomingPrefix = ".incoming-"

    private func place(_ staged: StagedPlugin, at destination: URL) throws(PluginInstallError) {
        do {
            try FileManager.default.moveItem(at: staged.folder, to: destination)
            try setPermissions(in: destination, readOnly: true)
            if let program = staged.manifest.program, program.interpreter == nil {
                // A compiled program is run itself: the one file the host makes executable (decision 964).
                try FileManager.default.setAttributes(
                    [.posixPermissions: 0o555], ofItemAtPath: destination.appending(path: program.executable).path)
            }
        } catch {
            try? setPermissions(in: destination, readOnly: false)
            try? FileManager.default.removeItem(at: destination)
            throw .unwritable(path: destination.path, reason: error.localizedDescription)
        }
    }

    /// Swaps the installed copy of `id` with `incoming` in one step and records the owner's acceptance, both under the
    /// lock on `trust.json` (decisions 990 and 993). A compare-and-swap: the record in the file must still be `expected`
    /// apart from its tightenings, or nothing changes (`changedDuringUpdate`); the record written is `build` of the record
    /// in the file, so a tightening the owner made while asked is carried forward. A run sees the old copy with its record
    /// or the new with its, or between the two a hash mismatch it refuses. When the record cannot be written the copies
    /// are swapped back; when that fails too, `updateInterrupted` names where the old copy is, and it must not be deleted.
    /// Afterwards `incoming` holds the old copy, for `discardFolder` to delete. Returns the record written.
    @discardableResult
    public func replace(
        _ id: String, with incoming: URL, expecting expected: PluginTrustRecord,
        build: (PluginTrustRecord) -> PluginTrustRecord
    ) throws(PluginInstallError) -> PluginTrustRecord {
        guard CatalogHeader.isValidSource(id), id != MadeUpFeedReader.source else { throw .invalidID(id) }
        let installed = folder(id)
        return try locked { () throws(PluginInstallError) -> PluginTrustRecord in
            var file = try readTrust()
            guard let current = file.plugins[id], FileManager.default.fileExists(atPath: installed.path) else {
                throw .notInstalled(id)
            }
            var compared = current
            compared.tightenings = expected.tightenings
            guard compared == expected else { throw .changedDuringUpdate(id) }
            let record = build(current)
            try Self.swap(incoming, installed)
            file.plugins[id] = record
            do throws(PluginInstallError) {
                if Self.faults?.failTrustWrite == true {
                    throw .unwritable(path: trustFile.lastPathComponent, reason: "a test's fault")
                }
                try write(file, to: trustFile)
            } catch {
                do throws(PluginInstallError) {
                    if Self.faults?.failSwapBack == true {
                        throw .unwritable(path: installed.path, reason: "a test's fault")
                    }
                    try Self.swap(incoming, installed)
                } catch let swapBack {
                    throw .updateInterrupted(id, oldCopy: incoming.path, reason: swapBack.description)
                }
                throw error
            }
            return record
        }
    }

    /// Faults the tests inject into `replace`: the trust write failing, and the swap back failing after it.
    struct Faults: Sendable {
        var failTrustWrite = false
        var failSwapBack = false
    }

    @TaskLocal static var faults: Faults?

    /// Exchanges two folders' names atomically.
    private static func swap(_ first: URL, _ second: URL) throws(PluginInstallError) {
        #if canImport(Darwin)
            guard renamex_np(first.path, second.path, UInt32(RENAME_SWAP)) == 0 else {
                throw .unwritable(path: second.path, reason: String(cString: strerror(errno)))
            }
        #else
            // No atomic exchange here: three renames, the gap a run refuses as a changed copy.
            let aside = first.deletingLastPathComponent().appending(path: ".swap-\(UUID().uuidString)")
            do {
                try FileManager.default.moveItem(at: second, to: aside)
                try FileManager.default.moveItem(at: first, to: second)
                try FileManager.default.moveItem(at: aside, to: first)
            } catch {
                throw .unwritable(path: second.path, reason: error.localizedDescription)
            }
        #endif
    }

    /// Deletes a read-only folder the store made (an old copy after `replace`, or an incoming one never swapped in).
    public func discardFolder(_ url: URL) {
        try? setPermissions(in: url, readOnly: false)
        try? FileManager.default.removeItem(at: url)
    }

    /// Removes staging folders left by an install that was never accepted or discarded (a quit or a crash), and the
    /// hidden copies an update left (decision 990), once they are older than `age` seconds, and returns how many went
    /// (decision 958).
    @discardableResult
    public func sweepStaging(olderThan age: TimeInterval, now: Date = Date()) -> Int {
        var removed = 0
        for name in (try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []
        where name.hasPrefix(".staging-") || name.hasPrefix(Self.incomingPrefix) {
            let url = root.appending(path: name, directoryHint: .isDirectory)
            let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            guard let modified, now.timeIntervalSince(modified) > age else { continue }
            // An incoming copy belongs to the update of its plugin: while that update holds the plugin's lock it is
            // still in use, and is left (decision 993).
            var held: PluginLock?
            if name.hasPrefix(Self.incomingPrefix) {
                let rest = name.dropFirst(Self.incomingPrefix.count)
                // `.incoming-<uuid>`, the form before decision 993, names no plugin and no update can hold it.
                if rest.count > 37 {
                    guard let lock = try? lockPlugin(String(rest.dropLast(37))) else { continue }
                    held = lock
                } else if rest.count != 36 {
                    continue
                }
            }
            defer { held?.release() }
            try? setPermissions(in: url, readOnly: false)
            if (try? FileManager.default.removeItem(at: url)) != nil { removed += 1 }
        }
        return removed
    }

    /// Removes a staging folder; none is not an error.
    public func discard(_ staged: StagedPlugin) {
        try? FileManager.default.removeItem(at: staged.folder)
    }

    // MARK: Installed plugins

    /// The id of every folder in the store: what a new plugin may not take, whether or not it has a trust record.
    public func installedIDs() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).filter { name in
            var isDirectory: ObjCBool = false
            return !name.hasPrefix(".")
                && FileManager.default.fileExists(atPath: folder(name).path, isDirectory: &isDirectory)
                && isDirectory.boolValue
        }.sorted()
    }

    /// Every installed plugin that has a manifest and a trust record, by id, each with whether its copy is intact. A
    /// folder that cannot be read is skipped; `verify` says why.
    public func installed() throws(PluginInstallError) -> [InstalledPlugin] {
        let trust = try readTrust()
        let names = ((try? FileManager.default.contentsOfDirectory(atPath: root.path)) ?? []).sorted()
        var found: [InstalledPlugin] = []
        for name in names where !name.hasPrefix(".") {
            var isDirectory: ObjCBool = false
            guard FileManager.default.fileExists(atPath: folder(name).path, isDirectory: &isDirectory),
                isDirectory.boolValue,
                let record = trust.plugins[name], let manifest = try? manifest(in: folder(name))
            else { continue }
            let intact = (try? TreeHash.of(folder(name))) == record.treeSHA256
            found.append(InstalledPlugin(manifest: manifest, folder: folder(name), record: record, intact: intact))
        }
        return found
    }

    /// The name the installed copy of `id` gives itself, to show a person; `nil` when it cannot be read. The copy is not
    /// verified, so nothing but words may come from it.
    func name(of id: String) -> String? {
        guard CatalogHeader.isValidSource(id) else { return nil }
        return try? manifest(in: folder(id)).name
    }

    /// The plugin `id`, after recomputing its tree hash against what the owner accepted. Throws `notInstalled`,
    /// `untrusted` (no record) or `changedSinceTrusted` (any byte, name or file differs, `plugin.json` included).
    public func verify(_ id: String) throws(PluginInstallError) -> InstalledPlugin {
        guard CatalogHeader.isValidSource(id) else { throw .invalidID(id) }
        let directory = folder(id)
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory), isDirectory.boolValue
        else {
            throw .notInstalled(id)
        }
        guard let record = try readTrust().plugins[id] else { throw .untrusted(id) }
        let tree: String
        do { tree = try TreeHash.of(directory) } catch { throw .changedSinceTrusted(id) }
        guard tree == record.treeSHA256 else { throw .changedSinceTrusted(id) }
        let manifest = try manifest(in: directory)
        return InstalledPlugin(manifest: manifest, folder: directory, record: record, intact: true)
    }

    /// Deletes the plugin's copy, making it writable first. A plugin not installed is not an error.
    public func remove(_ id: String) throws(PluginInstallError) {
        guard CatalogHeader.isValidSource(id) else { throw .invalidID(id) }
        let directory = folder(id)
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        do {
            try setPermissions(in: directory, readOnly: false)
            try FileManager.default.removeItem(at: directory)
        } catch {
            throw .unwritable(path: directory.path, reason: error.localizedDescription)
        }
    }

    private func manifest(in directory: URL) throws(PluginInstallError) -> PluginManifest {
        let data: Data
        do { data = try Data(contentsOf: directory.appending(path: "plugin.json")) } catch {
            throw .unreadable(path: "plugin.json", reason: error.localizedDescription)
        }
        do { return try PluginManifest.read(data) } catch { throw .invalidManifest(error) }
    }

    // MARK: The trust file and the settings file

    /// `trust.json`, or an empty one when none is written. A newer `schemaVersion` is refused.
    public func readTrust() throws(PluginInstallError) -> PluginTrustFile {
        guard FileManager.default.fileExists(atPath: trustFile.path) else { return PluginTrustFile() }
        return try readVersioned(PluginTrustFile.self, from: trustFile, current: PluginTrustFile.currentSchemaVersion)
    }

    /// Reads `trust.json` under the lock, applies `change` and writes it back whole through a temporary file.
    public func updateTrust(_ change: (inout PluginTrustFile) throws(PluginInstallError) -> Void)
        throws(PluginInstallError)
    {
        try locked { () throws(PluginInstallError) in
            var file = try readTrust()
            try change(&file)
            try write(file, to: trustFile)
        }
    }

    /// `settings.json`, or an empty one when none is written.
    public func readSettings() throws(PluginInstallError) -> PluginSettingValues {
        guard FileManager.default.fileExists(atPath: settingsFile.path) else { return PluginSettingValues() }
        return try readVersioned(
            PluginSettingValues.self, from: settingsFile, current: PluginSettingValues.currentSchemaVersion)
    }

    public func updateSettings(
        _ change: (inout PluginSettingValues) throws(PluginInstallError) -> Void
    ) throws(PluginInstallError) {
        try locked { () throws(PluginInstallError) in
            var file = try readSettings()
            try change(&file)
            try write(file, to: settingsFile)
        }
    }

    private struct SchemaVersion: Decodable { var schemaVersion: Int }

    private func readVersioned<File: Decodable>(
        _ type: File.Type, from url: URL, current: Int
    ) throws(PluginInstallError) -> File {
        do {
            let data = try Data(contentsOf: url)
            let version = try JSONDecoder().decode(SchemaVersion.self, from: data).schemaVersion
            if version > current { throw PluginInstallError.newerTrustVersion(version) }
            return try ContractCoding.decoder.decode(File.self, from: data)
        } catch let error as PluginInstallError {
            throw error
        } catch {
            throw .unreadable(path: url.lastPathComponent, reason: error.localizedDescription)
        }
    }

    private func write<File: Encodable>(_ file: File, to url: URL) throws(PluginInstallError) {
        do {
            try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
            try ContractCoding.encoder.encode(file).write(to: url, options: .atomic)
        } catch {
            throw .unwritable(path: url.lastPathComponent, reason: error.localizedDescription)
        }
    }

    private func locked<Result>(_ body: () throws(PluginInstallError) -> Result) throws(PluginInstallError) -> Result {
        do { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) } catch {
            throw .unwritable(path: root.path, reason: error.localizedDescription)
        }
        let descriptor = open(lockFile.path, O_CREAT | O_RDWR | O_NOFOLLOW, 0o644)
        guard descriptor >= 0 else {
            throw .unwritable(path: lockFile.lastPathComponent, reason: "could not open the lock")
        }
        defer { close(descriptor) }
        while flock(descriptor, LOCK_EX) != 0 {
            if errno != EINTR { throw .unwritable(path: lockFile.lastPathComponent, reason: "could not take the lock") }
        }
        defer { flock(descriptor, LOCK_UN) }
        return try body()
    }

    // MARK: Copying and permissions

    private func copy(from source: URL, to destination: URL) throws {
        let fileManager = FileManager.default
        guard
            let enumerator = fileManager.enumerator(
                at: source,
                includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey])
        else { throw PluginInstallError.notADirectory(source.path) }
        var files = 0
        var bytes = 0
        let rootPath = source.path
        for case let url as URL in enumerator {
            let relative = String(url.standardizedFileURL.path.dropFirst(rootPath.count + 1))
            let name = url.lastPathComponent
            if name == ".git" {
                enumerator.skipDescendants()
                continue
            }
            guard !relative.isEmpty, !relative.split(separator: "/").contains(".."),
                !relative.unicodeScalars.contains(where: { $0.value < 32 || $0.value == 127 })
            else { throw PluginInstallError.escapes(relative) }
            let values = try url.resourceValues(forKeys: [
                .isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey, .fileSizeKey,
            ])
            if values.isSymbolicLink == true { throw PluginInstallError.notAPlainFile(relative) }
            let target = destination.appending(path: relative)
            if values.isDirectory == true {
                try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
            } else if values.isRegularFile == true {
                files += 1
                bytes += values.fileSize ?? 0
                if files > Self.maximumFiles { throw PluginInstallError.tooManyFiles(limit: Self.maximumFiles) }
                if bytes > Self.maximumBytes { throw PluginInstallError.tooLarge(limitBytes: Self.maximumBytes) }
                try fileManager.copyItem(at: url, to: target)
                try fileManager.setAttributes([.posixPermissions: 0o644], ofItemAtPath: target.path)
            } else {
                throw PluginInstallError.notAPlainFile(relative)
            }
        }
    }

    /// Files 0444 and folders 0555, or files 0644 and folders 0755, through the whole tree.
    private func setPermissions(in directory: URL, readOnly: Bool) throws {
        let fileManager = FileManager.default
        guard fileManager.fileExists(atPath: directory.path) else { return }
        var directories = [directory]
        if let enumerator = fileManager.enumerator(at: directory, includingPropertiesForKeys: [.isDirectoryKey]) {
            for case let url as URL in enumerator {
                if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true {
                    directories.append(url)
                } else {
                    try fileManager.setAttributes([.posixPermissions: readOnly ? 0o444 : 0o644], ofItemAtPath: url.path)
                }
            }
        }
        // A folder is made writable before its contents change, and read-only after: deepest last when locking.
        for url in readOnly ? directories.reversed() : directories {
            try fileManager.setAttributes([.posixPermissions: readOnly ? 0o555 : 0o755], ofItemAtPath: url.path)
        }
    }
}

extension PluginStore {
    /// The manifest in plugin `id`'s copy, read without checking the tree hash: for removal, which must find the
    /// plugin's declared secrets even when the copy no longer matches what was accepted.
    public func unverifiedManifest(_ id: String) -> PluginManifest? {
        guard CatalogHeader.isValidSource(id),
            let data = try? Data(contentsOf: folder(id).appending(path: "plugin.json"))
        else { return nil }
        return try? PluginManifest.read(data)
    }
}

extension PluginStore {
    /// The transport the index pass downloads plugin `id`'s photos through (decision 916): `base` under the verified
    /// manifest's policy (declared hosts, pacing, redirect checks and caps), the same as the run that fetched the feed.
    /// `nil` when `id` has no trust record, a catalog file placed by hand, which keeps the plain transport. A plugin
    /// with a record whose copy changed since it was accepted throws, and its photos are not fetched. With `pacers` the
    /// plugin's shared pacer spaces the downloads, over its own clock (decision 1790); without, one of their own does.
    public func photoTransport(
        for id: String, base: any HTTPTransport, pacers: PluginPacers? = nil,
        now: @escaping @Sendable () -> ContinuousClock.Instant = { .now },
        sleep: @escaping @Sendable (Duration) async throws -> Void = { try await Task.sleep(for: $0) }
    ) throws(PluginInstallError) -> PolicedTransport? {
        guard try readTrust().plugins[id] != nil else { return nil }
        let manifest = try verify(id).manifest
        let limits = PluginManifestValidator.effectiveLimits(manifest.network)
        let pacer =
            pacers?.pacer(for: id, requestsPerSecond: limits.requestsPerSecond)
            ?? RequestPacer(requestsPerSecond: limits.requestsPerSecond, now: now, sleep: sleep)
        return PolicedTransport(
            base: base, gate: URLGate(hosts: manifest.network.hosts), pacer: pacer,
            limits: (limits.maxBytes, limits.timeoutSeconds), redactor: SecretRedactor(secrets: []),
            secretHeaderNames: [])
    }
}

/// A plugin's own lock, `plugins/.run-<id>.lock` (decision 993): a run holds it while it fetches and writes, and an
/// update while it swaps and cleans up, so neither starts while the other is under way. Released by `release` or when
/// the object goes.
public final class PluginLock: Sendable {
    private let descriptor: Mutex<Int32?>

    init(descriptor: Int32) { self.descriptor = Mutex(descriptor) }

    public func release() {
        descriptor.withLock { held in
            guard let fd = held else { return }
            flock(fd, LOCK_UN)
            close(fd)
            held = nil
        }
    }

    deinit { release() }
}

extension PluginStore {
    /// Deletes plugin `id`'s lock file, for its removal (decision 1000); none is not an error.
    public func removeLockFile(_ id: String) {
        guard CatalogHeader.isValidSource(id) else { return }
        try? FileManager.default.removeItem(at: root.appending(path: ".run-\(id).lock"))
    }

    /// Takes plugin `id`'s lock without waiting; `busy` when a run or an update of it holds it.
    public func lockPlugin(_ id: String) throws(PluginInstallError) -> PluginLock {
        guard CatalogHeader.isValidSource(id) else { throw .invalidID(id) }
        do { try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) } catch {
            throw .unwritable(path: root.path, reason: error.localizedDescription)
        }
        let path = root.appending(path: ".run-\(id).lock").path
        let fd = open(path, O_CREAT | O_RDWR | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard fd >= 0 else { throw .unwritable(path: ".run-\(id).lock", reason: "could not open the lock") }
        while flock(fd, LOCK_EX | LOCK_NB) != 0 {
            let failure = errno
            if failure == EINTR { continue }
            close(fd)
            if failure == EWOULDBLOCK { throw .busy(id) }
            throw .unwritable(path: ".run-\(id).lock", reason: "could not take the lock")
        }
        return PluginLock(descriptor: fd)
    }
}
