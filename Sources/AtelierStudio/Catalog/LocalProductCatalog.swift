import AtelierCore
import Foundation

/// The local model catalog: `ATELIER_DATA_DIR/catalog/`, shared across houses (decision 430).
///
/// `<id>/entry.json` (`CatalogEntry`), `<id>/model.usdz`, `<id>/model.full.usdz` when there is one, and
/// `<id>/photos/<n>.<ext>`, with `<id>/photos/generation-input.png` when its model's photo was prepared (decision 1331);
/// `pending/<taskID>.json` holds paid generations not yet downloaded, `pending/inputs/<sha256>.png` the prepared photos
/// they were sent, and `queue/` the pages Send to Drawing Room captured (decision 501). A new entry is written
/// whole into a hidden temporary folder in `catalog/` and renamed into place; a changed `entry.json` is written through
/// a temporary file and a rename. `catalog/` and each entry folder must be real folders, not links, and `entry.json`
/// at most 1 MiB. A model is copied in under `PieceCatalog`'s rules for a dropped model (a regular `.usdz` file
/// beginning with the zip signature, at most 512 MiB). An entry that does not read is skipped and reported by `scan()`;
/// it never hides the others.
public struct LocalProductCatalog: ProductCatalogStoring {
    /// The largest `entry.json` read: 1 MiB.
    public static let maximumEntryBytes: Int64 = 1024 * 1024
    static let entryFile = "entry.json"
    static let pendingFolder = "pending"
    /// The prepared photos kept for pending generations, in `pending/`: never a record (decision 1331).
    static let inputsFolder = "inputs"
    /// Send to Drawing Room's waiting products (`ListingQueue`; decision 501): never an entry.
    static let queueFolder = "queue"
    /// The folders in `catalog/` that are not entries, whose names no entry takes.
    static let reservedNames: Set<String> = [pendingFolder, queueFolder]

    /// The `catalog/` folder.
    public let url: URL
    private let now: @Sendable () -> Date

    public init(url: URL, now: @escaping @Sendable () -> Date = { Date() }) {
        self.url = url
        self.now = now
    }

    /// `catalog/` under the data directory (`DataDirectory`).
    public static func standardURL(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        DataDirectory.url(environment: environment).appending(path: "catalog")
    }

    // MARK: Reading

    /// Every entry that reads, in ID order, and a sentence for each that does not.
    public func scan() -> (entries: [CatalogEntry], problems: [String]) {
        switch FileKind.of(url) {
        case .missing: return ([], [])
        case .directory: break
        default: return ([], ["catalog/ is not a real folder."])
        }
        let names: [String]
        do {
            names = try FileManager.default.contentsOfDirectory(atPath: url.path)
        } catch {
            return ([], ["catalog/ could not be listed: \(error.localizedDescription)"])
        }
        var entries: [CatalogEntry] = []
        var problems: [String] = []
        for name in names.sorted()
        where !name.hasPrefix(".") && !LocalProductCatalog.reservedNames.contains(name) {
            do {
                entries.append(try readEntry(id: name))
            } catch {
                problems.append("catalog/\(name) was skipped: \(error.description)")
            }
        }
        return (entries, problems)
    }

    public func entries() throws(CatalogError) -> [CatalogEntry] {
        if FileKind.of(url) == .other || FileKind.of(url) == .regular {
            throw .unreadable(path: url.path, reason: "catalog/ is not a real folder")
        }
        return scan().entries
    }

    /// The entry for the same product: one sharing a strong identifier and holding no conflicting one; a canonical
    /// URL alone never matches (`ProductIdentifier.sameProduct`; decision 453). A model paid for comes before the page's
    /// own, which it was made in place of (decision 1900).
    public func entry(matching identifiers: [ProductIdentifier]) throws(CatalogError) -> CatalogEntry? {
        guard identifiers.contains(where: \.isStrong) else { return nil }
        return try entries().filter { ProductIdentifier.sameProduct(identifiers, $0.productIdentifiers) }
            .paidFirst.first
    }

    /// An entry from the same page that is not known to be the same product: shown to the owner to use or pass, and
    /// never merged into (decision 453); a model paid for first, as `entry(matching:)` has it.
    public func entry(fromSamePageAs identifiers: [ProductIdentifier]) throws(CatalogError) -> CatalogEntry? {
        try entries().filter {
            ProductIdentifier.samePage(identifiers, $0.productIdentifiers)
                && !ProductIdentifier.sameProduct(identifiers, $0.productIdentifiers)
        }.paidFirst.first
    }

    /// Entry `id`, read and validated.
    public func entry(id: String) throws(CatalogError) -> CatalogEntry {
        guard CatalogEntry.isValidID(id) else { throw .invalid("'\(id)' is not an entry ID") }
        return try readEntry(id: id)
    }

    public func modelURL(for entry: CatalogEntry) -> URL? {
        entry.modelFile.flatMap { checkedFile($0, in: entry.id) }
    }

    public func fullModelURL(for entry: CatalogEntry) -> URL? {
        entry.fullModelFile.flatMap { checkedFile($0, in: entry.id) }
    }

    /// The entry's photo files that are present, in order.
    public func photoURLs(for entry: CatalogEntry) -> [URL] {
        entry.photoFiles.compactMap { checkedFile($0, in: entry.id) }
    }

    private func readEntry(id: String) throws(CatalogError) -> CatalogEntry {
        let folder = url.appending(path: id)
        guard FileKind.of(folder) == .directory else {
            throw .unreadable(path: folder.path, reason: "it is not a real folder")
        }
        let file = folder.appending(path: LocalProductCatalog.entryFile)
        let data = try readSmallFile(file, limit: LocalProductCatalog.maximumEntryBytes)
        if let version = try? JSONDecoder().decode(VersionProbe.self, from: data).schemaVersion,
            version > CatalogEntry.currentSchemaVersion
        {
            throw .newerVersion(path: file.path)
        }
        let entry: CatalogEntry
        do {
            entry = try ContractCoding.decoder.decode(CatalogEntry.self, from: data).validated()
        } catch let error as ValidationError {
            throw .invalid(error.description)
        } catch {
            throw .unreadable(path: file.path, reason: String(describing: error))
        }
        guard entry.id == id else { throw .invalid("entry.json names '\(entry.id)', not its folder '\(id)'") }
        return entry
    }

    private func checkedFile(_ relative: String, in id: String) -> URL? {
        let folder = url.appending(path: id)
        guard FileKind.of(url) == .directory, FileKind.of(folder) == .directory,
            !relative.split(separator: "/").contains(where: { $0 == ".." || $0 == "." })
        else { return nil }
        let file = folder.appending(path: relative)
        guard FileKind.of(file) == .regular,
            file.deletingLastPathComponent().resolvingSymlinksInPath().path.hasPrefix(
                folder.resolvingSymlinksInPath().path)
        else { return nil }
        return file
    }

    // MARK: Changing

    public func add(_ draft: CatalogEntryDraft, workingModel: URL, fullModel: URL?, photos: [URL])
        throws(CatalogError) -> CatalogEntry
    {
        let identifiers = Array(Set(draft.identifiers)).sorted()
        guard let first = identifiers.first else { throw .invalid("a new entry needs a product identifier") }
        let stem = CatalogEntry.makeID(name: draft.name, maker: draft.maker, firstIdentifier: first)
        try prepareFolder()
        let id = try freeID(for: stem)
        let destination = url.appending(path: id)
        for model in [workingModel] + (fullModel.map { [$0] } ?? []) {
            do {
                try PieceCatalog.checkModelSource(model)
            } catch {
                if case .notAModel(let path, let reason) = error { throw .notAModel(path: path, reason: reason) }
                throw .notAModel(path: model.path, reason: error.description)
            }
        }
        let keptInput = draft.generationInput.flatMap { input(sha256: $0.preparedSHA256) }
        let date = now()
        let temporary = url.appending(path: ".adding-\(UUID().uuidString)")
        do {
            try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: false)
        } catch {
            throw .writeFailed(path: temporary.path, reason: error.localizedDescription)
        }
        var finished = false
        defer { if !finished { try? FileManager.default.removeItem(at: temporary) } }
        var photoFiles: [String] = []
        do {
            try FileManager.default.copyItem(
                at: workingModel.resolvingSymlinksInPath(), to: temporary.appending(path: CatalogEntry.modelFileName))
            if let fullModel {
                try FileManager.default.copyItem(
                    at: fullModel.resolvingSymlinksInPath(),
                    to: temporary.appending(path: CatalogEntry.fullModelFileName))
            }
            if !photos.isEmpty || keptInput != nil {
                try FileManager.default.createDirectory(
                    at: temporary.appending(path: CatalogEntry.photosFolder), withIntermediateDirectories: false)
            }
            for (index, photo) in photos.enumerated() {
                let resolved = photo.resolvingSymlinksInPath()
                guard FileKind.of(resolved) == .regular else { continue }
                let ext = LocalProductCatalog.photoExtension(resolved.pathExtension)
                let name = "\(CatalogEntry.photosFolder)/\(index + 1).\(ext)"
                try FileManager.default.copyItem(at: resolved, to: temporary.appending(path: name))
                photoFiles.append(name)
            }
        } catch {
            throw .writeFailed(path: temporary.path, reason: error.localizedDescription)
        }
        // The prepared photo the model was generated from, kept since it was sent; when it is gone, the record is
        // cataloged without its file (decision 1331).
        var generationInput = draft.generationInput
        generationInput?.preparedFile = nil
        if let keptInput,
            (try? FileManager.default.copyItem(
                at: keptInput, to: temporary.appending(path: GenerationInput.preparedFileName))) != nil
        {
            generationInput?.preparedFile = GenerationInput.preparedFileName
        }
        let entry = CatalogEntry(
            id: id, identifiers: identifiers.map(\.key), name: draft.name, maker: draft.maker,
            dimensions: draft.dimensions, prices: draft.price.map { [$0] } ?? [], productURL: draft.productURL,
            photoURLs: draft.photoURLs, photoFiles: photoFiles, provenance: draft.provenance,
            modelFile: CatalogEntry.modelFileName,
            fullModelFile: fullModel == nil ? nil : CatalogEntry.fullModelFileName,
            frontTurnDegrees: draft.frontTurnDegrees, planOutline: draft.planOutline,
            outlineBounds: draft.outlineBounds, selection: draft.selection, modelHand: draft.modelHand,
            generationInput: generationInput, createdAt: date, updatedAt: date)
        try writeEntry(entry, in: temporary)
        guard rename(temporary.path, destination.path) == 0 else {
            throw .writeFailed(path: destination.path, reason: String(cString: strerror(errno)))
        }
        finished = true
        return entry
    }

    /// Records a price, and merges `identifiers` into entry `id` only when they name its product
    /// (`ProductIdentifier.sameProduct`), so a variant's identifiers never join another's entry (decision 453).
    public func record(identifiers: [ProductIdentifier], price: PriceSighting?, in id: String) throws(CatalogError)
        -> CatalogEntry
    {
        var entry = try entry(id: id)
        let identifiers = ProductIdentifier.sameProduct(identifiers, entry.productIdentifiers) ? identifiers : []
        let merged = Set(entry.productIdentifiers).union(identifiers).sorted()
        var changed = merged.map(\.key) != entry.identifiers
        entry.identifiers = merged.map(\.key)
        if let price, entry.prices.last?.price != price.price {
            entry.prices.append(price)
            changed = true
        }
        guard changed else { return entry }
        entry.updatedAt = now()
        try writeEntry(entry, in: url.appending(path: id))
        return entry
    }

    public func setFront(turn: Double, outline: [Vec2]?, bounds: OutlineBounds?, of id: String) throws(CatalogError) {
        var entry = try entry(id: id)
        entry.frontTurnDegrees = Angle.normalized(turn)
        entry.planOutline = outline
        entry.outlineBounds = outline == nil ? nil : bounds
        entry.updatedAt = now()
        try writeEntry(entry, in: url.appending(path: id))
    }

    private func writeEntry(_ entry: CatalogEntry, in folder: URL) throws(CatalogError) {
        let valid: CatalogEntry
        do {
            valid = try entry.validated()
        } catch {
            throw .invalid(error.description)
        }
        let file = folder.appending(path: LocalProductCatalog.entryFile)
        guard FileKind.of(folder) == .directory else {
            throw .writeFailed(path: folder.path, reason: "it is not a real folder")
        }
        do {
            let data = try ContractCoding.encoder.encode(valid) + Data("\n".utf8)
            try data.write(to: file, options: [.atomic])
        } catch {
            throw .writeFailed(path: file.path, reason: error.localizedDescription)
        }
    }

    private func prepareFolder() throws(CatalogError) {
        switch FileKind.of(url) {
        case .directory: return
        case .missing:
            do {
                try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
            } catch {
                throw .writeFailed(path: url.path, reason: error.localizedDescription)
            }
        default:
            throw .writeFailed(path: url.path, reason: "catalog/ is not a real folder")
        }
    }

    /// A photo's extension kept when it is a common image type, else `jpg`.
    static func photoExtension(_ ext: String) -> String {
        let lower = ext.lowercased()
        return ["jpg", "jpeg", "png", "webp", "heic", "gif", "avif"].contains(lower) ? lower : "jpg"
    }

    // MARK: Pending generations

    private var pendingURL: URL { url.appending(path: LocalProductCatalog.pendingFolder) }

    public func addPending(_ pending: PendingGeneration) throws(CatalogError) {
        guard PendingGeneration.isValidTaskID(pending.taskID) else {
            throw .invalid("'\(pending.taskID)' cannot name a pending generation")
        }
        if let issues = pending.input?.issues(at: "/input"), !issues.isEmpty {
            throw .invalid(issues.map(\.description).joined(separator: "; "))
        }
        if let digest = pending.photoSHA256, !GenerationInput.isDigest(digest) {
            throw .invalid("'\(digest)' is not a SHA-256 of 64 lowercase hexadecimal characters")
        }
        try preparePendingFolder()
        let file = pendingURL.appending(path: "\(pending.taskID).json")
        do {
            try (ContractCoding.encoder.encode(pending) + Data("\n".utf8)).write(to: file, options: [.atomic])
        } catch {
            throw .writeFailed(path: file.path, reason: error.localizedDescription)
        }
    }

    public func pending(matching identifiers: [ProductIdentifier], now: Date) throws(CatalogError)
        -> PendingGeneration?
    {
        guard FileKind.of(pendingURL) == .directory else { return nil }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: pendingURL.path)) ?? []
        var found: PendingGeneration?
        for name in names.sorted() where name.hasSuffix(".json") && !name.hasPrefix(".") {
            let file = pendingURL.appending(path: name)
            guard let data = try? readSmallFile(file, limit: LocalProductCatalog.maximumEntryBytes),
                let pending = try? ContractCoding.decoder.decode(PendingGeneration.self, from: data),
                pending.schemaVersion <= PendingGeneration.currentSchemaVersion
            else { continue }
            if pending.expiresAt <= now {
                try? FileManager.default.removeItem(at: file)
                for digest in pending.keptDigests { removeInputIfUnused(sha256: digest) }
                continue
            }
            // A retexture paints a model already cataloged (decision 568), and an edit gives a picture (decision
            // 1791): neither is ever a product's model.
            if !pending.isGeneration { continue }
            // A pending generation is the same product's, or one from the same page without conflicting identifiers:
            // surfacing it costs the owner a look, and missing it could cost a second payment (decision 453).
            let theirs = pending.identifiers.compactMap(ProductIdentifier.init(key:))
            if found == nil,
                ProductIdentifier.sameProduct(identifiers, theirs) || ProductIdentifier.samePage(identifiers, theirs)
            {
                found = pending
            }
        }
        return found
    }

    /// Every pending generation not yet expired by `now`.
    public func pendingGenerations(now: Date) -> [PendingGeneration] {
        guard FileKind.of(pendingURL) == .directory else { return [] }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: pendingURL.path)) ?? []
        return names.sorted().compactMap { name in
            guard name.hasSuffix(".json"),
                let data = try? readSmallFile(pendingURL.appending(path: name), limit: Self.maximumEntryBytes),
                let pending = try? ContractCoding.decoder.decode(PendingGeneration.self, from: data),
                pending.expiresAt > now
            else { return nil }
            return pending
        }
    }

    public func pendingRetextures(of entryID: String, now: Date) throws(CatalogError) -> [PendingGeneration] {
        pendingGenerations(now: now).filter { $0.isRetexture && $0.entryID == entryID }
    }

    public func removePending(taskID: String) throws(CatalogError) {
        guard PendingGeneration.isValidTaskID(taskID) else { return }
        let file = pendingURL.appending(path: "\(taskID).json")
        guard FileKind.of(file) == .regular else { return }
        let digests = readPending(file)?.keptDigests ?? []
        do {
            try FileManager.default.removeItem(at: file)
        } catch {
            throw .writeFailed(path: file.path, reason: error.localizedDescription)
        }
        for digest in digests { removeInputIfUnused(sha256: digest) }
    }

    // MARK: Prepared photos

    private var inputsURL: URL { pendingURL.appending(path: LocalProductCatalog.inputsFolder) }

    /// Written through a hidden temporary file in `inputs/` and a rename, so a reader never sees half an image; the
    /// name is checked to be a digest first, so it cannot leave `inputs/`. The file's bytes are not hashed again here:
    /// the caller computed the digest from the bytes it wrote.
    public func keepInput(_ file: URL, sha256: String) throws(CatalogError) {
        guard GenerationInput.isDigest(sha256) else {
            throw .invalid("'\(sha256)' is not a SHA-256 of 64 lowercase hexadecimal characters")
        }
        let source = file.resolvingSymlinksInPath()
        guard FileKind.of(source) == .regular else {
            throw .unreadable(path: file.path, reason: "it is not a regular file")
        }
        try preparePendingFolder()
        switch FileKind.of(inputsURL) {
        case .directory: break
        case .missing:
            do {
                try FileManager.default.createDirectory(at: inputsURL, withIntermediateDirectories: false)
            } catch {
                throw .writeFailed(path: inputsURL.path, reason: error.localizedDescription)
            }
        default: throw .writeFailed(path: inputsURL.path, reason: "pending/inputs/ is not a real folder")
        }
        let destination = inputsURL.appending(path: "\(sha256).png")
        let temporary = inputsURL.appending(path: ".keeping-\(UUID().uuidString).png")
        do {
            try FileManager.default.copyItem(at: source, to: temporary)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw .writeFailed(path: temporary.path, reason: error.localizedDescription)
        }
        guard rename(temporary.path, destination.path) == 0 else {
            let reason = String(cString: strerror(errno))
            try? FileManager.default.removeItem(at: temporary)
            throw .writeFailed(path: destination.path, reason: reason)
        }
    }

    public func input(sha256: String) -> URL? {
        guard GenerationInput.isDigest(sha256), FileKind.of(url) == .directory,
            FileKind.of(pendingURL) == .directory, FileKind.of(inputsURL) == .directory
        else { return nil }
        let file = inputsURL.appending(path: "\(sha256).png")
        return FileKind.of(file) == .regular ? file : nil
    }

    /// Deletes the kept photo `sha256` when no pending record still names it.
    private func removeInputIfUnused(sha256: String) {
        guard let file = input(sha256: sha256) else { return }
        let names = (try? FileManager.default.contentsOfDirectory(atPath: pendingURL.path)) ?? []
        let named = names.contains { name in
            name.hasSuffix(".json") && !name.hasPrefix(".")
                && readPending(pendingURL.appending(path: name))?.keptDigests.contains(sha256) == true
        }
        if !named { try? FileManager.default.removeItem(at: file) }
    }

    private func readPending(_ file: URL) -> PendingGeneration? {
        guard let data = try? readSmallFile(file, limit: LocalProductCatalog.maximumEntryBytes) else { return nil }
        return try? ContractCoding.decoder.decode(PendingGeneration.self, from: data)
    }

    private func preparePendingFolder() throws(CatalogError) {
        try prepareFolder()
        switch FileKind.of(pendingURL) {
        case .directory: break
        case .missing:
            do {
                try FileManager.default.createDirectory(at: pendingURL, withIntermediateDirectories: false)
            } catch {
                throw .writeFailed(path: pendingURL.path, reason: error.localizedDescription)
            }
        default: throw .writeFailed(path: pendingURL.path, reason: "pending/ is not a real folder")
        }
    }

    /// `stem`, else `stem-2` and up: two variants of one page with no stronger identifier make the same ID, and the
    /// later one is numbered; a reserved folder's name (`pending`, `queue`) is never taken.
    func freeID(for stem: String) throws(CatalogError) -> String {
        var id = stem
        var number = 2
        while LocalProductCatalog.reservedNames.contains(id) || FileKind.of(url.appending(path: id)) != .missing {
            guard number <= 99 else { throw .invalid("an entry named '\(stem)' is already in the catalog") }
            id = "\(stem)-\(number)"
            number += 1
        }
        return id
    }

    // MARK: Files

    private func readSmallFile(_ file: URL, limit: Int64) throws(CatalogError) -> Data {
        guard FileKind.of(file) == .regular else {
            throw .unreadable(path: file.path, reason: "it is not a regular file")
        }
        if let size = try? FileManager.default.attributesOfItem(atPath: file.path)[.size] as? Int64, size > limit {
            throw .unreadable(path: file.path, reason: "it is larger than \(limit / 1024) KiB")
        }
        do {
            return try Data(contentsOf: file)
        } catch {
            throw .unreadable(path: file.path, reason: error.localizedDescription)
        }
    }

    typealias FileKind = PieceCatalog.FileKind

    private struct VersionProbe: Decodable {
        var schemaVersion: Int
    }
}
