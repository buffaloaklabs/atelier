import AtelierCore
import Foundation

/// The owner's house: a directory, `ATELIER_DATA_DIR/house/` by default, holding `house.json` (`HouseManifest`, the
/// house's name and its rooms in order) and one `<slug>.atelier` project package per room beside it (decision 252).
///
/// `house.json` is written whole with `ContractCoding.encoder` through an atomic replace, and read again for every
/// question, so nothing here caches it. Every read-modify-write of it (`openOrCreate`'s first write, `addRoom`, `rename`,
/// `moveRoom`, `removeRoom`) holds an exclusive `flock` on `<house>/.lock`, so two writers, in one process or two, never lose each
/// other's change (decision 472); a plain read takes no lock, since the replace is atomic. Each room's package keeps its
/// own locks (`ProjectStore`). A `house.json` with a newer `schemaVersion` than this build reads is refused, never
/// guessed at.
public struct House: Sendable {
    /// The house directory.
    public let url: URL
    /// What every write into the house runs inside, `house.json`'s and each room's store's (decision 753).
    public let coordinator: any FileCoordinating

    static let manifestFile = "house.json"
    /// The file every writer of `house.json` locks (decision 472).
    static let lockFile = ".lock"
    static let packageExtension = "atelier"
    /// The longest room slug, as `HouseManifest.slugPattern` allows.
    static let maximumSlugLength = 80

    init(url: URL, coordinator: any FileCoordinating = UncoordinatedFiles()) {
        self.url = url
        self.coordinator = coordinator
    }

    /// `DataDirectory.url(environment:)/house`.
    public static func standardURL(environment: [String: String] = ProcessInfo.processInfo.environment) -> URL {
        DataDirectory.url(environment: environment).appending(path: "house")
    }

    /// Reads `house.json` at `url`; `notAHouse` when it is missing. Every write the house and its rooms' stores make
    /// runs inside `coordinator`.
    public static func open(
        at url: URL, coordinator: any FileCoordinating = UncoordinatedFiles()
    ) throws(HouseError) -> House {
        let house = House(url: url, coordinator: coordinator)
        guard FileManager.default.fileExists(atPath: house.manifestURL.path) else {
            throw .notAHouse(path: url.path)
        }
        _ = try house.manifest()
        return house
    }

    /// Opens the house at `url`, or creates the directory and an empty `house.json` named `name`.
    public static func openOrCreate(
        at url: URL, name: String, coordinator: any FileCoordinating = UncoordinatedFiles()
    ) throws(HouseError) -> House {
        let house = House(url: url, coordinator: coordinator)
        if FileManager.default.fileExists(atPath: house.manifestURL.path) {
            return try open(at: url, coordinator: coordinator)
        }
        do {
            try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        } catch {
            throw .unwritable(path: url.path, reason: error.localizedDescription)
        }
        // Another writer may have created it since the check above; under the lock, the first one's name stands.
        try house.withManifestLock { () throws(HouseError) in
            if !FileManager.default.fileExists(atPath: house.manifestURL.path) {
                try house.write(HouseManifest(name: name, rooms: []))
            }
        }
        return try open(at: url, coordinator: coordinator)
    }

    /// `open(at:coordinator:)` once `cloud` has downloaded every file under `url` (decision 753), so a file iCloud
    /// has not fetched yet is never read as missing; a download that fails or times out is `notDownloaded`.
    public static func open(
        at url: URL, cloud: any CloudFiles, coordinator: any FileCoordinating = UncoordinatedFiles()
    ) async throws(HouseError) -> House {
        // A folder without `house.json` is refused before anything under it is downloaded; a file iCloud has not
        // downloaded is still listed.
        let listed = (try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []
        guard listed.contains(House.manifestFile) else { throw .notAHouse(path: url.path) }
        try await download(url, cloud: cloud)
        return try open(at: url, coordinator: coordinator)
    }

    /// `openOrCreate(at:name:coordinator:)` once `cloud` has downloaded every file under `url`, so a house still in
    /// the cloud is never taken for a missing one and made again.
    public static func openOrCreate(
        at url: URL, name: String, cloud: any CloudFiles, coordinator: any FileCoordinating = UncoordinatedFiles()
    ) async throws(HouseError) -> House {
        if FileManager.default.fileExists(atPath: url.path) { try await download(url, cloud: cloud) }
        return try openOrCreate(at: url, name: name, coordinator: coordinator)
    }

    private static func download(_ url: URL, cloud: any CloudFiles) async throws(HouseError) {
        do throws(CloudFilesError) {
            try await cloud.download(url)
        } catch {
            throw .notDownloaded(error)
        }
    }

    /// `house.json`, read and validated.
    public func manifest() throws(HouseError) -> HouseManifest {
        let file = House.manifestFile
        let data: Data
        do {
            data = try Data(contentsOf: manifestURL)
        } catch {
            if !FileManager.default.fileExists(atPath: manifestURL.path) { throw .notAHouse(path: url.path) }
            throw .unreadable(file: file, reason: error.localizedDescription)
        }
        // Check the version before decoding the rest: a newer file may not decode at all.
        let supported = HouseManifest.currentSchemaVersion
        if let version = try? JSONDecoder().decode(VersionProbe.self, from: data).schemaVersion, version > supported {
            throw .store(.newerSchemaVersion(file: file, found: version, supported: supported))
        }
        let manifest: HouseManifest
        do {
            manifest = try ContractCoding.decoder.decode(HouseManifest.self, from: data)
        } catch {
            throw .unreadable(file: file, reason: String(describing: error))
        }
        do {
            return try manifest.validated()
        } catch {
            throw .invalid(file: file, reason: error.description)
        }
    }

    /// Every listed room in order; a package that cannot be read is listed with its `problem`.
    public func rooms() throws(HouseError) -> [HouseRoom] {
        try manifest().rooms.map(room(listedAs:))
    }

    /// The room `slug` as `rooms()` gives it, for a caller that knows `house.json` lists it: one `project.json` read,
    /// not every room's (decision 2035).
    public func room(listedAs slug: String) -> HouseRoom {
        let packageURL = packageURL(slug)
        do throws(ProjectStoreError) {
            let name = try ProjectStore(url: packageURL, coordinator: coordinator).manifest().name
            return HouseRoom(slug: slug, name: name, url: packageURL, problem: nil)
        } catch {
            let problem = HouseFileProblem(error)
            return HouseRoom(
                slug: slug, name: slug, url: packageURL, problem: problem.words, problemDetail: problem.detail)
        }
    }

    /// The project store of the room `slug`, which `house.json` must list.
    public func store(forRoom slug: String) throws(HouseError) -> ProjectStore {
        guard try manifest().rooms.contains(slug) else { throw .unknownRoom(slug: slug) }
        return ProjectStore(url: packageURL(slug), coordinator: coordinator)
    }

    /// Creates `<slug>.atelier` for `room` (slug from `name`, as `ProjectStore` makes variant stems, made unique) and
    /// appends it to `house.json`. The package is created first, so a failure in between leaves a package no
    /// manifest lists, which the next slug steps past.
    @discardableResult
    public func addRoom(_ room: Room, name: String) throws(HouseError) -> HouseRoom {
        try withManifestLock { () throws(HouseError) in try addRoomLocked(room, name: name) }
    }

    private func addRoomLocked(_ room: Room, name: String) throws(HouseError) -> HouseRoom {
        var manifest = try manifest()
        let slug = uniqueSlug(for: name, in: manifest)
        let packageURL = packageURL(slug)
        do {
            _ = try ProjectStore.create(at: packageURL, name: name, room: room, coordinator: coordinator)
        } catch {
            throw .store(error)
        }
        manifest.rooms.append(slug)
        try write(manifest)
        return HouseRoom(slug: slug, name: name, url: packageURL, problem: nil)
    }

    /// Names the house `name`, trimmed of whitespace and newlines, and returns the name written: a read-modify-write of
    /// `house.json` that keeps its rooms and schema version, validated and written through the same atomic replace.
    /// A name that is empty once trimmed is refused (decision 417).
    @discardableResult
    public func rename(to name: String) throws(HouseError) -> String {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { throw .emptyName }
        return try withManifestLock { () throws(HouseError) in
            var manifest = try manifest()
            manifest.name = trimmed
            do throws(ValidationError) {
                manifest = try manifest.validated()
            } catch {
                throw .invalid(file: House.manifestFile, reason: error.description)
            }
            try write(manifest)
            return trimmed
        }
    }

    /// Moves the room `slug` so it stands at `index` in the new order; an index past either end is taken as that end.
    public func moveRoom(_ slug: String, to index: Int) throws(HouseError) {
        try withManifestLock { () throws(HouseError) in
            var manifest = try manifest()
            guard let current = manifest.rooms.firstIndex(of: slug) else { throw .unknownRoom(slug: slug) }
            manifest.rooms.remove(at: current)
            manifest.rooms.insert(slug, at: min(max(index, 0), manifest.rooms.count))
            try write(manifest)
        }
    }

    // MARK: Slugs

    /// The name transliterated to Latin letters without diacritics where Foundation can, lowercased, with every run of
    /// other characters turned into one hyphen (`Café / Den` → `cafe-den`), at most 80 characters, `room` when nothing
    /// is left, and numbered (`-2`, `-3`, …) while the house lists the slug or a package of that name exists: Core's
    /// `Slug`, the rule of a variant file's stem in `ProjectStore`.
    func uniqueSlug(for name: String, in manifest: HouseManifest) -> String {
        let taken = Set(manifest.rooms)
        return Slug.unique(base: Slug.base(of: name, fallback: "room"), maximumLength: House.maximumSlugLength) {
            taken.contains($0) || FileManager.default.fileExists(atPath: packageURL($0).path)
        }
    }

    // MARK: Files

    var manifestURL: URL { url.appending(path: House.manifestFile) }

    var lockURL: URL { url.appending(path: House.lockFile) }

    /// Runs `body` holding an exclusive `flock` on `<house>/.lock`, as `ProjectStore` locks its manifest: every
    /// read-modify-write of `house.json` goes through it (decision 472). `flock` locks an open file description, so two
    /// writers in one process exclude each other as two processes do.
    func withManifestLock<Result>(_ body: () throws(HouseError) -> Result) throws(HouseError) -> Result {
        let lockPath = lockURL.path
        let descriptor = Darwin.open(lockPath, O_RDWR | O_CREAT | O_NOFOLLOW | O_CLOEXEC, 0o644)
        guard descriptor >= 0 else {
            let code = errno
            // The lock is created when missing, so only the folder can be what is gone (decision 1936).
            if code == ENOENT { throw .folderMoved(path: url.path) }
            throw .unwritable(path: lockPath, reason: String(cString: strerror(code)))
        }
        defer { close(descriptor) }
        while flock(descriptor, LOCK_EX) != 0 {
            let code = errno
            guard code == EINTR else { throw .unwritable(path: lockPath, reason: String(cString: strerror(code))) }
        }
        defer { flock(descriptor, LOCK_UN) }
        return try body()
    }

    /// Refuses with `folderMoved` when the house is no longer at `url`: its folder was moved or renamed, in Finder say,
    /// while it was open. Everything that writes into the house beside `house.json` asks this first, so nothing is put
    /// in a new folder at the old place, where the house does not see it (decision 1936).
    public func checkFolder() throws(HouseError) {
        guard FileManager.default.fileExists(atPath: manifestURL.path) else { throw .folderMoved(path: url.path) }
    }

    /// Creates the folder `names` lead to inside the house, each within the one before, where missing. The house's own
    /// folder is never created: a house moved away, even between the check and the first folder, is `folderMoved`.
    public func createFolder(_ names: [String]) throws(HouseError) {
        try checkFolder()
        var folder = url
        for name in names {
            folder.append(path: name)
            guard mkdir(folder.path, 0o755) != 0 else { continue }
            let code = errno
            if code == ENOENT { throw .folderMoved(path: url.path) }
            var isDirectory: ObjCBool = false
            guard code == EEXIST, FileManager.default.fileExists(atPath: folder.path, isDirectory: &isDirectory),
                isDirectory.boolValue
            else { throw .unwritable(path: folder.path, reason: String(cString: strerror(code))) }
        }
    }

    func packageURL(_ slug: String) -> URL {
        url.appending(path: "\(slug).\(House.packageExtension)")
    }

    /// Writes `house.json` through an atomic replace, inside the coordinator (decision 753).
    func write(_ manifest: HouseManifest) throws(HouseError) {
        do {
            let data = try ContractCoding.encoder.encode(manifest) + Data("\n".utf8)
            try coordinator.coordinateWriting(at: manifestURL) { target in
                try data.write(to: target, options: [.atomic])
            }
        } catch {
            throw .unwritable(path: manifestURL.path, reason: error.localizedDescription)
        }
    }

    private struct VersionProbe: Decodable {
        var schemaVersion: Int
    }
}

/// A room as the house lists it.
public struct HouseRoom: Sendable, Equatable {
    public var slug: String
    /// The project's name, or the slug when the package cannot be read.
    public var name: String
    public var url: URL
    /// Why the package could not be read, in plain words; `nil` when it was.
    public var problem: String?
    /// The error's own words, when `problem` leaves something of them out (decision 1853).
    public var problemDetail: String?

    public init(slug: String, name: String, url: URL, problem: String?, problemDetail: String? = nil) {
        self.slug = slug
        self.name = name
        self.url = url
        self.problem = problem
        self.problemDetail = problemDetail
    }
}

public enum HouseError: Error, Sendable, Equatable, CustomStringConvertible {
    /// The directory holds no `house.json`.
    case notAHouse(path: String)
    /// The house was open and its folder is no longer at `path`: it was moved or renamed meanwhile (decision 1936).
    case folderMoved(path: String)
    case unreadable(file: String, reason: String)
    case unwritable(path: String, reason: String)
    /// `house.json` decodes but fails validation.
    case invalid(file: String, reason: String)
    /// `house.json` lists no room with this slug.
    case unknownRoom(slug: String)
    /// A room's project package refused, or `house.json` has a newer schema version (decision 1987).
    case store(ProjectStoreError)
    /// A house's new name is empty once trimmed of whitespace.
    case emptyName
    /// iCloud did not download the house's files, so it was not read (decision 753).
    case notDownloaded(CloudFilesError)
    /// A room's package could not be moved to the Trash; `house.json` lists the room again (decision 721).
    case trashFailed(slug: String, reason: String)
    /// A room's package could not be moved to the Trash, and `house.json`, already written without it, could not be
    /// written back: the package is still at `path`, and the house no longer lists it (decision 721).
    case trashFailedUnlisted(slug: String, path: String, reason: String)

    public var description: String {
        switch self {
        case .notAHouse(let path):
            "\(path) is not a house: it has no \(House.manifestFile)."
        case .folderMoved(let path):
            "The house is no longer at \(path): its folder was moved or renamed, so nothing was saved. Choose File > Open "
                + "House Folder… and open it where it is now."
        case .emptyName:
            "A house needs a name."
        case .notDownloaded(let error):
            error.description
        case .unreadable(let file, let reason):
            "\(file) could not be read: \(reason)"
        case .unwritable(let path, let reason):
            "\(path) could not be written: \(reason)"
        case .invalid(let file, let reason):
            "\(file) is invalid: \(reason)"
        case .unknownRoom(let slug):
            "The house has no room '\(slug)'."
        case .store(let error):
            error.description
        case .trashFailed(let slug, let reason):
            "The room '\(slug)' could not be moved to the Trash, so it is still in the house: \(reason)"
        case .trashFailedUnlisted(let slug, let path, let reason):
            "The room '\(slug)' could not be moved to the Trash (\(reason)), and the house no longer lists it. Its "
                + "folder is still at \(path)."
        }
    }
}
