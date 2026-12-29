import AtelierCore
import Foundation

/// The house's catalog of pieces: `<house>/pieces/catalog.json` (`PieceList`) and `<house>/pieces/models/<id>.usdz`
/// (decision 307). Read again for every question; written whole through a temporary file and a rename. The studio and
/// `atelier pieces magicplan` both write it, so every read-modify-write holds an `flock` on `pieces/.lock`, as
/// `house.json`'s do (decisions 472 and 579); a plain read takes no lock.
///
/// A model is only ever read from `models/<id>.usdz`, and only when `models/` is a real directory (not a symbolic
/// link) and the file itself, not followed through a link, is a regular file whose resolved folder is `models/`; a
/// hard link cannot be told from the file itself (decision 288). A dropped model is copied in, never referenced: the
/// source, links resolved, must be a regular file ending `.usdz` in any case, at most `maximumModelBytes`, beginning
/// with the zip signature; it is copied to a hidden temporary file in `models/` and renamed into place.
public struct PieceCatalog: Sendable {
    /// The largest model file attached: 512 MiB.
    public static let maximumModelBytes: Int64 = 512 * 1024 * 1024
    /// The largest `catalog.json` read: 4 MiB, thousands of pieces.
    public static let maximumCatalogBytes: Int64 = 4 * 1024 * 1024
    static let catalogFile = "catalog.json"
    static let modelsFolder = "models"
    /// The longest piece ID, as `Piece.idPattern` allows.
    static let maximumIDLength = 80

    /// The `pieces/` folder.
    public let url: URL
    /// What every write of `catalog.json` and of a model runs inside: the house's, so a house shared through iCloud
    /// Drive never uploads half a file (decision 757); `UncoordinatedFiles` for a folder given directly.
    public let coordinator: any FileCoordinating
    /// The house the folder is in, which must still be where it was opened for anything to be written (decision 1936);
    /// `nil` for a folder given directly.
    private let house: House?

    static let folderName = "pieces"

    /// The catalog of `house`: its `pieces/` folder, written through the house's coordinator.
    public init(house: House) {
        self.house = house
        url = house.url.appending(path: PieceCatalog.folderName)
        coordinator = house.coordinator
    }

    /// A `pieces/` folder given directly, as `atelier export usdz --pieces` gives it.
    public init(url: URL, coordinator: any FileCoordinating = UncoordinatedFiles()) {
        house = nil
        self.url = url
        self.coordinator = coordinator
    }

    /// Refuses when the house's folder was moved or renamed since it was opened (decision 1936). Its catalog then reads
    /// as an empty one, so this comes before a piece is looked up to be changed.
    public func checkHouse() throws(PieceCatalogError) {
        guard let house else { return }
        do throws(HouseError) { try house.checkFolder() } catch { throw .house(error) }
    }

    /// Creates `pieces/`, or the folder `name` inside it, where missing: in a house, never the house's own folder.
    private func createFolder(_ name: String? = nil) throws(PieceCatalogError) {
        if let house {
            do throws(HouseError) {
                try house.createFolder([PieceCatalog.folderName] + (name.map { [$0] } ?? []))
            } catch {
                throw .house(error)
            }
            return
        }
        let folder = name.map { url.appending(path: $0) } ?? url
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        } catch {
            throw .unwritable(path: folder.path, reason: error.localizedDescription)
        }
    }

    /// Runs `body`, a write of `target`, inside the coordinator; a refusal is `unwritable` with its reason.
    private func coordinated(_ target: URL, _ body: () throws(PieceCatalogError) -> Void) throws(PieceCatalogError) {
        var failure: PieceCatalogError?
        do {
            try coordinator.coordinateWriting(at: target) { _ in
                do throws(PieceCatalogError) {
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

    var catalogURL: URL { url.appending(path: PieceCatalog.catalogFile) }
    var modelsURL: URL { url.appending(path: PieceCatalog.modelsFolder) }

    // MARK: Reading

    /// Every piece in file order; an empty list when the folder or the file is missing.
    public func pieces() throws(PieceCatalogError) -> [Piece] {
        try list().pieces
    }

    /// The piece `id`; `nil` when the catalog has none.
    public func piece(_ id: String) throws(PieceCatalogError) -> Piece? {
        try pieces().first { $0.id == id }
    }

    /// `catalog.json`, read and validated; an empty list when it is missing.
    func list() throws(PieceCatalogError) -> PieceList {
        let file = PieceCatalog.catalogFile
        switch FileKind.of(url) {
        case .missing: return PieceList(pieces: [])
        case .directory: break
        case .regular, .other: throw .unreadable(reason: "pieces/ is not a real folder")
        }
        switch FileKind.of(catalogURL) {
        case .missing: return PieceList(pieces: [])
        case .regular: break
        case .directory, .other: throw .unreadable(reason: "\(file) is not a regular file")
        }
        if let size = try? FileManager.default.attributesOfItem(atPath: catalogURL.path)[.size] as? Int64,
            size > PieceCatalog.maximumCatalogBytes
        {
            throw .unreadable(reason: "\(file) is larger than 4 MiB")
        }
        let data: Data
        do {
            data = try Data(contentsOf: catalogURL)
        } catch {
            throw .unreadable(reason: error.localizedDescription)
        }
        // Check the version before decoding the rest: a newer file may not decode at all.
        if let version = try? JSONDecoder().decode(VersionProbe.self, from: data).schemaVersion {
            if version > PieceList.currentSchemaVersion {
                throw .newerSchemaVersion(found: version, supported: PieceList.currentSchemaVersion)
            }
            if version < 1 { throw .unreadable(reason: "schemaVersion is \(version); it must be at least 1") }
        }
        let decoded: PieceList
        do {
            decoded = try ContractCoding.decoder.decode(PieceList.self, from: data)
        } catch {
            throw .unreadable(reason: String(describing: error))
        }
        do {
            return try decoded.validated()
        } catch {
            throw .invalid(error.issues)
        }
    }

    // MARK: Changing

    /// Adds a piece, its ID made from `draft.name` by `Slug` (fallback "piece", numbered while taken).
    @discardableResult
    public func add(_ draft: PieceDraft) throws(PieceCatalogError) -> Piece {
        try withLock { () throws(PieceCatalogError) -> Piece in try addLocked(draft) }
    }

    private func addLocked(_ draft: PieceDraft) throws(PieceCatalogError) -> Piece {
        var list = try list()
        let taken = Set(list.pieces.map(\.id))
        let id = Slug.unique(
            base: Slug.base(of: draft.name, fallback: "piece"), maximumLength: PieceCatalog.maximumIDLength
        ) { taken.contains($0) }
        let piece = Piece(
            id: id, name: draft.name, maker: draft.maker, productURL: draft.productURL, kind: draft.kind,
            size: draft.size, modelFile: nil, notes: draft.notes, status: draft.status,
            catalogEntryID: draft.catalogEntryID, price: draft.price, selection: draft.selection,
            finishes: draft.finishes, mirrored: draft.mirrored, retexture: draft.retexture,
            surfaceImage: draft.surfaceImage)
        list.pieces.append(piece)
        try write(list)
        return piece
    }

    /// Replaces the piece with the same ID; the ID, `modelFile` and `style` are kept as stored, and `catalogEntryID`
    /// unless the piece sets one. A change of `kind` is refused
    /// with `kindInUse` when `placements` (from `PiecePlacements`) lists the piece, naming those layouts.
    public func update(_ piece: Piece, placements: [PiecePlacement] = []) throws(PieceCatalogError) {
        try withLock { () throws(PieceCatalogError) in try updateLocked(piece, placements: placements) }
    }

    private func updateLocked(_ piece: Piece, placements: [PiecePlacement]) throws(PieceCatalogError) {
        var list = try list()
        guard let index = list.pieces.firstIndex(where: { $0.id == piece.id }) else {
            throw .unknownPiece(piece.id)
        }
        let stored = list.pieces[index]
        if piece.kind != stored.kind, !placements.isEmpty {
            throw .kindInUse(pieceID: piece.id, layouts: placements.map { "\($0.roomName) · \($0.variant)" })
        }
        var updated = piece
        updated.catalogEntryID = piece.catalogEntryID ?? stored.catalogEntryID
        updated.modelFile = stored.modelFile
        updated.fullModelFile = stored.fullModelFile
        // The style has its own setters, which write under this lock: a save never puts back a stale reading
        // (decision 1076).
        updated.style = stored.style
        // The outline stretches with the piece, as the export stretches its model (decision 421).
        updated.planOutline = stored.planOutline.map {
            PlanOutline.rescaled($0, from: stored.size, to: piece.size)
        }
        list.pieces[index] = updated
        try write(list)
    }

    /// Sets the piece's status, changing nothing else.
    public func setStatus(_ status: Piece.Status, of id: String) throws(PieceCatalogError) {
        try withLock { () throws(PieceCatalogError) in
            var list = try list()
            guard let index = list.pieces.firstIndex(where: { $0.id == id }) else { throw .unknownPiece(id) }
            list.pieces[index].status = status
            try write(list)
        }
    }

    /// Sets a rug or wall art piece's image, or clears it with `nil` (decisions 821 and 1193): a catalog edit, with no
    /// undo. Refused for an unknown piece, and through validation for a piece of another kind (`Piece.imageKinds`),
    /// leaving the catalog as it was.
    public func setSurfaceImage(_ image: SurfaceImage?, of id: String) throws(PieceCatalogError) {
        try withLock { () throws(PieceCatalogError) in
            var list = try list()
            guard let index = list.pieces.firstIndex(where: { $0.id == id }) else { throw .unknownPiece(id) }
            list.pieces[index].surfaceImage = image
            try write(list)
        }
    }

    /// Copies a dropped USDZ in as `models/<id>.usdz` and sets `modelFile`; replaces an earlier model. A full-detail
    /// model kept beside an earlier one, and the outline traced from it, are removed, since they no longer match
    /// (decision 421).
    @discardableResult
    public func attachModel(
        from source: URL, to id: String, clearingFinishes: Bool = false
    ) throws(PieceCatalogError) -> Piece {
        try copyModel(from: source, to: id, full: false, clearingFinishes: clearingFinishes)
    }

    /// Copies a full-detail USDZ in as `models/<id>.full.usdz` beside the piece's working model and sets
    /// `fullModelFile`; refused when the piece has no working model (decision 421).
    @discardableResult
    public func attachFullModel(from source: URL, to id: String) throws(PieceCatalogError) -> Piece {
        try checkHouse()
        guard let piece = try piece(id) else { throw .unknownPiece(id) }
        guard piece.modelFile != nil else {
            throw .notAModel(path: source.path, reason: "the piece has no working model to keep it beside")
        }
        return try copyModel(from: source, to: id, full: true)
    }

    /// Sets the piece's plan outline, or clears it with `nil` (decision 421); an outline that does not fit the piece's
    /// size is refused with its problems, and the catalog is left as it was.
    public func setPlanOutline(_ outline: [Vec2]?, of id: String) throws(PieceCatalogError) {
        try withLock { () throws(PieceCatalogError) in try setPlanOutlineLocked(outline, of: id) }
    }

    private func setPlanOutlineLocked(_ outline: [Vec2]?, of id: String) throws(PieceCatalogError) {
        var list = try list()
        guard let index = list.pieces.firstIndex(where: { $0.id == id }) else { throw .unknownPiece(id) }
        if let outline {
            let problems = Piece.outlineProblems(outline, size: list.pieces[index].size)
            guard problems.isEmpty else {
                throw .invalid(problems.map { ValidationIssue(path: "/pieces/\(index)/planOutline", problem: $0) })
            }
        }
        list.pieces[index].planOutline = outline
        try write(list)
    }

    private func copyModel(
        from source: URL, to id: String, full: Bool, clearingFinishes: Bool = false
    ) throws(PieceCatalogError) -> Piece {
        try checkHouse()
        guard try piece(id) != nil else { throw .unknownPiece(id) }
        try PieceCatalog.checkModelSource(source)
        let resolved = source.resolvingSymlinksInPath()
        try prepareModelsFolder()
        removeAbandonedCopies()
        let name = full ? Piece.fullModelFileName(for: id) : Piece.modelFileName(for: id)
        let target = modelsURL.appending(path: name)
        let temporary = modelsURL.appending(path: ".\(name).\(UUID().uuidString).tmp")
        do {
            try FileManager.default.copyItem(at: resolved, to: temporary)
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw .unwritable(path: target.path, reason: error.localizedDescription)
        }
        do throws(PieceCatalogError) {
            // Read again after the copy, which can take seconds, so a piece saved meanwhile is kept (the review's M2);
            // the read and the write hold the catalog's lock (decision 579).
            return try withLock { () throws(PieceCatalogError) -> Piece in
                try placeModel(temporary, as: name, of: id, full: full, clearingFinishes: clearingFinishes)
            }
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
    }

    /// Moves the copy `temporary` to `models/<name>` and records it, so that a failure, or a crash part way, leaves the
    /// piece with the model it had (decision 1938). A model that replaces another goes in only once the catalog is
    /// written, and the catalog is put back when it cannot; the first model of a piece goes in before the catalog names
    /// it, and comes out again when the catalog cannot be written.
    private func placeModel(
        _ temporary: URL, as name: String, of id: String, full: Bool, clearingFinishes: Bool
    ) throws(PieceCatalogError) -> Piece {
        let earlier = try list()
        guard let index = earlier.pieces.firstIndex(where: { $0.id == id }) else { throw .unknownPiece(id) }
        let target = modelsURL.appending(path: name)
        let named = full ? earlier.pieces[index].fullModelFile : earlier.pieces[index].modelFile
        let replaces = named == name && PieceCatalog.FileKind.of(target) != .missing
        var list = earlier
        var hadFullModel = false
        if full {
            list.pieces[index].fullModelFile = name
        } else {
            list.pieces[index].modelFile = name
            // What came from the model it replaces: its full-detail model and its outline (decision 421).
            hadFullModel = list.pieces[index].fullModelFile != nil
            list.pieces[index].fullModelFile = nil
            list.pieces[index].planOutline = nil
            if clearingFinishes { list.pieces[index].clearFinishes() }
        }
        if replaces {
            try write(list)
            do throws(PieceCatalogError) {
                try moveIntoPlace(temporary, target)
            } catch {
                try? write(earlier)
                throw error
            }
        } else {
            try moveIntoPlace(temporary, target)
            do throws(PieceCatalogError) {
                try write(list)
            } catch {
                removeModelFile(name)
                throw error
            }
        }
        // The file goes once the catalog has stopped naming it (decision 1567).
        if hadFullModel { removeModelFile(Piece.fullModelFileName(for: id)) }
        return list.pieces[index]
    }

    private func moveIntoPlace(_ temporary: URL, _ target: URL) throws(PieceCatalogError) {
        try coordinated(target) { () throws(PieceCatalogError) in
            guard rename(temporary.path, target.path) == 0 else {
                throw .unwritable(path: target.path, reason: String(cString: strerror(errno)))
            }
        }
    }

    /// How long a model's hidden copy may take before it is taken for one a crash left.
    static let abandonedCopyAge: TimeInterval = 10 * 60

    /// Removes the hidden copies in `models/` that a crash left there: `copyModel`'s own names, last changed more than
    /// `abandonedCopyAge` before `now`, so a copy another writer is making is kept (decision 1938). Judged by when the
    /// file itself changed, since a copy keeps the modification date of what it was copied from.
    public func removeAbandonedCopies(now: Date = Date()) {
        guard PieceCatalog.FileKind.of(modelsURL) == .directory,
            let names = try? FileManager.default.contentsOfDirectory(atPath: modelsURL.path)
        else { return }
        for name in names where name.hasPrefix(".") && name.contains(".usdz.") && name.hasSuffix(".tmp") {
            let file = modelsURL.appending(path: name)
            var status = stat()
            guard lstat(file.path, &status) == 0, (status.st_mode & S_IFMT) == S_IFREG,
                now.timeIntervalSince1970 - TimeInterval(status.st_ctimespec.tv_sec) > PieceCatalog.abandonedCopyAge
            else { continue }
            try? FileManager.default.removeItem(at: file)
        }
    }

    /// Removes `models/<name>` when it is a file or a link, never a folder put there.
    private func removeModelFile(_ name: String) {
        let target = modelsURL.appending(path: name)
        if FileKind.of(modelsURL) == .directory, [.regular, .other].contains(FileKind.of(target)) {
            try? coordinated(target) { () throws(PieceCatalogError) in try? FileManager.default.removeItem(at: target) }
        }
    }

    /// Clears `modelFile`, `fullModelFile`, `planOutline`, which was traced from the model, and what the piece said of
    /// the model's finish and mirror (decision 2010), then removes
    /// `models/<id>.usdz` and `models/<id>.full.usdz`. The catalog goes first, as in `remove(_:)`, so a model that
    /// cannot be removed is left as a file no piece names, never a piece whose model is gone (decision 1567).
    public func detachModel(from id: String) throws(PieceCatalogError) {
        try withLock { () throws(PieceCatalogError) in try detachModelLocked(from: id) }
    }

    private func detachModelLocked(from id: String) throws(PieceCatalogError) {
        var list = try list()
        guard let index = list.pieces.firstIndex(where: { $0.id == id }) else { throw .unknownPiece(id) }
        list.pieces[index].modelFile = nil
        list.pieces[index].fullModelFile = nil
        list.pieces[index].planOutline = nil
        list.pieces[index].clearFinishes()
        try write(list)
        removeModelFile(Piece.modelFileName(for: id))
        removeModelFile(Piece.fullModelFileName(for: id))
    }

    /// Removes the piece from the catalog, then its working and full-detail models under `models/` (decision 661). The
    /// entry goes first, under the lock, so a model that cannot be removed is left as a file no piece names, never a
    /// piece whose model is gone. A folder put where a model would be is left alone. The product's entry in the shared
    /// model catalog (`ATELIER_DATA_DIR/catalog/`) is not this catalog's and is kept (decision 662). Returns the piece
    /// removed.
    @discardableResult
    public func remove(_ id: String) throws(PieceCatalogError) -> Piece {
        try withLock { () throws(PieceCatalogError) -> Piece in
            var list = try list()
            guard let index = list.pieces.firstIndex(where: { $0.id == id }) else { throw .unknownPiece(id) }
            let removed = list.pieces.remove(at: index)
            try write(list)
            removeModelFile(Piece.modelFileName(for: id))
            removeModelFile(Piece.fullModelFileName(for: id))
            return removed
        }
    }

    /// The model's file when `models/` is a real directory and `models/<id>.usdz` a regular file inside it.
    public func modelURL(for piece: Piece) -> Result<URL, PieceModelProblem> {
        guard let name = piece.modelFile else { return .failure(.noModel) }
        guard name == Piece.modelFileName(for: piece.id) else { return .failure(.outsideFolder(name)) }
        return checkedModelFile(name)
    }

    /// The full-detail model's file, checked as `modelURL(for:)` checks the working one (decision 421).
    public func fullModelURL(for piece: Piece) -> Result<URL, PieceModelProblem> {
        guard let name = piece.fullModelFile else { return .failure(.noModel) }
        guard name == Piece.fullModelFileName(for: piece.id) else { return .failure(.outsideFolder(name)) }
        return checkedModelFile(name)
    }

    private func checkedModelFile(_ name: String) -> Result<URL, PieceModelProblem> {
        switch FileKind.of(modelsURL) {
        case .missing: return .failure(.missing(name))
        case .directory: break
        default: return .failure(.modelsFolderIsALink)
        }
        let file = modelsURL.appending(path: name)
        switch FileKind.of(file) {
        case .missing: return .failure(.missing(name))
        case .regular: break
        default: return .failure(.notARegularFile(name))
        }
        let folder = modelsURL.resolvingSymlinksInPath().standardizedFileURL.path
        let parent = file.resolvingSymlinksInPath().deletingLastPathComponent().standardizedFileURL.path
        guard parent == folder else { return .failure(.outsideFolder(name)) }
        return .success(file)
    }

    // MARK: Files

    /// The file every read-modify-write of `catalog.json` locks: `pieces/.lock` (decision 579).
    static let lockFile = ".lock"

    /// Runs `body` holding an exclusive `flock` on `pieces/.lock`, creating `pieces/` when it is missing, as `House`
    /// locks `house.json` (decision 472): every method that reads the catalog, changes it and writes it back runs its
    /// read and its write inside, so two writers, in one process or two (the studio and `atelier pieces magicplan`),
    /// never lose each other's change (decision 579). `flock` locks an open file description, so two writers in one
    /// process exclude each other as two processes do. A plain read takes no lock, since the write is an atomic rename.
    func withLock<Result>(_ body: () throws(PieceCatalogError) -> Result) throws(PieceCatalogError) -> Result {
        try checkHouse()
        switch FileKind.of(url) {
        case .directory: break
        case .missing: try createFolder()
        case .regular, .other: throw .unwritable(path: url.path, reason: "pieces/ is not a real folder")
        }
        let lockPath = url.appending(path: PieceCatalog.lockFile).path
        let descriptor = open(lockPath, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else { throw .unwritable(path: lockPath, reason: String(cString: strerror(errno))) }
        defer { close(descriptor) }
        while flock(descriptor, LOCK_EX) != 0 {
            let code = errno
            guard code == EINTR else { throw .unwritable(path: lockPath, reason: String(cString: strerror(code))) }
        }
        defer { flock(descriptor, LOCK_UN) }
        return try body()
    }

    /// Writes `list` whole, validated, through a temporary file and a rename, creating `pieces/` when needed; at the
    /// lowest version that holds it (decision 821).
    func write(_ list: PieceList) throws(PieceCatalogError) {
        if ![.missing, .directory].contains(FileKind.of(url)) {
            throw .unwritable(path: url.path, reason: "pieces/ is not a real folder")
        }
        var list = list
        if (1...PieceList.currentSchemaVersion).contains(list.schemaVersion) {
            list.schemaVersion = PieceList.schemaVersion(for: list.pieces)
        }
        let valid: PieceList
        do {
            valid = try list.validated()
        } catch {
            throw .invalid(error.issues)
        }
        let data: Data
        do {
            data = try ContractCoding.encoder.encode(valid) + Data("\n".utf8)
        } catch {
            throw .unwritable(path: catalogURL.path, reason: error.localizedDescription)
        }
        // A catalog this build could not read again is never written (decision 580).
        guard Int64(data.count) <= PieceCatalog.maximumCatalogBytes else {
            throw .unwritable(
                path: catalogURL.path,
                reason: "it would be \(data.count) bytes, more than the 4 MiB the catalog reads; nothing was changed")
        }
        try createFolder()
        try coordinated(catalogURL) { () throws(PieceCatalogError) in
            do {
                try data.write(to: catalogURL, options: [.atomic])
            } catch {
                throw .unwritable(path: catalogURL.path, reason: error.localizedDescription)
            }
        }
    }

    /// Creates `models/` when missing; refuses one that is a symbolic link or not a directory.
    private func prepareModelsFolder() throws(PieceCatalogError) {
        switch FileKind.of(modelsURL) {
        case .directory: return
        case .missing: try createFolder(PieceCatalog.modelsFolder)
        default:
            throw .unwritable(path: modelsURL.path, reason: PieceModelProblem.modelsFolderIsALink.description)
        }
    }

    /// Checks a dropped file before it is copied in: links resolved, a regular file ending `.usdz`, at most
    /// `maximumModelBytes`, beginning with the zip signature. Read with `O_NONBLOCK` after `lstat`, so a pipe never
    /// blocks.
    static func checkModelSource(_ source: URL) throws(PieceCatalogError) {
        let path = source.path
        func refuse(_ reason: String) -> PieceCatalogError { .notAModel(path: path, reason: reason) }
        let resolved = source.resolvingSymlinksInPath()
        guard resolved.pathExtension.lowercased() == "usdz" else { throw refuse("it is not a .usdz file") }
        var status = stat()
        guard lstat(resolved.path, &status) == 0 else { throw refuse(String(cString: strerror(errno))) }
        guard (status.st_mode & S_IFMT) == S_IFREG else { throw refuse("it is not a regular file") }
        guard Int64(status.st_size) <= maximumModelBytes else { throw refuse("it is larger than 512 MiB") }
        let descriptor = open(resolved.path, O_RDONLY | O_NOFOLLOW | O_NONBLOCK | O_CLOEXEC)
        guard descriptor >= 0 else { throw refuse(String(cString: strerror(errno))) }
        defer { close(descriptor) }
        var opened = stat()
        guard fstat(descriptor, &opened) == 0, (opened.st_mode & S_IFMT) == S_IFREG else {
            throw refuse("it is not a regular file")
        }
        var signature = [UInt8](repeating: 0, count: 4)
        let count = read(descriptor, &signature, 4)
        guard count == 4, signature == [0x50, 0x4B, 0x03, 0x04] else {
            throw refuse("it does not begin as a USDZ package does")
        }
    }

    /// What a path itself is, not followed through a symbolic link.
    enum FileKind: Equatable {
        case missing, regular, directory, other

        static func of(_ url: URL) -> FileKind {
            var status = stat()
            guard lstat(url.path, &status) == 0 else { return .missing }
            switch status.st_mode & S_IFMT {
            case S_IFREG: return .regular
            case S_IFDIR: return .directory
            default: return .other
            }
        }
    }

    private struct VersionProbe: Decodable {
        var schemaVersion: Int
    }
}

/// What the piece form makes: a piece without an ID or model.
public struct PieceDraft: Sendable, Equatable {
    public var name: String
    public var maker: String?
    public var productURL: String?
    public var kind: FurnitureKind
    public var size: ItemSize
    public var notes: String?
    public var status: Piece.Status
    public var price: Money?
    /// The catalog entry the piece's model comes from, when added from a product page.
    public var catalogEntryID: String?
    /// The variant chosen on the product page the piece was added from (decision 542).
    public var selection: ProductSelection?
    /// Whether the piece's model was mirrored from the catalog's to the hand chosen (decision 545); `nil` when it
    /// was not, so a piece's file stays as it was.
    public var mirrored: Bool?
    /// The finishes baked onto the piece's model from the page's selection (decision 547).
    public var finishes: [AppliedFinish]?
    /// The paid retexture kept in place of the Mac's finish (decision 568).
    public var retexture: RetextureRecord?
    /// A rug's image (decision 821).
    public var surfaceImage: SurfaceImage?

    public init(
        name: String, maker: String? = nil, productURL: String? = nil, kind: FurnitureKind, size: ItemSize,
        notes: String? = nil, status: Piece.Status = .considering, price: Money? = nil, catalogEntryID: String? = nil,
        selection: ProductSelection? = nil, mirrored: Bool? = nil, finishes: [AppliedFinish]? = nil,
        surfaceImage: SurfaceImage? = nil
    ) {
        self.surfaceImage = surfaceImage
        self.finishes = finishes
        self.name = name
        self.maker = maker
        self.productURL = productURL
        self.kind = kind
        self.size = size
        self.notes = notes
        self.status = status
        self.price = price
        self.catalogEntryID = catalogEntryID
        self.selection = selection
        self.mirrored = mirrored
    }
}

/// Why a piece's model cannot be read.
public enum PieceModelProblem: Error, Sendable, Equatable, CustomStringConvertible {
    case noModel
    case missing(String)
    case notARegularFile(String)
    case outsideFolder(String)
    case modelsFolderIsALink

    public var description: String {
        switch self {
        case .noModel: "The piece has no model."
        case .missing(let name): "The model \(name) is missing from the catalog's models folder."
        case .notARegularFile(let name): "The model \(name) is not a regular file."
        case .outsideFolder(let name): "The model \(name) lies outside the catalog's models folder."
        case .modelsFolderIsALink: "The catalog's models folder is not a real folder."
        }
    }
}

public enum PieceCatalogError: Error, Sendable, Equatable, CustomStringConvertible {
    /// `catalog.json` is not a regular file, does not decode, or has a schema version below 1.
    case unreadable(reason: String)
    /// `catalog.json` was written by a newer build.
    case newerSchemaVersion(found: Int, supported: Int)
    case invalid([ValidationIssue])
    case unknownPiece(String)
    /// The piece's kind cannot change while layouts use it; each is "<room> · <variant>".
    case kindInUse(pieceID: String, layouts: [String])
    /// The dropped file is not a model the catalog takes.
    case notAModel(path: String, reason: String)
    case unwritable(path: String, reason: String)
    /// The house's folder was moved or renamed since it was opened (decision 1936).
    case house(HouseError)

    public var description: String {
        switch self {
        case .house(let error):
            error.description
        case .unreadable(let reason):
            "The pieces catalog could not be read: \(reason)"
        case .newerSchemaVersion(let found, let supported):
            ProjectStoreError.newerSchemaVersion(file: PieceCatalog.catalogFile, found: found, supported: supported)
                .description
        case .invalid(let issues):
            "The pieces catalog is invalid: " + issues.map(\.description).joined(separator: "; ")
        case .unknownPiece(let id):
            "The catalog has no piece '\(id)'."
        case .kindInUse(let pieceID, let layouts):
            "The kind of '\(pieceID)' cannot change while layouts use it: \(layouts.joined(separator: ", "))."
        case .notAModel(let path, let reason):
            "\(path) cannot be attached: \(reason)."
        case .unwritable(let path, let reason):
            "\(path) could not be written: \(reason)"
        }
    }
}

extension Piece {
    /// Forgets what was done to a model the piece no longer has: its mirror, the finishes baked onto it and its
    /// retexture (decision 2010). Retexture with Tripo… reads them to know that the piece's model is the product's.
    fileprivate mutating func clearFinishes() {
        mirrored = nil
        finishes = nil
        retexture = nil
    }
}
