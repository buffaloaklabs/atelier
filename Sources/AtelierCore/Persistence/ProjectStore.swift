import Foundation

/// Reads and writes a project package (spec section 5): a directory `<Name>.atelier/` holding `project.json`,
/// `room.json`, `designs/<variant>.json`, `history.jsonl` (one applied edit per line) and `captures/`.
///
/// - Every file but the history is written to a temporary file in the same directory, flushed to disk, renamed over
///   the target, and the directory is flushed after, so a reader never sees half a file.
/// - A history entry is one `write` of one line to a descriptor opened for appending, so concurrent appends never
///   overwrite each other.
/// - A read-modify-write of the manifest (`save`, `addVariant`, `setActiveVariant`) holds an exclusive `flock` on
///   `<package>/.lock` for the duration of the operation, so concurrent writers in this or another process do not lose
///   each other's variants.
/// - A file whose `schemaVersion` is newer than this code knows is refused, never guessed at.
/// - A manifest may name only files `designs/<name>.json`, where `<name>` is 1 to 80 characters of `[a-z0-9-]`, and a
///   variant file that resolves outside `designs/` (through a symbolic link) is refused.
///
/// Every write, the history's appends included, runs inside the store's `coordinator` (decision 753), so a sync
/// service such as iCloud Drive never takes a half-written file. The `flock`s guard writers on one Mac only; across
/// Macs, a layout save is a compare-and-swap (decision 750), and iCloud Drive can still make conflict copies of a file
/// two Macs wrote at once, which this store never reads (decision 752).
public struct ProjectStore: Sendable {
    /// The package directory, such as `…/Living.atelier`.
    public let url: URL
    /// The system calls behind a history append and read, replaceable so tests can make them fail.
    let posix: POSIXCalls
    /// What every write runs inside; `UncoordinatedFiles` unless the caller gives another (decision 753).
    public let coordinator: any FileCoordinating
    /// Where a room update fails on purpose, for tests; `none` otherwise (decision 1047).
    let faults: RoomUpdateFaults

    static let manifestFile = "project.json"
    static let roomFile = "room.json"
    static let historyFile = "history.jsonl"
    static let lockFile = ".lock"
    static let designsDirectory = "designs"
    static let capturesDirectory = "captures"
    static let firstVariant = "main"
    /// The longest variant file stem.
    static let maximumStemLength = 80

    public init(url: URL, coordinator: any FileCoordinating = UncoordinatedFiles()) {
        self.init(url: url, posix: .system, coordinator: coordinator)
    }

    init(
        url: URL, posix: POSIXCalls, coordinator: any FileCoordinating = UncoordinatedFiles(),
        faults: RoomUpdateFaults = .none
    ) {
        self.url = url
        self.posix = posix
        self.coordinator = coordinator
        self.faults = faults
    }

    /// Creates the package directory at `url` with the room, one empty variant named `main` (active), an empty
    /// history and an empty `captures/`. The manifest is written last, under the manifest lock, so a directory without
    /// one is an interrupted create, which this finishes when the directory holds nothing but files this store writes.
    /// Anything else at `url`, including a finished project, is refused with `alreadyExists`; of two concurrent
    /// creates, exactly one succeeds.
    public static func create(
        at url: URL, name: String, room: Room, coordinator: any FileCoordinating = UncoordinatedFiles()
    ) throws(ProjectStoreError) -> ProjectStore {
        var isDirectory: ObjCBool = false
        if FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory) {
            guard isDirectory.boolValue, holdsOnlyStoreFiles(url) else { throw .alreadyExists(path: url.path) }
        } else {
            do {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            } catch {
                throw .unwritable(path: url.path, reason: error.localizedDescription)
            }
        }
        let store = ProjectStore(url: url, coordinator: coordinator)
        try store.withManifestLock { () throws(ProjectStoreError) in
            // Checked again under the lock: another create may have finished meanwhile.
            guard !FileManager.default.fileExists(atPath: store.path(manifestFile)), holdsOnlyStoreFiles(url) else {
                throw .alreadyExists(path: url.path)
            }
            for directory in [designsDirectory, capturesDirectory] {
                try store.realDirectory(directory, creating: true)
            }
            let now = ProjectStore.now()
            let file = "\(designsDirectory)/\(firstVariant).json"
            let layout = Layout(
                id: "\(room.id)-\(firstVariant)", roomID: room.id, name: firstVariant, items: [], zones: [],
                provenance: LayoutProvenance(path: .handAuthored, createdAt: now))
            try store.write(room, to: roomFile)
            try store.write(layout, to: file)
            try store.writeAtomically(Data(), to: historyFile)
            try store.write(
                ProjectManifest(
                    id: UUID().uuidString.lowercased(), name: name, createdAt: now, modifiedAt: now,
                    activeVariant: firstVariant,
                    variants: [VariantInfo(name: firstVariant, file: file, createdAt: now)]),
                to: manifestFile)
        }
        return store
    }

    /// Whether `url` holds only what an interrupted `create` leaves: `room.json`, `history.jsonl`, `.lock`, and real
    /// directories `designs/` (holding at most `main.json`) and `captures/` (empty), plus this store's hidden
    /// temporary files.
    static func holdsOnlyStoreFiles(_ url: URL) -> Bool {
        func entries(_ directory: URL) -> [String]? {
            try? FileManager.default.contentsOfDirectory(atPath: directory.path)
        }
        func isTemporary(_ name: String) -> Bool { name.hasPrefix(".") && name.hasSuffix(".tmp") }
        func isRealDirectory(_ name: String) -> Bool {
            let attributes = try? FileManager.default.attributesOfItem(atPath: url.appendingPathComponent(name).path)
            return attributes?[.type] as? FileAttributeType == .typeDirectory
        }
        guard let top = entries(url) else { return false }
        for name in top where !isTemporary(name) {
            switch name {
            case roomFile, historyFile, lockFile: continue
            case designsDirectory:
                guard isRealDirectory(name),
                    entries(url.appendingPathComponent(name))?.allSatisfy({
                        $0 == "\(firstVariant).json" || isTemporary($0)
                    })
                        == true
                else { return false }
            case capturesDirectory:
                guard isRealDirectory(name), entries(url.appendingPathComponent(name))?.isEmpty == true else {
                    return false
                }
            default: return false
            }
        }
        return true
    }

    /// Makes sure `name` inside the package is a real directory, not a symbolic link or a file, creating it when
    /// asked and missing.
    func realDirectory(_ name: String, creating: Bool = false) throws(ProjectStoreError) {
        let target = url.appendingPathComponent(name)
        if let attributes = try? FileManager.default.attributesOfItem(atPath: target.path) {
            guard attributes[.type] as? FileAttributeType == .typeDirectory else {
                throw .unsafePath(path: target.path)
            }
            return
        }
        guard creating else { throw .missingFile(file: name, project: url.path) }
        do {
            try FileManager.default.createDirectory(at: target, withIntermediateDirectories: false)
        } catch {
            throw .unwritable(path: target.path, reason: error.localizedDescription)
        }
    }

    /// The manifest, with every variant's file checked to be a safe path under `designs/`.
    public func manifest() throws(ProjectStoreError) -> ProjectManifest {
        let manifest = try read(
            ProjectManifest.self, from: ProjectStore.manifestFile, supported: ProjectManifest.currentSchemaVersion)
        for variant in manifest.variants where !ProjectStore.isSafeVariantFile(variant.file) {
            throw .unsafeVariantFile(variant: variant.name, file: variant.file)
        }
        return manifest
    }

    /// The room, validated.
    public func room() throws(ProjectStoreError) -> Room {
        let room = try read(Room.self, from: ProjectStore.roomFile, supported: Room.currentSchemaVersion)
        do {
            return try room.validated()
        } catch {
            throw .invalid(file: ProjectStore.roomFile, reason: String(describing: error))
        }
    }

    /// The layout of the variant named `variant`, validated against the room.
    public func layout(variant: String) throws(ProjectStoreError) -> Layout {
        let info = try variantInfo(variant, in: manifest())
        let file = try checkedFile(info)
        let layout = try read(Layout.self, from: file, supported: Layout.currentSchemaVersion)
        let room = try room()
        do {
            return try layout.validated(in: room)
        } catch {
            throw .invalid(file: file, reason: error.description)
        }
    }

    /// Writes `layout` as the variant named `variant`, adding the variant when the project has none of that name.
    /// Refuses a layout for another room, and one that fails validation, so nothing is stored that
    /// `layout(variant:)` would refuse. Checks nothing about what the file held before; a writer that read the layout
    /// first uses `save(layout:variant:expecting:)`.
    public func save(layout: Layout, variant: String) throws(ProjectStoreError) {
        try save(layout: layout, variant: variant, check: nil)
    }

    /// Writes `layout` as the variant named `variant` when the file still holds `expected`, the layout as the writer
    /// read it (validated, as `layout(variant:)` returns it), as a compare-and-swap under the manifest lock (decision
    /// 750). `expected == nil` means the variant must not exist yet. Throws `layoutChanged` when the variant holds
    /// anything else, or is missing when a layout was expected, writing nothing; so a writer never overwrites a layout
    /// another window, process or Mac saved since it read.
    public func save(layout: Layout, variant: String, expecting expected: Layout?) throws(ProjectStoreError) {
        try save(layout: layout, variant: variant, check: .some(expected))
    }

    /// `check` is `nil` for an unchecked save, else the layout expected on disk (itself `nil` for none). For a variant
    /// the manifest lists already, a manifest that cannot be written after the layout keeps its earlier `modifiedAt`,
    /// and the save succeeds (decision 1566); a new variant's is an error, since nothing lists it.
    private func save(layout: Layout, variant: String, check: Layout??) throws(ProjectStoreError) {
        // The room is read inside the lock, so a save racing `replaceRoom` never validates against the room being
        // replaced (decision 352).
        try withManifestLock { () throws(ProjectStoreError) in
            let room = try room()
            guard layout.roomID == room.id else { throw .wrongRoom(layoutRoom: layout.roomID, projectRoom: room.id) }
            var manifest = try manifest()
            if let check {
                let exists = manifest.variants.contains { $0.name == variant }
                switch (check, exists) {
                case (nil, false): break
                case (nil, true), (.some, false): throw .layoutChanged(variant: variant)
                case (.some(let expected), true):
                    // Read as `layout(variant:)` reads it; a file that no longer reads or validates has changed too.
                    let current = try? self.layout(variant: variant)
                    guard current == expected else { throw .layoutChanged(variant: variant) }
                }
            }
            let info: VariantInfo
            let isListed: Bool
            if let existing = manifest.variants.first(where: { $0.name == variant }) {
                info = existing
                isListed = true
            } else {
                isListed = false
                info = VariantInfo(
                    name: variant, file: fileName(for: variant, in: manifest), createdAt: ProjectStore.now())
                manifest.variants.append(info)
            }
            let file = try checkedFile(info)
            let valid: Layout
            do {
                valid = try layout.validated(in: room)
            } catch {
                throw .invalid(file: file, reason: String(describing: error))
            }
            try write(valid, to: file)
            manifest.modifiedAt = ProjectStore.now()
            do throws(ProjectStoreError) {
                try write(manifest, to: ProjectStore.manifestFile)
            } catch {
                // The layout is saved by now, so a date that cannot be written is not reported (decision 1566).
                guard isListed else { throw error }
            }
        }
    }

    /// Sets the room's `roomType` to `roomType` when `room.json` holds `expected`, changing nothing else in the file:
    /// the room is written as read, not as validation normalizes it. Under the manifest lock, with the manifest's
    /// `modifiedAt` brought up to now. Throws `roomTypeChanged` when the file holds another type, so a caller never
    /// writes over someone else's choice. A manifest that then cannot be written keeps its earlier `modifiedAt`, and the
    /// change succeeds (decision 1520).
    public func setRoomType(_ roomType: RoomType, expecting expected: RoomType) throws(ProjectStoreError) {
        try withManifestLock { () throws(ProjectStoreError) in
            var room = try read(Room.self, from: ProjectStore.roomFile, supported: Room.currentSchemaVersion)
            guard room.roomType == expected else {
                throw .roomTypeChanged(expected: expected.rawValue, found: room.roomType.rawValue)
            }
            guard room.roomType != roomType else { return }
            var manifest = try manifest()
            room.roomType = roomType
            try write(room, to: ProjectStore.roomFile)
            // The type is saved by now, so a date that cannot be written is not reported (decision 1520).
            manifest.modifiedAt = ProjectStore.now()
            try? write(manifest, to: ProjectStore.manifestFile)
        }
    }

    /// Replaces `room.json` with `room`, validated, when the file holds `expected` (both compared validated), then
    /// appends `entry` and brings the manifest's `modifiedAt` up to now, all under the manifest lock (decision 352).
    ///
    /// Refuses, writing nothing: `roomChanged` when the file holds another room; `invalid` when `room` does not
    /// validate; `roomIDChanged` when its `id` differs from the file's; `layoutInvalidated` naming the first variant, in
    /// manifest order, whose layout would not validate in it (a variant whose file is already unreadable is skipped,
    /// since this change did not break it; validation never reads the ceiling, so a lower ceiling is not this). When
    /// the append fails, `expected` is written back and the append's error thrown, or `unconfirmedSave` when that
    /// write fails too, as decision 290 does for a room-type line. A manifest that then cannot be written keeps its
    /// earlier `modifiedAt`, and the replacement succeeds (decision 1474).
    ///
    /// `layoutInvalidated` also names a variant with an
    /// item that stands in a closet now and would stand in none in `room`: a closet with an item in it cannot be
    /// removed or changed from under it (decision 1314).
    public func replaceRoom(with room: Room, expecting expected: Room, recording entry: HistoryEntry)
        throws(ProjectStoreError)
    {
        try replaceRoom(with: room, expecting: expected, recording: [entry])
    }

    /// `replaceRoom(with:expecting:recording:)` for a change that takes several lines, written whole or not at all, as an
    /// undo that puts built-ins back into the room and its closets does (decision 1911).
    public func replaceRoom(with room: Room, expecting expected: Room, recording entries: [HistoryEntry])
        throws(ProjectStoreError)
    {
        try withManifestLock { () throws(ProjectStoreError) in
            let current = try self.room()
            let expectedRoom = try? expected.validated()
            guard let expectedRoom, current == expectedRoom else { throw .roomChanged }
            let next: Room
            do {
                next = try room.validated()
            } catch {
                throw .invalid(file: ProjectStore.roomFile, reason: String(describing: error))
            }
            guard next.id == current.id else { throw .roomIDChanged(expected: current.id, found: next.id) }
            var manifest = try manifest()
            for info in manifest.variants {
                guard let file = try? checkedFile(info),
                    let layout = try? read(Layout.self, from: file, supported: Layout.currentSchemaVersion),
                    (try? layout.validated(in: current)) != nil
                else { continue }
                do {
                    _ = try layout.validated(in: next)
                } catch {
                    throw .layoutInvalidated(variant: info.name, reason: String(describing: error))
                }
                // Containment is a rule, not validation, so a closet removed or changed from under an item would pass
                // the check above; refuse it here (decision 1314).
                for item in ClosetRegions.closetItems(of: layout, in: current)
                where ClosetRegions.closetID(of: item, in: next) == nil {
                    let closetID = ClosetRegions.closetID(of: item, in: current) ?? ""
                    throw .layoutInvalidated(
                        variant: info.name,
                        reason: "item '\(item.id)' stands in closet '\(closetID)', and would stand in no closet")
                }
            }
            try write(next, to: ProjectStore.roomFile)
            do throws(ProjectStoreError) {
                try append(entries)
            } catch {
                let failure = error
                do throws(ProjectStoreError) {
                    try write(current, to: ProjectStore.roomFile)
                } catch _ {
                    throw .unconfirmedSave(failure)
                }
                throw failure
            }
            // The room and its line are saved by now, so a date that cannot be written is not reported (decision 1474).
            manifest.modifiedAt = ProjectStore.now()
            try? write(manifest, to: ProjectStore.manifestFile)
        }
    }

    /// Updates the room from a newer plan and adds the variants the update saved, all under one hold of the manifest
    /// lock, all or nothing (decisions 1047, 1051 and 1053).
    ///
    /// Refuses, writing nothing: `roomChanged` when `room.json` no longer holds `update.expected` (both compared
    /// validated; the file is read once, so the before file holds exactly the room compared); `variantsChanged` when the
    /// manifest's variants or active variant are no longer `update.expectedVariants` and `expectedActiveVariant`, or a
    /// copied variant's layout is no longer the one its copy was made from, or a layout has come to face one of
    /// `update.goneFeatures`, or to hold an item the review did not see in a closet of `update.closetItems`, or can no
    /// longer be read while there are any of either; `invalid` when the new room does not validate, or a new variant's
    /// layout does not validate in it; `roomIDChanged` for another `id`; `wrongRoom` for a layout of another room;
    /// `variantExists` for a name the project or another new variant already has. Unlike `replaceRoom`, an existing
    /// variant whose layout no longer validates is allowed: it stays as it is, beside its repaired copy. Then, in
    /// order: the earlier `room.json`'s bytes are kept as `room-before-<import-id>.json` (numbered when taken), the
    /// room written, each new variant's file written, the manifest written with the variants added and
    /// `update.activeVariant` active when given, and the history line appended with the before file and the variants
    /// named.
    ///
    /// A failure at any step is undone in reverse (decision 1051): the earlier manifest and room are written back and
    /// read again to confirm them; only when both are confirmed (or were never written) are the before file and the new
    /// variants' files deleted, and a history line an unconfirmed append may have left is cut away. When a write-back
    /// fails, nothing is deleted: every file stays, the before file still holds the earlier room, and the error is
    /// `unconfirmedUpdate` with the first error and each file's state. A crash between the writes leaves files no
    /// manifest names and no history line; running the update again recovers, and the orphans are harmless (decision
    /// 1051).
    @discardableResult
    public func updateRoom(_ update: RoomUpdateWrite) throws(ProjectStoreError) -> RoomUpdateResult {
        try withManifestLock { () throws(ProjectStoreError) -> RoomUpdateResult in
            let earlier = try contents(of: ProjectStore.roomFile)
            let decoded = try decode(
                Room.self, from: earlier, file: ProjectStore.roomFile, supported: Room.currentSchemaVersion)
            let current: Room
            do {
                current = try decoded.validated()
            } catch {
                throw .invalid(file: ProjectStore.roomFile, reason: String(describing: error))
            }
            guard let expected = try? update.expected.validated(), expected == current else { throw .roomChanged }
            let next: Room
            do {
                next = try update.room.validated()
            } catch {
                throw .invalid(file: ProjectStore.roomFile, reason: String(describing: error))
            }
            guard next.id == current.id else { throw .roomIDChanged(expected: current.id, found: next.id) }
            let original = try manifest()
            if let names = update.expectedVariants, original.variants.map(\.name) != names { throw .variantsChanged }
            if let active = update.expectedActiveVariant, original.activeVariant != active { throw .variantsChanged }
            for (name, source) in update.copiedFrom {
                guard let info = original.variants.first(where: { $0.name == name }),
                    let stored = rawLayout(info),
                    (try? stored.validated(in: current)) == (try? source.validated(in: current))
                else { throw .variantsChanged }
            }
            if !update.goneFeatures.isEmpty || !update.closetItems.isEmpty {
                for info in original.variants {
                    guard let layout = rawLayout(info) else {
                        guard update.unreadVariants.contains(info.name) else { throw .variantsChanged }
                        continue
                    }
                    for case .feature(let id)? in layout.zones.map(\.focalPoint) {
                        guard update.goneFeatures[id]?.contains(info.name) ?? true else { throw .variantsChanged }
                    }
                    for closet in ClosetRegions.split(layout, in: current).closets {
                        guard let seen = update.closetItems[closet.closetID] else { continue }
                        guard Set(closet.items.map(\.id)).isSubset(of: seen[info.name] ?? []) else {
                            throw .variantsChanged
                        }
                    }
                }
            }
            var names = Set(original.variants.map(\.name))
            var valid: [(name: String, layout: Layout)] = []
            for variant in update.variants {
                guard names.insert(variant.name).inserted else { throw .variantExists(name: variant.name) }
                guard variant.layout.roomID == next.id else {
                    throw .wrongRoom(layoutRoom: variant.layout.roomID, projectRoom: next.id)
                }
                do {
                    valid.append((variant.name, try variant.layout.validated(in: next)))
                } catch {
                    throw .invalid(
                        file: "\(ProjectStore.designsDirectory)/\(variant.name)", reason: String(describing: error))
                }
            }
            if let active = update.activeVariant, !names.contains(active) { throw .unknownVariant(name: active) }
            let beforeFile = beforeFileName(importID: update.record.importID)
            let manifestBytes = try contents(of: ProjectStore.manifestFile)

            var created: [String] = []
            var roomWritten = false
            var manifestWritten = false
            var line: HistoryEntry?
            var manifest = original
            var infos: [VariantInfo] = []
            do throws(ProjectStoreError) {
                try faults.check(.beforeFile)
                try writeAtomically(earlier, to: beforeFile)
                created.append(beforeFile)
                try faults.check(.room)
                roomWritten = true
                try write(next, to: ProjectStore.roomFile)
                for (index, variant) in valid.enumerated() {
                    let file = fileName(for: variant.name, in: manifest)
                    var named = variant.layout
                    named.id = "\(next.id)-\(URL(fileURLWithPath: file).deletingPathExtension().lastPathComponent)"
                    named.name = variant.name
                    let info = VariantInfo(name: variant.name, file: file, createdAt: ProjectStore.now())
                    try faults.check(.variant(index))
                    created.append(file)
                    try write(named, to: checkedFile(info))
                    manifest.variants.append(info)
                    infos.append(info)
                }
                if let active = update.activeVariant { manifest.activeVariant = active }
                manifest.modifiedAt = ProjectStore.now()
                try faults.check(.manifest)
                manifestWritten = true
                try write(manifest, to: ProjectStore.manifestFile)
                var record = update.record
                record.beforeFile = beforeFile
                record.addedVariants = valid.map(\.name)
                let entry = HistoryEntry(
                    timestamp: update.timestamp, variant: update.historyVariant, roomUpdate: record, actor: .user)
                line = entry
                try faults.check(.history)
                try append(entry)
            } catch {
                let failure = error
                var states: [String] = []
                var confirmed = true
                if manifestWritten {
                    do throws(ProjectStoreError) {
                        try faults.check(.undoManifest)
                        try writeAtomically(manifestBytes, to: ProjectStore.manifestFile)
                        guard try contents(of: ProjectStore.manifestFile) == manifestBytes else {
                            throw .unwritable(path: path(ProjectStore.manifestFile), reason: "it reads back changed")
                        }
                        states.append("\(ProjectStore.manifestFile): the earlier manifest, written back")
                    } catch {
                        confirmed = false
                        states.append(
                            "\(ProjectStore.manifestFile): may still name the new variants (\(error.description))")
                    }
                }
                if roomWritten {
                    do throws(ProjectStoreError) {
                        try faults.check(.undoRoom)
                        try writeAtomically(earlier, to: ProjectStore.roomFile)
                        guard try contents(of: ProjectStore.roomFile) == earlier else {
                            throw .unwritable(path: path(ProjectStore.roomFile), reason: "it reads back changed")
                        }
                        states.append("\(ProjectStore.roomFile): the earlier room, written back")
                    } catch {
                        confirmed = false
                        states.append(
                            "\(ProjectStore.roomFile): may still hold the updated room (\(error.description))")
                    }
                }
                guard confirmed else {
                    states += created.map { "\($0): kept" }
                    throw .unconfirmedUpdate(failure, files: states)
                }
                // A line an unconfirmed append may have left names a before file about to go: cut it away first.
                if case .appendUnconfirmed = failure, let line, !removeUnconfirmedLine(line) {
                    states.append("\(ProjectStore.historyFile): its last line may still record the update")
                    states += created.map { "\($0): kept" }
                    throw .unconfirmedUpdate(failure, files: states)
                }
                for file in created.reversed() { _ = unlink(path(file)) }
                throw failure
            }
            return RoomUpdateResult(beforeFile: beforeFile, variants: infos)
        }
    }

    /// Takes back the history line `entry` an unconfirmed append may have left (decision 1081): under the history's
    /// `flock`, as `append` holds it, cuts a trailing fragment (as `append` would), then the last complete line when it
    /// is `entry`. Whether the history now holds no line of `entry`: false when it cannot be read, locked or cut, or
    /// when `entry` is there but not last, since cutting it would cut another writer's line too. Uses the file system
    /// rather than `POSIXCalls`, since it runs after those calls failed.
    func removeUnconfirmedLine(_ entry: HistoryEntry) -> Bool {
        let target = path(ProjectStore.historyFile)
        let descriptor = open(target, O_RDWR | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { return errno == ENOENT }
        defer { close(descriptor) }
        guard (try? ProjectStore.lock(descriptor, path: target)) != nil else { return false }
        defer { flock(descriptor, LOCK_UN) }
        guard let data = try? FileHandle(fileDescriptor: descriptor, closeOnDealloc: false).readToEnd() ?? Data()
        else { return false }
        var end = data.count
        while end > 0 && data[end - 1] != UInt8(ascii: "\n") { end -= 1 }
        let lines = data[..<end].split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false).dropLast()
        let decoded = lines.map { try? ContractCoding.decoder.decode(HistoryEntry.self, from: Data($0)) }
        guard let last = decoded.lastIndex(where: { $0 == entry }) else {
            return end == data.count || ftruncate(descriptor, off_t(end)) == 0
        }
        guard last == decoded.count - 1 else { return false }
        let start = end - lines[lines.index(lines.startIndex, offsetBy: last)].count - 1
        return ftruncate(descriptor, off_t(start)) == 0
    }

    /// Every variant's layout as its file holds it, read without validation, so a layout an earlier update left invalid
    /// is read too; a file that does not decode is left out. For the IDs an update must not reuse (decision 1054).
    public func rawLayouts() -> [Layout] {
        rawLayoutsByVariant().map(\.layout)
    }

    /// `rawLayouts()`, each with its variant's name, in manifest order.
    public func rawLayoutsByVariant() -> [(variant: String, layout: Layout)] {
        guard let manifest = try? manifest() else { return [] }
        return rawLayouts(in: manifest)
    }

    /// The closet IDs the ignored findings of this room's layouts name, over every variant that can be read. A new closet
    /// takes none of them, or an ignore of a closet since removed would cover it (decision 1432).
    public func closetIDsNamedByIgnores() throws(ProjectStoreError) -> Set<String> {
        let layouts = rawLayouts(in: try manifest()).map(\.layout)
        return Set(layouts.flatMap { $0.ignoredFindings ?? [] }.compactMap(\.identity.closetID))
    }

    /// `manifest`'s variants whose layouts can be read, each with its name, in order.
    private func rawLayouts(in manifest: ProjectManifest) -> [(variant: String, layout: Layout)] {
        manifest.variants.compactMap { info in rawLayout(info).map { (info.name, $0) } }
    }

    /// The variant's layout read without validation; `nil` when its file does not decode.
    private func rawLayout(_ info: VariantInfo) -> Layout? {
        guard let file = try? checkedFile(info) else { return nil }
        return try? read(Layout.self, from: file, supported: Layout.currentSchemaVersion)
    }

    /// Every earlier room an update kept, `room-before-*.json`, read without validation; for the IDs an update must not
    /// reuse (decision 1054).
    public func beforeRooms() -> [Room] {
        let names = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
        return names.filter { $0.hasPrefix("room-before-") && $0.hasSuffix(".json") }.sorted().compactMap { name in
            try? read(Room.self, from: name, supported: Room.currentSchemaVersion)
        }
    }

    /// `room-before-<import-id>.json`, the import's ID reduced to `[a-z0-9-]`, numbered `-2`, `-3`, … when taken.
    func beforeFileName(importID: String) -> String {
        let stem = Slug.unique(base: "room-before-" + Slug.base(of: importID, fallback: "import"), maximumLength: 100) {
            FileManager.default.fileExists(atPath: path("\($0).json"))
        }
        return "\(stem).json"
    }

    /// Adds a variant named `name`, starting as a copy of the variant named `copying`, or empty when that is `nil`.
    @discardableResult
    public func addVariant(named name: String, copying source: String?) throws(ProjectStoreError) -> VariantInfo {
        var layout: Layout
        if let source {
            layout = try self.layout(variant: source)
        } else {
            layout = Layout(
                id: "", roomID: try room().id, name: name, items: [], zones: [],
                provenance: LayoutProvenance(path: .handAuthored, createdAt: ProjectStore.now()))
        }
        return try withManifestLock { () throws(ProjectStoreError) -> VariantInfo in
            var manifest = try manifest()
            guard !manifest.variants.contains(where: { $0.name == name || $0.title == name }) else {
                throw .variantExists(name: name)
            }
            let file = fileName(for: name, in: manifest)
            layout.id = "\(layout.roomID)-\(URL(fileURLWithPath: file).deletingPathExtension().lastPathComponent)"
            layout.name = name
            let info = VariantInfo(name: name, file: file, createdAt: ProjectStore.now())
            try write(layout, to: checkedFile(info))
            manifest.variants.append(info)
            manifest.modifiedAt = ProjectStore.now()
            try write(manifest, to: ProjectStore.manifestFile)
            return info
        }
    }

    /// Adds a variant named `name` holding `layout`, validated in the room, with its `name` set to `name` and its `id` to
    /// `<roomID>-<file stem>` as `addVariant(named:copying:)` sets them. Under the manifest lock; refuses
    /// `variantExists` when the name is taken, and `wrongRoom` and `invalid` as `save(layout:variant:)` does, writing
    /// nothing then. Never overwrites a variant, so two writers choosing one name cannot lose a layout: one of them is
    /// refused. The room is read inside the lock, so the layout is never validated against a room `replaceRoom` is
    /// replacing (decision 352).
    @discardableResult
    public func addVariant(named name: String, layout: Layout) throws(ProjectStoreError) -> VariantInfo {
        try withManifestLock { () throws(ProjectStoreError) -> VariantInfo in
            let room = try room()
            guard layout.roomID == room.id else { throw .wrongRoom(layoutRoom: layout.roomID, projectRoom: room.id) }
            var manifest = try manifest()
            guard !manifest.variants.contains(where: { $0.name == name || $0.title == name }) else {
                throw .variantExists(name: name)
            }
            let file = fileName(for: name, in: manifest)
            var named = layout
            named.id = "\(layout.roomID)-\(URL(fileURLWithPath: file).deletingPathExtension().lastPathComponent)"
            named.name = name
            let info = VariantInfo(name: name, file: file, createdAt: ProjectStore.now())
            let checked = try checkedFile(info)
            let valid: Layout
            do {
                valid = try named.validated(in: room)
            } catch {
                throw .invalid(file: checked, reason: String(describing: error))
            }
            try write(valid, to: checked)
            manifest.variants.append(info)
            manifest.modifiedAt = ProjectStore.now()
            try write(manifest, to: ProjectStore.manifestFile)
            return info
        }
    }

    /// Makes the variant named `name` the active one; writes nothing when it is already.
    public func setActiveVariant(_ name: String) throws(ProjectStoreError) {
        try withManifestLock { () throws(ProjectStoreError) in
            var manifest = try manifest()
            _ = try variantInfo(name, in: manifest)
            guard manifest.activeVariant != name else { return }
            manifest.activeVariant = name
            manifest.modifiedAt = ProjectStore.now()
            try write(manifest, to: ProjectStore.manifestFile)
        }
    }

    /// What a person calls the variant `name`; the name itself when the manifest cannot be read.
    public func displayName(ofVariant name: String) -> String {
        (try? manifest())?.displayName(of: name) ?? name
    }

    /// Calls the variant named `name` `title` from now on (decision 1865): only the manifest changes, so its file, its
    /// history and whatever is kept under `name` stay its own. Its own name takes the title away. Refuses
    /// `variantExists` when another variant is called or named that, whatever the case. Writes nothing when it is
    /// called that already.
    public func renameVariant(_ name: String, to title: String) throws(ProjectStoreError) {
        try withManifestLock { () throws(ProjectStoreError) in
            var manifest = try manifest()
            _ = try variantInfo(name, in: manifest)
            let wanted = title.lowercased()
            for other in manifest.variants where other.name != name {
                if other.name.lowercased() == wanted || other.displayName.lowercased() == wanted {
                    throw .variantExists(name: title)
                }
            }
            let new = title == name ? nil : title
            guard let index = manifest.variants.firstIndex(where: { $0.name == name }),
                manifest.variants[index].title != new
            else { return }
            manifest.variants[index].title = new
            manifest.modifiedAt = ProjectStore.now()
            try write(manifest, to: ProjectStore.manifestFile)
        }
    }

    /// Removes the variant named `name`: under the manifest lock, drops it from the manifest and writes the manifest,
    /// then deletes its file, so a crash between the two leaves a file no manifest lists, never a listed file that is
    /// missing. A file that cannot be deleted once the manifest is written is left the same way, and the removal
    /// succeeds. Refuses an unknown name, the active variant, the only variant, and a variant whose file another
    /// variant also names. History lines naming it stay. With `successor`, another of the variants, the active variant
    /// is removed too and `successor` made active in the same write (decision 1640). A person's deletion goes through
    /// `removeVariant(named:activating:moving:)`, which deletes nothing (decision 2093).
    public func removeVariant(named name: String, activating successor: String? = nil) throws(ProjectStoreError) {
        try withManifestLock { () throws(ProjectStoreError) in
            let original = try manifest()
            var (_, file, manifest) = try manifestWithout(name, of: original, activating: successor)
            // Its file does not come back.
            manifest.removed = original.removed
            try write(manifest, to: ProjectStore.manifestFile)
            // The variant is gone once the manifest is written; a file that cannot be deleted is an orphan no
            // manifest lists, which is harmless, so any failure here is not reported.
            _ = unlink(path(file))
        }
    }

    /// Adds `entry` as the last line of `history.jsonl`: one appending write, under an exclusive `flock` on the
    /// history file, which is never followed through a symbolic link. A fragment left by an interrupted append is cut
    /// away first; when the end of the last complete line cannot be read, nothing is written and this throws. A write
    /// that fails part way, or whose flush to disk fails, is undone by truncating the file back to its size before,
    /// and throws, so a retry never records the entry twice.
    public func append(_ entry: HistoryEntry) throws(ProjectStoreError) {
        try append([entry])
    }

    /// Adds `entries` as the last lines of `history.jsonl`, in order, in one appending write, as `append(_:)` adds one:
    /// a write that fails part way, or whose flush fails, is truncated back to the size before, so the lines of one
    /// step are recorded whole or not at all (decision 625). An empty list writes nothing.
    public func append(_ entries: [HistoryEntry]) throws(ProjectStoreError) {
        guard !entries.isEmpty else { return }
        let target = url.appendingPathComponent(ProjectStore.historyFile)
        try coordinated(target) { () throws(ProjectStoreError) in try appendUncoordinated(entries) }
    }

    /// `append(_:)`'s work, inside the coordinator.
    private func appendUncoordinated(_ entries: [HistoryEntry]) throws(ProjectStoreError) {
        var line = Data()
        do {
            for entry in entries {
                line.append(try ProjectStore.lineEncoder.encode(entry))
                line.append(UInt8(ascii: "\n"))
            }
        } catch {
            throw .unwritable(path: path(ProjectStore.historyFile), reason: String(describing: error))
        }
        let target = path(ProjectStore.historyFile)
        func failure(_ code: Int32) -> ProjectStoreError {
            .unwritable(path: target, reason: String(cString: strerror(code)))
        }
        let descriptor = open(target, O_RDWR | O_APPEND | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else { throw failure(errno) }
        defer { close(descriptor) }
        try ProjectStore.lock(descriptor, path: target)
        defer { flock(descriptor, LOCK_UN) }

        var size = try ProjectStore.size(of: descriptor, path: target)
        if size > 0 {
            let end = try lastCompleteLineEnd(descriptor, size: size, path: target)
            if end < size {
                guard ftruncate(descriptor, end) == 0 else { throw failure(errno) }
                size = end
            }
        }
        var written = 0
        while written < line.count {
            let result = line.withUnsafeBytes { posix.write(descriptor, $0.baseAddress! + written, $0.count - written) }
            let code = errno
            if result < 0 && code == EINTR { continue }
            guard result > 0 else {
                _ = ftruncate(descriptor, size)
                throw failure(result < 0 ? code : EIO)
            }
            if result < line.count - written {
                // A short write: undo it rather than leave half a line for the next append to follow.
                _ = ftruncate(descriptor, size)
                throw .unwritable(path: target, reason: "short write")
            }
            written += result
        }
        guard posix.fsync(descriptor) == 0 else {
            // The line may not be on disk; take it back so a retry does not record the entry twice. When it cannot be
            // taken back, it may be recorded after all, and the error says so.
            let code = errno
            guard posix.ftruncate(descriptor, size) == 0 else {
                let truncation = errno
                throw .appendUnconfirmed(
                    path: target,
                    reason: "\(String(cString: strerror(code))), and the line could not be taken back: "
                        + String(cString: strerror(truncation)))
            }
            throw failure(code)
        }
    }

    /// Every entry of `history.jsonl`, oldest first. A final line without its newline (an interrupted append) is
    /// skipped; `readHistory()` says whether one was.
    public func history() throws(ProjectStoreError) -> [HistoryEntry] {
        try readHistory().entries
    }

    /// The history's entries, and whether a trailing fragment without a newline was dropped. A malformed line
    /// anywhere else is an error, and so is a `history.jsonl` that is not a regular file or cannot be read. The file is
    /// never followed through a symbolic link.
    public func readHistory() throws(ProjectStoreError) -> (entries: [HistoryEntry], droppedFragment: Bool) {
        let (lines, dropped) = try historyLines()
        var entries: [HistoryEntry] = []
        for (index, line) in lines.enumerated() where !line.isEmpty {
            entries.append(try historyEntry(line, number: index + 1))
        }
        return (entries, dropped)
    }

    /// Reads the history from its newest line back, one line at a time, until `visit` returns `false` or the first line
    /// is reached (decision 1525). For showing the history, where one bad line must not hide the rest: a line that does
    /// not decode is handed over as `newer` or `unreadable` in place of throwing. A line is decoded only when its turn
    /// comes, so a visitor that stops early pays for the lines it saw. A trailing fragment without its newline is
    /// skipped. `number` is the line's, from 1 at the top of the file, which stays the same as the file grows. Throws as
    /// `readHistory()` does when the file itself cannot be read.
    public func visitHistoryFromNewest(
        _ visit: (_ number: Int, _ line: HistoryLine) -> Bool
    ) throws(ProjectStoreError) {
        let lines = try historyLines().lines
        for index in lines.indices.reversed() where !lines[index].isEmpty {
            let line: HistoryLine
            do throws(ProjectStoreError) {
                line = .entry(try historyEntry(lines[index], number: index + 1))
            } catch .newerSchemaVersion {
                line = .newer
            } catch {
                line = .unreadable
            }
            guard visit(index + 1, line) else { return }
        }
    }

    /// Line `number` of the history, decoded.
    private func historyEntry(_ line: Data, number: Int) throws(ProjectStoreError) -> HistoryEntry {
        try decode(
            HistoryEntry.self, from: Data(line), file: "\(ProjectStore.historyFile) line \(number)",
            supported: HistoryEntry.currentSchemaVersion)
    }

    /// The history's lines as they are in the file, the empty ones included so an index gives a line's number, and
    /// whether a trailing fragment was left out.
    private func historyLines() throws(ProjectStoreError) -> (lines: [Data], droppedFragment: Bool) {
        let target = path(ProjectStore.historyFile)
        func failure(_ code: Int32) -> ProjectStoreError {
            .unreadable(file: ProjectStore.historyFile, reason: String(cString: strerror(code)))
        }
        let descriptor = open(target, O_RDONLY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else {
            let code = errno
            if code == ENOENT { throw .missingFile(file: ProjectStore.historyFile, project: url.path) }
            throw failure(code)
        }
        defer { close(descriptor) }
        var status = stat()
        guard fstat(descriptor, &status) == 0 else { throw failure(errno) }
        guard (status.st_mode & S_IFMT) == S_IFREG else {
            throw .unreadable(file: ProjectStore.historyFile, reason: "it is not a regular file")
        }
        var data = Data()
        var buffer = [UInt8](repeating: 0, count: 64 * 1024)
        while true {
            let count = buffer.withUnsafeMutableBytes {
                posix.pread(descriptor, $0.baseAddress, $0.count, off_t(data.count))
            }
            let code = errno
            if count < 0 && code == EINTR { continue }
            guard count >= 0 else { throw failure(code) }
            if count == 0 { break }
            data.append(contentsOf: buffer[0..<count])
        }
        var lines = data.split(separator: UInt8(ascii: "\n"), omittingEmptySubsequences: false)
        var dropped = false
        if let last = lines.last {
            if !last.isEmpty { dropped = true }
            lines.removeLast()
        }
        return (lines, dropped)
    }

    /// The offset just past the last newline in the file's first `size` bytes, or 0 when it has none. Reads the last
    /// byte first, and scans backward only when it is not a newline. A read that fails, or returns fewer bytes than
    /// asked, throws: an append must know where the last complete line ends. Reads interrupted by a signal are retried.
    private func lastCompleteLineEnd(_ descriptor: Int32, size: off_t, path: String) throws(ProjectStoreError)
        -> off_t
    {
        let newline = UInt8(ascii: "\n")
        let chunk = off_t(4096)
        var end = size
        while end > 0 {
            let start = max(0, end - (end == size ? 1 : chunk))
            let count = Int(end - start)
            var buffer = [UInt8](repeating: 0, count: count)
            var read: Int
            repeat {
                read = buffer.withUnsafeMutableBytes { posix.pread(descriptor, $0.baseAddress, count, start) }
            } while read < 0 && errno == EINTR
            guard read == count else {
                let reason = read < 0 ? String(cString: strerror(errno)) : "short read (\(read) of \(count) bytes)"
                throw .unwritable(path: path, reason: "could not find the end of the last line: \(reason)")
            }
            if let index = buffer.lastIndex(of: newline) { return start + off_t(index) + 1 }
            end = start
        }
        return 0
    }

    private static func size(of descriptor: Int32, path: String) throws(ProjectStoreError) -> off_t {
        var status = stat()
        guard fstat(descriptor, &status) == 0 else {
            throw .unwritable(path: path, reason: String(cString: strerror(errno)))
        }
        return status.st_size
    }

    /// An exclusive `flock`, retried when a signal interrupts it.
    private static func lock(_ descriptor: Int32, path: String) throws(ProjectStoreError) {
        while flock(descriptor, LOCK_EX) != 0 {
            let code = errno
            guard code == EINTR else { throw .unwritable(path: path, reason: String(cString: strerror(code))) }
        }
    }

    // MARK: File names

    /// A file under `designs/` for a new variant: the name transliterated to Latin letters without diacritics where
    /// Foundation can, lowercased, with every run of other characters turned into one hyphen (`Cozy / v2` →
    /// `cozy-v2.json`), at most 80 characters, and numbered when another variant uses it or a deleted one did.
    func fileName(for name: String, in manifest: ProjectManifest) -> String {
        // A deleted variant's place stays free, for Finder's Put Back (decision 2093).
        let taken = Set((manifest.variants + (manifest.removed ?? [])).map { $0.file.lowercased() })
        let stem = Slug.unique(
            base: Slug.base(of: name, fallback: "variant"), maximumLength: ProjectStore.maximumStemLength
        ) { stem in
            let candidate = "\(ProjectStore.designsDirectory)/\(stem).json"
            return taken.contains(candidate) || FileManager.default.fileExists(atPath: path(candidate))
        }
        return "\(ProjectStore.designsDirectory)/\(stem).json"
    }

    /// Whether `file` is `designs/<stem>.json` with a stem of 1 to 80 characters of `[a-z0-9-]`.
    static func isSafeVariantFile(_ file: String) -> Bool {
        let prefix = "\(designsDirectory)/"
        let suffix = ".json"
        guard file.hasPrefix(prefix), file.hasSuffix(suffix) else { return false }
        let stem = file.dropFirst(prefix.count).dropLast(suffix.count)
        return (1...maximumStemLength).contains(stem.count)
            && stem.allSatisfy { $0.isASCII && ($0.isLowercase || $0.isNumber || $0 == "-") }
    }

    // MARK: Reading and writing

    func variantInfo(_ name: String, in manifest: ProjectManifest) throws(ProjectStoreError) -> VariantInfo {
        guard let info = manifest.variants.first(where: { $0.name == name }) else { throw .unknownVariant(name: name) }
        return info
    }

    /// The variant's file, once it is known to be a safe path that does not resolve outside `designs/`.
    func checkedFile(_ info: VariantInfo) throws(ProjectStoreError) -> String {
        guard ProjectStore.isSafeVariantFile(info.file) else {
            throw .unsafeVariantFile(variant: info.name, file: info.file)
        }
        // `designs` must be a real directory, and the file must resolve into the package's own `designs`.
        let designsAttributes = try? FileManager.default.attributesOfItem(
            atPath: url.appendingPathComponent(ProjectStore.designsDirectory).path)
        guard designsAttributes?[.type] as? FileAttributeType == .typeDirectory else {
            throw .unsafeVariantFile(variant: info.name, file: info.file)
        }
        let designs = url.resolvingSymlinksInPath().appendingPathComponent(ProjectStore.designsDirectory).path
        let resolved = url.appendingPathComponent(info.file).resolvingSymlinksInPath()
        guard resolved.deletingLastPathComponent().path == designs else {
            throw .unsafeVariantFile(variant: info.name, file: info.file)
        }
        return info.file
    }

    private func path(_ file: String) -> String {
        url.appendingPathComponent(file).path
    }

    private func contents(of file: String) throws(ProjectStoreError) -> Data {
        guard let data = FileManager.default.contents(atPath: path(file)) else {
            throw .missingFile(file: file, project: url.path)
        }
        return data
    }

    func read<Value: Decodable>(
        _ type: Value.Type,
        from file: String,
        supported: Int
    ) throws(ProjectStoreError) -> Value {
        try decode(type, from: contents(of: file), file: file, supported: supported)
    }

    /// Decodes a file or line written at most at version `supported`; internal so a test can read as an older build.
    func decode<Value: Decodable>(
        _ type: Value.Type,
        from data: Data,
        file: String,
        supported: Int
    ) throws(ProjectStoreError) -> Value {
        // Check the version before decoding the rest: a newer file may not decode at all.
        if let version = try? JSONDecoder().decode(VersionProbe.self, from: data).schemaVersion, version > supported {
            throw .newerSchemaVersion(file: file, found: version, supported: supported)
        }
        do {
            return try ContractCoding.decoder.decode(type, from: data)
        } catch {
            throw .unreadable(file: file, reason: String(describing: error))
        }
    }

    /// Writes the manifest at the lowest version that holds it (decision 1865).
    func write(_ manifest: ProjectManifest, to file: String) throws(ProjectStoreError) {
        var lowest = manifest
        lowest.schemaVersion = manifest.lowestSchemaVersion
        try writeValue(lowest, to: file)
    }

    private func write<Value: Encodable>(_ value: Value, to file: String) throws(ProjectStoreError) {
        try writeValue(value, to: file)
    }

    private func writeValue<Value: Encodable>(_ value: Value, to file: String) throws(ProjectStoreError) {
        let data: Data
        do {
            data = try ContractCoding.encoder.encode(value)
        } catch {
            throw .unwritable(path: path(file), reason: String(describing: error))
        }
        try writeAtomically(data + Data("\n".utf8), to: file)
    }

    /// Runs `body`, a write of `target`, inside the coordinator: a store error from `body` is thrown as it is, and a
    /// coordinator's refusal as `unwritable` with its description.
    private func coordinated(_ target: URL, _ body: () throws(ProjectStoreError) -> Void) throws(ProjectStoreError) {
        var failure: ProjectStoreError?
        do {
            try coordinator.coordinateWriting(at: target) { _ in
                do throws(ProjectStoreError) {
                    try body()
                } catch {
                    failure = error
                }
            }
        } catch {
            throw .unwritable(path: target.path, reason: error.localizedDescription)
        }
        if let failure { throw failure }
    }

    /// Writes `data` over `file` through `writeUncoordinated`, inside the coordinator.
    private func writeAtomically(_ data: Data, to file: String) throws(ProjectStoreError) {
        let target = url.appendingPathComponent(file)
        try coordinated(target) { () throws(ProjectStoreError) in try writeUncoordinated(data, to: target) }
    }

    /// Writes `data` to a hidden temporary file beside `target`, flushes it, renames it over `target`, and flushes the
    /// directory so the rename survives a crash. A failure reports the `errno` of the call that failed.
    private func writeUncoordinated(_ data: Data, to target: URL) throws(ProjectStoreError) {
        let directory = target.deletingLastPathComponent()
        let temporary = directory.appendingPathComponent(".\(target.lastPathComponent).\(UUID().uuidString).tmp")
        func failure(_ code: Int32) -> ProjectStoreError {
            .unwritable(path: target.path, reason: String(cString: strerror(code)))
        }
        let descriptor = open(temporary.path, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else { throw failure(errno) }
        var problem: ProjectStoreError?
        var written = 0
        while problem == nil && written < data.count {
            let result = data.withUnsafeBytes { posixWrite(descriptor, $0.baseAddress! + written, $0.count - written) }
            if result < 0 && errno == EINTR { continue }
            if result <= 0 {
                problem = result < 0 ? failure(errno) : .unwritable(path: target.path, reason: "short write")
            } else {
                written += result
            }
        }
        if problem == nil, fsync(descriptor) != 0 { problem = failure(errno) }
        close(descriptor)
        if problem == nil, rename(temporary.path, target.path) != 0 { problem = failure(errno) }
        if let problem {
            try? FileManager.default.removeItem(at: temporary)
            throw problem
        }
        let directoryDescriptor = open(directory.path, O_RDONLY | O_CLOEXEC)
        if directoryDescriptor >= 0 {
            fsync(directoryDescriptor)
            close(directoryDescriptor)
        }
    }

    /// Runs `body` holding an exclusive `flock` on `<package>/.lock`.
    func withManifestLock<Result>(
        _ body: () throws(ProjectStoreError) -> Result
    ) throws(ProjectStoreError) -> Result {
        let lockPath = path(ProjectStore.lockFile)
        let descriptor = open(lockPath, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else { throw .unwritable(path: lockPath, reason: String(cString: strerror(errno))) }
        defer { close(descriptor) }
        try ProjectStore.lock(descriptor, path: lockPath)
        defer { flock(descriptor, LOCK_UN) }
        return try body()
    }

    private struct VersionProbe: Decodable {
        var schemaVersion: Int
    }

    /// History lines: one compact JSON object each.
    private static var lineEncoder: JSONEncoder {
        let encoder = ContractCoding.encoder
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        return encoder
    }

    /// Now, to the millisecond the files keep.
    static func now() -> Date {
        Date(timeIntervalSince1970: (Date().timeIntervalSince1970 * 1000).rounded() / 1000)
    }
}

/// A room update and the variants it adds, as `ProjectStore.updateRoom(_:)` writes them (decision 1047).
public struct RoomUpdateWrite: Sendable {
    public struct NewVariant: Sendable {
        public var name: String
        public var layout: Layout

        public init(name: String, layout: Layout) {
            self.name = name
            self.layout = layout
        }
    }

    /// The updated room.
    public var room: Room
    /// The room the update was planned against, which `room.json` must still hold.
    public var expected: Room
    public var variants: [NewVariant]
    /// The variant to make active, when the old active one was repaired into a new one.
    public var activeVariant: String?
    /// What the history line records; the store fills in its `beforeFile` and `addedVariants`.
    public var record: RoomUpdateRecord
    /// The variant the history line names: the active one.
    public var historyVariant: String
    public var timestamp: Date
    /// The variants' names, in manifest order, the update was planned against; `nil` checks nothing (decision 1053).
    public var expectedVariants: [String]?
    /// The active variant the update was planned against; `nil` checks nothing.
    public var expectedActiveVariant: String?
    /// Each copied variant's layout as it was read for the copy, by name; each must still be what its file holds.
    public var copiedFrom: [String: Layout]
    /// Each fixed feature of `expected` that `room` lacks, by its ID, to the variants whose layouts faced it when the
    /// update was planned; no other may face it now (decision 1375).
    public var goneFeatures: [String: [String]] = [:]
    /// Each closet of `expected` that `room` lacks or gives another outline, by its ID, to the items that stood in it when
    /// the update was planned, by variant; no other may stand in it now (decision 1462).
    public var closetItems: [String: [String: [String]]] = [:]
    /// The variants whose layouts could not be read when the update was planned.
    public var unreadVariants: [String] = []

    public init(
        room: Room, expected: Room, variants: [NewVariant], activeVariant: String?, record: RoomUpdateRecord,
        historyVariant: String, timestamp: Date = Date(), expectedVariants: [String]? = nil,
        expectedActiveVariant: String? = nil, copiedFrom: [String: Layout] = [:]
    ) {
        self.expectedVariants = expectedVariants
        self.expectedActiveVariant = expectedActiveVariant
        self.copiedFrom = copiedFrom
        self.room = room
        self.expected = expected
        self.variants = variants
        self.activeVariant = activeVariant
        self.record = record
        self.historyVariant = historyVariant
        self.timestamp = timestamp
    }
}

/// What a room update wrote: the earlier room's file and the variants added.
public struct RoomUpdateResult: Sendable, Equatable {
    public var beforeFile: String
    public var variants: [VariantInfo]
}

/// The steps of `ProjectStore.updateRoom(_:)` a test can make fail, as `POSIXCalls` does for the history (decision
/// 1047): each is checked just before its write, and `undoManifest` and `undoRoom` before the writes that undo them
/// (decision 1051).
struct RoomUpdateFaults: Sendable {
    enum Step: Sendable, Equatable {
        case beforeFile, room
        case variant(Int)
        case manifest, history, undoManifest, undoRoom
    }

    var failure: @Sendable (Step) -> ProjectStoreError?

    static let none = RoomUpdateFaults { _ in nil }

    func check(_ step: Step) throws(ProjectStoreError) {
        if let error = failure(step) { throw error }
    }
}

/// POSIX `write(2)`, which `ProjectStore.write(_:to:)` would otherwise shadow.
private func posixWrite(_ descriptor: Int32, _ bytes: UnsafeRawPointer?, _ count: Int) -> Int {
    write(descriptor, bytes, count)
}

/// One line of `history.jsonl` as `ProjectStore.visitHistoryFromNewest(_:)` hands it over (decision 1525).
public enum HistoryLine: Sendable, Equatable {
    case entry(HistoryEntry)
    /// Written by a newer version of Drawing Room, at a schema version this build does not read.
    case newer
    /// Not a history line this build can decode.
    case unreadable
}

/// The system calls behind a history append and read. `system` is the real thing; tests put in calls that write
/// short, are interrupted or fail, to reach the branches a real disk seldom takes. A replacement sets `errno` when it
/// returns -1, as the real call does.
struct POSIXCalls: Sendable {
    var write: @Sendable (Int32, UnsafeRawPointer?, Int) -> Int
    var pread: @Sendable (Int32, UnsafeMutableRawPointer?, Int, off_t) -> Int
    var fsync: @Sendable (Int32) -> Int32
    var ftruncate: @Sendable (Int32, off_t) -> Int32

    static let system = POSIXCalls(
        write: { posixWrite($0, $1, $2) },
        pread: { descriptor, buffer, count, offset in Foundation.pread(descriptor, buffer, count, offset) },
        fsync: { Foundation.fsync($0) },
        ftruncate: { Foundation.ftruncate($0, $1) })
}

public enum ProjectStoreError: Error, Sendable, Equatable, CustomStringConvertible {
    case alreadyExists(path: String)
    case missingFile(file: String, project: String)
    case unreadable(file: String, reason: String)
    case unwritable(path: String, reason: String)
    /// A history line was written but could not be flushed to disk, nor taken back: the entry may be recorded, so read
    /// the history before appending it again.
    case appendUnconfirmed(path: String, reason: String)
    case newerSchemaVersion(file: String, found: Int, supported: Int)
    case unknownVariant(name: String)
    case variantExists(name: String)
    /// The variant is the active one; make another active before removing it.
    case activeVariant(name: String)
    /// The variant is the project's only one.
    case lastVariant(name: String)
    /// Another variant names the same file, so deleting it would take that variant's layout too.
    case sharedVariantFile(variant: String, file: String, otherVariant: String)
    /// The Trash refused the variant's file, which is still in the project, listed as before (decision 2093).
    case moveFailed(variant: String, reason: String)
    /// The Trash refused the variant's file and the manifest could not be written back: the file is where it was, not
    /// listed.
    case moveFailedUnlisted(variant: String, reason: String)
    /// A manifest names a variant file outside `designs/`, or one that is not a plain `<name>.json`.
    case unsafeVariantFile(variant: String, file: String)
    /// A file decodes but fails contract validation.
    case invalid(file: String, reason: String)
    case wrongRoom(layoutRoom: String, projectRoom: String)
    /// A path inside the package that must be a real directory is a symbolic link or a file.
    case unsafePath(path: String)
    /// `room.json` holds another room type than the one a change expected: someone else changed it.
    case roomTypeChanged(expected: String, found: String)
    /// `room.json` no longer holds the room an answer was made against: someone else changed it (decision 352).
    case roomChanged
    /// A replacement room carries another `id` than the project's room.
    case roomIDChanged(expected: String, found: String)
    /// The variant's file no longer holds the layout a save expected: someone else saved it since (decision 750).
    case layoutChanged(variant: String)
    /// Under a replacement room, the layout of `variant` would no longer validate; nothing was written.
    case layoutInvalidated(variant: String, reason: String)
    /// A room update failed part way and could not be undone in full: the error is the one that stopped it, and `files`
    /// says each file's state; every file was kept, the before file among them. Read the room and its variants again
    /// (decisions 1047 and 1051).
    indirect case unconfirmedUpdate(ProjectStoreError, files: [String])
    /// The room's variants or its active variant changed since an update was planned (decision 1053).
    case variantsChanged
    /// The room was written but its history line was not, and the earlier room could not be put back; the error is the
    /// one that stopped the history. Read the room again.
    indirect case unconfirmedSave(ProjectStoreError)

    public var description: String {
        switch self {
        case .alreadyExists(let path):
            "A project already exists at \(path)."
        case .missingFile(let file, let project):
            "The project at \(project) has no \(file)."
        case .unreadable(let file, let reason):
            "\(file) could not be read: \(reason)"
        case .unwritable(let path, let reason):
            "\(path) could not be written: \(reason)"
        case .appendUnconfirmed(let path, let reason):
            "\(path) could not be flushed: \(reason). The entry may have been recorded; read the history before "
                + "appending it again."
        case .newerSchemaVersion(let file, let found, let supported):
            "\(file) has schema version \(found), newer than version \(supported) that this build reads; update Atelier."
        case .unknownVariant(let name):
            "The project has no variant named '\(name)'."
        case .variantExists(let name):
            "The project already has a variant named '\(name)'."
        case .activeVariant(let name):
            "Variant '\(name)' is the active one; make another variant active before removing it."
        case .lastVariant(let name):
            "Variant '\(name)' is the project's only variant, so it cannot be removed."
        case .sharedVariantFile(let variant, let file, let otherVariant):
            "Variant '\(variant)' names the file '\(file)', which variant '\(otherVariant)' also names, so it cannot be "
                + "removed without removing that variant's layout."
        case .moveFailed(let variant, let reason):
            "“\(variant)” could not be moved to the Trash, so it is still in the room: \(reason)"
        case .moveFailedUnlisted(let variant, let reason):
            "“\(variant)” could not be moved to the Trash (\(reason)) and the room no longer lists it. Its file is still "
                + "in the room's folder: choose Restore a Deleted Layout… from the Layout menu to bring it back."
        case .unsafeVariantFile(let variant, let file):
            "Variant '\(variant)' names the file '\(file)', which is not a designs/<name>.json file inside the project."
        case .invalid(let file, let reason):
            "\(file) is invalid, \(reason)"
        case .unsafePath(let path):
            "\(path) is a symbolic link or not a directory; the project store only writes inside its own package."
        case .wrongRoom(let layoutRoom, let projectRoom):
            "The layout is for room '\(layoutRoom)', but this project's room is '\(projectRoom)'."
        case .roomTypeChanged(let expected, let found):
            "The room's type changed on disk since it was read (\(expected) then, \(found) now); open the room again "
                + "to see the change."
        case .roomChanged:
            "The room changed since; read it again and answer once more."
        case .roomIDChanged(let expected, let found):
            "The replacement room's id is '\(found)', but this project's room is '\(expected)'."
        case .layoutChanged(let variant):
            "The layout of variant '\(variant)' changed on disk since it was read; open it again to see the change."
        case .layoutInvalidated(let variant, let reason):
            "The change would leave the layout of variant '\(variant)' invalid, so nothing was written: \(reason)"
        case .unconfirmedUpdate(let error, let files):
            "The room update failed (\(error.description)) and could not be undone in full; every file was kept: "
                + files.joined(separator: "; ") + ". Read the room and its layouts again."
        case .variantsChanged:
            "The room's layouts changed since the update was reviewed; review it again."
        case .unconfirmedSave(let error):
            "The room was written, but its history could not be recorded (\(error.description)) and the earlier room "
                + "could not be put back; read the room again."
        }
    }
}
