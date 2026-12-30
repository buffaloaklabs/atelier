import Foundation

/// A variant taken out of its project, with all it takes to bring it back (decision 2093).
public struct RemovedVariant: Sendable, Equatable {
    public var info: VariantInfo
    /// Where its file went, when whoever moved it says.
    public var movedTo: URL?
    /// The file's bytes as they were; `nil` when it could not be read or was not there.
    public var contents: Data?

    public init(info: VariantInfo, movedTo: URL? = nil, contents: Data? = nil) {
        self.info = info
        self.movedTo = movedTo
        self.contents = contents
    }
}

/// A layout file in `designs/` that the manifest does not name (decision 2094): one put back from the Trash, or one a
/// crash left between the file and the manifest.
public struct UnlistedLayout: Sendable, Equatable, Identifiable {
    /// The entry it would be listed with, but for a name taken meanwhile.
    public var info: VariantInfo
    public var layout: Layout

    public var id: String { info.file }

    public init(info: VariantInfo, layout: Layout) {
        self.info = info
        self.layout = layout
    }
}

/// The unlisted layout files of a project.
public struct UnlistedLayouts: Sendable, Equatable {
    /// Those that read and validate in the room, by what they are called.
    public var layouts: [UnlistedLayout]
    /// How many others there are.
    public var unusableCount: Int

    public init(layouts: [UnlistedLayout] = [], unusableCount: Int = 0) {
        self.layouts = layouts
        self.unusableCount = unusableCount
    }
}

extension ProjectStore {
    /// Removes the variant named `name` as `removeVariant(named:activating:)` does, but hands its file to `move`, which
    /// takes it to the Trash and returns where, in place of deleting it (decision 2093). Under the manifest lock the
    /// manifest is written first, keeping the variant's entry in `ProjectManifest.removed`, so a crash before the move
    /// leaves an unlisted file `unlistedLayouts()` offers. When `move` fails and the file is still there, the manifest is
    /// written back as it was and `moveFailed` says the layout is still in the room; should that fail too,
    /// `moveFailedUnlisted` says so. A file that was not there is only unlisted.
    public func removeVariant(
        named name: String, activating successor: String? = nil, moving move: (URL) throws -> URL?
    ) throws(ProjectStoreError) -> RemovedVariant {
        try withManifestLock { () throws(ProjectStoreError) -> RemovedVariant in
            let original = try manifest()
            let (info, file, manifest) = try manifestWithout(name, of: original, activating: successor)
            let target = url.appendingPathComponent(file)
            func isThere() -> Bool { (try? FileManager.default.attributesOfItem(atPath: target.path)) != nil }
            var removed = RemovedVariant(info: info, contents: FileManager.default.contents(atPath: target.path))
            try write(manifest, to: ProjectStore.manifestFile)
            guard isThere() else { return removed }
            do {
                removed.movedTo = try move(target)
            } catch {
                // Moved all the same: listing it again would name a file that is gone.
                guard isThere() else { return removed }
                let reason = error.localizedDescription
                do throws(ProjectStoreError) {
                    try write(original, to: ProjectStore.manifestFile)
                } catch {
                    throw .moveFailedUnlisted(variant: info.displayName, reason: reason)
                }
                throw .moveFailed(variant: info.displayName, reason: reason)
            }
            return removed
        }
    }

    /// The layout files in `designs/` that the manifest does not name (decision 2094). Only a plain `<stem>.json` the
    /// store could have written counts, so an iCloud conflict copy, `good 2.json`, is never one (decision 752). Read
    /// under the manifest lock, so a layout being added is not taken for one.
    public func unlistedLayouts() throws(ProjectStoreError) -> UnlistedLayouts {
        try withManifestLock { () throws(ProjectStoreError) -> UnlistedLayouts in
            let manifest = try manifest()
            let files = unlistedFiles(in: manifest)
            guard !files.isEmpty else { return UnlistedLayouts() }
            let room = try room()
            let layouts = files.compactMap { unlistedLayout($0, in: room, manifest: manifest) }
            return UnlistedLayouts(
                layouts: layouts.sorted { ($0.info.displayName, $0.id) < ($1.info.displayName, $1.id) },
                unusableCount: files.count - layouts.count)
        }
    }

    /// Lists the layout file `file` again, at the end of the manifest (decision 2094), and returns its entry. Only the
    /// manifest is written. The file must still be unlisted and still validate in the room. The name it was made with
    /// stays its own, and with it its history, unless another variant has that name now; then it takes the next free
    /// one. What it is called is numbered when another is called that.
    @discardableResult
    public func restoreVariant(file: String) throws(ProjectStoreError) -> VariantInfo {
        try withManifestLock { () throws(ProjectStoreError) -> VariantInfo in
            try listAgain(file, as: nil, in: manifest())
        }
    }

    /// Brings `removed` back at once (decision 2095): its file from where it was moved, when that still holds the same
    /// bytes, else written again from `contents`; then its entry, as `restoreVariant(file:)` lists one. Never writes
    /// over a file: when another is at its place it takes a free one. A failure after the file is back leaves it
    /// unlisted, so `unlistedLayouts()` offers it.
    @discardableResult
    public func restoreVariant(_ removed: RemovedVariant) throws(ProjectStoreError) -> VariantInfo {
        try withManifestLock { () throws(ProjectStoreError) -> VariantInfo in
            let manifest = try manifest()
            var info = removed.info
            let target = url.appendingPathComponent(try checkedFile(info))
            let present = FileManager.default.contents(atPath: target.path)
            let isListed = manifest.variants.contains { $0.file.lowercased() == info.file.lowercased() }
            if present == nil || present != removed.contents || isListed {
                guard let contents = removed.contents else {
                    throw .missingFile(file: info.file, project: url.path)
                }
                // Before the file is put back, so one the room no longer takes stays where it is.
                let layout = try decode(
                    Layout.self, from: contents, file: info.file, supported: Layout.currentSchemaVersion)
                guard isValid(layout, in: try room()) else { throw ProjectStore.unfit(info.file) }
                if isListed || (try? FileManager.default.attributesOfItem(atPath: target.path)) != nil {
                    info.file = fileName(for: info.name, in: manifest)
                }
                try putBack(contents, from: removed.movedTo, to: url.appendingPathComponent(checkedFile(info)))
            }
            return try listAgain(info.file, as: info, in: manifest)
        }
    }

    // MARK: Parts

    /// `manifest` without the variant `name`, its entry kept in `removed`, with that entry and its checked file; refuses
    /// what `removeVariant(named:activating:)` refuses.
    func manifestWithout(
        _ name: String, of original: ProjectManifest, activating successor: String?
    ) throws(ProjectStoreError) -> (info: VariantInfo, file: String, manifest: ProjectManifest) {
        var manifest = original
        let info = try variantInfo(name, in: manifest)
        if manifest.activeVariant == name {
            guard let successor, successor != name else { throw .activeVariant(name: name) }
            _ = try variantInfo(successor, in: manifest)
            manifest.activeVariant = successor
        }
        guard manifest.variants.count > 1 else { throw .lastVariant(name: name) }
        let file = try checkedFile(info)
        if let other = manifest.variants.first(where: { $0.name != name && $0.file == info.file }) {
            throw .sharedVariantFile(variant: name, file: info.file, otherVariant: other.name)
        }
        manifest.variants.removeAll { $0.name == name }
        manifest.removed = (manifest.removed ?? []).filter { $0.file != info.file } + [info]
        manifest.modifiedAt = ProjectStore.now()
        return (info, file, manifest)
    }

    /// The regular files `designs/<stem>.json` that `manifest` does not name, in order.
    private func unlistedFiles(in manifest: ProjectManifest) -> [String] {
        let listed = Set(manifest.variants.map { $0.file.lowercased() })
        let folder = url.appendingPathComponent(ProjectStore.designsDirectory)
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []
        return names.sorted().map { "\(ProjectStore.designsDirectory)/\($0)" }.filter { file in
            guard ProjectStore.isSafeVariantFile(file), !listed.contains(file.lowercased()) else { return false }
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.appendingPathComponent(file).path)
            return attributes?[.type] as? FileAttributeType == .typeRegular
        }
    }

    /// The layout in the unlisted `file`, with the entry the manifest kept for it, else one made from the layout; `nil`
    /// when it cannot be read or does not validate in `room`.
    private func unlistedLayout(_ file: String, in room: Room, manifest: ProjectManifest) -> UnlistedLayout? {
        guard let read = try? read(Layout.self, from: file, supported: Layout.currentSchemaVersion),
            read.roomID == room.id, let layout = try? read.validated(in: room)
        else { return nil }
        if let kept = manifest.removed?.last(where: { $0.file == file }) {
            return UnlistedLayout(info: kept, layout: layout)
        }
        let stem = URL(fileURLWithPath: file).deletingPathExtension().lastPathComponent
        let name = layout.name.trimmingCharacters(in: .whitespacesAndNewlines)
        return UnlistedLayout(
            info: VariantInfo(name: name.isEmpty ? stem : name, file: file, createdAt: layout.provenance.createdAt),
            layout: layout)
    }

    private func isValid(_ layout: Layout, in room: Room) -> Bool {
        layout.roomID == room.id && (try? layout.validated(in: room)) != nil
    }

    private static func unfit(_ file: String) -> ProjectStoreError {
        .invalid(file: file, reason: "it does not fit the room as it is now")
    }

    /// Writes `manifest` with the unlisted `file` at its end, as `info` or as `unlistedLayout` reads it.
    private func listAgain(
        _ file: String, as info: VariantInfo?, in manifest: ProjectManifest
    ) throws(ProjectStoreError) -> VariantInfo {
        guard unlistedFiles(in: manifest).contains(file) else {
            throw .missingFile(file: file, project: url.path)
        }
        guard let unlisted = unlistedLayout(file, in: try room(), manifest: manifest) else {
            throw ProjectStore.unfit(file)
        }
        var entry = info ?? unlisted.info
        entry.file = file
        let shown = entry.displayName
        // Kept while no other variant has it, since its history and stars are kept under it.
        let names = Set(manifest.variants.map { $0.name.lowercased() })
        let called = Set(manifest.variants.map { $0.displayName.lowercased() })
        if names.contains(entry.name.lowercased()) {
            entry.name = ProjectStore.numbered(entry.name, clearOf: names.union(called))
        }
        // Clear of what the others are called and were first named, as a new title is.
        let title = ProjectStore.numbered(shown, clearOf: called.union(names))
        entry.title = title == entry.name ? nil : title
        var manifest = manifest
        manifest.variants.append(entry)
        let remaining = (manifest.removed ?? []).filter { $0.file != file && $0.file != info?.file }
        manifest.removed = remaining.isEmpty ? nil : remaining
        manifest.modifiedAt = ProjectStore.now()
        try write(manifest, to: ProjectStore.manifestFile)
        return entry
    }

    /// `name`, else "name 2", "name 3", …, the first that `taken`, lowercased names, does not hold.
    static func numbered(_ name: String, clearOf taken: Set<String>) -> String {
        var candidate = name
        var number = 1
        while taken.contains(candidate.lowercased()) {
            number += 1
            candidate = "\(name) \(number)"
        }
        return candidate
    }

    /// Puts `contents` at `target`, where nothing is: the file at `source` moved there when it holds them, else a new
    /// file.
    private func putBack(_ contents: Data, from source: URL?, to target: URL) throws(ProjectStoreError) {
        if let source, FileManager.default.contents(atPath: source.path) == contents {
            // `moveItem` refuses a target that exists.
            if (try? FileManager.default.moveItem(at: source, to: target)) != nil { return }
        }
        let temporary = target.deletingLastPathComponent().appendingPathComponent(".\(UUID().uuidString).tmp")
        do {
            try contents.write(to: temporary)
            try FileManager.default.moveItem(at: temporary, to: target)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw .unwritable(path: target.path, reason: error.localizedDescription)
        }
    }
}
