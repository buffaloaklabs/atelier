import Foundation

/// Where this Mac keeps the house, when the person chose a folder (decision 751): a bookmark to it in the app's own
/// defaults, under `houseFolderBookmark`, never in the house, so each Mac sharing a house through iCloud Drive keeps
/// its own. With none chosen, the house is `House.standardURL()`. Plain bookmarks, not security-scoped ones: the app
/// is not sandboxed. A bookmark follows its folder when it is moved or renamed.
public struct HouseLocation: @unchecked Sendable {
    /// The defaults key the bookmark is kept under.
    public static let bookmarkKey = "houseFolderBookmark"

    /// `UserDefaults` is safe to use from any thread.
    private let defaults: UserDefaults

    public init(defaults: UserDefaults) {
        self.defaults = defaults
    }

    /// The chosen folder, resolved from its bookmark; `nil` when none was chosen, or when the bookmark no longer
    /// resolves to a folder that exists. A stale bookmark that still resolves is written again.
    public var chosenURL: URL? {
        guard let data = defaults.data(forKey: HouseLocation.bookmarkKey) else { return nil }
        var isStale = false
        guard let url = try? URL(resolvingBookmarkData: data, options: [.withoutUI], bookmarkDataIsStale: &isStale)
        else { return nil }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: url.path, isDirectory: &isDirectory), isDirectory.boolValue else {
            return nil
        }
        if isStale { try? choose(url) }
        return url
    }

    /// Whether a folder was chosen, whether or not it can be found now.
    public var hasChoice: Bool { defaults.data(forKey: HouseLocation.bookmarkKey) != nil }

    /// Remembers `url` as the house's folder on this Mac.
    public func choose(_ url: URL) throws {
        defaults.set(try url.bookmarkData(), forKey: HouseLocation.bookmarkKey)
    }

    /// Forgets the chosen folder, so the house is the standard one again.
    public func clear() {
        defaults.removeObject(forKey: HouseLocation.bookmarkKey)
    }
}
