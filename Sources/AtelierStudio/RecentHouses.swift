import Foundation

/// A house folder File > Open Recent House lists (decision 812): its name, its path, and the folder when it can be
/// opened now.
public struct RecentHouse: Sendable, Equatable, Identifiable {
    /// The house's name as `house.json` gave it when the house was last open, else the folder's name.
    public let name: String
    /// The folder's path: where its bookmark resolves now, else where it was last seen.
    public let path: String
    /// The folder, `nil` when it can't be opened now; `unavailableReason` says why.
    public let url: URL?
    public let unavailableReason: String?

    public var id: String { path }
    public var isAvailable: Bool { url != nil }

    public init(name: String, path: String, url: URL?, unavailableReason: String?) {
        self.name = name
        self.path = path
        self.url = url
        self.unavailableReason = unavailableReason
    }

    public static let folderMissing = "The folder can't be found."
    public static let notAHouse = "The folder holds no house."
}

/// The house folders opened on this Mac, most recent first and at most `limit` (decision 812): bookmarks in the app's
/// defaults under `recentHouseFolders`, beside `HouseLocation`'s current one, never in the house. The house on this
/// Mac, `House.standardURL()`, is never listed; the window leaves it out. Plain bookmarks, as `HouseLocation`'s, which
/// follow a folder moved or renamed. A folder that can't be found stays listed, marked, until the list is cleared.
public struct RecentHouses: @unchecked Sendable {
    /// The defaults key the list is kept under, as JSON.
    public static let key = "recentHouseFolders"
    /// The most folders the list keeps.
    public static let limit = 5

    /// What is kept per folder.
    struct Stored: Codable, Equatable {
        var bookmark: Data
        var path: String
        var name: String?
    }

    /// `UserDefaults` is safe to use from any thread.
    private let defaults: UserDefaults

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// The folders, most recent first, each resolved now. A bookmark that resolves stale, or to a folder that moved,
    /// is written again with the new path.
    public var entries: [RecentHouse] {
        var stored = read()
        var changed = false
        let entries = stored.indices.map { index -> RecentHouse in
            let entry = stored[index]
            let fallbackName = entry.name ?? URL(filePath: entry.path).lastPathComponent
            guard let (url, isStale) = Self.resolve(entry.bookmark) else {
                return RecentHouse(
                    name: fallbackName, path: entry.path, url: nil, unavailableReason: RecentHouse.folderMissing)
            }
            if url.path != entry.path || isStale {
                stored[index].path = url.path
                if let fresh = try? url.bookmarkData() { stored[index].bookmark = fresh }
                changed = true
            }
            let name = entry.name ?? url.lastPathComponent
            guard FileManager.default.fileExists(atPath: url.appending(path: House.manifestFile).path) else {
                return RecentHouse(name: name, path: url.path, url: nil, unavailableReason: RecentHouse.notAHouse)
            }
            return RecentHouse(name: name, path: url.path, url: url, unavailableReason: nil)
        }
        if changed { write(stored) }
        return entries
    }

    /// Puts `url` first, named `name` (the house's, from `house.json`), dropping any other entry that resolves to the
    /// same folder and any past `limit`.
    public func add(_ url: URL, name: String?) throws {
        let path = Self.canonicalPath(url)
        var stored = read().filter { entry in
            let resolved = Self.resolve(entry.bookmark).map { Self.canonicalPath($0.url) } ?? entry.path
            return resolved != path && Self.canonicalPath(URL(filePath: entry.path)) != path
        }
        stored.insert(Stored(bookmark: try url.bookmarkData(), path: url.path, name: name), at: 0)
        write(Array(stored.prefix(Self.limit)))
    }

    /// Empties the list. The house open now and `HouseLocation`'s choice are untouched.
    public func clear() {
        write([])
    }

    /// The first launch with the list: `HouseLocation`'s folder, when one was chosen, becomes its first entry, named
    /// for its folder until the house is open. Done once; a list already kept, even an empty one, is left as it is.
    public func migrate() {
        guard defaults.object(forKey: Self.key) == nil else { return }
        guard let bookmark = defaults.data(forKey: HouseLocation.bookmarkKey) else {
            write([])
            return
        }
        let path =
            Self.resolve(bookmark)?.url.path
            ?? (URL.resourceValues(forKeys: [.pathKey], fromBookmarkData: bookmark)?.path ?? "")
        write([Stored(bookmark: bookmark, path: path, name: nil)])
    }

    private func read() -> [Stored] {
        guard let data = defaults.data(forKey: Self.key) else { return [] }
        return (try? JSONDecoder().decode([Stored].self, from: data)) ?? []
    }

    private func write(_ stored: [Stored]) {
        guard let data = try? JSONEncoder().encode(stored) else { return }
        defaults.set(data, forKey: Self.key)
    }

    /// The folder a bookmark resolves to, when it is a folder that exists.
    private static func resolve(_ bookmark: Data) -> (url: URL, isStale: Bool)? {
        var isStale = false
        guard
            let url = try? URL(resolvingBookmarkData: bookmark, options: [.withoutUI], bookmarkDataIsStale: &isStale)
        else { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return nil
        }
        return (url, isStale)
    }

    /// A folder's path with symbolic links resolved, by which two entries are the same folder.
    public static func canonicalPath(_ url: URL) -> String {
        url.standardizedFileURL.resolvingSymlinksInPath().path
    }
}
